"""Check the newest version tag against the latest GitHub release and verify release assets."""

import argparse
from datetime import datetime, timedelta, timezone
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
from typing import NamedTuple
import urllib.request


DEFAULT_REPO = "andrew-bierman/fantasma"
DIGEST_RE = re.compile(r"^sha256:[0-9a-f]{64}$")
SHA256_HEX_RE = re.compile(r"^[0-9a-fA-F]{64}$")
TAG_RE = re.compile(r"^v[0-9]+\.[0-9]+\.[0-9]+$")


class ReleaseAssets(NamedTuple):
    zip_name: str
    zip_url: str
    sha_name: str
    sha_url: str
    expected_digest: str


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


def highest_tag(ls_remote_output: str) -> str:
    """The highest vX.Y.Z in `git ls-remote --tags --refs` output."""
    names = (line.partition("refs/tags/")[2] for line in ls_remote_output.splitlines())
    tags = [name for name in names if TAG_RE.fullmatch(name)]
    if not tags:
        raise AssertionError("origin has no vX.Y.Z tag")
    return max(tags, key=parse_semver)


def newest_tag(root: Path) -> str:
    # VERSION reads 0.0.0 on main: the tags hold the number. CI checkouts have no tags, so ask origin.
    result = subprocess.run(
        ["git", "ls-remote", "--tags", "--refs", "origin", "v*"],
        cwd=root, check=True, capture_output=True, text=True, timeout=60,
    )
    return highest_tag(result.stdout)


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
    headers = {
        "Accept": "application/vnd.github+json",
        "User-Agent": "fantasma-release-drift-check",
    }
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
    repo: str = DEFAULT_REPO,
    now: datetime | None = None,
    max_drift_days: int = 7,
) -> ReleaseAssets:
    local_ver = parse_semver(local_version_str)
    tag_name = release_data["tag_name"]
    if not isinstance(tag_name, str) or not TAG_RE.fullmatch(tag_name):
        raise AssertionError(f"Latest release tag_name is invalid: {tag_name!r}")
    latest_ver = parse_semver(tag_name)
    if local_ver < latest_ver:
        raise AssertionError(
            f"Newest tag {local_version_str.strip()} is behind latest release {tag_name}"
        )

    latest_str = ".".join(str(x) for x in latest_ver)
    zip_name = f"Fantasma-{latest_str}-arm64.zip"
    sha_name = f"{zip_name}.sha256"
    assets_by_name = {a["name"]: a for a in release_data.get("assets", [])}

    if zip_name not in assets_by_name:
        raise AssertionError(f"Latest release {tag_name} is missing asset {zip_name}")
    if sha_name not in assets_by_name:
        raise AssertionError(f"Latest release {tag_name} is missing asset {sha_name}")

    zip_asset = assets_by_name[zip_name]
    sha_asset = assets_by_name[sha_name]
    expected_prefix = f"https://github.com/{repo}/releases/download/{tag_name}/"

    zip_url = zip_asset.get("browser_download_url", "")
    sha_url = sha_asset.get("browser_download_url", "")
    if zip_url != expected_prefix + zip_name:
        raise AssertionError(
            f"Latest release {tag_name} has unexpected URL for {zip_name}: {zip_url!r}"
        )
    if sha_url != expected_prefix + sha_name:
        raise AssertionError(
            f"Latest release {tag_name} has unexpected URL for {sha_name}: {sha_url!r}"
        )

    digest = zip_asset.get("digest")
    if not isinstance(digest, str) or not DIGEST_RE.fullmatch(digest):
        raise AssertionError(
            f"Latest release {tag_name} asset {zip_name} has missing or invalid digest: {digest!r}"
        )
    expected_digest = digest.removeprefix("sha256:")

    current_time = now or datetime.now(timezone.utc)
    published_at = parse_iso8601_utc(release_data["published_at"])
    age = current_time - published_at

    if is_more_than_one_patch_ahead(local_ver, latest_ver) and age > timedelta(days=max_drift_days):
        raise AssertionError(
            f"Newest tag {local_version_str.strip()} is more than one patch ahead of latest release "
            f"{tag_name} (published {published_at.date().isoformat()}, {age.days}d ago; limit {max_drift_days}d)"
        )

    return ReleaseAssets(
        zip_name=zip_name,
        zip_url=zip_url,
        sha_name=sha_name,
        sha_url=sha_url,
        expected_digest=expected_digest,
    )


def verify_downloaded_checksums(
    root: Path, zip_name: str, sha_name: str, expected_digest: str
) -> None:
    sha_lines = (root / sha_name).read_text(encoding="utf-8").splitlines()
    if not sha_lines:
        raise AssertionError(f"Checksum sidecar {sha_name} is empty")
    parts = sha_lines[0].strip().split(None, 1)
    if not parts or not SHA256_HEX_RE.fullmatch(parts[0]):
        raise AssertionError(f"Checksum sidecar {sha_name} has invalid hash: {sha_lines[0]!r}")
    sidecar_hash = parts[0].lower()
    if len(parts) == 2:
        listed_name = parts[1].strip()
        if listed_name.startswith("*"):
            listed_name = listed_name[1:]
        if listed_name.startswith("./"):
            listed_name = listed_name[2:]
        if listed_name != zip_name:
            raise AssertionError(
                f"Checksum sidecar {sha_name} lists {listed_name!r}, expected {zip_name!r}"
            )
    if sidecar_hash != expected_digest:
        raise AssertionError(
            f"Checksum sidecar hash ({sidecar_hash}) != release asset digest ({expected_digest})"
        )

    hasher = hashlib.sha256()
    with (root / zip_name).open("rb") as fh:
        for chunk in iter(lambda: fh.read(1024 * 1024), b""):
            hasher.update(chunk)
    actual_hash = hasher.hexdigest()
    if actual_hash != expected_digest:
        raise AssertionError(
            f"Downloaded {zip_name} SHA-256 ({actual_hash}) != release asset digest ({expected_digest})"
        )

    if shutil.which("shasum"):
        cmd = ["shasum", "-a", "256", "-c", sha_name]
    elif shutil.which("sha256sum"):
        cmd = ["sha256sum", "-c", sha_name]
    else:
        raise RuntimeError("Neither shasum nor sha256sum is available")
    subprocess.run(cmd, cwd=root, check=True)


def verify_checksums(
    zip_name: str,
    zip_url: str,
    sha_name: str,
    sha_url: str,
    expected_digest: str,
) -> None:
    scratch = Path(os.environ.get("TMPDIR") or Path.home() / ".cache" / "fantasma")
    scratch.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="release-verify-", dir=scratch) as tmpdir:
        root = Path(tmpdir)
        for url, dest in ((zip_url, root / zip_name), (sha_url, root / sha_name)):
            req = urllib.request.Request(
                url, headers={"User-Agent": "fantasma-release-drift-check"}
            )
            with urllib.request.urlopen(req, timeout=120) as resp, dest.open("wb") as fh:
                shutil.copyfileobj(resp, fh)

        verify_downloaded_checksums(root, zip_name, sha_name, expected_digest)


def run_self_test() -> None:
    now = datetime(2026, 12, 18, 12, 0, tzinfo=timezone.utc)
    recent = (now - timedelta(days=2)).isoformat().replace("+00:00", "Z")
    boundary_exact = (now - timedelta(days=7)).isoformat().replace("+00:00", "Z")
    boundary_over = (now - timedelta(days=7, seconds=1)).isoformat().replace("+00:00", "Z")
    stale = (now - timedelta(days=8)).isoformat().replace("+00:00", "Z")
    valid_digest = f"sha256:{'a' * 64}"

    def make_release(
        tag: str,
        published_at: str,
        *,
        include_zip: bool = True,
        include_sha: bool = True,
        digest: str | None = valid_digest,
        zip_url_override: str | None = None,
        sha_url_override: str | None = None,
        repo: str = DEFAULT_REPO,
    ) -> dict:
        v = tag.removeprefix("v")
        zip_name = f"Fantasma-{v}-arm64.zip"
        sha_name = f"{zip_name}.sha256"
        prefix = f"https://github.com/{repo}/releases/download/{tag}/"
        assets = []
        if include_zip:
            zip_asset = {
                "name": zip_name,
                "browser_download_url": zip_url_override if zip_url_override is not None else prefix + zip_name,
            }
            if digest is not None:
                zip_asset["digest"] = digest
            assets.append(zip_asset)
        if include_sha:
            assets.append(
                {
                    "name": sha_name,
                    "browser_download_url": sha_url_override if sha_url_override is not None else prefix + sha_name,
                }
            )
        return {"tag_name": tag, "published_at": published_at, "assets": assets}

    def expect_assertion(fn, expected_substring: str, label: str) -> None:
        try:
            fn()
        except AssertionError as exc:
            assert expected_substring in str(exc), (
                f"{label}: expected {expected_substring!r} in {str(exc)!r}"
            )
        else:
            raise AssertionError(f"{label}: expected AssertionError")

    listing = "\n".join(f"0\trefs/tags/{name}" for name in ("v0.4.9", "v0.4.19", "v0.5.0-rc.1", "v1"))
    assert highest_tag(listing) == "v0.4.19"
    expect_assertion(lambda: highest_tag(""), "no vX.Y.Z tag", "no tags")

    # Equal version passes
    assets = check_release("0.4.19", make_release("v0.4.19", stale), now=now)
    assert assets.zip_name == "Fantasma-0.4.19-arm64.zip"
    assert assets.sha_name == "Fantasma-0.4.19-arm64.zip.sha256"
    assert assets.expected_digest == "a" * 64

    # One patch ahead even if stale passes
    check_release("0.4.20", make_release("v0.4.19", stale), now=now)
    # Multiple patches ahead within 7 days passes
    check_release("0.4.22", make_release("v0.4.19", recent), now=now)
    # Exact 7-day boundary passes; 7 days + 1 second fails
    check_release("0.4.22", make_release("v0.4.19", boundary_exact), now=now)
    expect_assertion(
        lambda: check_release("0.4.22", make_release("v0.4.19", boundary_over), now=now),
        "more than one patch ahead",
        "7d+1s boundary",
    )

    # Timezone offset handling (2026-12-11T07:00:00-05:00 == 2026-12-11T12:00:00Z, exactly 7d)
    assert parse_iso8601_utc("2026-12-11T07:00:00-05:00") == datetime(
        2026, 12, 11, 12, 0, tzinfo=timezone.utc
    )
    check_release("0.4.22", make_release("v0.4.19", "2026-12-11T07:00:00-05:00"), now=now)
    expect_assertion(
        lambda: check_release(
            "0.4.22", make_release("v0.4.19", "2026-12-11T06:59:59-05:00"), now=now
        ),
        "more than one patch ahead",
        "timezone offset over 7d",
    )

    # Multiple patches ahead, minor ahead, and major ahead after 7 days fail
    expect_assertion(
        lambda: check_release("0.4.18", make_release("v0.4.14", stale), now=now),
        "more than one patch ahead",
        "stale multi-patch ahead",
    )
    expect_assertion(
        lambda: check_release("0.5.0", make_release("v0.4.19", stale), now=now),
        "more than one patch ahead",
        "stale minor ahead",
    )
    expect_assertion(
        lambda: check_release("1.0.0", make_release("v0.4.19", stale), now=now),
        "more than one patch ahead",
        "stale major ahead",
    )

    # Downgrade (local_ver < latest_ver) fails
    expect_assertion(
        lambda: check_release("0.4.18", make_release("v0.4.19", recent), now=now),
        "behind latest release",
        "downgrade",
    )

    # Missing .zip or .sha256 fails
    expect_assertion(
        lambda: check_release("0.4.14", make_release("v0.4.14", recent, include_zip=False), now=now),
        "missing asset",
        "missing zip",
    )
    expect_assertion(
        lambda: check_release("0.4.14", make_release("v0.4.14", recent, include_sha=False), now=now),
        "missing asset",
        "missing sha256",
    )

    # Bad download URLs fail
    expect_assertion(
        lambda: check_release(
            "0.4.19",
            make_release("v0.4.19", recent, zip_url_override="https://evil.example/Fantasma-0.4.19-arm64.zip"),
            now=now,
        ),
        "unexpected URL",
        "bad zip URL",
    )
    expect_assertion(
        lambda: check_release(
            "0.4.19",
            make_release("v0.4.19", recent, sha_url_override="https://evil.example/Fantasma-0.4.19-arm64.zip.sha256"),
            now=now,
        ),
        "unexpected URL",
        "bad sha256 URL",
    )

    # Missing or invalid digest fails
    expect_assertion(
        lambda: check_release("0.4.19", make_release("v0.4.19", recent, digest=None), now=now),
        "missing or invalid digest",
        "missing digest",
    )
    for bad_digest in ("", "md5:" + "a" * 32, "sha256:" + "A" * 64, "sha256:1234"):
        expect_assertion(
            lambda d=bad_digest: check_release("0.4.19", make_release("v0.4.19", recent, digest=d), now=now),
            "missing or invalid digest",
            f"invalid digest {bad_digest!r}",
        )

    # Offline checksum + digest verification
    scratch = Path(os.environ.get("TMPDIR") or Path.home() / ".cache" / "fantasma")
    scratch.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="drift-selftest-", dir=scratch) as tmpdir:
        root = Path(tmpdir)
        zip_name = "Fantasma-0.4.19-arm64.zip"
        sha_name = f"{zip_name}.sha256"
        payload = b"synthetic release zip payload\n"
        digest_hex = hashlib.sha256(payload).hexdigest()
        (root / zip_name).write_bytes(payload)
        (root / sha_name).write_text(f"{digest_hex}  {zip_name}\n", encoding="utf-8")

        # Matching digest + sidecar + bytes passes
        verify_downloaded_checksums(root, zip_name, sha_name, digest_hex)

        # Sidecar vs release asset digest mismatch fails
        expect_assertion(
            lambda: verify_downloaded_checksums(root, zip_name, sha_name, "0" * 64),
            "sidecar hash",
            "digest mismatch vs sidecar",
        )

        # Mismatched filename in sidecar fails
        (root / sha_name).write_text(f"{digest_hex}  Other.zip\n", encoding="utf-8")
        expect_assertion(
            lambda: verify_downloaded_checksums(root, zip_name, sha_name, digest_hex),
            "lists 'Other.zip'",
            "sidecar filename mismatch",
        )

        # Corrupted ZIP bytes vs matching sidecar/digest fails
        (root / sha_name).write_text(f"{digest_hex}  {zip_name}\n", encoding="utf-8")
        (root / zip_name).write_bytes(b"tampered bytes\n")
        expect_assertion(
            lambda: verify_downloaded_checksums(root, zip_name, sha_name, digest_hex),
            "SHA-256",
            "zip bytes digest mismatch",
        )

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
    parser.add_argument("--repo", default=os.environ.get("GITHUB_REPOSITORY", DEFAULT_REPO))
    args = parser.parse_args()

    if args.self_test:
        run_self_test()
        print("check-release-drift self-test OK")
        return 0

    local_version = newest_tag(Path(__file__).parents[2])
    release_data = fetch_latest_release(args.repo)
    assets = check_release(local_version, release_data, repo=args.repo)
    if args.verify_checksum:
        verify_checksums(
            assets.zip_name,
            assets.zip_url,
            assets.sha_name,
            assets.sha_url,
            assets.expected_digest,
        )
    print(f"release drift & assets OK: newest tag={local_version}, latest={release_data['tag_name']}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
