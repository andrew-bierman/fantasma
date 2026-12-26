"""Exercise the release installer, e2e backup logic, and extras offline."""

import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import stat
import subprocess
import sys
import tempfile


def snapshot(bundle: Path):
    entries = {}
    for path in sorted(bundle.rglob("*")):
        mode = path.lstat().st_mode
        if stat.S_ISLNK(mode):
            contents = os.readlink(path)
        elif stat.S_ISREG(mode):
            contents = path.read_bytes()
        else:
            contents = None
        entries[str(path.relative_to(bundle))] = (mode, contents)
    return entries


def make_info_plist(version: str) -> bytes:
    return plistlib.dumps(
        {
            "CFBundleIdentifier": "com.andrewbierman.fantasma",
            "CFBundleName": "Fantasma",
            "CFBundleExecutable": "Fantasma",
            "CFBundleShortVersionString": version,
            "CFBundleVersion": version,
        }
    )


def make_release_json(
    tag: str,
    *,
    include_sha: bool = True,
    zip_url_override: str | None = None,
    sha_url_override: str | None = None,
) -> str:
    version = tag.removeprefix("v")
    zip_name = f"Fantasma-{version}-arm64.zip"
    sha_name = f"{zip_name}.sha256"
    prefix = f"https://github.com/andrew-bierman/fantasma/releases/download/{tag}/"
    assets = [
        {
            "name": zip_name,
            "browser_download_url": zip_url_override or (prefix + zip_name),
        }
    ]
    if include_sha:
        assets.append(
            {
                "name": sha_name,
                "browser_download_url": sha_url_override or (prefix + sha_name),
            }
        )
    return json.dumps({"tag_name": tag, "assets": assets})


def write_sha256(path: Path, archive: Path, listed_name: str, *, uppercase: bool = False) -> None:
    digest = hashlib.sha256(archive.read_bytes()).hexdigest()
    if uppercase:
        digest = digest.upper()
    path.write_text(f"{digest}  {listed_name}\n", encoding="utf-8")


# Renames, then signals the installer when the source matches TEST_SIGNAL_MV.
MV_STUB = """
"$TEST_REAL_MV" "$@"
case "$1" in
    ${TEST_SIGNAL_MV:-none}) kill -TERM "$PPID" ;;
esac
"""

PGREP_STUB = """
[ "${TEST_APP_RUNNING:-}" = 1 ] || exit 1
echo 4242
"""


def test_release_install(installer: Path) -> None:
    # Avoid the system temporary directory even when run outside CI.
    scratch = Path(os.environ.get("TMPDIR") or Path.home() / ".cache" / "fantasma")
    scratch.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="release-install-", dir=scratch) as directory:
        root = Path(directory).resolve()
        version = "0.4.28"
        asset_name = f"Fantasma-{version}-arm64.zip"

        # Primary valid release archive with real Fantasma-<version>/Fantasma.app layout
        stage_valid = root / "stage-valid"
        app = stage_valid / f"Fantasma-{version}" / "Fantasma.app"
        signature = app / "Contents/Resources/GhosttyKit_GhosttyTerminal.bundle/_CodeSignature/CodeResources"
        signature.parent.mkdir(parents=True)
        signature.write_bytes(b"synthetic nested signature\n")
        signature.chmod(0o640)
        executable = app / "Contents/MacOS/Fantasma"
        executable.parent.mkdir()
        executable.write_bytes(b"synthetic executable\n")
        executable.chmod(0o751)
        (executable.parent / "Fantasma-link").symlink_to("Fantasma")
        (app / "Contents/Resources/MacOS-link").symlink_to("../MacOS")
        (app / "Contents/Info.plist").write_bytes(make_info_plist(version))

        archive = root / "release.zip"
        subprocess.run(
            ["zip", "-qyr", str(archive), f"Fantasma-{version}"], cwd=stage_valid, check=True
        )
        valid_sha256 = root / "release.zip.sha256"
        write_sha256(valid_sha256, archive, asset_name)

        upper_sha256 = root / "upper.zip.sha256"
        write_sha256(upper_sha256, archive, f"*./{asset_name}", uppercase=True)

        mismatched_name_sha256 = root / "mismatched-name.zip.sha256"
        write_sha256(mismatched_name_sha256, archive, "Fantasma-0.4.27-arm64.zip")

        bad_sha256 = root / "bad.zip.sha256"
        bad_sha256.write_text(f"{'0' * 64}  {asset_name}\n", encoding="utf-8")

        corrupt_archive = root / "corrupt.zip"
        corrupt_archive.write_bytes(b"not a valid zip archive\n")
        corrupt_sha256 = root / "corrupt.zip.sha256"
        write_sha256(corrupt_sha256, corrupt_archive, asset_name)

        # Archive whose Fantasma.app is a symlink
        stage_symlink = root / "stage-symlink"
        symlink_dir = stage_symlink / f"Fantasma-{version}"
        symlink_dir.mkdir(parents=True)
        (stage_symlink / "decoy").mkdir()
        (symlink_dir / "Fantasma.app").symlink_to("../decoy")
        symlink_archive = root / "symlink-app.zip"
        subprocess.run(
            ["zip", "-qyr", str(symlink_archive), f"Fantasma-{version}", "decoy"],
            cwd=stage_symlink,
            check=True,
        )
        symlink_sha256 = root / "symlink-app.zip.sha256"
        write_sha256(symlink_sha256, symlink_archive, asset_name)

        # Archive missing Fantasma.app
        stage_missing = root / "stage-missing"
        (stage_missing / f"Fantasma-{version}").mkdir(parents=True)
        (stage_missing / f"Fantasma-{version}" / "README.txt").write_text("no app\n", encoding="utf-8")
        missing_archive = root / "missing-app.zip"
        subprocess.run(
            ["zip", "-qyr", str(missing_archive), f"Fantasma-{version}"],
            cwd=stage_missing,
            check=True,
        )
        missing_sha256 = root / "missing-app.zip.sha256"
        write_sha256(missing_sha256, missing_archive, asset_name)

        # Archive with wrong Info.plist version
        stage_wrong_ver = root / "stage-wrong-ver"
        wrong_app = stage_wrong_ver / f"Fantasma-{version}" / "Fantasma.app"
        shutil.copytree(app, wrong_app, symlinks=True)
        (wrong_app / "Contents/Info.plist").write_bytes(make_info_plist("0.4.27"))
        wrong_ver_archive = root / "wrong-ver.zip"
        subprocess.run(
            ["zip", "-qyr", str(wrong_ver_archive), f"Fantasma-{version}"],
            cwd=stage_wrong_ver,
            check=True,
        )
        wrong_ver_sha256 = root / "wrong-ver.zip.sha256"
        write_sha256(wrong_ver_sha256, wrong_ver_archive, asset_name)

        # Release metadata JSON fixtures
        valid_json = root / "release-valid.json"
        valid_json.write_text(make_release_json(f"v{version}"), encoding="utf-8")
        omit_sha_json = root / "release-omit-sha.json"
        omit_sha_json.write_text(make_release_json(f"v{version}", include_sha=False), encoding="utf-8")
        wrong_origin_json = root / "release-wrong-origin.json"
        wrong_origin_json.write_text(
            make_release_json(
                f"v{version}",
                zip_url_override=f"https://evil.invalid/{asset_name}",
            ),
            encoding="utf-8",
        )
        invalid_tag_json = root / "release-invalid-tag.json"
        invalid_tag_json.write_text(
            json.dumps({"tag_name": "nightly", "assets": []}), encoding="utf-8"
        )

        stubs = root / "bin"
        stubs.mkdir()
        for name, body in {
            "uname": 'if [ "$#" -eq 0 ]; then echo Darwin; else echo arm64; fi',
            "python3": """
if [ "${TEST_FAIL_CLI:-}" = 1 ] && [ "${1:-}" = -c ]; then exit 1; fi
if [ "${TEST_SIGNAL_CLI:-}" = 1 ] && [ "${1:-}" = -c ]; then
    "$TEST_REAL_PYTHON" "$@"
    kill -TERM "$PPID"
    exit 0
fi
exec "$TEST_REAL_PYTHON" "$@"
""",
            "mv": MV_STUB,
            "pgrep": PGREP_STUB,
            "curl": """
out=""
url=""
saw_https=0
saw_tls12=0
auth_cfg=""
if [ -n "${TEST_CURL_ARGV:-}" ]; then
    printf '%s\\n' "$@" >> "$TEST_CURL_ARGV"
fi
while [ "$#" -gt 0 ]; do
    case "$1" in
        -o) out="$2"; shift 2 ;;
        -K) auth_cfg="$2"; shift 2 ;;
        -H|--connect-timeout|--max-time|--retry) shift 2 ;;
        --proto)
            if [ "$2" = "=https" ]; then saw_https=1; fi
            shift 2
            ;;
        --tlsv1.2) saw_tls12=1; shift ;;
        -*) shift ;;
        *) url="$1"; shift ;;
    esac
done
[ "$saw_https" -eq 1 ] || { echo "curl missing --proto =https" >&2; exit 2; }
[ "$saw_tls12" -eq 1 ] || { echo "curl missing --tlsv1.2" >&2; exit 2; }
case "$url" in
    */releases/latest)
        if [ -n "$auth_cfg" ] && [ -n "${TEST_CURL_AUTH_CFG:-}" ]; then
            cp "$auth_cfg" "$TEST_CURL_AUTH_CFG"
            "$TEST_REAL_PYTHON" -c 'import os, stat, sys; print(oct(stat.S_IMODE(os.stat(sys.argv[1]).st_mode)))' "$auth_cfg" > "$TEST_CURL_AUTH_MODE"
        fi
        if [ "${TEST_REQUIRE_AUTH_CFG:-0}" = 1 ] && [ -z "$auth_cfg" ]; then
            echo "curl missing -K auth config" >&2
            exit 2
        fi
        if [ -n "$out" ]; then cp "$TEST_RELEASE_JSON" "$out"; else cat "$TEST_RELEASE_JSON"; fi
        ;;
    *.sha256)
        cp "$TEST_CHECKSUM" "$out"
        ;;
    *)
        cp "$TEST_ARCHIVE" "$out"
        ;;
esac
""",
            "codesign": """
if [ "${TEST_FAIL_CODESIGN:-}" = 1 ]; then
    echo "codesign stub failure" >&2
    exit 1
fi
req=""
while [ "$#" -gt 0 ]; do
    case "$1" in
        -R) req="$2"; shift 2 ;;
        *) shift ;;
    esac
done
case "$req" in
    *'com.andrewbierman.fantasma'*'666HGMV2LU'*) exit 0 ;;
    *) echo "codesign missing pinned requirement: $req" >&2; exit 1 ;;
esac
""",
            "syspolicy_check": """
if [ "${TEST_FAIL_SYSPOLICY:-}" = 1 ]; then
    echo "syspolicy_check stub failure" >&2
    exit 1
fi
[ "${1:-}" = "distribution" ] || { echo "expected syspolicy_check distribution" >&2; exit 1; }
""",
            "cp": """
if [ "${TEST_FAIL_COPY:-}" = 1 ] && [ "$1" = -pRP ]; then
    mkdir -p "$3/Contents"
    printf 'partial copy\n' > "$3/Contents/partial"
    exit 1
fi
exec "$TEST_REAL_CP" "$@"
""",
            "open": 'printf "%s\\n" "$@" > "$TEST_LAUNCH"',
            "xattr": 'printf "%s\\n" "$@" > "$TEST_XATTR"',
        }.items():
            stub = stubs / name
            stub.write_text("#!/bin/sh\nset -eu\n" + body + "\n", encoding="utf-8")
            stub.chmod(0o755)

        home = root / "home"
        installed = home / "Applications/Fantasma.app"
        installed.mkdir(parents=True)
        (installed / "old-install").touch()
        launch = root / "launch"
        xattr = root / "xattr"
        cli = home / ".local/bin/fantasma"
        cli.parent.mkdir(parents=True)
        cli.symlink_to("previous-cli")
        previous = snapshot(installed)
        command = ["bash", str(installer)]
        base_env = {
            k: v
            for k, v in os.environ.items()
            if k not in ("GITHUB_TOKEN", "GH_TOKEN", "FANTASMA_NO_LAUNCH")
        }
        env = {
            **base_env,
            "HOME": str(home),
            "DEST": str(installed.parent),
            "PATH": f"{stubs}:{os.environ['PATH']}",
            "TMPDIR": str(root),
            "TEST_RELEASE_JSON": str(valid_json),
            "TEST_ARCHIVE": str(archive),
            "TEST_CHECKSUM": str(valid_sha256),
            "TEST_LAUNCH": str(launch),
            "TEST_XATTR": str(xattr),
            "TEST_REAL_CP": shutil.which("cp"),
            "TEST_REAL_MV": shutil.which("mv"),
            "TEST_REAL_PYTHON": sys.executable,
        }
        for label, overrides, message in (
            ("token_newline", {"GITHUB_TOKEN": "ghp_bad\ntoken"}, "invalid GitHub token format"),
            ("token_cr", {"GITHUB_TOKEN": "ghp_bad\rtoken"}, "invalid GitHub token format"),
            ("token_quote", {"GITHUB_TOKEN": 'ghp_bad"token'}, "invalid GitHub token format"),
            ("token_backslash", {"GITHUB_TOKEN": r"ghp_bad\token"}, "invalid GitHub token format"),
            ("omit_checksum_asset", {"TEST_RELEASE_JSON": str(omit_sha_json)}, "could not resolve release checksum asset"),
            ("wrong_url_origin", {"TEST_RELEASE_JSON": str(wrong_origin_json)}, "unexpected release asset URL"),
            ("invalid_tag", {"TEST_RELEASE_JSON": str(invalid_tag_json)}, "invalid release tag"),
            ("mismatched_sha_name", {"TEST_CHECKSUM": str(mismatched_name_sha256)}, "checksum filename mismatch"),
            ("bad.zip.sha256", {"TEST_CHECKSUM": str(bad_sha256)}, "checksum mismatch"),
            ("corrupt.zip", {"TEST_ARCHIVE": str(corrupt_archive), "TEST_CHECKSUM": str(corrupt_sha256)}, "archive extraction failed"),
            ("symlink_app", {"TEST_ARCHIVE": str(symlink_archive), "TEST_CHECKSUM": str(symlink_sha256)}, "extracted app bundle must not be a symlink"),
            ("missing_app", {"TEST_ARCHIVE": str(missing_archive), "TEST_CHECKSUM": str(missing_sha256)}, "could not find Fantasma.app"),
            ("wrong_bundle_version", {"TEST_ARCHIVE": str(wrong_ver_archive), "TEST_CHECKSUM": str(wrong_ver_sha256)}, "bundle version mismatch"),
            ("bad_codesign", {"TEST_FAIL_CODESIGN": "1"}, "code signature verification failed"),
            ("bad_syspolicy", {"TEST_FAIL_SYSPOLICY": "1"}, "Gatekeeper notarization check failed"),
            ("TEST_FAIL_COPY", {"TEST_FAIL_COPY": "1"}, "could not stage Fantasma.app"),
            ("TEST_FAIL_CLI", {"TEST_FAIL_CLI": "1"}, "could not replace CLI link"),
        ):
            failed = subprocess.run(
                command, env={**env, **overrides}, capture_output=True, text=True
            )
            assert failed.returncode != 0, f"Installer succeeded despite {label}"
            assert installed.is_dir() and snapshot(installed) == previous, f"Old app was changed ({label})"
            assert os.readlink(cli) == "previous-cli", f"Old CLI link was changed ({label})"
            assert not launch.exists(), f"Installer launched despite {label}"
            assert f"fantasma install failed: {message}" in failed.stderr, (
                f"{label}: expected {message!r} in stderr:\n{failed.stderr}"
            )
            assert not list(installed.parent.glob(".fantasma-install.*"))
            assert not list(cli.parent.glob(".fantasma-install.*"))

        # A signal right after either app rename, and again during the rollback,
        # must leave the old app in place and nothing nested inside it.
        for pattern in ("*/.fantasma-install.*/Fantasma.app", "*"):
            interrupted = subprocess.run(
                command, env={**env, "TEST_SIGNAL_MV": pattern}, capture_output=True, text=True
            )
            assert interrupted.returncode != 0, f"Installer ignored a signal ({pattern})"
            assert installed.is_dir() and snapshot(installed) == previous, (
                f"Old app was not restored after a signal ({pattern}): {interrupted.stderr}"
            )
            assert os.readlink(cli) == "previous-cli"
            assert not list(installed.parent.glob(".fantasma-install.*"))
            assert not list(cli.parent.glob(".fantasma-install.*"))

        # Happy path install
        subprocess.run(command, env=env, check=True)

        expected = snapshot(app)
        actual = snapshot(installed)
        changed = sorted(
            entry for entry in expected.keys() | actual.keys()
            if expected.get(entry) != actual.get(entry)
        )
        assert not changed, f"Installed app differs from fixture: {changed}"
        assert not xattr.exists(), "Installer invoked xattr on the app"
        assert os.readlink(cli) == str(installed / "Contents/MacOS/Fantasma")
        assert launch.read_text().splitlines() == [str(installed)]

        # Uppercase .sha256 with *./ filename prefix succeeds
        launch.unlink()
        subprocess.run(
            command,
            env={**env, "TEST_CHECKSUM": str(upper_sha256), "FANTASMA_NO_LAUNCH": "1"},
            check=True,
        )
        assert snapshot(installed) == expected
        assert not launch.exists()

        # Custom DEST must not delete ~/Applications/Fantasma.app, and
        # FANTASMA_NO_LAUNCH=1 must skip launching the app.
        home_app_snapshot = snapshot(installed)
        custom_dest = root / "custom-dest"
        subprocess.run(
            command,
            env={**env, "DEST": str(custom_dest), "FANTASMA_NO_LAUNCH": "1"},
            check=True,
        )
        custom_installed = custom_dest / "Fantasma.app"
        assert custom_installed.is_dir(), "Custom DEST install did not create Fantasma.app"
        assert snapshot(custom_installed) == expected, "Custom DEST app differs from fixture"
        assert installed.is_dir() and snapshot(installed) == home_app_snapshot, (
            "Custom DEST install modified or deleted ~/Applications/Fantasma.app"
        )
        assert not launch.exists(), "Installer launched app despite FANTASMA_NO_LAUNCH=1"
        assert os.readlink(cli) == str(custom_installed / "Contents/MacOS/Fantasma")

        # Relative DEST must canonicalize to an absolute CLI symlink
        rel_dest = "./rel-apps"
        subprocess.run(
            command,
            cwd=root,
            env={**env, "DEST": rel_dest, "FANTASMA_NO_LAUNCH": "1"},
            check=True,
        )
        rel_installed = (root / "rel-apps" / "Fantasma.app").resolve()
        cli_target = os.readlink(cli)
        assert os.path.isabs(cli_target), f"Relative DEST produced non-absolute CLI symlink: {cli_target}"
        assert cli_target == str(rel_installed / "Contents/MacOS/Fantasma")

        # GITHUB_TOKEN must be passed to curl via a 0600 -K config file, never on argv
        secret_token = "ghp_test_secret_token_12345"
        curl_argv_log = root / "curl-argv.log"
        curl_auth_cfg = root / "curl-auth.cfg"
        curl_auth_mode = root / "curl-auth.mode"
        subprocess.run(
            command,
            env={
                **env,
                "GITHUB_TOKEN": secret_token,
                "FANTASMA_NO_LAUNCH": "1",
                "TEST_REQUIRE_AUTH_CFG": "1",
                "TEST_CURL_ARGV": str(curl_argv_log),
                "TEST_CURL_AUTH_CFG": str(curl_auth_cfg),
                "TEST_CURL_AUTH_MODE": str(curl_auth_mode),
            },
            check=True,
        )
        assert curl_auth_cfg.exists(), "curl did not receive -K auth config"
        assert curl_auth_mode.read_text(encoding="utf-8").strip() == "0o600", (
            f"Expected 0o600 curl auth config, got {curl_auth_mode.read_text(encoding='utf-8').strip()}"
        )
        assert curl_auth_cfg.read_text(encoding="utf-8") == (
            f'header = "Authorization: Bearer {secret_token}"\n'
        )
        assert secret_token not in curl_argv_log.read_text(encoding="utf-8"), (
            "GITHUB_TOKEN leaked into curl argv"
        )

        # `open` on a running copy only toggles its float, so the installer must
        # say that the old version is still running instead of launching.
        launch.unlink(missing_ok=True)
        still_running = subprocess.run(
            command, env={**env, "TEST_APP_RUNNING": "1"}, capture_output=True, text=True, check=True
        )
        assert not launch.exists(), "Installer opened the app while an old copy was running"
        assert "still running the previous version" in still_running.stderr
        assert snapshot(installed) == expected

        # A signal right after the CLI link is replaced keeps the new install:
        # rolling back only the app could leave that link dangling.
        shutil.rmtree(installed)
        cli.unlink()
        interrupted = subprocess.run(
            command, env={**env, "TEST_SIGNAL_CLI": "1"}, capture_output=True, text=True
        )
        assert interrupted.returncode != 0
        assert os.readlink(cli) == str(installed / "Contents/MacOS/Fantasma")
        assert installed.is_dir() and snapshot(installed) == expected, (
            "Signal after the CLI link was published left it dangling"
        )
        assert not list(installed.parent.glob(".fantasma-install.*"))


def test_source_install(source_installer: Path) -> None:
    """scripts/install.sh shares the swap and rollback logic with install.sh."""
    scratch = Path(os.environ.get("TMPDIR") or Path.home() / ".cache" / "fantasma")
    scratch.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="source-install-", dir=scratch) as directory:
        root = Path(directory).resolve()
        checkout = root / "checkout"
        (checkout / "scripts").mkdir(parents=True)
        script = checkout / "scripts/install.sh"
        shutil.copy(source_installer, script)
        build = checkout / "scripts/build-app.sh"
        build.write_text("#!/bin/sh\n", encoding="utf-8")
        build.chmod(0o755)
        built_app = checkout / "Fantasma.app"
        (built_app / "Contents").mkdir(parents=True)
        (built_app / "Contents/new").touch()

        launch = root / "launch"
        stubs = root / "bin"
        stubs.mkdir()
        for name, body in {
            "mv": MV_STUB,
            "pgrep": PGREP_STUB,
            "xattr": "exit 0",
            "open": 'printf "%s\\n" "$@" > "$TEST_LAUNCH"',
        }.items():
            stub = stubs / name
            stub.write_text("#!/bin/sh\nset -eu\n" + body + "\n", encoding="utf-8")
            stub.chmod(0o755)

        home = root / "home"
        installed = home / "Applications/Fantasma.app"
        installed.mkdir(parents=True)
        (installed / "old-install").touch()
        previous = snapshot(installed)
        env = {
            **{k: v for k, v in os.environ.items() if k != "FANTASMA_NO_LAUNCH"},
            "HOME": str(home),
            "DEST": str(installed.parent),
            "PATH": f"{stubs}:{os.environ['PATH']}",
            "TEST_REAL_MV": shutil.which("mv"),
            "TEST_LAUNCH": str(launch),
        }
        command = ["bash", str(script)]
        for pattern in ("*/.fantasma-install.*/Fantasma.app", "*"):
            interrupted = subprocess.run(
                command, env={**env, "TEST_SIGNAL_MV": pattern}, capture_output=True, text=True
            )
            assert interrupted.returncode != 0, f"Installer ignored a signal ({pattern})"
            assert installed.is_dir() and snapshot(installed) == previous, (
                f"Old app was not restored after a signal ({pattern}): {interrupted.stderr}"
            )
            assert not list(installed.parent.glob(".fantasma-install.*"))

        still_running = subprocess.run(
            command, env={**env, "TEST_APP_RUNNING": "1"}, capture_output=True, text=True, check=True
        )
        assert "still running the previous version" in still_running.stderr
        assert not launch.exists()
        assert snapshot(installed) == snapshot(built_app)

        subprocess.run(command, env=env, capture_output=True, check=True)
        assert launch.read_text(encoding="utf-8").splitlines() == [str(installed)]


def extract_bash_functions(script_path: Path, names: tuple[str, ...]) -> str:
    text = script_path.read_text(encoding="utf-8")
    blocks = []
    for name in names:
        match = re.search(rf"(?ms)^{re.escape(name)}\(\)\s*\{{.*?^\}}", text)
        assert match is not None, f"Could not extract {name}() from {script_path}"
        blocks.append(match.group(0))
    return "\n\n".join(blocks)


def test_e2e_backup_restore_symlink_safety(repo_root: Path) -> None:
    e2e_script = repo_root / "scripts" / "e2e.sh"
    funcs = extract_bash_functions(e2e_script, ("backup_file", "restore_file"))
    scratch = Path(os.environ.get("TMPDIR") or Path.home() / ".cache" / "fantasma")
    scratch.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="e2e-backup-", dir=scratch) as directory:
        root = Path(directory).resolve()
        dotfiles = root / "dotfiles"
        dotfiles.mkdir()
        dot_cfg = dotfiles / "fantasma.conf"
        dot_cfg.write_text("theme = Nord\n", encoding="utf-8")

        cfg_dir = root / "config" / "fantasma"
        cfg_dir.mkdir(parents=True)
        cfg_link = cfg_dir / "fantasma.conf"
        cfg_link.symlink_to(dot_cfg)

        state_dir = root / "state"
        state_dir.mkdir()
        dangling_target = dotfiles / "nonexistent-state.toml"
        state_link = state_dir / "state.toml"
        state_link.symlink_to(dangling_target)

        backup_dir = root / "backup"
        backup_dir.mkdir()

        # Test partial backup safety: backing up fantasma.conf (detaching its symlink)
        # and aborting before state.toml must restore fantasma.conf without deleting
        # an un-backed-up state.toml.
        unbacked_state = state_dir / "unbacked-state.toml"
        unbacked_state.write_text("existing = true\n", encoding="utf-8")
        partial_backup_dir = root / "partial-backup"
        partial_backup_dir.mkdir()
        partial_script = f"""
set -euo pipefail
BACKUP_DIR={json.dumps(str(partial_backup_dir))}
CONFIG_PATH={json.dumps(str(cfg_link))}
STATE_PATH={json.dumps(str(unbacked_state))}
{funcs}

backup_file "$CONFIG_PATH" "fantasma.conf"
[[ -f "$BACKUP_DIR/fantasma.conf.ready" ]]
[[ ! -f "$BACKUP_DIR/state.toml.ready" ]]
[[ ! -L "$CONFIG_PATH" && -f "$CONFIG_PATH" ]]
printf 'mutated = true\\n' > "$CONFIG_PATH"

# Simulate cleanup firing before backup_file ran for state.toml
restore_file "$CONFIG_PATH" "fantasma.conf"
restore_file "$STATE_PATH" "state.toml"
"""
        subprocess.run(["bash", "-c", partial_script], check=True)
        assert cfg_link.is_symlink() and os.readlink(cfg_link) == str(dot_cfg), (
            "Partial abort failed to restore already-detached symlink"
        )
        assert dot_cfg.read_text(encoding="utf-8") == "theme = Nord\n"
        assert unbacked_state.read_text(encoding="utf-8") == "existing = true\n", (
            "restore_file clobbered state.toml despite missing per-file .ready marker"
        )

        test_script = f"""
set -euo pipefail
BACKUP_DIR={json.dumps(str(backup_dir))}
CONFIG_PATH={json.dumps(str(cfg_link))}
STATE_PATH={json.dumps(str(state_link))}
{funcs}

# 1. Back up symlinked config and dangling symlinked state
backup_file "$CONFIG_PATH" "fantasma.conf"
backup_file "$STATE_PATH" "state.toml"

# Symlink must be detached into a regular working copy before any writes
[[ ! -L "$CONFIG_PATH" && -f "$CONFIG_PATH" ]]
[[ ! -e "$STATE_PATH" && ! -L "$STATE_PATH" ]]

# Mutating working paths must not modify dotfiles targets
printf 'theme = Solarized Light\\n' > "$CONFIG_PATH"
printf 'mutated = true\\n' > "$STATE_PATH"

# Remove parent dirs before restore to ensure restore_file recreates them
rm -rf "$(dirname "$CONFIG_PATH")" "$(dirname "$STATE_PATH")"

restore_file "$CONFIG_PATH" "fantasma.conf"
restore_file "$STATE_PATH" "state.toml"
"""
        subprocess.run(["bash", "-c", test_script], check=True)

        assert cfg_link.is_symlink(), "Config symlink was not restored"
        assert os.readlink(cfg_link) == str(dot_cfg), "Config symlink target changed"
        assert dot_cfg.read_text(encoding="utf-8") == "theme = Nord\n", (
            "Symlinked dotfile target was clobbered during E2E!"
        )
        assert state_link.is_symlink(), "Dangling state symlink was not restored"
        assert os.readlink(state_link) == str(dangling_target)
        assert not dangling_target.exists(), "Dangling symlink target was created during E2E!"

        # Verify restore_file guards restoration behind per-file .ready marker
        e2e_text = e2e_script.read_text(encoding="utf-8")
        assert '[[ -f "$BACKUP_DIR/$name.ready" ]] || return 0' in e2e_text, (
            "scripts/e2e.sh restore_file must guard restoration behind $BACKUP_DIR/$name.ready"
        )


def test_e2e_cleanup_restores_user_config(repo_root: Path) -> None:
    funcs = extract_bash_functions(
        repo_root / "scripts" / "e2e.sh",
        ("cleanup_temp_dirs", "backup_file", "restore_file", "cleanup"),
    )
    scratch = Path(os.environ.get("TMPDIR") or Path.home() / ".cache" / "fantasma")
    scratch.mkdir(parents=True, exist_ok=True)

    def run(root: Path, body: str) -> subprocess.CompletedProcess:
        # pkill must never reach a real Fantasma; the sleep stub delivers a
        # second signal while cleanup is waiting for the app to exit.
        stubs = root / "bin"
        stubs.mkdir()
        for name, stub_body in {"pkill": "exit 0", "sleep": 'kill -TERM "$PPID"'}.items():
            stub = stubs / name
            stub.write_text(f"#!/bin/sh\n{stub_body}\n", encoding="utf-8")
            stub.chmod(0o755)
        script = f"""
set -euo pipefail
BACKUP_DIR={json.dumps(str(root / "backup"))}
E2E_WORK_DIR={json.dumps(str(root / "work"))}
CONFIG_PATH={json.dumps(str(root / "config/fantasma.conf"))}
STATE_PATH={json.dumps(str(root / "state/state.toml"))}
TEMP_DIRS=()
{funcs}
mkdir -p "$BACKUP_DIR" "$E2E_WORK_DIR"
trap cleanup EXIT
backup_file "$CONFIG_PATH" "fantasma.conf"
backup_file "$STATE_PATH" "state.toml"
echo mutated > "$CONFIG_PATH"
echo mutated > "$STATE_PATH"
{body}
"""
        # A file, as in real use: bash 3.2 skips the EXIT trap when the last
        # command of a `bash -c` string kills its own shell.
        script_file = root / "script.sh"
        script_file.write_text(script, encoding="utf-8")
        return subprocess.run(
            ["bash", str(script_file)],
            env={**os.environ, "PATH": f"{stubs}:{os.environ['PATH']}"},
            capture_output=True,
            text=True,
        )

    def make_user_files(root: Path) -> tuple[Path, Path]:
        config, state = root / "config/fantasma.conf", root / "state/state.toml"
        for path in (config, state):
            path.parent.mkdir()
            path.write_text("original\n", encoding="utf-8")
        return config, state

    # Interrupted once, then again during cleanup: both files come back.
    with tempfile.TemporaryDirectory(prefix="e2e-signal-", dir=scratch) as directory:
        root = Path(directory).resolve()
        config, state = make_user_files(root)
        proc = run(root, 'kill -TERM "$$"')
        assert proc.returncode != 0
        assert config.read_text(encoding="utf-8") == "original\n", "Second signal lost the user's config"
        assert state.read_text(encoding="utf-8") == "original\n", "Second signal lost the user's state"
        assert not (root / "backup").exists()

    # One file cannot be restored: restore the other, keep the backup, say where.
    with tempfile.TemporaryDirectory(prefix="e2e-restore-", dir=scratch) as directory:
        root = Path(directory).resolve()
        config, state = make_user_files(root)
        proc = run(root, 'rm -rf "${CONFIG_PATH%/*}"; echo blocker > "${CONFIG_PATH%/*}"')
        assert proc.returncode != 0, "Failed restore was reported as success"
        assert state.read_text(encoding="utf-8") == "original\n", "Failed config restore skipped state"
        assert (root / "backup/fantasma.conf.file").read_text(encoding="utf-8") == "original\n"
        assert str(root / "backup") in proc.stderr, f"Backup path not reported: {proc.stderr}"


def test_extras(repo_root: Path) -> None:
    fantasmasay = repo_root / "extras" / "fantasmasay"
    ghost_cow = repo_root / "extras" / "ghost.cow"

    # CRLF input must not leak \r or break bubble right border alignment
    proc = subprocess.run(
        ["bash", str(fantasmasay)],
        input="hello\r\nworld\r\n",
        capture_output=True,
        text=True,
        check=True,
    )
    assert "\r" not in proc.stdout, f"fantasmasay output contained CR: {proc.stdout!r}"
    assert "/ hello \\" in proc.stdout, f"fantasmasay top line malformed:\n{proc.stdout}"
    assert "\\ world /" in proc.stdout, f"fantasmasay bottom line malformed:\n{proc.stdout}"

    # A trailing newline in the message must not add an empty bubble line, whether the
    # text arrives as an argument or on stdin.
    for label, kwargs in (
        ("argument", {"args": ["a\nb\n"], "input": None}),
        ("stdin", {"args": [], "input": "a\nb\n"}),
    ):
        proc = subprocess.run(
            ["bash", str(fantasmasay), *kwargs["args"]],
            input=kwargs["input"],
            stdin=None if kwargs["input"] is not None else subprocess.DEVNULL,
            capture_output=True,
            text=True,
            check=True,
        )
        output = proc.stdout.splitlines()
        bubble = output[1 : next(i for i, line in enumerate(output) if line.startswith(" ¯"))]
        assert bubble == ["/ a \\", "\\ b /"], (
            f"fantasmasay {label} with a trailing newline drew {bubble!r}"
        )

    # ghost.cow must preserve literal backslashes when evaluated by Perl
    perl = shutil.which("perl")
    if perl:
        perl_proc = subprocess.run(
            [
                perl,
                "-e",
                'do $ARGV[0] or die "do failed: $! $@"; print $the_cow;',
                str(ghost_cow),
            ],
            capture_output=True,
            text=True,
            check=True,
        )
        assert r"\_/" in perl_proc.stdout, f"ghost.cow lost \\_/ backslash:\n{perl_proc.stdout}"
        assert r"/   |  \_/  |   \\"[:-1] in perl_proc.stdout, (
            f"ghost.cow lost trailing backslash:\n{perl_proc.stdout}"
        )
        assert r"\ |  ~    ~ |  /" in perl_proc.stdout, (
            f"ghost.cow lost leading backslash:\n{perl_proc.stdout}"
        )


if __name__ == "__main__":
    repo_root = Path(__file__).parents[2].resolve()
    installer = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else repo_root / "install.sh"
    test_release_install(installer)
    test_source_install(repo_root / "scripts" / "install.sh")
    test_e2e_backup_restore_symlink_safety(repo_root)
    test_e2e_cleanup_restores_user_config(repo_root)
    test_extras(repo_root)
    print("test-release-install OK")
