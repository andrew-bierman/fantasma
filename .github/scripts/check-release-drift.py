"""Check VERSION drift against the latest GitHub release and verify release assets."""

import argparse
from datetime import datetime, timedelta, timezone
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import urllib.request


def parse_semver(raw: str) -> tuple[int, int, int]:
    cleaned = raw.strip().removeprefix("v")
    parts = cleaned.split(".")
    if len(parts) != 3 or not all(p.isascii() and p.isdigit() for p in parts):
        raise ValueError(f"Invalid semver: {raw!r}")
    return (int(parts[0]), int(parts[1]), int(parts[2]))


def is_more_than_one_patch_ahead(
    local_ver: tuple[int, int, int], latest_ver: tuple[int, int, int]
) -> bool:
    if local_ver <= latest_ver:
        return False
    if local_ver[0] == latest_ver[0] and local_ver[1] == latest_ver[1]:
        return (local_ver[2] - latest_ver[2]) > 1
    return True


def parse_iso8601_utc(raw: str) -> datetime:
    normalized = raw.strip()
    if normalized.endswith("Z"):
        normalized = normalized[:-1] + "+00:00"
    dt = datetime.fromisoformat(normalized)
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    return dt.astimezone(timezone.utc)


def fetch_latest_release(repo: str) -> dict:
    url = f"https://api.github.com/repos/{repo}/releases/latest"
    headers = {"Accept": "application/vnd.github+json"}
    token = os.environ.get("GITHUB_TOKEN") or os.environ.get("GH_TOKEN")
    if token:
        headers["Authorization"] = f"Bearer {token}"
    req = urllib.request.Request(url, headers=headers)
    with urllib.request.urlopen(req, timeout=30) as resp:
        return json.load(resp)


def check_release(
    local_version_str: str,
    release_data: dict,
    *,
    now: datetime | None = None,
    max_drift_days: int = 7,
) -> tuple[str, str]:
    local_ver = parse_semver(local_version_str)
    tag_name = release_data["tag_name"]
    latest_ver = parse_semver(tag_name)
    latest_str = ".".join(str(x) for x in latest_ver)

    zip_name = f"Fantasma-{latest_str}-arm64.zip"
    sha_name = f"{zip_name}.sha256"
    assets_by_name = {a["name"]: a for a in release_data.get("assets", [])}

    if zip_name not in assets_by_name:
        raise AssertionError(f"Latest release {tag_name} is missing asset {zip_name}")
    if sha_name not in assets_by_name:
        raise AssertionError(f"Latest release {tag_name} is missing asset {sha_name}")

    current_time = now or datetime.now(timezone.utc)
    published_at = parse_iso8601_utc(release_data["published_at"])
    age = current_time - published_at

    if is_more_than_one_patch_ahead(local_ver, latest_ver) and age > timedelta(days=max_drift_days):
        raise AssertionError(
            f"VERSION {local_version_str.strip()} is more than one patch ahead of latest release "
            f"{tag_name} (published {published_at.date().isoformat()}, {age.days}d ago; limit {max_drift_days}d)"
        )

    return assets_by_name[zip_name]["browser_download_url"], assets_by_name[sha_name]["browser_download_url"]


def verify_checksums(zip_url: str, sha_url: str) -> None:
    scratch = Path(os.environ.get("TMPDIR") or Path.home() / ".cache" / "fantasma")
    scratch.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="release-verify-", dir=scratch) as tmpdir:
        root = Path(tmpdir)
        zip_name = zip_url.rsplit("/", 1)[-1]
        sha_name = sha_url.rsplit("/", 1)[-1]
        for url, dest in ((zip_url, root / zip_name), (sha_url, root / sha_name)):
            req = urllib.request.Request(url)
            with urllib.request.urlopen(req, timeout=120) as resp, dest.open("wb") as fh:
                shutil.copyfileobj(resp, fh)

        if shutil.which("shasum"):
            cmd = ["shasum", "-a", "256", "-c", sha_name]
        elif shutil.which("sha256sum"):
            cmd = ["sha256sum", "-c", sha_name]
        else:
            raise RuntimeError("Neither shasum nor sha256sum is available")
        subprocess.run(cmd, cwd=root, check=True)


def run_self_test() -> None:
    now = datetime(2026, 12, 18, 12, 0, tzinfo=timezone.utc)
    recent = (now - timedelta(days=2)).isoformat().replace("+00:00", "Z")
    stale = (now - timedelta(days=8)).isoformat().replace("+00:00", "Z")

    def make_release(tag: str, published_at: str, include_sha: bool = True) -> dict:
        v = tag.removeprefix("v")
        assets = [{"name": f"Fantasma-{v}-arm64.zip", "browser_download_url": "https://example.invalid/z"}]
        if include_sha:
            assets.append({"name": f"Fantasma-{v}-arm64.zip.sha256", "browser_download_url": "https://example.invalid/s"})
        return {"tag_name": tag, "published_at": published_at, "assets": assets}

    # Equal version passes
    check_release("0.4.19", make_release("v0.4.19", stale), now=now)
    # One patch ahead even if stale passes
    check_release("0.4.20", make_release("v0.4.19", stale), now=now)
    # Multiple patches ahead within 7 days passes
    check_release("0.4.22", make_release("v0.4.19", recent), now=now)
    # Multiple patches ahead after 7 days fails
    try:
        check_release("0.4.18", make_release("v0.4.14", stale), now=now)
    except AssertionError as exc:
        assert "more than one patch ahead" in str(exc)
    else:
        raise AssertionError("Expected drift check to fail for 0.4.18 vs stale v0.4.14")

    # Missing .sha256 fails
    try:
        check_release("0.4.14", make_release("v0.4.14", recent, include_sha=False), now=now)
    except AssertionError as exc:
        assert "missing asset" in str(exc)
    else:
        raise AssertionError("Expected missing .sha256 asset to fail")

    # Malformed semver strings (duplicate 'v' prefix, non-ASCII digits) fail
    for invalid in ("vv0.4.19", "0.4.²", "0.4.١", "0.4", "0.4.19.1", ""):
        try:
            parse_semver(invalid)
        except ValueError:
            pass
        else:
            raise AssertionError(f"Expected parse_semver({invalid!r}) to fail")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--self-test", action="store_true", help="Run offline unit tests")
    parser.add_argument("--verify-checksum", action="store_true", help="Download and verify latest release sha256")
    parser.add_argument("--repo", default=os.environ.get("GITHUB_REPOSITORY", "andrew-bierman/fantasma"))
    parser.add_argument("--version-file", type=Path, default=Path(__file__).parents[2] / "VERSION")
    args = parser.parse_args()

    if args.self_test:
        run_self_test()
        print("check-release-drift self-test OK")
        return 0

    local_version = args.version_file.read_text(encoding="utf-8").strip()
    release_data = fetch_latest_release(args.repo)
    zip_url, sha_url = check_release(local_version, release_data)
    if args.verify_checksum:
        verify_checksums(zip_url, sha_url)
    print(f"release drift & assets OK: VERSION={local_version}, latest={release_data['tag_name']}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
