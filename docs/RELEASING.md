# Releasing Fantasma

## Current distribution

The signed, notarized GitHub ZIP is the working baseline for Apple silicon
on macOS 14 or later. The latest published release is **v0.4.19** (published
**2026-12-18 UTC**). The tag and its `VERSION` resolve to
`4b2e1c528e82eebdd255b105265afe9a733b304c` and `0.4.19`.
[Release](https://github.com/andrew-bierman/fantasma/releases/tag/v0.4.19)

| Evidence | Result |
| --- | --- |
| macOS CI | `build-test` passed the installer regression, Swift build and unit tests, and app assembly at the tagged SHA. [CI run](https://github.com/andrew-bierman/fantasma/actions/runs/50197220865) |
| Publishing | The same SHA passed signing, notarization, Gatekeeper before packaging, and extracted-app signature, staple, and bundle checks. The publish job succeeded and uploaded both the ZIP and `.sha256` sidecar. [Publishing run](https://github.com/andrew-bierman/fantasma/actions/runs/50197221683) · [Publishing artifact](https://github.com/andrew-bierman/fantasma/actions/runs/50197221683/artifacts/17182951834) |
| ZIP and sidecar | `Fantasma-0.4.19-arm64.zip` SHA-256 `9919ed425d9b5df95baca2c19618fba8aee2a001fddcf91216196c0d8348d5ed` matches the GitHub asset digest and its published `Fantasma-0.4.19-arm64.zip.sha256` sidecar. [Exact ZIP](https://github.com/andrew-bierman/fantasma/releases/download/v0.4.19/Fantasma-0.4.19-arm64.zip) · [Sidecar](https://github.com/andrew-bierman/fantasma/releases/download/v0.4.19/Fantasma-0.4.19-arm64.zip.sha256) |
| Homebrew tap & live install | `andrew-bierman/homebrew-tap` cask `0.4.19` at `2bd7cc4fe0f4277a5ae05e5924600e73cc38f960` matches the public ZIP and SHA-256 and passed live installation, Gatekeeper, stapler, and `+verify-bundle` checks on Apple M4 macOS `27.3` (`Homebrew 7.0.21`). [Homebrew receipt](#v0419-artifact-comparison-and-homebrew-install) |
| Development head | `main` is at `c41e362f6141a7df59e287cc17cc2d3801445998` (`VERSION` `0.4.31`) with post-`v0.4.19` E2E, installer CI, notarization ASC API key auth, and hardening improvements (`#66`, `#67`, `#70`, `#71`, `#79`–`#86`, `#88`, `#96`–`#101`). Automated CI verifies `install.sh` against the latest published release. |

## Install on Apple silicon

Use macOS 14 or later.

- **Signed ZIP.** Download `Fantasma-<version>-arm64.zip` and its matching
  `.zip.sha256` sidecar from Releases. Verify the ZIP and extracted app in
  step 3 of [Prepare and verify a candidate](#prepare-and-verify-a-candidate).
  Move `Fantasma.app` to `/Applications` or `~/Applications`, then open it.
  Set `installed_app` to the actual installed path and verify the bundled CLI:

  ```bash
  installed_app="/Applications/Fantasma.app"  # Adjust to the installed path.
  "$installed_app/Contents/MacOS/Fantasma" +verify-bundle
  "$installed_app/Contents/MacOS/Fantasma" +show-config
  ```

  Note: `+list-themes` exits `0` with empty output under the current
  `libghostty-spm` pin because the theme catalog registry is empty at runtime
  ([Engine limits](configuration.md#known-engine-limits)).
  [Latest release](https://github.com/andrew-bierman/fantasma/releases/latest)
- **Root installer.** `install.sh` fetches the latest GitHub release's signed
  ZIP and its matching `.zip.sha256` sidecar (published together since
  `v0.4.19`). The command below uses Bash, Python 3, `curl`, `unzip`, and
  `shasum` or `sha256sum` to verify the archive, install and open the app, and
  link the CLI. The default destination is `/Applications` when writable and
  `~/Applications` otherwise. Add `~/.local/bin` to `PATH` for the installed
  CLI link.
- **Homebrew.** With Homebrew installed, run
  `brew install --cask andrew-bierman/tap/fantasma`. The tap's `0.4.19` cask
  points to the same ZIP and SHA-256 as the `v0.4.19` release.
  [Fantasma cask](https://github.com/andrew-bierman/homebrew-tap/blob/main/Casks/fantasma.rb)
- **Source build.** Clone the repo, check out the desired revision, then run
  `scripts/install.sh` from the checkout. Use the Xcode 26 or newer toolchain
  with Swift tools 6.2 and network access for the initial GhosttyKit download.
  The script builds an ad hoc signed app, installs and launches it in
  `/Applications` when writable (`~/Applications` otherwise), and links the CLI
  into `~/.local/bin/fantasma`.

```bash
curl -fsSL https://raw.githubusercontent.com/andrew-bierman/fantasma/main/install.sh | bash
```

## Prepare and verify a candidate

1. Fetch `main` and tags. Pick the version tag to release (normally the newest,
   `git tag --sort=-v:refname | head -1`). Record the tag, the full SHA of the
   `main` commit it was made from (`git rev-parse vX.Y.Z^`), and the matching
   macOS CI run. Confirm the installer
   regression, Swift build and tests, and app bundle assembly passed. The
   installer regression also runs offline from the candidate checkout with
   `python3 .github/scripts/test-release-install.py`. Set `TMPDIR` to an
   SSD-backed scratch directory when needed.
2. In **Actions → macOS release → Run workflow**, select `main`, enter the
   `tag`, and leave `publish` unchecked. The job uses the `macos-notarization` environment
   and its Developer ID and Apple notarization credentials. Andrew or the
   environment owner handles any required approval or credential repair.
   Confirm the run's full SHA matches the candidate and that the
   `Fantasma-<version>-arm64` Actions artifact contains
   `Fantasma-<version>-arm64.zip` and its `.zip.sha256` sidecar. Download both
   files from that same artifact. Record the run URL, full run SHA, and
   artifact name. [Release workflow](../.github/workflows/release.yml)
3. On an authorized Apple silicon Mac, place the candidate ZIP and its
   `.zip.sha256` sidecar in an empty test directory. In that directory, set
   the candidate version and ZIP filename, verify the sidecar, and print the
   digest:

   ```bash
   version=0.4.19  # Use the candidate's VERSION.
   zip="Fantasma-${version}-arm64.zip"
   shasum -a 256 -c "$zip.sha256" && shasum -a 256 "$zip"
   ```

   Expect `OK` from the sidecar check and confirm the printed digest matches
   [Current distribution](#current-distribution) (for a published release) or
   the candidate artifact. Record the check output and ZIP digest with the
   full run SHA. The workflow checks Gatekeeper against the signed app before
   packaging and checks the signature, staple, and bundle on the extracted
   app. Run Gatekeeper on the extracted app too and record the command
   results:

   ```bash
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
   ```

   Expect bundle ID `com.andrewbierman.fantasma` and both version fields equal
   to `VERSION`. If `syspolicy_check` is unavailable on the test Mac, use a
   supported Mac for that distribution check and record the OS used for each test.

4. Follow the [local GUI and Accessibility smoke runbook](local-gui-smoke.md).
   Install the extracted app by the ZIP path above and back up config and
   state as directed before the first candidate launch. Launch from the
   installed location and verify that a terminal opens, accepts input, and
   responds to a simple shell command. Record the installed path, version,
   Mac model, macOS version, and result. Use the Bash session from runbook
   setup at the candidate SHA, with `app` set to the recorded absolute
   installed path. Capture `E2E GUI OK` or the failing step and finish the
   runbook's manual checks before starting step 5. Keep the backup and
   restore config and state after step 5.
5. Start with the installed candidate's floater visible and focused. If
   already visible, click inside it to focus it. If hidden, summon it with
   the configured shortcut or run `open "$app"` from the test terminal. If
   the app has quit, launch the same installed bundle with `open "$app"`.
   Once the floater has focus, press Command-comma to open **Settings**.
   In **Floater**, enable **Keep shell when hidden** and click **Save**.
   Cmd+W ends the floater's shell with the default setting. Bring the
   floater back with the configured summon shortcut, reopen the same
   installed app in Finder, or run `open "$app"` from the test terminal.
   In Bash or Zsh, run these commands by pressing Return. Save the printed
   marker.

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

## Apple silicon operator handoff

When verifying a new release candidate on a dedicated Apple silicon macOS 14+
test session, start with the published ZIP (currently
[v0.4.19](https://github.com/andrew-bierman/fantasma/releases/download/v0.4.19/Fantasma-0.4.19-arm64.zip))
or the selected `publish=false` Actions artifact, and follow the
[GUI smoke runbook](local-gui-smoke.md) and `scripts/e2e.sh`.

Record the date in UTC, Mac model, architecture and macOS version, full
candidate SHA, tag or Actions artifact, ZIP URL and computed SHA-256,
installed app version and absolute path, and observed command results (signing,
Gatekeeper, stapler, `+verify-bundle`, `scripts/e2e.sh` / `scripts/smoke.sh`,
and Homebrew install/upgrade if applicable). Attach the receipt to the
corresponding GitHub issue.

The GitHub Actions receipts cover checks on the runner (`build-test`,
`release-health`, and live `install.sh` E2E). Attach interactive Accessibility
GUI receipts from a real Mac before closing macOS-only validation issues.

## Version policy and signing secrets

Nobody edits a version number. A merge to `main` tags the next one (`vX.Y.Z`)
once `ci` passes on that commit, using
[`version.yml`](https://github.com/andrew-bierman/.github#versionyml). `VERSION`
reads `0.0.0` on `main`, which marks a development build; the tag points at a
child of the merged commit where it holds the number. To choose the next number
yourself, raise `start` in [`.github/version.json`](../.github/version.json).
A new tag publishes nothing: releases are cut by hand from a tag, and tags are
immutable.

The release drift check compares the newest tag with the latest release, so CI
turns red when the newest tag stays more than one patch ahead of a release that
is over seven days old. Publishing a release from the newest tag clears it.
While `ci` is red on `main`, merges are not tagged: publish, then rerun `ci` and
`version` there. A tag older than the latest release cannot be published. See the
[signing, notarization, and release dry-run checklist](release-dry-run.md)
when preparing a candidate.

Store these secrets in the `macos-notarization` GitHub environment, restricted
to the `main` branch.

| Secret | Value |
| --- | --- |
| `DEVELOPER_ID_P12_BASE64` | Base64 of the Developer ID Application `.p12` export |
| `DEVELOPER_ID_P12_PASSWORD` | Password for the `.p12` export |
| `APP_STORE_CONNECT_API_KEY_ID` | App Store Connect API key ID for `notarytool` |
| `APP_STORE_CONNECT_ISSUER_ID` | App Store Connect API issuer ID for `notarytool` |
| `APP_STORE_CONNECT_API_KEY_BASE64` | Base64 of the `.p8` App Store Connect API private key |

## Publish the GitHub release

Andrew or the authorized release owner owns the live dispatch. Any new release
needs a version tag with no GitHub release yet.

1. Set `version` to the prepared candidate's version. Check that
   `git ls-remote --tags origin "refs/tags/v$version"` returns the tag, and that
   GitHub Releases has nothing for it. Record the tag's commit and the `main`
   commit it was made from. Hold publication if a required check failed there.
2. Run **Actions → macOS release → Run workflow** with branch `main`, the `tag`,
   and `publish` checked. The CLI equivalent is
   `gh workflow run release.yml --repo andrew-bierman/fantasma --ref main -f tag=v$version -f publish=true`.
   This dispatch rebuilds from the tag. Expect release `v<version>` with assets
   `Fantasma-<version>-arm64.zip` and `Fantasma-<version>-arm64.zip.sha256`.
3. After success, fetch tags and compare
   `git rev-parse "v$version^{commit}"` with the tag commit recorded in
   step 1. Download the ZIP from the new release and compare its
   SHA-256 with the sidecar, the GitHub release asset digest, and the inner ZIP from
   the **publishing** run. Signing and packaging can produce different
   bytes on the earlier dry run. Repeat the extracted-app checks and a
   fresh install and launch of the published asset. If distributing through
   Homebrew, follow [Homebrew release and verification](#homebrew-release-and-verification)
   to confirm the tap and verify the installed cask.
4. Log the run, tag SHA, asset URL, digest, and Mac result. If a published
   asset is defective, record its failing evidence, preserve the tag, and
   hand the correction to the release owner for a new version and complete
   preflight.

## Homebrew release and verification

Start with the tag and commit from the completed GitHub publication. The
GitHub Actions publish job attaches the signed ZIP and its checksum sidecar
to the release. The tap maintainer handles the Homebrew update. A live
`scripts/release.sh` run attempts to update `Casks/fantasma.rb` only when
`FANTASMA_TAP_DIR` points to a clean `main` checkout of the tap repository. It
pushes that checkout's configured `origin` to `main`. `FANTASMA_TAP` controls
the reported tap name, so confirm the actual remote. The script's dry run exits
before publication and tap edits.

Compare the published release with the cask on the intended tap's remote
default branch before requesting an edit. If the cask matches, proceed to
the install check. If an edit is needed, give the tap maintainer the tag,
exact public ZIP URL, and computed SHA-256. The maintainer updates `version`
and `sha256` together in `Casks/fantasma.rb` and checks the expanded `url`,
`app` and `binary` stanzas. Follow the tap's review and write-access rules.
Record the tap commit or merged PR, then repeat the comparison against the
remote default branch. A local commit or an open tap PR leaves the handoff
pending. [Fantasma tap](https://github.com/andrew-bierman/homebrew-tap)

### Compare the public ZIP and cask

Run this Bash block on Linux or macOS with authenticated `gh`, `jq`, Git,
`curl`, `shasum` and `unzip`. Set `version` to the published version you
intend to verify. The block uses a temporary directory under `TMPDIR` or
`~/.cache/fantasma` and reads the two public repositories.

The automatic cask comparison reads one-line stanzas with double-quoted
values and no trailing comments. It expands `#{version}` in the URL and app
path and expects `binary "path", target: "name"`. If it cannot read a stanza,
use the manual comparison below.

```bash
(
  set -euo pipefail
  fail() { printf '%s\n' "Verification failed: $*" >&2; exit 1; }

  version=0.4.19
  repo=andrew-bierman/fantasma
  tap=andrew-bierman/homebrew-tap
  tag="v$version"
  zip="Fantasma-$version-arm64.zip"
  app="Fantasma-$version/Fantasma.app"
  executable="$app/Contents/MacOS/Fantasma"

  scratch_root=${TMPDIR:-"$HOME/.cache/fantasma"}
  mkdir -p "$scratch_root"
  scratch="$(mktemp -d "$scratch_root/fantasma-release.XXXXXXXX")"
  trap 'rm -- "$scratch/$zip" "$scratch/$zip.sha256" 2>/dev/null || true; rmdir "$scratch"' EXIT

  commit="$(gh api "repos/$repo/commits/tags/$tag" --jq .sha)"
  tagged_version="$(curl -fsSL "https://raw.githubusercontent.com/$repo/$commit/VERSION")"
  [[ "$tagged_version" == "$version" ]] || fail "VERSION at $commit is $tagged_version"
  printf 'Tag: %s (%s)\n' "$tag" "$commit"

  release="$(gh release view "$tag" --repo "$repo" --json tagName,assets)"
  [[ "$(jq -r .tagName <<< "$release")" == "$tag" ]] || fail "wrong release tag"
  asset_url() {
    jq -r --arg name "$1" '.assets[] | select(.name == $name) | .url' <<< "$release"
  }
  url="$(asset_url "$zip")"
  [[ -n "$url" ]] || fail "$zip is missing from $tag"
  printf 'Asset: %s\n' "$url"
  curl -fsSL "$url" -o "$scratch/$zip" || fail "could not download $zip"
  digest="$(shasum -a 256 "$scratch/$zip" | awk '{print $1}')"
  printf 'ZIP SHA-256: %s\n' "$digest"
  release_digest="$(jq -r --arg name "$zip" \
    '.assets[] | select(.name == $name) | .digest // empty' <<< "$release")"
  if [[ -n "$release_digest" ]]; then
    [[ "$release_digest" == "sha256:$digest" ]] || fail "release asset digest mismatch"
  fi

  sidecar_url="$(asset_url "$zip.sha256")"
  if [[ -n "$sidecar_url" ]]; then
    curl -fsSL "$sidecar_url" -o "$scratch/$zip.sha256" || fail "listed sidecar download failed"
    awk -v digest="$digest" -v zip="$zip" '
      NR == 1 && NF == 2 && $1 == digest && ($2 == zip || $2 == "*" zip) { match_found = 1 }
      END { exit !(NR == 1 && match_found) }
    ' "$scratch/$zip.sha256" || fail "sidecar ZIP name or SHA-256 mismatch"
    printf '%s\n' 'Sidecar: name and digest match'
  else
    printf '%s\n' 'Sidecar: absent from the release asset list'
  fi

  unzip -tq "$scratch/$zip" || fail "ZIP integrity check failed"
  plist="$(unzip -Z -1 "$scratch/$zip" "$app/Contents/Info.plist")" ||
    fail "missing $app/Contents/Info.plist"
  [[ "$plist" == "$app/Contents/Info.plist" ]] || fail "unexpected bundle plist path"
  entry="$(unzip -Z -l "$scratch/$zip" "$executable")" ||
    fail "missing $executable"
  awk -v path="$executable" '$NF == path && $1 ~ /^-..x/ { found = 1 }
    END { exit !found }' <<< "$entry" || fail "$executable lacks execute permission"

  tap_head="$(git ls-remote --symref "https://github.com/$tap.git" HEAD)"
  tap_ref="$(awk '$1 == "ref:" && $3 == "HEAD" { print $2 }' <<< "$tap_head")"
  tap_sha="$(awk '$2 == "HEAD" { print $1 }' <<< "$tap_head")"
  [[ "$tap_ref" == refs/heads/* && -n "$tap_sha" ]] || fail "could not resolve tap default branch"
  printf 'Tap: %s at %s\n' "$tap_ref" "$tap_sha"
  cask="$(curl -fsSL "https://raw.githubusercontent.com/$tap/$tap_sha/Casks/fantasma.rb")"
  cask_field() {
    local field="$1" pattern="$2" replacement="$3" value
    value="$(sed -En "s/^[[:space:]]*$field[[:space:]]+$pattern[[:space:]]*$/$replacement/p" <<< "$cask")"
    [[ -n "$value" && "$value" != *$'\n'* ]] ||
      fail "cannot read the cask $field stanza in the supported format. Compare it manually at tap commit $tap_sha"
    printf '%s\n' "$value"
  }
  quoted='"([^"]+)"'
  cask_version="$(cask_field version "$quoted" '\1')"
  cask_url="$(cask_field url "$quoted" '\1')"
  cask_digest="$(cask_field sha256 "$quoted" '\1')"
  cask_app="$(cask_field app "$quoted" '\1')"
  cask_binary="$(cask_field binary "$quoted,[[:space:]]*target:[[:space:]]+$quoted" '\1 -> \2')"
  version_token='#{version}'
  [[ "$cask_version" == "$version" ]] || fail "cask version is $cask_version, expected $version"
  [[ "${cask_url//$version_token/$cask_version}" == "$url" ]] || fail "cask URL differs from the ZIP asset URL"
  [[ "$cask_digest" == "$digest" ]] || fail "cask SHA-256 differs from the downloaded ZIP"
  [[ "${cask_app//$version_token/$cask_version}" == "$app" ]] || fail "cask app path differs from the ZIP layout"
  [[ "$cask_binary" == '#{appdir}/Fantasma.app/Contents/MacOS/Fantasma -> fantasma' ]] ||
    fail "cask binary path or target differs from Fantasma.app and fantasma"
  printf 'Artifact comparison passed for %s\n' "$tag"
)
```

#### Compare a cask manually

Open `Casks/fantasma.rb` at the printed tap commit. Compare its version with
the release tag's version and its expanded URL with the printed asset URL.
Compare its SHA-256 with the printed ZIP digest. Confirm that its app path
inside the ZIP expands to `Fantasma-<VERSION>/Fantasma.app` and that the binary
stanza links `Fantasma.app/Contents/MacOS/Fantasma` in the configured app
directory as `fantasma`. Record the tap commit and a manual comparison pass
only after checking every value.

### Verify a Homebrew install or upgrade

On a supported Apple silicon Mac, use a dedicated test installation. Refresh
Homebrew, locate the tap, and record the host details and checkout revision.
Confirm the checkout's origin and cask match the remote revision and ZIP you
just checked. If the tap advanced, repeat the comparison for the release now
served by the tap before installing. If `brew tap` or `brew update` fails,
resolve the error and rerun the refresh before installing.

```bash
(
  set -euo pipefail
  uname -m
  sw_vers -productVersion
  brew --version
  brew tap andrew-bierman/tap
  brew update
  tap_dir="$(brew --repository andrew-bierman/tap)"
  git -C "$tap_dir" remote get-url origin
  git -C "$tap_dir" rev-parse HEAD
  cat "$tap_dir/Casks/fantasma.rb"
)
```

Expect `arm64` and macOS 14 or later. Choose `install` for a fresh test host
or `upgrade` for a host with an older Fantasma cask. In this Bash block, set
`version` to the verified release, `action` to the chosen command, and
`appdir` to the host's configured Homebrew app directory if it differs from
`/Applications`. For `v0.4.19`, run `+verify-bundle` directly against the bundle
executable and verify the Homebrew CLI symlink separately (symlinked
`+verify-bundle` resolution landed on `main` in [PR #86](https://github.com/andrew-bierman/fantasma/pull/86),
closing [Issue #75](https://github.com/andrew-bierman/fantasma/issues/75)).

```bash
(
  set -euo pipefail
  version=0.4.19
  action=install
  cask=andrew-bierman/tap/fantasma
  appdir=/Applications
  [[ "$(uname -m)" == arm64 ]]

  HOMEBREW_NO_AUTO_UPDATE=1 brew "$action" --cask "$cask"
  info="$(HOMEBREW_NO_AUTO_UPDATE=1 brew info --cask --json=v2 "$cask")"
  jq '.casks[0] | {available: .version, installed}' <<< "$info"
  jq -e --arg version "$version" '.casks[0] | .installed == $version' <<< "$info"

  app="$appdir/Fantasma.app"
  bundle_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' \
    "$app/Contents/Info.plist")"
  printf 'Installed app: %s (%s)\n' "$app" "$bundle_version"
  [[ "$bundle_version" == "$version" ]]

  codesign --verify --deep --strict "$app"
  spctl -a -vv "$app"
  xcrun stapler validate "$app"

  link="$(brew --prefix)/bin/fantasma"
  executable="$app/Contents/MacOS/Fantasma"
  [[ -L "$link" && -x "$link" && "$link" -ef "$executable" ]]
  printf 'Homebrew CLI: %s -> %s\n' "$link" "$(readlink "$link")"
  printf 'CLI on PATH: %s\n' "$(command -v fantasma || true)"
  "$executable" +verify-bundle
  "$link" --help >/dev/null
)
```

Record a different `fantasma` on `PATH` separately. For example, the direct
installer can leave a link in `~/.local/bin`. Mark the tap synced after the
remote cask, public artifact and Homebrew install checks pass for the same
release. [Homebrew command reference](https://docs.brew.sh/Manpage)

### Recover a failed check

| Finding | Read-only recheck and next step |
| --- | --- |
| Exact ZIP missing or download fails | Recheck the tag's asset list and retry the exact public URL. If the asset is missing or defective, save the evidence and escalate to the release owner under the immutable-tag procedure above. |
| A cask stanza cannot be read automatically | Follow the [manual comparison](#compare-a-cask-manually) at the printed tap commit. Record a pass only if all values match. |
| Cask declares an older version | Resolve the tap default branch again. If it is still stale, give the tap maintainer the verified tag, ZIP URL and computed digest. |
| Cask resolves to the wrong URL | Compare the expanded URL with the exact entry in the asset list. Have the tap maintainer correct the cask, then verify the same release again. |
| SHA-256 differs or the listed sidecar fails | Download the exact ZIP and any listed sidecar again. If the ZIP matches the release but the cask pin differs, have the tap maintainer correct the pin. Escalate a release digest or sidecar mismatch to the release owner. |
| ZIP integrity, app path or CLI target differs | Retest the downloaded ZIP and compare its entries with the cask stanzas. Escalate a defective ZIP to the release owner. For a cask path or link-target error, have the tap maintainer correct or revert the faulty cask revision. |
| Homebrew install or upgrade fails | Save the command and error, recheck the refreshed tap revision and public ZIP, and inspect the installed cask, app directory and CLI link. Once the host or cask issue is resolved, refresh and retry with the same published release. |

### Verification receipt

Copy this table for each release. Include the tap revision used for each
comparison and indicate whether it came from the remote default branch, the
refreshed Homebrew checkout or a historical pin.

| Field | Record |
| --- | --- |
| Date and release | UTC date, tag, full commit, tagged `VERSION` and publishing run |
| ZIP | Exact public URL, computed SHA-256 and release digest comparison |
| Sidecar and archive | Sidecar result or absence, ZIP integrity, bundle path and executable check |
| Cask | Tap ref and revision, change PR if applicable, version, URL, digest, app path and CLI target results |
| Homebrew | Architecture, macOS and Homebrew versions, refreshed tap revision, command and result, installed cask and app versions, CLI target and smoke result |
| Handoff | Sync result or pending check and next command |

#### v0.4.19 artifact comparison and Homebrew install

| Field | Result |
| --- | --- |
| Date and release | Published 2026-12-18 UTC (`2026-12-18T01:05:01Z`). Tag `v0.4.19` resolved to `4b2e1c528e82eebdd255b105265afe9a733b304c` with `VERSION` `0.4.19`. [Publishing run](https://github.com/andrew-bierman/fantasma/actions/runs/50197221683) |
| ZIP | `https://github.com/andrew-bierman/fantasma/releases/download/v0.4.19/Fantasma-0.4.19-arm64.zip`. SHA-256 `9919ed425d9b5df95baca2c19618fba8aee2a001fddcf91216196c0d8348d5ed` matched the release asset digest, sidecar, and remote cask pin. |
| Sidecar and archive | `Fantasma-0.4.19-arm64.zip.sha256` published alongside the ZIP. Archive contains `Fantasma-0.4.19/Fantasma.app` with `CFBundleShortVersionString` `0.4.19`. |
| Cask | Version `0.4.19`, expanded URL, SHA-256, app path, and `fantasma` target matched at `andrew-bierman/homebrew-tap` commit `2bd7cc4fe0f4277a5ae05e5924600e73cc38f960`. [Observed remote cask](https://github.com/andrew-bierman/homebrew-tap/blob/2bd7cc4fe0f4277a5ae05e5924600e73cc38f960/Casks/fantasma.rb) |
| Homebrew | Verified on Apple M4 (`arm64`), macOS `27.3` (Build `26C62`), `Homebrew 7.0.21`, tap `2bd7cc4fe0f4277a5ae05e5924600e73cc38f960`. `brew install --cask andrew-bierman/tap/fantasma` installed `0.4.19` at `/Applications/Fantasma.app`; `/opt/homebrew/bin/fantasma -> /Applications/Fantasma.app/Contents/MacOS/Fantasma`; `codesign --verify --deep --strict` OK; `spctl -a -vv` accepted (`Notarized Developer ID`, team `666HGMV2LU`); `xcrun stapler validate` passed; `/Applications/Fantasma.app/Contents/MacOS/Fantasma +verify-bundle` passed (`Ghostty initialized using packaged resources.`). |
| Handoff | Artifact comparison, tap sync, and live Apple silicon Homebrew install verified for `v0.4.19` ([Issue #62](https://github.com/andrew-bierman/fantasma/issues/62)). Symlinked `+verify-bundle` resolution was subsequently fixed on `main` in [PR #86](https://github.com/andrew-bierman/fantasma/pull/86) ([Issue #75](https://github.com/andrew-bierman/fantasma/issues/75)). |

## TestFlight if required

Channel selection and Apple account access are pending Andrew's decision.
If he selects TestFlight, Andrew assigns the archive owner and confirms the
following prerequisites. The repository builds a Swift package and
assembles the Developer ID ZIP with a shell script. It has no checked-in archivable macOS
app project or shared Archive scheme. The ZIP's bundle ID is
`com.andrewbierman.fantasma`, its version and build are both `0.4.19`, and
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
