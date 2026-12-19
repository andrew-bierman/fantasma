#!/usr/bin/env bash
# Cuts a release: runs release-check, builds the bundle, zips it, tags
# v$VERSION, publishes the GitHub release, and updates the Homebrew tap.
# Tags are immutable — re-running after a cut requires a VERSION bump.
# Pass --dry-run or set DRY_RUN=1 to run preflight, tests, build, and
# zip+.sha256 packaging without tagging, pushing, creating a GitHub release,
# or mutating a Homebrew tap checkout (FANTASMA_TAP_DIR).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

DRY_RUN="${DRY_RUN:-0}"
ALLOW_UNSIGNED=0
CODESIGN_REQUIREMENT='=anchor apple generic and identifier "com.andrewbierman.fantasma" and certificate leaf[subject.OU] = "666HGMV2LU" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists'
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;;
    --allow-unsigned) ALLOW_UNSIGNED=1 ;;
    -h|--help)
      echo "Usage: $0 [--dry-run] [--allow-unsigned]"
      echo "  --dry-run         Run preflight, tests, build, and zip+.sha256 packaging without"
      echo "                    tagging, pushing, creating a GitHub release, or updating"
      echo "                    FANTASMA_TAP_DIR (also honors DRY_RUN=1)."
      echo "  --allow-unsigned  Allow publishing a live release without FANTASMA_NOTARIZE=1."
      exit 0
      ;;
    *)
      echo "Unknown argument: $arg" >&2
      exit 2
      ;;
  esac
done

if [ "$DRY_RUN" != "1" ] && [ "${FANTASMA_NOTARIZE:-0}" != "1" ] && [ "$ALLOW_UNSIGNED" != "1" ]; then
  echo "release FAILED: live releases require FANTASMA_NOTARIZE=1 (or pass --allow-unsigned explicitly)" >&2
  exit 1
fi

"$ROOT/scripts/release-check.sh"

VERSION="$(tr -d '[:space:]' < VERSION)"
TAP_REPO="${FANTASMA_TAP:-andrew-bierman/homebrew-tap}"
TAP_DIR="${FANTASMA_TAP_DIR:-}"
GH_CMD="gh"; command -v ghx >/dev/null 2>&1 && GH_CMD="ghx"

swift test -q
"$ROOT/scripts/build-app.sh"

# Opt-in notarization: FANTASMA_NOTARIZE=1 scripts/release.sh
# Requires the Developer ID cert + one-time `xcrun notarytool store-credentials
# fantasma-notary ...` (see scripts/notarize.sh header).
if [ "${FANTASMA_NOTARIZE:-0}" = "1" ]; then
  "$ROOT/scripts/notarize.sh"
fi

SCRATCH_ROOT="${TMPDIR:-$HOME/.cache/fantasma/tmp}"
OUT_DIR="${FANTASMA_RELEASE_DIR:-$HOME/.cache/fantasma/releases}"
mkdir -p "$SCRATCH_ROOT" "$OUT_DIR"
STAGE="$(mktemp -d "$SCRATCH_ROOT/fantasma-release.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT

ZIP_PATH="$OUT_DIR/Fantasma-$VERSION-arm64.zip"
SHA256_PATH="$ZIP_PATH.sha256"
rm -f "$ZIP_PATH" "$SHA256_PATH"
mkdir -p "$STAGE/Fantasma-$VERSION"
ditto "$ROOT/Fantasma.app" "$STAGE/Fantasma-$VERSION/Fantasma.app"
ditto -c -k --keepParent "$STAGE/Fantasma-$VERSION" "$ZIP_PATH"
SHA256="$(shasum -a 256 "$ZIP_PATH" | awk '{ print $1 }')"
printf '%s  %s\n' "$SHA256" "$(basename "$ZIP_PATH")" > "$SHA256_PATH"

VERIFY_DIR="$STAGE/verify"
mkdir -p "$VERIFY_DIR"
ditto -x -k "$ZIP_PATH" "$VERIFY_DIR"
VERIFIED_APP="$VERIFY_DIR/Fantasma-$VERSION/Fantasma.app"
if [ "${FANTASMA_NOTARIZE:-0}" = "1" ]; then
  codesign --verify --deep --strict -R "$CODESIGN_REQUIREMENT" "$VERIFIED_APP"
  if command -v syspolicy_check >/dev/null 2>&1; then
    syspolicy_check distribution "$VERIFIED_APP"
  elif [ -x /usr/bin/syspolicy_check ]; then
    /usr/bin/syspolicy_check distribution "$VERIFIED_APP"
  else
    spctl --assess --type execute "$VERIFIED_APP"
  fi
  xcrun stapler validate "$VERIFIED_APP"
else
  codesign --verify --deep --strict "$VERIFIED_APP"
fi
"$VERIFIED_APP/Contents/MacOS/Fantasma" +verify-bundle

if [ "$DRY_RUN" = "1" ]; then
  echo "[dry-run] Packaged $ZIP_PATH (sha256: $SHA256, wrote $SHA256_PATH)"
  if [ -n "$TAP_DIR" ]; then
    echo "[dry-run] Skipped git tag v$VERSION, git push, $GH_CMD release create, and tap update ($TAP_DIR)"
  else
    echo "[dry-run] Skipped git tag v$VERSION, git push, $GH_CMD release create, and tap update (FANTASMA_TAP_DIR unset)"
  fi
  exit 0
fi

git tag "v$VERSION" main
git push -q origin "v$VERSION"
"$GH_CMD" release create "v$VERSION" "$ZIP_PATH" "$SHA256_PATH" \
  --title "Fantasma v$VERSION" \
  --notes "See commits since the previous release. Apple silicon build."

# Update the tap cask sha256 when FANTASMA_TAP_DIR is explicitly provided and
# points to a clean git checkout on main.
if [ -n "$TAP_DIR" ]; then
  if [ -d "$TAP_DIR" ] \
    && git -C "$TAP_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1 \
    && [ "$(git -C "$TAP_DIR" branch --show-current)" = "main" ] \
    && [ -z "$(git -C "$TAP_DIR" status --porcelain)" ] \
    && [ -f "$TAP_DIR/Casks/fantasma.rb" ]; then
    python3 - "$TAP_DIR/Casks/fantasma.rb" "$VERSION" "$SHA256" <<'PYEOF'
import re, sys
from pathlib import Path

cask_path = Path(sys.argv[1])
version, sha256 = sys.argv[2], sys.argv[3]
text = cask_path.read_text(encoding="utf-8")
updated, n_ver = re.subn(r'(?m)^(\s*version\s+)"[^"]*"', rf'\g<1>"{version}"', text, count=1)
updated, n_sha = re.subn(r'(?m)^(\s*sha256\s+)"[^"]*"', rf'\g<1>"{sha256}"', updated, count=1)
if n_ver != 1 or n_sha != 1:
    raise SystemExit(f"Failed to update version/sha256 in {cask_path}")
cask_path.write_text(updated, encoding="utf-8")
PYEOF
    ( cd "$TAP_DIR" && git add Casks/fantasma.rb && git commit -q -m "🔖 fantasma $VERSION" \
      && git push -q origin main )
    echo "tap updated: $TAP_REPO"
  else
    echo "Skipping tap update: FANTASMA_TAP_DIR ($TAP_DIR) must be a clean git repo on main with Casks/fantasma.rb" >&2
  fi
fi

echo "Released v$VERSION"
