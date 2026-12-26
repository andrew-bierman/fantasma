# macOS Signing, Notarization, and Release Dry-Run Checklist

This checklist covers the credentials, signing posture, CI dry-run, and local preflight commands for verifying a Fantasma macOS release without publishing a tag or GitHub release.

For the full end-to-end release and post-release verification procedure, see [Releasing Fantasma](RELEASING.md).

## 1. Environment Secrets and Local Keychain Setup

### GitHub `macos-notarization` Environment

The [release workflow](../.github/workflows/release.yml) runs the `notarize` job only on `main` (`if: github.ref == 'refs/heads/main'`) against the `macos-notarization` GitHub environment, which must be restricted to the `main` branch.

| Setting / Secret | Value |
|---|---|
| `DEVELOPER_ID_P12_BASE64` | Base64-encoded Developer ID Application `.p12` certificate export |
| `DEVELOPER_ID_P12_PASSWORD` | Password for the `.p12` export |
| `APPLE_NOTARY_APPLE_ID` | Apple Account email used for notarization |
| `APPLE_NOTARY_PASSWORD` | Apple app-specific password for CI |
| `APPLE_TEAM_ID` | `666HGMV2LU` (configured in `.github/workflows/release.yml`) |

### Local `fantasma-notary` Keychain Profile

For local notarization with `scripts/notarize.sh`, store credentials once in the login keychain under the `fantasma-notary` profile:

```bash
xcrun notarytool store-credentials fantasma-notary \
  --apple-id you@example.com --team-id 666HGMV2LU
```

When `APPLE_ID`, `APPLE_PASSWORD`, and `APPLE_TEAM_ID` are unset, `scripts/notarize.sh` automatically uses `--keychain-profile fantasma-notary`.

## 2. Signing Posture, `Info.plist` Keys, and Entitlements

### Signing and Verification Flags

`scripts/notarize.sh` signs the assembled app bundle with hardened runtime and a secure timestamp, then verifies the signature strictly:

```bash
codesign --force --options runtime --sign "$IDENTITY" --timestamp "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"
```

### `Info.plist` Keys

`scripts/build-app.sh` writes `Fantasma.app/Contents/Info.plist` (and merges the compiled `Assets/AppIcon.icon` partial plist from `xcrun actool`):

| Key | Value |
|---|---|
| `CFBundleDevelopmentRegion` | `en` |
| `CFBundleExecutable` | `Fantasma` |
| `CFBundleIdentifier` | `com.andrewbierman.fantasma` |
| `CFBundleName` | `Fantasma` |
| `CFBundleDisplayName` | `Fantasma` |
| `CFBundlePackageType` | `APPL` |
| `CFBundleShortVersionString` | `${VERSION}` |
| `CFBundleVersion` | `${VERSION}` |
| `LSMinimumSystemVersion` | `14.0` |
| `LSUIElement` | `true` |
| `NSAppSleepDisabled` | `true` |

### Zero-Entitlements Posture

Fantasma ships with an explicit zero-entitlements posture for direct distribution: neither `scripts/build-app.sh` nor `scripts/notarize.sh` passes `--entitlements` to `codesign`, and no `.entitlements` file is embedded in the bundle.

After signing and notarization, validate Gatekeeper distribution eligibility with:

```bash
syspolicy_check distribution Fantasma.app
```

## 3. Step-by-Step CI Dry-Run (`publish=false`)

1. Pick a version tag with no GitHub release, and confirm the `ci` workflow is green on the `main` commit it was made from. Without a tag the run builds `main` as `0.0.0`, which is for trying the workflow only.
2. Dispatch the release workflow on `main` with the `tag` and `publish=false`:
   - **GitHub UI:** **Actions → macOS release → Run workflow**, select branch `main`, and enter the `tag`, and leave **Publish a GitHub release for the tag** unchecked.
   - **CLI:**
     ```bash
     gh workflow run release.yml --repo andrew-bierman/fantasma --ref main -f tag=vX.Y.Z -f publish=false
     ```
3. Verify expected job outcomes:
   - **`notarize` job (`macos-26`, `macos-notarization` environment):**
     - Runs `swift test -q` and `scripts/build-app.sh`.
     - Creates a temporary keychain, imports `DEVELOPER_ID_P12_BASE64`, runs `scripts/notarize.sh`, and verifies with `codesign --verify --deep --strict Fantasma.app` and `syspolicy_check distribution Fantasma.app`.
     - Packages `Fantasma-$version/Fantasma.app` into `Fantasma-$version-arm64.zip`.
     - Extracts the ZIP in `$RUNNER_TEMP` and verifies `codesign --verify --deep --strict "$app"`, `xcrun stapler validate "$app"`, and `"$app/Contents/MacOS/Fantasma" +verify-bundle`.
     - Uploads the `Fantasma-<version>-arm64` Actions artifact containing `Fantasma-<version>-arm64.zip` and its `.zip.sha256` sidecar.
   - **`publish` job (`if: inputs.publish`):**
     - Skipped cleanly; no git tag or GitHub release is created.
4. On an Apple silicon Mac, download the ZIP and its `.zip.sha256` sidecar
   from the same `Fantasma-<version>-arm64` Actions artifact. From the directory
   containing both files, set `version` to the candidate's `VERSION` and run
   the checksum check.

   ```bash
   zip="Fantasma-${version}-arm64.zip"
   shasum -a 256 -c "$zip.sha256" && shasum -a 256 "$zip"
   ```

   Confirm the check succeeds and prints `OK` for the ZIP. Record the check
   output, ZIP digest, and full run SHA. Then extract the ZIP with
   `ditto -x -k` and run `codesign --verify --deep --strict`,
   `syspolicy_check distribution`, `xcrun stapler validate`, and `+verify-bundle`.

## 4. Local Preflight and Dry-Run Commands

Run these checks on macOS from a clean checkout of the version tag (`git checkout vX.Y.Z`) before dispatching a release:

```bash
scripts/release-check.sh
swift test -q
scripts/build-app.sh
scripts/release.sh --dry-run
codesign --verify --deep --strict Fantasma.app
```

`scripts/release.sh --dry-run` stages the app bundle in a temporary directory under `${TMPDIR:-$HOME/.cache/fantasma/tmp}` (cleaned up on exit) and writes `Fantasma-<version>-arm64.zip` and `Fantasma-<version>-arm64.zip.sha256` to `${FANTASMA_RELEASE_DIR:-$HOME/.cache/fantasma/releases}` without tagging, publishing, or touching a Homebrew tap checkout (tap updates only run when `FANTASMA_TAP_DIR` points to a clean `main` checkout).

If you also run `scripts/notarize.sh` locally, verify distribution acceptance and stapling afterward:

```bash
codesign --verify --deep --strict Fantasma.app
syspolicy_check distribution Fantasma.app
xcrun stapler validate Fantasma.app
```
