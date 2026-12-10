# Fantasma go-live roadmap

The signed GitHub ZIP is the published distribution for Apple silicon on
macOS 14 or later. Andrew or the authorized release owner selects the
go-live candidate and approves any new publish. Andrew owns the launch date
and TestFlight decision. An authorized Mac operator and test session are
still pending. Follow the [release guide](RELEASING.md) for package and
device checks.

## December 10 inventory

The December 10, 2026 inventory checked GitHub at **23:09 UTC** and the
[Fantasma rig at **23:10 UTC**](#rig-snapshot-and-duplicate-decisions).
The duplicate recheck started at **23:11 UTC**. The inspected main commit is
`8aaf50f569f440b7f904a987daf3df20c5bb2fe9`, with `VERSION` set to
`0.4.17` and green macOS CI. GitHub had no open issues or milestones and
two open PRs. The rig snapshot includes open work held by dependencies.
[Main commit](https://github.com/andrew-bierman/fantasma/commit/8aaf50f569f440b7f904a987daf3df20c5bb2fe9) ·
[Main macOS CI](https://github.com/andrew-bierman/fantasma/actions/runs/48456703188) ·
[Open issues](https://github.com/andrew-bierman/fantasma/issues?q=is%3Aissue+is%3Aopen) ·
[Milestones](https://github.com/andrew-bierman/fantasma/milestones) ·
[PR triage ledger](#pr-triage-ledger) · [Blocker routing](#blocker-routing)

The device gates below draw on the [overlay terminal](plans/2026-11-20-1806-feat-fantasma-overlay-terminal-plan.md),
[Settings and windowed mode](plans/2026-11-20-1912-feat-settings-and-windowed-mode-plan.md),
and [hotkey reload and remembered frame](plans/2026-11-21-0828-feat-hotkey-hot-reload-remember-frame-plan.md)
plans.

## Shipped

| Release | What shipped | Evidence |
| --- | --- | --- |
| `v0.4.14` | Native Settings and direct updates, alongside floating and tiled terminals, Ghostty config import, global hotkeys, live reload, and float frame persistence. | [Release](https://github.com/andrew-bierman/fantasma/releases/tag/v0.4.14) · [PR #46](https://github.com/andrew-bierman/fantasma/pull/46) |
| `v0.4.13` | Draggable floating terminal. | [Release](https://github.com/andrew-bierman/fantasma/releases/tag/v0.4.13) · [PR #45](https://github.com/andrew-bierman/fantasma/pull/45) |

### Signed ZIP evidence

The latest published tag, `v0.4.14`, resolves to
`c5ba856ac0dd5ef049e17c1007a1d7d254a75242`. The downloaded arm64 ZIP and
the inner ZIP from its publishing run both hash to
`0a2eae663281bf77a1ff844ddde9bb39a7a586840d9d649c368920ccfa13fefa`,
matching the GitHub asset digest and Homebrew cask. CI and the publishing
run's signing, notarization, staple, and packaged-app checks passed. The
December 7 dry run also passed at this SHA with publishing skipped.
The extracted ZIP still needs a device receipt from an authorized Mac.
[Published ZIP](https://github.com/andrew-bierman/fantasma/releases/download/v0.4.14/Fantasma-0.4.14-arm64.zip) ·
[Tagged macOS CI](https://github.com/andrew-bierman/fantasma/actions/runs/47177452859) ·
[Publishing run](https://github.com/andrew-bierman/fantasma/actions/runs/47177472720) ·
[December 7 preflight](https://github.com/andrew-bierman/fantasma/actions/runs/47773413536) ·
[Homebrew cask](https://github.com/andrew-bierman/homebrew-tap/blob/main/Casks/fantasma.rb)

The published release has one ZIP asset and lacks the `.zip.sha256`
sidecar required by the current root installer. Use the manual ZIP
procedure for `v0.4.14`. Main can publish both assets through the
workflow added in PR #52. There was no `v0.4.17` tag or signed run for
the inspected main SHA. A new ZIP needs an owner-selected, exact-SHA
preflight. [Root installer](../install.sh) ·
[Checksum PR #52](https://github.com/andrew-bierman/fantasma/pull/52)

## Launch blockers

Land the roadmap first and confirm the candidate and supported install
channels. If a new ZIP is selected, complete signed preflight and verify
its published assets before claiming published-candidate device results.
For the existing ZIP, the Mac operator can use the verified manual
download while the release owner resolves the root-installer path.

### Publish the roadmap and release guide

The December 7 roadmap and release guide landed through PR #47. Draft
PR #54 overlaps this refresh. The factory publish owner reconciles the
overlap and hands Andrew or the authorized merge owner one reviewed
roadmap delivery. Record its canonical PR URL, green required checks on
the reviewed head, merge SHA, and a spot check of the roadmap anchors
and agent guidance on `main`.
[PR #47](https://github.com/andrew-bierman/fantasma/pull/47) ·
[Draft PR #54](https://github.com/andrew-bierman/fantasma/pull/54)

### Signed candidate preflight

If Andrew or the authorized release owner selects a new ZIP, use
`ft-uf78n`. Wait for the reviewed roadmap and any launch-required
fixes to land. Record the selected main SHA, unused version, green
exact-SHA macOS CI, and the `publish=false` run. Save the inner ZIP
digest and signing, Gatekeeper, notarization, staple, and bundle results.
Before publication, require an authorized Mac operator's receipt for the
dry-run ZIP, tied to the candidate SHA and ZIP digest, with the install
and launch result, Accessibility smoke result, and matching shell markers.
Repeat preflight on the resulting SHA if main advances.
[Candidate checks](RELEASING.md#prepare-and-verify-a-candidate)

### Published distribution verification

`ft-5zm7z` waits on `ft-uf78n` and explicit publication authorization.
The release owner records the publish run and tag SHA, then compares the
published ZIP to the sidecar, GitHub's asset digest, and the publishing
run's inner ZIP. An authorized Mac operator checks the live root
installer, first launch, and CLI link. If Homebrew is in scope, the cask
maintainer records its reviewed update, matching digest, and a device
install. Link first-launch evidence only when the tested asset matches.
[Publish procedure](RELEASING.md#publish-the-github-release)

### Fresh Apple silicon install and first launch

Andrew or an authorized Mac operator owns `ft-v6mn`. Its release
verification prerequisite `ft-33pw` supplied the historical ZIP
receipt and is closed. For the selected ZIP, record the full SHA, tag,
version, digest, hardware and macOS, and the extracted-app Gatekeeper
and bundle results. Verify a clean-profile install, CLI invocation, and
usable float and tiled terminals.
[Candidate checks](RELEASING.md#prepare-and-verify-a-candidate)

### Floating terminal Accessibility smoke

Once `ft-v6mn` has the first-launch receipt and an authorized Mac operator
has a dedicated Accessibility-enabled session, the queue owner applies
`gasgrid-auto` to the existing `ft-fa9q` tracker and verifies dispatch
eligibility. Record the selected SHA, ZIP digest, installed version, device
and macOS, `SMOKE OK` or the failing step, and both matching shell markers
after Cmd+W and re-summon.
[Smoke procedure](RELEASING.md#prepare-and-verify-a-candidate) ·
[Smoke script](../scripts/smoke.sh)

### Upgrade and reconnect

The Mac and SSH test operator owns `ft-l38`. Use the supported update
path for the signed version pair and record both versions, target SHA
and digest, relaunch, retained settings, and SSH reconnect. Record
in-app **Install and Relaunch** from `v0.4.14` when a newer signed
release becomes available. If a fix is needed, link the merged PR and
green macOS CI, then repeat on its signed ZIP.
[Bundle recovery PR #42](https://github.com/andrew-bierman/fantasma/pull/42) ·
[Direct updates PR #46](https://github.com/andrew-bierman/fantasma/pull/46)

### Menu and tiled-window shortcuts

The macOS maintainer owns `ft-v9t`, with routing-test alignment in
`ft-3e00`. After first launch, verify menu access, Cmd+, and the
documented new-window behavior from both float and tiled focus on the
selected build. Record the shortcuts, SHA, ZIP digest, and macOS.
For a fix, link green CI and the merged PR and repeat the device check
on the resulting ZIP. [Tagged usage instructions](https://github.com/andrew-bierman/fantasma/blob/v0.4.14/README.md)

### Confirm TestFlight if required

Andrew owns the channel decision. If TestFlight enters scope, confirm
the Archive scheme, App Store Connect record, signing, and tester group.
Verify sandbox behavior for terminal execution, Ghostty resources and
updates, and record the processed build and tester installation.
[TestFlight handoff](RELEASING.md#testflight-if-required)

## Blocker routing

Existing beads cover the verified launch gaps. The duplicate recheck
supported **zero new beads**, three below the requested minimum.
`ft-uf78n` and `ft-5zm7z` were already filed by the overlapping
roadmap delivery. The fresh-install, Accessibility, upgrade and
shortcut gates each keep their existing tracker. The remaining owner
decisions are the selected ZIP and supported channels, the Mac operator
and available session, and whether TestFlight is in scope. A distinct
failed check or an approved new channel can change the next inventory.

### Rig snapshot and duplicate decisions

On December 10, 2026 at **23:10:13 UTC**, the rig had 56 open and two
in-progress records. The duplicate recheck at **23:11:35 UTC** returned
the same counts. Some open trackers were held by dependencies.

| Launch gate | December 10 disposition |
| --- | --- |
| Reconciled roadmap | Draft PR #54 overlaps this delivery. Reconcile the two in publication. |
| Signed candidate preflight | Reuse open `ft-uf78n`. Its stored prerequisite `ft-i1dmy` was closed. Wait for reviewed docs, launch-required fixes, and candidate selection. |
| Published distribution and checksum sidecar | Reuse open `ft-5zm7z`, blocked by `ft-uf78n` and pending authorized publication. |
| First launch | Reuse open `ft-v6mn`. Its stored prerequisite `ft-33pw` was closed. Wait for the selected asset and authorized Mac session. |
| Accessibility smoke | Reuse open `ft-fa9q`, blocked by `ft-v6mn` and awaiting an authorized Accessibility-enabled session. It had no `gasgrid-auto` label at capture. |
| Upgrade and reconnect | Reuse open `ft-l38` with an applicable signed version pair and authorized Mac/SSH operator. |
| Menu and tiled shortcuts | Reuse open `ft-v9t` and `ft-3e00` for the product and routing checks. |
| CLI diagnostics and TestFlight | PR #53 already owns diagnostics. Revisit its launch scope or queue TestFlight if Andrew selects them. |

## Later work

Revisit numbered link hints and arbitrary named themes when the pinned
Ghostty engine exposes the APIs Fantasma needs.
[Engine limits in the tagged README](https://github.com/andrew-bierman/fantasma/blob/v0.4.14/README.md#status)

## PR triage ledger

| PR | December 10 disposition |
| --- | --- |
| [#47](https://github.com/andrew-bierman/fantasma/pull/47) | Merged December 7 at `17bf4a1b8e621f44768538327f0ff99b6a498322`. The reviewed head passed the [macOS build and tests](https://github.com/andrew-bierman/fantasma/actions/runs/47799845673) and [version check](https://github.com/andrew-bierman/fantasma/actions/runs/47799845662). |
| [#54](https://github.com/andrew-bierman/fantasma/pull/54) | Overlapping draft, head `d567cecf9b9d538d6db87fe06ea992ae39bb549b`. Its [macOS build and tests](https://github.com/andrew-bierman/fantasma/actions/runs/48605213215) and [version check](https://github.com/andrew-bierman/fantasma/actions/runs/48605213162) passed. Reconcile its docs and filing receipt before publication. |
| [#53](https://github.com/andrew-bierman/fantasma/pull/53) | CLI and config changes propose `0.4.18`. The [macOS check failed](https://github.com/andrew-bierman/fantasma/actions/runs/48543018070) on head `089fb7db221463891a149d47ba673995f8d8acd3`. PR #53 owns any fix if Andrew includes it in the launch slice. |
