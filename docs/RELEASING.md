# Releasing Fantasma

## Current distribution

The signed, notarized GitHub ZIP is the verified distribution channel. The
release inventory on December 10, 2026 found `v0.4.14` still published at commit
`c5ba856ac0dd5ef049e17c1007a1d7d254a75242`. The ZIP
`Fantasma-0.4.14-arm64.zip` has SHA-256
`0a2eae663281bf77a1ff844ddde9bb39a7a586840d9d649c368920ccfa13fefa`.
The release provides the ZIP alone. The release job signed, notarized
and verified the package. Andrew owns the
hands-on Mac install and launch, and the decision whether TestFlight is also
required for go-live. [Release](https://github.com/andrew-bierman/fantasma/releases/tag/v0.4.14) ·
[macOS CI](https://github.com/andrew-bierman/fantasma/actions/runs/47177452859) ·
[Published release run](https://github.com/andrew-bierman/fantasma/actions/runs/47177472720)

## Install on Apple silicon

Use macOS 14 or later.

- **Signed ZIP.** Download `Fantasma-<version>-arm64.zip` from Releases and
  compare its `shasum -a 256` output with the release asset digest. If the
  release includes a matching `.zip.sha256`, download it alongside the ZIP
  and run `shasum -a 256 -c Fantasma-<version>-arm64.zip.sha256` using the
  release version in the filename. Extract the verified ZIP, move
  `Fantasma.app` to `/Applications` or `~/Applications`, and open it.
  [Latest release](https://github.com/andrew-bierman/fantasma/releases/latest)
- **Root installer.** The installer on `main` requires the latest release's
  ZIP and a same-named `.zip.sha256` sidecar. The v0.4.14 release lacks the
  sidecar, so use the signed ZIP procedure above for that release. Once the
  latest release includes both assets, use the command below with Bash,
  Python 3, `curl` and `unzip` available. The installer verifies the ZIP,
  installs and opens the app in `/Applications` when writable or
  `~/Applications` otherwise, and links the CLI in `~/.local/bin`. Add
  that directory to `PATH` to invoke `fantasma` by name.
- **Homebrew.** With Homebrew installed, run
  `brew install --cask andrew-bierman/tap/fantasma`. The tap's `0.4.14` cask
  points to the same ZIP and SHA-256 as the v0.4.14 release.
  [Fantasma cask](https://github.com/andrew-bierman/homebrew-tap/blob/main/Casks/fantasma.rb)
- **Source build.** Clone the repo, check out the desired revision, then run
  `scripts/install.sh` from the checkout. Use the Xcode 26 or newer toolchain
  with Swift tools 6.2 and network access for the initial GhosttyKit download.
  The script builds an ad hoc signed app, installs and launches it in
  `/Applications` when writable or `~/Applications` otherwise, and links
  the CLI in `~/.local/bin`.

```bash
curl -fsSL https://raw.githubusercontent.com/andrew-bierman/fantasma/main/install.sh | bash
```

## Prepare and verify a candidate

1. Fetch `main` and tags. Record the full SHA of `origin/main`, the `VERSION`
   at that SHA, and the matching macOS CI run. Confirm the installer
   regression, Swift build and tests, and app bundle assembly passed. The
   installer regression also runs offline from the candidate checkout with
   `python3 .github/scripts/test-release-install.py`. Set `TMPDIR` to an
   SSD-backed scratch directory when needed.
2. In **Actions → macOS release → Run workflow**, select `main` and leave
   `publish` unchecked. The job uses the `macos-notarization` environment
   and its Developer ID and Apple notarization credentials. Andrew or the
   environment owner handles any required approval or credential repair.
   Confirm the run's full SHA matches the candidate and that the
   `Fantasma-<version>-arm64` Actions artifact contains
   `Fantasma-<version>-arm64.zip` and `Fantasma-<version>-arm64.zip.sha256`.
   Verify the inner ZIP with the sidecar and record both filenames, the
   inner ZIP digest, the run URL and the skipped publish job.
   [Release workflow](../.github/workflows/release.yml)
3. On an authorized Apple silicon Mac, place the downloaded inner ZIP and
   its `.zip.sha256` sidecar together in an empty test directory. From that
   directory, set `version` to the candidate's `VERSION` and run the checks
   below. The sidecar must contain the checksum line for that ZIP. A
   missing or mismatched entry stops the checks before extraction. Record
   the digest and command results. The workflow
   checks Gatekeeper against the signed app before packaging and checks the
   signature, staple and bundle on the extracted app. Run Gatekeeper on the
   extracted app too.

```bash
(
  set -e
  zip="Fantasma-${version}-arm64.zip"
  checksum=$(shasum -a 256 "$zip")
  if ! grep -Fxq -- "$checksum" "$zip.sha256"; then
    printf 'No matching checksum for %s in %s\n' "$zip" "$zip.sha256" >&2
    exit 1
  fi
  printf '%s\n' "$checksum"
  mkdir -p extracted
  ditto -x -k "$zip" extracted
  app="$PWD/extracted/Fantasma-${version}/Fantasma.app"
  codesign --verify --deep --strict "$app"
  syspolicy_check distribution "$app"
  xcrun stapler validate "$app"
  "$app/Contents/MacOS/Fantasma" +verify-bundle
  /usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist"
  /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist"
  /usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$app/Contents/Info.plist"
)
```

Expect bundle ID `com.andrewbierman.fantasma` and both version fields equal
to `VERSION`. If `syspolicy_check` is unavailable on the test Mac, use a
supported Mac for that distribution check and record the OS used for each test.

4. Install the extracted app by the ZIP path above and launch it from the
   installed location. Verify a terminal opens, accepts input, and responds
   to a simple shell command. Record the installed path, version, Mac model,
   macOS version, and result. Check out the candidate SHA in a Fantasma
   source checkout. From the checkout root, run
   `FANTASMA_APP=/absolute/path/to/Fantasma.app scripts/smoke.sh` with the
   absolute installed path you recorded. Use a dedicated Mac test session
   with Accessibility permission for the test terminal and no other
   Fantasma work in progress. The script terminates Fantasma processes at
   setup and cleanup. Capture `SMOKE OK` or the failing step.
5. After the script finishes, open the installed app again and press Cmd+,
   to open **Settings**. In **Floater**, enable **Keep shell when hidden**
   and click **Save**. Cmd+W ends the floater's shell with the default
   setting. Bring the floater back with the configured summon shortcut or
   reopen the same installed app in Finder. From a separate terminal, you
   can also run `open "/absolute/path/to/Fantasma.app"` with the installed
   path recorded in step 4. In Bash or Zsh, run these commands by pressing
   Return. Save the printed marker.

   ```bash
   unset fantasma_smoke_marker
   fantasma_smoke_marker="fantasma-smoke-$(uuidgen)"
   printf '%s\n' "$fantasma_smoke_marker"
   ```

   Hide the floater with Cmd+W and bring it back the same way. Run this
   command in the re-summoned floater.

   ```bash
   printf '%s\n' "${fantasma_smoke_marker:-MISSING}"
   ```

   The second output must exactly match the first. Record both outputs (or
   the failure step), the candidate SHA and ZIP digest, and the script
   result in the Mac receipt.

## Publish the GitHub release

Andrew or the authorized release owner owns the live dispatch. The
`v0.4.14` tag and its asset are already published. Any new release needs a
merged commit with an unused `VERSION`.

1. Coordinate a stable `main` through dispatch. Set `version` to the prepared
   candidate's `VERSION`. Fetch `main` and check that
   `git ls-remote origin refs/heads/main` returns the prepared SHA. Check
   `git ls-remote --tags origin "refs/tags/v$version"` and confirm it succeeds
   with empty output for the intended version. Also check GitHub Releases
   for the intended tag. If `main` advanced, including by merging this
   guide, bind the record to the new SHA and repeat CI and `publish=false`
   verification before publishing. Hold publication if a required check fails.
2. Run **Actions → macOS release → Run workflow** with branch `main` and
   `publish` checked. The CLI equivalent is
   `gh workflow run release.yml --repo andrew-bierman/fantasma --ref main -f publish=true`.
   This dispatch rebuilds from the selected main SHA. Expect tag
   `v<VERSION>` and both assets `Fantasma-<VERSION>-arm64.zip` and
   `Fantasma-<VERSION>-arm64.zip.sha256`.
3. After success, fetch tags and compare
   `git rev-parse "v$version^{commit}"` with the approved full SHA and the
   publish run's SHA. Download the ZIP and sidecar from the new release.
   Verify the sidecar with `shasum -a 256 -c` and match the ZIP digest
   against the GitHub asset digest and the inner ZIP from the **publishing**
   run. Signing and packaging can produce different bytes during preflight.
   Repeat the extracted-app checks and a fresh install and launch of the
   published asset. On a dedicated Apple silicon test system, verify the
   root installer resolves the live asset pair and the installed app and
   CLI work. If distributing through Homebrew, update the cask to the
   published version and ZIP digest and verify the installed cask.
4. Log the run, tag SHA, asset URL, digest, and Mac result. If a published
   asset is defective, record its failing evidence, preserve the tag, and
   hand the correction to the release owner for a new version and complete
   preflight.

## TestFlight if required

Andrew confirms the channel decision and supplies the Apple account
prerequisites. The repository builds a Swift package and assembles the
Developer ID ZIP with a shell script. It has no checked-in archivable macOS
app project or shared Archive scheme. The ZIP's bundle ID is
`com.andrewbierman.fantasma`, its version and build are both `0.4.14`, and
the notarization workflow identifies Developer ID team `666HGMV2LU`.
Andrew must confirm the archive target and scheme, App Store signing team
and provisioning, registered bundle ID, App Store Connect macOS app record
and Apple ID, intended marketing version and unused build number, and
internal or external group. The ZIP settings describe direct distribution.

Before upload, validate the App Store signing and App Sandbox configuration
of the archive. Exercise terminal startup and shell access, settings and
file access, Ghostty resource bundles and shell integration, and the direct
GitHub updater. Confirm the beta distribution path can deliver updates
through TestFlight and address any incompatible direct updater behavior
before distributing the beta. [Apple App Sandbox guidance](https://developer.apple.com/documentation/xcode/configuring-the-macos-app-sandbox)

1. In Xcode, open the verified app project or workspace and select the
   verified app scheme and Mac destination. Choose **Product → Archive**.
   In **Window → Organizer → Archives**, select the archive, confirm the
   app identifiers, and use **Validate App** when available.
2. In **Distribute App**, use **TestFlight Internal Only** for an internal-only
   build, or **TestFlight & App Store** if the build may go to external
   testers. Complete signing and upload. Capture the actual uploaded
   marketing version and build number, since Xcode can manage build numbers
   during distribution. [Apple's Xcode distribution guide](https://developer.apple.com/documentation/xcode/distributing-your-app-for-beta-testing-and-releases)
3. In **App Store Connect → Apps → [confirmed app] → TestFlight**, wait for the
   macOS build to finish processing and complete export compliance if
   prompted. Select the intended internal or external group and add the
   matching build, or verify its automatic assignment for an internal
   group. For external testing, complete the beta details, submit for
   TestFlight App Review when requested, and confirm testers were notified
   once the build is available. Record the processed version/build, group,
   beta review and invitation status, and verify a tester can install and
   launch that build. Andrew verifies the menu labels and permissions in his
   Xcode and App Store Connect account. [TestFlight overview](https://developer.apple.com/help/app-store-connect/test-a-beta-version/testflight-overview/) ·
   [Internal testers](https://developer.apple.com/help/app-store-connect/test-a-beta-version/add-internal-testers) ·
   [External testers](https://developer.apple.com/help/app-store-connect/test-a-beta-version/invite-external-testers)
