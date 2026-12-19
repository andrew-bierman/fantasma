#!/usr/bin/env bash
# fantasma installer: fetches the latest release and installs it.
# Usage: curl -fsSL https://raw.githubusercontent.com/andrew-bierman/fantasma/main/install.sh | bash
set -euo pipefail

REPO="andrew-bierman/fantasma"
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
ASSET_INFO="$(REPO="$REPO" python3 - <<'PYEOF'
import json, os, urllib.request
headers = {"Accept": "application/vnd.github+json"}
token = os.environ.get("GITHUB_TOKEN") or os.environ.get("GH_TOKEN")
if token:
    headers["Authorization"] = f"Bearer {token}"
req = urllib.request.Request(
    f"https://api.github.com/repos/{os.environ['REPO']}/releases/latest",
    headers=headers,
)
with urllib.request.urlopen(req) as r:
    data = json.load(r)
zip_asset = next((a for a in data["assets"] if a["name"].endswith(".zip")), None)
if zip_asset is not None:
    sha_name = f"{zip_asset['name']}.sha256"
    sha_asset = next((a for a in data["assets"] if a["name"] == sha_name), None)
    print(zip_asset["browser_download_url"])
    print(sha_asset["browser_download_url"] if sha_asset else "")
PYEOF
)"
ASSET_URL="$(printf '%s\n' "$ASSET_INFO" | sed -n '1p')"
CHECKSUM_URL="$(printf '%s\n' "$ASSET_INFO" | sed -n '2p')"
[ -n "$ASSET_URL" ] || fail "could not resolve the latest release asset"
[ -n "$CHECKSUM_URL" ] || fail "could not resolve release checksum asset"

TMP="$(mktemp -d)"
STAGE=""
CLI_STAGE=""
APP="$DEST/Fantasma.app"
CLI="${HOME}/.local/bin/fantasma"
APP_PUBLISHED=0
COMMITTED=0

cleanup() {
  if [ "$COMMITTED" -eq 0 ] && [ -n "$STAGE" ]; then
    if [ "$APP_PUBLISHED" -eq 1 ]; then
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
echo "Downloading $ASSET_URL"
curl -fsSL "$ASSET_URL" -o "$TMP/fantasma.zip" || fail "download failed"
curl -fsSL "$CHECKSUM_URL" -o "$TMP/fantasma.zip.sha256" || fail "checksum download failed"

EXPECTED_SHA="$(awk 'NR==1 { print $1 }' "$TMP/fantasma.zip.sha256" | tr 'A-F' 'a-f')"
printf '%s' "$EXPECTED_SHA" | grep -Eq '^[0-9a-f]{64}$' || fail "invalid release checksum"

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

# Find the app in the archive.
APP_SRC=""
for candidate in "$TMP"/Fantasma-*/Fantasma.app "$TMP"/*.app; do
  if [ -d "$candidate" ]; then APP_SRC="$candidate"; break; fi
done
[ -n "$APP_SRC" ] || fail "could not find Fantasma.app in the archive"

mkdir -p "$DEST" "${CLI%/*}" || fail "could not create install directories"
# Keep staging and backups on the same filesystems as their final paths.
STAGE="$(mktemp -d "$DEST/.fantasma-install.XXXXXXXX")" || fail "could not create app staging directory"
cp -pRP "$APP_SRC" "$STAGE/Fantasma.app" || fail "could not stage Fantasma.app"
CLI_STAGE="$(mktemp -d "${CLI%/*}/.fantasma-install.XXXXXXXX")" || fail "could not create CLI staging directory"
ln -s "$APP/Contents/MacOS/Fantasma" "$CLI_STAGE/fantasma" || fail "could not stage CLI link"

if [ -e "$APP" ] || [ -L "$APP" ]; then
  mv "$APP" "$STAGE/previous.app" || fail "could not back up Fantasma.app"
fi
mv "$STAGE/Fantasma.app" "$APP" || fail "could not replace Fantasma.app"
APP_PUBLISHED=1
# Replace the CLI path itself, even when it is a symlink to a directory.
python3 -c 'import os, sys; os.replace(sys.argv[1], sys.argv[2])' \
  "$CLI_STAGE/fantasma" "$CLI" || fail "could not replace CLI link"
COMMITTED=1
if [ "$DEST" = "/Applications" ] && { [ -e "${HOME}/Applications/Fantasma.app" ] || [ -L "${HOME}/Applications/Fantasma.app" ]; }; then
  rm -rf "${HOME}/Applications/Fantasma.app"
fi

if [ "${FANTASMA_NO_LAUNCH:-0}" != "1" ]; then
  open "$APP"
fi
echo "Installed: $DEST/Fantasma.app"
echo "CLI:       ~/.local/bin/fantasma (+toggle-float, +new-window, +settings, +reload-config, +show-config, +list-themes, +verify-bundle, --help)"
echo "Config:    ~/.config/fantasma/fantasma.conf"
