#!/usr/bin/env bash
# Cuts a release: runs release-check, builds the bundle, zips it, tags
# v$VERSION, publishes the GitHub release, and updates the Homebrew tap.
# Tags are immutable — re-running after a cut requires a VERSION bump.
# Pass --dry-run or set DRY_RUN=1 to run preflight, tests, build, and
# zip+.sha256 packaging without tagging, pushing, creating a GitHub release,
# or mutating /tmp/homebrew-tap.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

DRY_RUN="${DRY_RUN:-0}"
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;;
    -h|--help)
      echo "Usage: $0 [--dry-run]"
      echo "  --dry-run   Run preflight, tests, build, and zip+.sha256 packaging without"
      echo "              tagging, pushing, creating a GitHub release, or updating"
      echo "              /tmp/homebrew-tap (also honors DRY_RUN=1)."
      exit 0
      ;;
    *)
      echo "Unknown argument: $arg" >&2
      exit 2
      ;;
  esac
done

"$ROOT/scripts/release-check.sh"

VERSION="$(tr -d '[:space:]' < VERSION)"
TAP_REPO="${FANTASMA_TAP:-andrew-bierman/homebrew-tap}"
GH_CMD="gh"; command -v ghx >/dev/null 2>&1 && GH_CMD="ghx"

swift test -q
"$ROOT/scripts/build-app.sh"

# Opt-in notarization: FANTASMA_NOTARIZE=1 scripts/release.sh
# Requires the Developer ID cert + one-time `xcrun notarytool store-credentials
# fantasma-notary ...` (see scripts/notarize.sh header).
if [ "${FANTASMA_NOTARIZE:-0}" = "1" ]; then
  "$ROOT/scripts/notarize.sh"
fi

ZIP_PATH="/tmp/Fantasma-$VERSION-arm64.zip"
SHA256_PATH="$ZIP_PATH.sha256"
rm -rf "/tmp/Fantasma-$VERSION" "$ZIP_PATH" "$SHA256_PATH"
mkdir -p "/tmp/Fantasma-$VERSION"
cp -R "$ROOT/Fantasma.app" "/tmp/Fantasma-$VERSION/"
( cd /tmp && zip -qry "Fantasma-$VERSION-arm64.zip" "Fantasma-$VERSION" )
SHA256="$(shasum -a 256 "$ZIP_PATH" | cut -d' ' -f1)"
printf '%s  %s\n' "$SHA256" "$(basename "$ZIP_PATH")" > "$SHA256_PATH"

TAP_DIR="/tmp/homebrew-tap"
if [ "$DRY_RUN" = "1" ]; then
  echo "[dry-run] Packaged $ZIP_PATH (sha256: $SHA256, wrote $SHA256_PATH)"
  echo "[dry-run] Skipped git tag v$VERSION, git push, $GH_CMD release create, and $TAP_DIR update"
  exit 0
fi

git tag "v$VERSION" main
git push -q origin "v$VERSION"
"$GH_CMD" release create "v$VERSION" "$ZIP_PATH" \
  --title "Fantasma v$VERSION" \
  --notes "See commits since the previous release. Apple silicon build."

# Update the tap cask sha256 for the new asset.
if [ -d "$TAP_DIR" ]; then
  sed -i '' -E "s/sha256 \".*\"/sha256 \"$SHA256\"/; s/version \".*\"/version \"$VERSION\"/" \
    "$TAP_DIR/Casks/fantasma.rb"
  ( cd "$TAP_DIR" && git add -A && git commit -q -m "🔖 fantasma $VERSION" \
    && git push -q origin main )
  echo "tap updated: $TAP_REPO"
fi

echo "Released v$VERSION"
