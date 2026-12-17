# Releasing Fantasma

## Current distribution

The signed, notarized GitHub ZIP is the working baseline for Apple silicon
on macOS 14 or later. At **16:31 UTC on December 15, 2026**, GitHub listed
**v0.4.14** as the latest release. The tag and its `VERSION` resolve to
`c5ba856ac0dd5ef049e17c1007a1d7d254a75242` and `0.4.14`.
Andrew confirms the launch candidate, distribution channels and the
calendar date for 08:00 Mountain Time.
[Release](https://github.com/andrew-bierman/fantasma/releases/tag/v0.4.14)

| Evidence | Result |
| --- | --- |
| macOS CI | `build-test` passed the installer regression, Swift build and unit tests, and app assembly at the tagged SHA. [CI run](https://github.com/andrew-bierman/fantasma/actions/runs/47177452859) |
| Publishing | The same SHA passed signing, notarization, Gatekeeper before packaging, and extracted-app signature, staple and bundle checks. The publish job succeeded. [Publishing run](https://github.com/andrew-bierman/fantasma/actions/runs/47177472720) · [Publishing artifact](https://github.com/andrew-bierman/fantasma/actions/runs/47177472720/artifacts/15761937284) |
| ZIP integrity | The downloaded `Fantasma-0.4.14-arm64.zip` passed `unzip -tq`. SHA-256 `0a2eae663281bf77a1ff844ddde9bb39a7a586840d9d649c368920ccfa13fefa` matched the GitHub asset digest and the inner ZIP from the publishing run. The two ZIPs were byte-identical. The release and publishing artifact each contained the ZIP alone. [Exact ZIP](https://github.com/andrew-bierman/fantasma/releases/download/v0.4.14/Fantasma-0.4.14-arm64.zip) |
| Historical preflight | Signing and packaged-app checks passed at the same SHA and the publish job was skipped. Its inner ZIP SHA-256 is `7cffe00e5be4e691e0a799b42109efbb14de61ff735ddc9357060c78ea7363a8`. Use the publishing artifact for comparison with the public ZIP. [Preflight run](https://github.com/andrew-bierman/fantasma/actions/runs/47773413536) · [Preflight artifact](https://github.com/andrew-bierman/fantasma/actions/runs/47773413536/artifacts/16039856177) |
| New candidate | The refreshed `main` at `aeacda44aaffe5b6a014c9f24dcc5881b7d66992` had `VERSION` `0.4.18` and passing macOS CI. The tag and release-dispatch lookups at the snapshot returned no `v0.4.18` tag or release run at that SHA. Andrew or the release owner selects the candidate. Refresh the SHA, CI and preflight if `main` moves, including through the docs PR. [Main CI](https://github.com/andrew-bierman/fantasma/actions/runs/49572441566) |
| Mac and Homebrew | Device integrity, install, launch and behavior are pending operator receipts. The remote Homebrew cask matched the public ZIP. The cask installation receipt is pending if Andrew selects Homebrew. [Mac handoff](#apple-silicon-operator-handoff) · [Homebrew receipt](#v0414-artifact-comparison) |

## Install on Apple silicon

Use macOS 14 or later.

- **Signed ZIP.** Download `Fantasma-<version>-arm64.zip` from Releases.
  Verify the ZIP and extracted app in step 3 of
  [Prepare and verify a candidate](#prepare-and-verify-a-candidate). Move
  `Fantasma.app` to `/Applications` or `~/Applications`, then open it.
  Set `installed_app` to the actual installed path and run the bundled CLI.

  ```bash
  installed_app="/Applications/Fantasma.app"  # Adjust to the installed path.
  "$installed_app/Contents/MacOS/Fantasma" +list-themes
  ```

  Attach the printed theme list to the clean-install receipt.
  [Latest release](https://github.com/andrew-bierman/fantasma/releases/latest)
- **Root installer.** The installer on `main` requires the latest GitHub
  release to provide the signed ZIP and its matching `.zip.sha256` sidecar.
  The v0.4.14 release has only the ZIP. Use the signed ZIP instructions above
  for that release. Once both assets are available, the command below uses
  Bash, Python 3, `curl`, `unzip`, and `shasum` or `sha256sum` to verify the
  archive and install and open the app. The default destination is
  `/Applications` when writable and `~/Applications` otherwise. Add
  `~/.local/bin` to `PATH` for the installed CLI link.
- **Homebrew.** With Homebrew installed, run
  `brew install --cask andrew-bierman/tap/fantasma`. The tap's `0.4.14` cask
  points to the same ZIP and SHA-256 as the v0.4.14 release.
  [Fantasma cask](https://github.com/andrew-bierman/homebrew-tap/blob/main/Casks/fantasma.rb)
- **Source build.** Clone the repo, check out the desired revision, then run
  `scripts/install.sh` from the checkout. Use the Xcode 26 or newer toolchain
  with Swift tools 6.2 and network access for the initial GhosttyKit download.
  The script builds an ad hoc signed app, installs and launches it in
  `~/Applications`, and links the CLI.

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
   `Fantasma-<version>-arm64.zip` and its `.zip.sha256` sidecar. Download both
   files from that same artifact. Record the run URL, full run SHA, and
   artifact name. [Release workflow](../.github/workflows/release.yml)
3. On an authorized Apple silicon Mac, place the candidate ZIP and its
   sidecar, when available, in an empty test directory. In that directory,
   set the candidate version and ZIP filename before checking the checksum.

   ```bash
   version=0.4.14  # Use the candidate's VERSION.
   zip="Fantasma-${version}-arm64.zip"
   ```

   For published v0.4.14, print the digest and compare it with
   [Current distribution](#current-distribution).

   ```bash
   shasum -a 256 "$zip"
   ```

   For a candidate with a sidecar, verify the sidecar and print the digest.

   ```bash
   shasum -a 256 -c "$zip.sha256" && shasum -a 256 "$zip"
   ```

   Expect `OK` when checking a sidecar. Continue only after the computed
   digest matches the published evidence or the candidate's sidecar.
   Record the check output and ZIP digest with the full run SHA. The workflow
   checks Gatekeeper against the signed app before packaging and checks the
   signature, staple and bundle on the extracted app. Run Gatekeeper on the
   extracted app too. Record the command results.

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
   installed path. Capture `SMOKE OK` or the failing step and finish the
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

Andrew names the authorized Mac operator. Start with the
[v0.4.14 public ZIP](https://github.com/andrew-bierman/fantasma/releases/download/v0.4.14/Fantasma-0.4.14-arm64.zip)
unless Andrew selects a replacement and the release owner supplies its
exact SHA, ZIP and matching CI. Use a dedicated Apple silicon test profile
on macOS 14 or later and follow the [GUI smoke runbook](local-gui-smoke.md).

Record the date in UTC, Mac model, architecture and OS, full candidate SHA,
tag or Actions artifact, ZIP URL and computed SHA-256, and installed app
version and absolute path. Attach the observed commands, results and failing
step, if any, to the corresponding Fantasma tracker.

| Tracker and owner | Pending receipt |
| --- | --- |
| `ft-v6mn` · authorized Mac operator | Match the digest, verify the signature, Gatekeeper, staple and bundle after extraction, then record clean install and first launch, CLI output and working float and tiled terminals. |
| `ft-fa9q` · authorized Mac operator after `ft-v6mn` | Record `SMOKE OK` or the failure step, focus and dismiss/reopen results, both shell marker outputs and config/state restoration. Use the candidate procedure above and record the smoke script checkout SHA. |
| `ft-l38` · authorized Mac and SSH test operator | Verify settings retention and reconnect on the signed v0.4.13-to-v0.4.14 upgrade. Record both candidate identities and paths. Include the in-app update and relaunch result when a newer signed build is available. |
| `ft-v9t` · macOS maintainer, with `ft-3e00` for test alignment | Record menu and Cmd+, access from both focus modes, independent Cmd+N and Cmd+T windows, and the preserved terminal session. |
| `ft-5zm7z` · release owner, for a selected replacement | Attach the published sidecar and ZIP comparison, live installer and CLI link result. If Andrew selects Homebrew, include the cask revision and same-version install or upgrade evidence. |

The GitHub Actions receipts cover checks on the runner. Attach the device
result before marking the corresponding operator gate complete.

## Version policy and signing secrets

Every PR that changes code must bump `VERSION` — a GitHub Action enforces it.
Releases are cut only from `main`, and tags are immutable. See the
[signing, notarization, and release dry-run checklist](release-dry-run.md)
when preparing a candidate.

Store these secrets in the `macos-notarization` GitHub environment, restricted
to the `main` branch.

| Secret | Value |
| --- | --- |
| `DEVELOPER_ID_P12_BASE64` | Base64 of the Developer ID Application `.p12` export |
| `DEVELOPER_ID_P12_PASSWORD` | Password for the `.p12` export |
| `APPLE_NOTARY_APPLE_ID` | Apple Account email |
| `APPLE_NOTARY_PASSWORD` | Apple app-specific password for CI |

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
   `v<VERSION>` and assets `Fantasma-<VERSION>-arm64.zip` and
   `Fantasma-<VERSION>-arm64.zip.sha256`.
3. After success, fetch tags and compare
   `git rev-parse "v$version^{commit}"` with the approved full SHA and the
   publish run's SHA. Download the ZIP from the new release and compare its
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
`/tmp/homebrew-tap` exists. It pushes that checkout's configured `origin`
to `main`. `FANTASMA_TAP` controls the reported tap name, so confirm the
actual remote. The script's dry run exits before publication and tap edits.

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

  version=0.4.14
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
`/Applications`. For v0.4.14 and other releases supporting `+verify-bundle`,
run the final command through the verified Homebrew link.

```bash
(
  set -euo pipefail
  version=0.4.14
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

  link="$(brew --prefix)/bin/fantasma"
  executable="$app/Contents/MacOS/Fantasma"
  [[ -L "$link" && -x "$link" && "$link" -ef "$executable" ]]
  printf 'Homebrew CLI: %s -> %s\n' "$link" "$(readlink "$link")"
  printf 'CLI on PATH: %s\n' "$(command -v fantasma || true)"
  "$link" +verify-bundle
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

#### v0.4.14 artifact comparison

| Field | Result |
| --- | --- |
| Date and release | 2026-12-15 UTC. Tag `v0.4.14` resolved to `c5ba856ac0dd5ef049e17c1007a1d7d254a75242` with `VERSION` `0.4.14`. [Publishing run](https://github.com/andrew-bierman/fantasma/actions/runs/47177472720) |
| ZIP | `https://github.com/andrew-bierman/fantasma/releases/download/v0.4.14/Fantasma-0.4.14-arm64.zip`. Downloaded SHA-256 `0a2eae663281bf77a1ff844ddde9bb39a7a586840d9d649c368920ccfa13fefa` matched the release digest, the publishing-run ZIP and the remote cask pin. |
| Sidecar and archive | No sidecar was listed. `unzip -tq` passed. The ZIP contained `Fantasma-0.4.14/Fantasma.app/Contents/Info.plist` and executable `Fantasma-0.4.14/Fantasma.app/Contents/MacOS/Fantasma`. |
| Cask | Version, expanded URL, digest, app path and `fantasma` target matched at observed remote `main` `484f5bfd2a83563e5a5496ba70f874b8aca2fd18`. [Observed remote cask](https://github.com/andrew-bierman/homebrew-tap/blob/484f5bfd2a83563e5a5496ba70f874b8aca2fd18/Casks/fantasma.rb) |
| Homebrew | Pending. The comparison host was x86_64 Linux. On Apple silicon macOS, run `brew update` and verify the served cask, then run `brew install --cask andrew-bierman/tap/fantasma` on a fresh test host or `brew upgrade --cask andrew-bierman/tap/fantasma` for an older installation. Record the installed versions, CLI target and `+verify-bundle` result. |
| Handoff | Artifact comparison passed. Tap sync confirmation is pending the Homebrew install check. |

## TestFlight if required

Channel selection and Apple account access are pending Andrew's decision.
If he selects TestFlight, Andrew assigns the archive owner and confirms the
following prerequisites. The repository builds a Swift package and
assembles the Developer ID ZIP with a shell script. It has no checked-in archivable macOS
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
