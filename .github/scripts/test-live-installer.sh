#!/usr/bin/env bash
# End-to-end verification of install.sh against the live latest GitHub release.
# Intended for macOS arm64 runners (macos-latest).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRATCH="${TMPDIR:-${RUNNER_TEMP:-$HOME/.cache/fantasma/tmp}}"
mkdir -p "$SCRATCH"
WORK="$(mktemp -d "$SCRATCH/fantasma-live-install.XXXXXX")"

cleanup() {
  rm -rf "$WORK"
}
trap cleanup EXIT

TMP_HOME="$WORK/home"
TMP_DEST="$WORK/Applications"
mkdir -p "$TMP_HOME" "$TMP_DEST"

HOME="$TMP_HOME" DEST="$TMP_DEST" FANTASMA_NO_LAUNCH=1 bash "$ROOT/install.sh"

TMP_DEST="$(cd "$TMP_DEST" && pwd -P)"
APP="$TMP_DEST/Fantasma.app"
CLI="$TMP_HOME/.local/bin/fantasma"
CODESIGN_REQUIREMENT='=anchor apple generic and identifier "com.andrewbierman.fantasma" and certificate leaf[subject.OU] = "666HGMV2LU" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists'

[ -d "$APP" ] || { echo "Missing installed app at $APP" >&2; exit 1; }
[ -L "$CLI" ] || { echo "Missing CLI symlink at $CLI" >&2; exit 1; }
[ "$(readlink "$CLI")" = "$APP/Contents/MacOS/Fantasma" ] || {
  echo "Unexpected CLI symlink target: $(readlink "$CLI")" >&2
  exit 1
}

codesign --verify --deep --strict -R "$CODESIGN_REQUIREMENT" "$APP"

if command -v syspolicy_check >/dev/null 2>&1; then
  syspolicy_check distribution "$APP"
elif [ -x /usr/bin/syspolicy_check ]; then
  /usr/bin/syspolicy_check distribution "$APP"
else
  SPCTL_OUT="$(spctl -a -vv "$APP" 2>&1)"
  echo "$SPCTL_OUT"
  printf '%s' "$SPCTL_OUT" | grep -qi "accepted" || {
    echo "spctl did not report accepted" >&2
    exit 1
  }
  printf '%s' "$SPCTL_OUT" | grep -qi "notarized" || {
    echo "spctl did not report notarized" >&2
    exit 1
  }
fi

"$APP/Contents/MacOS/Fantasma" +verify-bundle
"$CLI" --help >/dev/null

LATEST_VERSION="$(python3 - <<'PYEOF'
import json, os, urllib.request
repo = os.environ.get("GITHUB_REPOSITORY", "andrew-bierman/fantasma")
headers = {
    "Accept": "application/vnd.github+json",
    "User-Agent": "fantasma-live-installer-test",
}
token = os.environ.get("GITHUB_TOKEN") or os.environ.get("GH_TOKEN")
if token:
    headers["Authorization"] = f"Bearer {token}"
req = urllib.request.Request(f"https://api.github.com/repos/{repo}/releases/latest", headers=headers)
with urllib.request.urlopen(req, timeout=30) as r:
    data = json.load(r)
print(data["tag_name"].removeprefix("v"))
PYEOF
)"

INSTALLED_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
if [ "$INSTALLED_VERSION" != "$LATEST_VERSION" ]; then
  echo "Installed version ($INSTALLED_VERSION) != latest release ($LATEST_VERSION)" >&2
  exit 1
fi

echo "live installer E2E OK: Fantasma $INSTALLED_VERSION"
