#!/usr/bin/env bash
# Notarize Fantasma for distribution (opt-in; requires an Apple Developer account).
#
# One-time setup (interactive):
#   xcrun notarytool store-credentials fantasma-notary \
#     --apple-id you@example.com --team-id YOURTEAMID
#
# Then, after scripts/build-app.sh:
#   scripts/notarize.sh                    # auto-detect Developer ID identity
#   IDENTITY="Developer ID Application: ..." scripts/notarize.sh
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
APP="$ROOT/Fantasma.app"

[ -d "$APP" ] || { echo "Fantasma.app not found — run scripts/build-app.sh first" >&2; exit 1; }

if [ -z "${IDENTITY:-}" ]; then
  IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
    | awk '/Developer ID Application/ && !found { sub(/^[^"]*"/, ""); sub(/".*$/, ""); print; found=1 }' || true)"
fi
[ -n "$IDENTITY" ] || {
  echo "No Developer ID Application identity found in the keychain." >&2
  echo "Install your cert, or set IDENTITY=\"Developer ID Application: ...\"" >&2
  exit 1
}
echo "Signing with: $IDENTITY"

# The GhosttyKit bundle contains only resources sealed by the app signature.
codesign --force --options runtime --sign "$IDENTITY" --timestamp "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"

SCRATCH_ROOT="${TMPDIR:-${RUNNER_TEMP:-$HOME/.cache/fantasma/tmp}}"
mkdir -p "$SCRATCH_ROOT"
WORK_DIR="$(mktemp -d "$SCRATCH_ROOT/fantasma-notarize.XXXXXX")"
ZIP="$WORK_DIR/Fantasma-notarize.zip"
trap 'rm -rf "$WORK_DIR"' EXIT
ditto -c -k --keepParent "$APP" "$ZIP"

echo "Submitting to Apple notary service (this can take a few minutes)..."
# CI supplies explicit credentials. Locally, notarytool reads the saved profile.
if [ -n "${ASC_KEY_PATH:-}${ASC_KEY_ID:-}${ASC_ISSUER_ID:-}" ]; then
  : "${ASC_KEY_PATH:?Missing ASC API key file path}"
  : "${ASC_KEY_ID:?Missing ASC API key ID}"
  : "${ASC_ISSUER_ID:?Missing ASC API issuer ID}"
  AUTH=(--key "$ASC_KEY_PATH" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID")
elif [ -n "${APPLE_ID:-}${APPLE_PASSWORD:-}${APPLE_TEAM_ID:-}" ]; then
  : "${APPLE_ID:?Missing Apple Account email}"
  : "${APPLE_PASSWORD:?Missing Apple app-specific password}"
  : "${APPLE_TEAM_ID:?Missing Apple Developer Team ID}"
  AUTH=(--apple-id "$APPLE_ID" --password "$APPLE_PASSWORD" --team-id "$APPLE_TEAM_ID")
else
  AUTH=(--keychain-profile fantasma-notary)
fi
ID=$(xcrun notarytool submit "$ZIP" "${AUTH[@]}" --output-format plist \
    | plutil -extract id raw -expect string -o - -)
echo "Apple notarization submission $ID"
if ! STATUS=$(xcrun notarytool wait "$ID" "${AUTH[@]}" --timeout 15m --output-format plist \
    | plutil -extract status raw -expect string -o - -) || [ "$STATUS" != Accepted ]; then
  xcrun notarytool log "$ID" "${AUTH[@]}" || true
  exit 1
fi

xcrun stapler staple "$APP"
xcrun stapler validate "$APP"
echo "Notarized + stapled: $APP"
