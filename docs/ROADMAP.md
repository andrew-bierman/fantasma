# Fantasma go-live roadmap

The next milestone is a signed, notarized GitHub ZIP for Apple silicon on
macOS 14 or later. Andrew or the authorized release owner selects the final
candidate and authorizes publishing. Andrew owns the release date and any
TestFlight decision. Follow the [release guide](RELEASING.md) for the package
and device checks.

## Release evidence

GitHub and the worktree were checked on **December 10, 2026 at 14:37 UTC**.

| State | Version and evidence |
| --- | --- |
| Latest published | `v0.4.14` tags `c5ba856ac0dd5ef049e17c1007a1d7d254a75242`. The release contains `Fantasma-0.4.14-arm64.zip` with SHA-256 `0a2eae663281bf77a1ff844ddde9bb39a7a586840d9d649c368920ccfa13fefa`. The Homebrew cask matches that asset and digest. [Release](https://github.com/andrew-bierman/fantasma/releases/tag/v0.4.14) · [Tagged macOS CI](https://github.com/andrew-bierman/fantasma/actions/runs/47177452859) · [Publishing run](https://github.com/andrew-bierman/fantasma/actions/runs/47177472720) · [Cask](https://github.com/andrew-bierman/homebrew-tap/blob/main/Casks/fantasma.rb) |
| Main candidate baseline | `VERSION` is `0.4.17` at `8aaf50f569f440b7f904a987daf3df20c5bb2fe9`. No `v0.4.17` tag exists. macOS CI passed at that SHA, including the installer fixture, build, unit tests and bundle assembly. [Main commit](https://github.com/andrew-bierman/fantasma/commit/8aaf50f569f440b7f904a987daf3df20c5bb2fe9) · [macOS CI](https://github.com/andrew-bierman/fantasma/actions/runs/48456703188) · [Tags](https://github.com/andrew-bierman/fantasma/tags) |
| Signed preflight | The newest successful main preflight is at the `v0.4.14` SHA. Signing, notarization and packaged app verification passed, and the publish job was skipped. The candidate baseline has no release workflow run at its SHA. [Signed preflight](https://github.com/andrew-bierman/fantasma/actions/runs/47773413536) |

The live `v0.4.14` release has no `.zip.sha256` asset. The current
[installer](../install.sh) requires that sidecar and exits before downloading
the ZIP when it is missing. Use the manual signed ZIP procedure for the
published release. Main's [release workflow](../.github/workflows/release.yml)
packages and publishes a ZIP and sidecar together. The in-app updater reads
the GitHub ZIP asset digest separately. [Updater](../Sources/Fantasma/UpdateChecker.swift)

### GitHub work

GitHub showed zero open issues and zero milestones. PR #47 merged the
previous go-live roadmap and release guide on December 7 at
`17bf4a1b8e621f44768538327f0ff99b6a498322`. PR #49 updated both installer
destinations, and PR #52 added sidecar verification and publication.
[Issues](https://github.com/andrew-bierman/fantasma/issues?q=is%3Aissue+is%3Aopen) ·
[Milestones](https://github.com/andrew-bierman/fantasma/milestones) ·
[PR #47](https://github.com/andrew-bierman/fantasma/pull/47) ·
[PR #49](https://github.com/andrew-bierman/fantasma/pull/49) ·
[PR #52](https://github.com/andrew-bierman/fantasma/pull/52)

The sole open PR was Andrew's CLI help and config diagnostics change, #53,
on head `089fb7db221463891a149d47ba673995f8d8acd3`. Its macOS build failed.
The current candidate remains on green main. If Andrew makes the change a
launch requirement, the existing PR owns the fix. Verify its CLI and config
fixtures, green macOS CI and merge before renewing candidate evidence.
[PR #53](https://github.com/andrew-bierman/fantasma/pull/53) ·
[Failing CI](https://github.com/andrew-bierman/fantasma/actions/runs/48543018070)

The feature plans define the [overlay terminal and first launch](plans/2026-11-20-1806-feat-fantasma-overlay-terminal-plan.md),
[Settings and tiled windows](plans/2026-11-20-1912-feat-settings-and-windowed-mode-plan.md),
and [hotkeys, config reload and remembered frame](plans/2026-11-21-0828-feat-hotkey-hot-reload-remember-frame-plan.md)
covered by the device work below.

## Launch blockers

### Publish the roadmap and release guide

The workflow publish stage hands the docs PR to the configured merge
operator. Verify checks at the PR head, record the PR URL and merge SHA,
and check the updated links and blocker anchors on `main`. The merge is
pending in this implementation snapshot. Source bead `ft-i1dmy` tracks the
roadmap update.

### Signed candidate preflight

**Owner** Andrew or the authorized release and signing operator. **Rig bead**
`ft-uf78n`.

Require the roadmap PR URL, its verified merge SHA on `main`, and the merge
receipts for any launch-required fixes before starting preflight. Freeze the
candidate's full main SHA and unused version tag after those merges. Verify
macOS CI at that SHA and run signed preflight with `publish=false`. Record the
ZIP and sidecar names, inner ZIP SHA-256, signature, Gatekeeper, staple and
bundle results, and the skipped publish job. Repeat CI and preflight evidence
if main changes. Coordinate macOS 14 compatibility and fresh launch with the
[fresh-install owner](#fresh-apple-silicon-install-and-first-launch).
[Candidate procedure](RELEASING.md#prepare-and-verify-a-candidate)

### Published distribution verification

**Owner** Andrew or the authorized release owner, with an authorized Apple
silicon operator and the cask maintainer if Homebrew is in scope. **Rig bead**
`ft-5zm7z`.

Wait for signed preflight and release-owner publication authorization. Match
the published tag, exact-SHA green CI and authorized publishing run. Check
the live ZIP against its sidecar, GitHub asset digest and the publishing run's
inner ZIP. Verify the root installer's live asset resolution, install and CLI
on a dedicated Mac. If Homebrew is in scope, record a tested cask install and
the reviewed, merged cask change with its checks and matching digest. Link
same-asset device receipts when available.
[Publish procedure](RELEASING.md#publish-the-github-release)

### Fresh Apple silicon install and first launch

Andrew or an authorized Apple silicon operator owns `ft-v6mn`. Its previous
release-evidence prerequisite `ft-33pw` is closed. For the selected signed
asset, record the tag, SHA, ZIP digest, hardware and macOS version, extracted
package checks, and first launch, CLI, float and tiled results on a clean
profile. Record any fix's merged PR and green CI and retest its signed build.
[Candidate procedure](RELEASING.md#prepare-and-verify-a-candidate)

### Floating terminal Accessibility smoke

Andrew or an authorized Apple silicon operator owns `ft-fa9q`, which waits
for `ft-v6mn`. Run the smoke script with Accessibility permission. Record
`SMOKE OK` or the failing step, along with the candidate SHA, ZIP digest,
macOS version and matched shell marker outputs after hiding and reopening the
floater. Use the corrected signed ZIP, merged fix and green CI for any retest.
[Smoke procedure](RELEASING.md#prepare-and-verify-a-candidate) ·
[Smoke script](../scripts/smoke.sh)

### Upgrade and reconnect

The authorized Mac and SSH operator owns `ft-l38`. Upgrade from the prior
signed version, relaunch, and verify retained settings and reconnect.
Record both versions and the observed result. If a fix is needed, attach
the merged PR and green CI and repeat on the corrected ZIP.
[Bundle recovery PR #42](https://github.com/andrew-bierman/fantasma/pull/42) ·
[Direct updates PR #46](https://github.com/andrew-bierman/fantasma/pull/46)

### Menu and tiled-window shortcuts

The Fantasma macOS maintainer owns `ft-v9t`. Routing-test alignment is tracked
in `ft-3e00`. Test the menu, Settings and tiled-window shortcuts on the
selected signed app. Record the tested shortcuts and macOS version. Link any
merged fix and green CI and repeat the device check on its ZIP.

## Blocker routing

Rig work was rechecked at **2026-12-10T14:42:45Z**. Two distinct new launch
blockers were filed, one below the requested minimum. Both carry
`gasgrid-auto` and sit outside the roadmap implementation convoy.

| New bead | Recorded dependency at filing | Release prerequisite |
| --- | --- | --- |
| `ft-uf78n` | Roadmap implementation `ft-i1dmy` | Andrew or an authorized queue operator must hold dispatch until the roadmap merge SHA is verified on `main` and any launch-required fixes are merged. The source bead can close before these receipts exist. |
| `ft-5zm7z` | `ft-uf78n` | Wait for successful preflight and release-owner authorization. |

The existing `ft-v6mn`, `ft-l38` and `ft-v9t` are open with exhausted
Gas City dispatch attempts. Coordinate directly with the named device owners.
`ft-fa9q` is open, awaits first launch and has no `gasgrid-auto` label.
`ft-3e00` is open with its dispatch marked completed. Those beads retain
their existing scope. The next ZIP and sidecar are expected to restore the
root installer, so the distribution bead owns the live verification. A
separate ZIP-only compatibility change would require an explicit need to
keep the superseded package installable through the latest-release command.
PR #53 remains outside the selected candidate, and TestFlight remains
Andrew's channel decision. [TestFlight handoff](RELEASING.md#testflight-if-required)

## Later work

Revisit numbered link hints and arbitrary named themes when the pinned
Ghostty engine exposes the APIs Fantasma needs.
[Engine limits in the tagged README](https://github.com/andrew-bierman/fantasma/blob/v0.4.14/README.md#status)
