"""Exercise the release installer offline with a synthetic app ZIP."""

import hashlib
import os
from pathlib import Path
import shutil
import stat
import subprocess
import sys
import tempfile


def snapshot(bundle):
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


def test_release_install(installer):
    # Avoid the system temporary directory even when run outside CI.
    scratch = Path(os.environ.get("TMPDIR") or Path.home() / ".cache" / "fantasma")
    scratch.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="release-install-", dir=scratch) as directory:
        root = Path(directory).resolve()
        app = root / "Fantasma-0.0.0-arm64" / "Fantasma.app"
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
        archive = root / "release.zip"
        subprocess.run(
            ["zip", "-qyr", str(archive), app.parent.name], cwd=root, check=True
        )
        valid_sha256 = root / "release.zip.sha256"
        valid_sha256.write_text(
            f"{hashlib.sha256(archive.read_bytes()).hexdigest()}  Fantasma-0.0.0-arm64.zip\n"
        )
        bad_sha256 = root / "bad.zip.sha256"
        bad_sha256.write_text(f"{'0' * 64}  Fantasma-0.0.0-arm64.zip\n")
        corrupt_archive = root / "corrupt.zip"
        corrupt_archive.write_bytes(b"not a valid zip archive\n")
        corrupt_sha256 = root / "corrupt.zip.sha256"
        corrupt_sha256.write_text(
            f"{hashlib.sha256(corrupt_archive.read_bytes()).hexdigest()}  Fantasma-0.0.0-arm64.zip\n"
        )

        stubs = root / "bin"
        stubs.mkdir()
        for name, body in {
            "uname": 'if [ "$#" -eq 0 ]; then echo Darwin; else echo arm64; fi',
            "python3": """
if [ "$1" = - ]; then
    echo "https://offline.invalid/Fantasma.zip"
    if [ "${TEST_OMIT_CHECKSUM_URL:-}" != 1 ]; then
        echo "https://offline.invalid/Fantasma.zip.sha256"
    fi
    exit 0
fi
if [ "${TEST_FAIL_CLI:-}" = 1 ]; then exit 1; fi
exec "$TEST_REAL_PYTHON" "$@"
""",
            "curl": """
case "$2" in
    *.sha256) cp "$TEST_CHECKSUM" "$4" ;;
    *) cp "$TEST_ARCHIVE" "$4" ;;
esac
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
            stub.write_text("#!/bin/sh\nset -eu\n" + body + "\n")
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
        env = {
            **os.environ,
            "HOME": str(home),
            "DEST": str(installed.parent),
            "PATH": f"{stubs}:{os.environ['PATH']}",
            "TMPDIR": str(root),
            "TEST_ARCHIVE": str(archive),
            "TEST_CHECKSUM": str(valid_sha256),
            "TEST_LAUNCH": str(launch),
            "TEST_XATTR": str(xattr),
            "TEST_REAL_CP": shutil.which("cp"),
            "TEST_REAL_PYTHON": sys.executable,
        }
        for label, overrides, message in (
            ("TEST_OMIT_CHECKSUM_URL", {"TEST_OMIT_CHECKSUM_URL": "1"}, "could not resolve release checksum asset"),
            ("bad.zip.sha256", {"TEST_CHECKSUM": str(bad_sha256)}, "checksum mismatch"),
            ("corrupt.zip", {"TEST_ARCHIVE": str(corrupt_archive), "TEST_CHECKSUM": str(corrupt_sha256)}, "archive extraction failed"),
            ("TEST_FAIL_COPY", {"TEST_FAIL_COPY": "1"}, "could not stage Fantasma.app"),
            ("TEST_FAIL_CLI", {"TEST_FAIL_CLI": "1"}, "could not replace CLI link"),
        ):
            failed = subprocess.run(
                command, env={**env, **overrides}, capture_output=True, text=True
            )
            assert failed.returncode != 0, f"Installer succeeded despite {label}"
            assert installed.is_dir() and snapshot(installed) == previous, "Old app was changed"
            assert os.readlink(cli) == "previous-cli", "Old CLI link was changed"
            assert not launch.exists(), f"Installer launched despite {label}"
            assert f"fantasma install failed: {message}" in failed.stderr
            assert not list(installed.parent.glob(".fantasma-install.*"))
            assert not list(cli.parent.glob(".fantasma-install.*"))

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

        # Custom DEST must not delete ~/Applications/Fantasma.app, and
        # FANTASMA_NO_LAUNCH=1 must skip launching the app.
        home_app_snapshot = snapshot(installed)
        launch.unlink()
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


if __name__ == "__main__":
    installer = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).parents[2] / "install.sh"
    test_release_install(installer.resolve())
