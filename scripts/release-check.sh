#!/usr/bin/env bash
# Validates release readiness: VERSION file, bundle plist agreement, clean
# tree on main, and that the v$VERSION tag does not already exist.
# Tags are immutable — if v$VERSION exists, bump VERSION instead.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

fail() { echo "release-check FAILED: $*" >&2; exit 1; }

[ -f VERSION ] || fail "VERSION file missing"
VERSION="$(tr -d '[:space:]' < VERSION)"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "VERSION '$VERSION' is not semver"

BRANCH="$(git branch --show-current)"
[ "$BRANCH" = "main" ] || fail "releases are cut from main (on: $BRANCH)"

[ -z "$(git status --porcelain)" ] || fail "working tree is dirty"

git fetch origin main --tags -q
LOCAL_HEAD="$(git rev-parse HEAD)"
ORIGIN_MAIN="$(git rev-parse origin/main)"
[ "$LOCAL_HEAD" = "$ORIGIN_MAIN" ] || fail "HEAD ($LOCAL_HEAD) != origin/main ($ORIGIN_MAIN)"
if git rev-parse -q --verify "refs/tags/v$VERSION" >/dev/null; then
  fail "tag v$VERSION already exists — tags are immutable, bump VERSION instead"
fi

if [ -f "$ROOT/Fantasma.app/Contents/Info.plist" ]; then
  PLIST_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' \
    "$ROOT/Fantasma.app/Contents/Info.plist" 2>/dev/null || echo missing)"
  if [ "$PLIST_VERSION" != "missing" ] && [ "$PLIST_VERSION" != "$VERSION" ]; then
    fail "bundle plist version ($PLIST_VERSION) != VERSION ($VERSION)"
  fi
fi

echo "release-check OK: v$VERSION from main @ $(git rev-parse --short HEAD)"
