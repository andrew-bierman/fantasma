#!/usr/bin/env bash
# Validates release readiness: a clean checkout of a version tag made from main,
# VERSION and bundle plist agreement, and no GitHub release for the tag yet.
# main reads VERSION 0.0.0; a merge tags the number. Run `git checkout vX.Y.Z` first.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

fail() { echo "release-check FAILED: $*" >&2; exit 1; }

[ -f VERSION ] || fail "VERSION file missing"
VERSION="$(tr -d '[:space:]' < VERSION)"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "VERSION '$VERSION' is not semver"
[ "$VERSION" != "0.0.0" ] || fail "VERSION is 0.0.0: releases are cut from a version tag (git checkout vX.Y.Z)"

[ -z "$(git status --porcelain)" ] || fail "working tree is dirty"

git fetch origin main --tags -q
TAGGED="$(git rev-parse -q --verify "refs/tags/v$VERSION^{commit}" || true)"
[ "$TAGGED" = "$(git rev-parse HEAD)" ] || fail "HEAD is not tag v$VERSION"
git merge-base --is-ancestor HEAD origin/main \
  || git merge-base --is-ancestor 'HEAD^' origin/main \
  || fail "tag v$VERSION was not made from origin/main"
if gh release view "v$VERSION" >/dev/null 2>&1; then
  fail "release v$VERSION already exists"
fi
# Installs and updates follow the latest release, so an older tag must not take that place.
LATEST="$(gh release view --json tagName --jq .tagName)" || fail "could not read the latest release"
[ "$(printf '%s\n' "$LATEST" "v$VERSION" | sort -V | tail -n 1)" = "v$VERSION" ] \
  || fail "v$VERSION is older than the latest release $LATEST"

if [ -f "$ROOT/Fantasma.app/Contents/Info.plist" ]; then
  PLIST_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' \
    "$ROOT/Fantasma.app/Contents/Info.plist" 2>/dev/null || echo missing)"
  if [ "$PLIST_VERSION" != "missing" ] && [ "$PLIST_VERSION" != "$VERSION" ]; then
    fail "bundle plist version ($PLIST_VERSION) != VERSION ($VERSION)"
  fi
fi

echo "release-check OK: v$VERSION @ $(git rev-parse --short HEAD)"
