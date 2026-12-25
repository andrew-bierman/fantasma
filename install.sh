#!/usr/bin/env bash
# fantasma installer: fetches the latest release and installs it.
# Usage: curl -fsSL https://raw.githubusercontent.com/andrew-bierman/fantasma/main/install.sh | bash
set -euo pipefail

REPO="andrew-bierman/fantasma"
CODESIGN_REQUIREMENT='=anchor apple generic and identifier "com.andrewbierman.fantasma" and certificate leaf[subject.OU] = "666HGMV2LU" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists'
if [ -z "${DEST:-}" ]; then
  if [ -w "/Applications" ]; then
    DEST="/Applications"
  else
    DEST="${HOME}/Applications"
  fi
fi

fail() { echo "fantasma install failed: $*" >&2; exit 1; }
[ "$(uname)" = "Darwin" ] || fail "macOS only"
[ "$(uname -m)" = "arm64" ] || fail "Apple silicon (arm64) only"

command -v python3 >/dev/null || fail "python3 required to resolve the latest release"
command -v curl >/dev/null || fail "curl required to download the latest release"

mkdir -p "$DEST" || fail "could not create install directory $DEST"
DEST="$(cd "$DEST" && pwd -P)" || fail "could not resolve install directory $DEST"

TMP="$(mktemp -d)"
STAGE=""
CLI_STAGE=""
APP="$DEST/Fantasma.app"
CLI="${HOME}/.local/bin/fantasma"
APP_STAGED=0
CLI_STAGED=0

cleanup() {
  # A second Ctrl-C must not interrupt the rollback.
  trap '' HUP INT TERM
  # Both publish steps are renames out of staging, so a missing staged item
  # means the step happened, even if a signal arrived right after it. The CLI
  # link goes last: once it is published, the install is committed.
  if [ -n "$STAGE" ] && { [ "$CLI_STAGED" -eq 0 ] || [ -L "$CLI_STAGE/fantasma" ]; }; then
    if [ "$APP_STAGED" -eq 1 ] && [ ! -e "$STAGE/Fantasma.app" ]; then
      mv "$APP" "$STAGE/failed.app" || {
        echo "fantasma rollback failed: staging retained at $STAGE" >&2
        STAGE=""
      }
    fi
    if [ -n "$STAGE" ] && { [ -e "$STAGE/previous.app" ] || [ -L "$STAGE/previous.app" ]; }; then
      mv "$STAGE/previous.app" "$APP" || {
        echo "fantasma rollback failed: previous app retained at $STAGE/previous.app" >&2
        STAGE=""
      }
    fi
  fi
  if [ -n "$STAGE" ]; then rm -rf "$STAGE"; fi
  if [ -n "$CLI_STAGE" ]; then rm -rf "$CLI_STAGE"; fi
  rm -rf "$TMP"
}
trap cleanup EXIT

CURL_COMMON_ARGS=(
  -fsSL
  --proto '=https'
  --tlsv1.2
  --connect-timeout 15
  --retry 3
)

API_CURL_ARGS=("${CURL_COMMON_ARGS[@]}" --max-time 30)
TOKEN="${GITHUB_TOKEN:-${GH_TOKEN:-}}"
if [ -n "$TOKEN" ]; then
  case "$TOKEN" in
    *$'\n'*|*$'\r'*|*'"'*|*'\'*)
      fail "invalid GitHub token format"
      ;;
  esac
  AUTH_CFG="$TMP/curl-auth.cfg"
  (
    umask 077
    printf 'header = "Authorization: Bearer %s"\n' "$TOKEN" > "$AUTH_CFG"
  )
  API_CURL_ARGS+=(-K "$AUTH_CFG")
fi

curl "${API_CURL_ARGS[@]}" \
  -H 'Accept: application/vnd.github+json' \
  -H 'User-Agent: fantasma-installer' \
  "https://api.github.com/repos/$REPO/releases/latest" \
  -o "$TMP/release.json" \
  || fail "could not fetch latest release metadata"

ASSET_INFO="$(REPO="$REPO" python3 - "$TMP/release.json" <<'PYEOF'
import json, os, re, sys

repo = os.environ["REPO"]
try:
    with open(sys.argv[1], "r", encoding="utf-8") as fh:
        data = json.load(fh)
except Exception as exc:
    print(f"fantasma install failed: invalid release metadata JSON ({exc})", file=sys.stderr)
    sys.exit(1)

tag = data.get("tag_name")
if not isinstance(tag, str) or not re.fullmatch(r"v[0-9]+\.[0-9]+\.[0-9]+", tag):
    print(f"fantasma install failed: invalid release tag: {tag!r}", file=sys.stderr)
    sys.exit(1)

version = tag[1:]
zip_name = f"Fantasma-{version}-arm64.zip"
sha_name = f"{zip_name}.sha256"
expected_prefix = f"https://github.com/{repo}/releases/download/{tag}/"

assets = data.get("assets")
if not isinstance(assets, list):
    print("fantasma install failed: could not resolve the latest release asset", file=sys.stderr)
    sys.exit(1)

assets_by_name = {
    a["name"]: a
    for a in assets
    if isinstance(a, dict) and isinstance(a.get("name"), str)
}
zip_asset = assets_by_name.get(zip_name)
if zip_asset is None:
    print(f"fantasma install failed: could not resolve the latest release asset ({zip_name})", file=sys.stderr)
    sys.exit(1)

sha_asset = assets_by_name.get(sha_name)
if sha_asset is None:
    print(f"fantasma install failed: could not resolve release checksum asset ({sha_name})", file=sys.stderr)
    sys.exit(1)

zip_url = zip_asset.get("browser_download_url", "")
sha_url = sha_asset.get("browser_download_url", "")
if zip_url != expected_prefix + zip_name:
    print(f"fantasma install failed: unexpected release asset URL: {zip_url!r}", file=sys.stderr)
    sys.exit(1)
if sha_url != expected_prefix + sha_name:
    print(f"fantasma install failed: unexpected release checksum URL: {sha_url!r}", file=sys.stderr)
    sys.exit(1)

print(version)
print(zip_name)
print(zip_url)
print(sha_url)
PYEOF
)" || exit 1

VERSION="$(printf '%s\n' "$ASSET_INFO" | sed -n '1p')"
ASSET_NAME="$(printf '%s\n' "$ASSET_INFO" | sed -n '2p')"
ASSET_URL="$(printf '%s\n' "$ASSET_INFO" | sed -n '3p')"
CHECKSUM_URL="$(printf '%s\n' "$ASSET_INFO" | sed -n '4p')"
[ -n "$VERSION" ] || fail "could not resolve the latest release version"
[ -n "$ASSET_NAME" ] || fail "could not resolve the latest release asset name"
[ -n "$ASSET_URL" ] || fail "could not resolve the latest release asset"
[ -n "$CHECKSUM_URL" ] || fail "could not resolve release checksum asset"

echo "Downloading $ASSET_URL"
curl "${CURL_COMMON_ARGS[@]}" --max-time 300 "$ASSET_URL" -o "$TMP/fantasma.zip" || fail "download failed"
curl "${CURL_COMMON_ARGS[@]}" --max-time 300 "$CHECKSUM_URL" -o "$TMP/fantasma.zip.sha256" || fail "checksum download failed"

EXPECTED_SHA="$(python3 - "$TMP/fantasma.zip.sha256" "$ASSET_NAME" <<'PYEOF'
import re, sys
from pathlib import Path

lines = Path(sys.argv[1]).read_text(encoding="utf-8").splitlines()
if not lines:
    print("fantasma install failed: invalid release checksum", file=sys.stderr)
    sys.exit(1)
parts = lines[0].strip().split(None, 1)
if not parts or not re.fullmatch(r"[0-9a-fA-F]{64}", parts[0]):
    print("fantasma install failed: invalid release checksum", file=sys.stderr)
    sys.exit(1)
if len(parts) == 2:
    filename = parts[1].strip()
    if filename.startswith("*"):
        filename = filename[1:]
    if filename.startswith("./"):
        filename = filename[2:]
    if filename != sys.argv[2]:
        print(
            f"fantasma install failed: checksum filename mismatch (expected {sys.argv[2]}, got {filename})",
            file=sys.stderr,
        )
        sys.exit(1)
print(parts[0].lower())
PYEOF
)" || exit 1

if command -v shasum >/dev/null; then
  ACTUAL_SHA="$(shasum -a 256 "$TMP/fantasma.zip" | awk '{ print $1 }' | tr 'A-F' 'a-f')"
elif command -v sha256sum >/dev/null; then
  ACTUAL_SHA="$(sha256sum "$TMP/fantasma.zip" | awk '{ print $1 }' | tr 'A-F' 'a-f')"
else
  fail "shasum or sha256sum required to verify release checksum"
fi
[ "$ACTUAL_SHA" = "$EXPECTED_SHA" ] || fail "checksum mismatch"

if command -v ditto >/dev/null 2>&1; then
  ditto -x -k "$TMP/fantasma.zip" "$TMP" || fail "archive extraction failed"
else
  unzip -q "$TMP/fantasma.zip" -d "$TMP" || fail "archive extraction failed"
fi

# Find and validate the app bundle in the archive (rejecting symlinks).
APP_SRC=""
for candidate in "$TMP/Fantasma-$VERSION/Fantasma.app" "$TMP"/Fantasma-*/Fantasma.app "$TMP"/*.app; do
  if [ -e "$candidate" ] || [ -L "$candidate" ]; then
    if [ -L "$candidate" ] || [ -L "$(dirname "$candidate")" ]; then
      fail "extracted app bundle must not be a symlink"
    fi
    if [ -d "$candidate" ]; then
      APP_SRC="$candidate"
      break
    fi
  fi
done
[ -n "$APP_SRC" ] || fail "could not find Fantasma.app in the archive"
if [ -L "$APP_SRC/Contents" ] || [ ! -f "$APP_SRC/Contents/Info.plist" ] || [ -L "$APP_SRC/Contents/Info.plist" ]; then
  fail "extracted app bundle missing valid Info.plist"
fi

codesign --verify --deep --strict -R "$CODESIGN_REQUIREMENT" "$APP_SRC" \
  || fail "code signature verification failed"

if command -v syspolicy_check >/dev/null 2>&1; then
  syspolicy_check distribution "$APP_SRC" || fail "Gatekeeper notarization check failed"
elif [ -x /usr/bin/syspolicy_check ]; then
  /usr/bin/syspolicy_check distribution "$APP_SRC" || fail "Gatekeeper notarization check failed"
else
  spctl --assess --type execute "$APP_SRC" || fail "Gatekeeper notarization check failed"
fi

BUNDLE_VERSION="$(python3 - "$APP_SRC/Contents/Info.plist" <<'PYEOF'
import plistlib, sys

with open(sys.argv[1], "rb") as fh:
    plist = plistlib.load(fh)
val = plist.get("CFBundleShortVersionString", "")
print(val if isinstance(val, str) else "")
PYEOF
)" || fail "could not read bundle Info.plist"
[ "$BUNDLE_VERSION" = "$VERSION" ] || fail "bundle version mismatch (expected $VERSION, got ${BUNDLE_VERSION:-missing})"

mkdir -p "${CLI%/*}" || fail "could not create CLI directory"
# Keep staging and backups on the same filesystems as their final paths.
STAGE="$(mktemp -d "$DEST/.fantasma-install.XXXXXXXX")" || fail "could not create app staging directory"
cp -pRP "$APP_SRC" "$STAGE/Fantasma.app" || fail "could not stage Fantasma.app"
APP_STAGED=1
CLI_STAGE="$(mktemp -d "${CLI%/*}/.fantasma-install.XXXXXXXX")" || fail "could not create CLI staging directory"
ln -s "$APP/Contents/MacOS/Fantasma" "$CLI_STAGE/fantasma" || fail "could not stage CLI link"
CLI_STAGED=1

if [ -e "$APP" ] || [ -L "$APP" ]; then
  mv "$APP" "$STAGE/previous.app" || fail "could not back up Fantasma.app"
fi
mv "$STAGE/Fantasma.app" "$APP" || fail "could not replace Fantasma.app"
# Replace the CLI path itself, even when it is a symlink to a directory.
python3 -c 'import os, sys; os.replace(sys.argv[1], sys.argv[2])' \
  "$CLI_STAGE/fantasma" "$CLI" || fail "could not replace CLI link"
if [ "$DEST" = "/Applications" ] && { [ -e "${HOME}/Applications/Fantasma.app" ] || [ -L "${HOME}/Applications/Fantasma.app" ]; }; then
  rm -rf "${HOME}/Applications/Fantasma.app"
fi

if [ "${FANTASMA_NO_LAUNCH:-0}" != "1" ]; then
  # `open` would only toggle the float of the old process. Quitting it here
  # would kill the user's shells, possibly including the one running this.
  # -a: BSD pgrep skips its own ancestors otherwise.
  if pgrep -a -x -U "$(id -u)" Fantasma >/dev/null 2>&1; then
    echo "Fantasma is still running the previous version. Quit it, then run: open \"$APP\"" >&2
  else
    open "$APP"
  fi
fi
echo "Installed: $DEST/Fantasma.app"
echo "CLI:       ~/.local/bin/fantasma (+toggle-float, +new-window, +settings, +reload-config, +show-config, +list-themes, +verify-bundle, +version, --version, --help)"
echo "Config:    ~/.config/fantasma/fantasma.conf"
