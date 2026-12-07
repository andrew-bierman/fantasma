# Fantasma go-live roadmap

The December 7, 2026 inventory captured GitHub at **07:23 UTC** and the
Fantasma rig at **07:24 UTC**. The baseline is main commit
`c5ba856ac0dd5ef049e17c1007a1d7d254a75242`, also the commit tagged
`v0.4.14`. The verified distribution channel is the signed GitHub ZIP for
Apple silicon on macOS 14 or later. Andrew owns the TestFlight decision and
the calendar date for the stated 08:00 Mountain Time target.
[Baseline commit](https://github.com/andrew-bierman/fantasma/commit/c5ba856ac0dd5ef049e17c1007a1d7d254a75242)

See the [PR triage ledger](#pr-triage-ledger) for the open PR snapshot and
the [release guide](RELEASING.md) for install and verification.

## Shipped

| Release | What shipped | Evidence |
| --- | --- | --- |
| `v0.4.14` | Native Settings and direct updates. This version also includes floating and tiled terminals, Ghostty config import, a global hotkey, live config reload, and float frame persistence. | [Release](https://github.com/andrew-bierman/fantasma/releases/tag/v0.4.14) · [PR #46](https://github.com/andrew-bierman/fantasma/pull/46) · [Tagged README](https://github.com/andrew-bierman/fantasma/blob/v0.4.14/README.md#status) |
| `v0.4.13` | Draggable floating terminal. | [Release](https://github.com/andrew-bierman/fantasma/releases/tag/v0.4.13) · [PR #45](https://github.com/andrew-bierman/fantasma/pull/45) |

At the snapshot, `v0.4.14..origin/main` contained zero commits. The
published ZIP matched the publishing run's inner archive and the Homebrew
cask checksum. macOS CI and the signing, notarization, staple, and bundle
checks passed at the tagged SHA. A fresh `publish=false` run also passed
at that SHA. [macOS CI](https://github.com/andrew-bierman/fantasma/actions/runs/47177452859) ·
[Publishing run](https://github.com/andrew-bierman/fantasma/actions/runs/47177472720) ·
[Preflight run](https://github.com/andrew-bierman/fantasma/actions/runs/47773413536)

## Launch blockers

### Fresh Apple silicon install and first launch

**Owner:** Andrew or an authorized Apple silicon operator, rig bead
`ft-v6mn`. The signed package has passed CI. The launch decision still needs
a device receipt for the extracted ZIP and the supported install path.

Match the ZIP to the published digest, run Gatekeeper on the extracted
app, and install and launch it from a clean profile. Exercise the CLI and a
terminal in both float and tiled modes. Attach the tested macOS version,
app version, tag, asset digest, and results to `ft-v6mn`. If the bead's
release ZIP dependency is still open, reconcile it against the publishing
run and verified ZIP before the device run.
[Published ZIP](https://github.com/andrew-bierman/fantasma/releases/download/v0.4.14/Fantasma-0.4.14-arm64.zip) ·
[Candidate checks](RELEASING.md#prepare-and-verify-a-candidate)

### Floating terminal Accessibility smoke

**Owner:** Andrew or an authorized Mac operator, rig bead `ft-fa9q`. The
signed build still needs a dedicated Accessibility run for focus loss,
reopen behavior, and Cmd+W dismissal while Fantasma stays running. Run
the script after `ft-v6mn` records the first-launch receipt, using the
installed app in a dedicated test session. After the script finishes,
execute the release guide’s shell-local marker commands in the floater
before hiding it and after re-summoning it. The printed marker must match.

On `ft-fa9q`, record the tested release SHA, ZIP digest, installed version,
macOS and hardware, the `SMOKE OK` output or failing step, and both marker
outputs or the continuity failure. If a product fix is needed, link its
merged PR and green macOS CI, then repeat on the corrected signed ZIP.
[Smoke procedure](RELEASING.md#prepare-and-verify-a-candidate) ·
[Smoke script](../scripts/smoke.sh)

### Upgrade and reconnect

**Owner:** Authorized Mac and SSH test operator, rig bead `ft-l38`. A
failed in-app update, lost settings, or failed reconnect would affect
existing installations. Upgrade from the prior signed version, relaunch,
and verify retained settings and reconnect. Record both versions, the
checks, and the result on the bead. If a repair is needed, attach the
merged PR and green macOS CI and repeat on the corrected ZIP.
[Bundle recovery PR #42](https://github.com/andrew-bierman/fantasma/pull/42) ·
[Direct updates PR #46](https://github.com/andrew-bierman/fantasma/pull/46)

### Menu and tiled-window shortcuts

**Owner:** Fantasma macOS maintainer, rig bead `ft-v9t`, with routing-test
alignment tracked in `ft-3e00`. Verify that the documented menu, Settings,
and tiled-window shortcuts work on the signed build. Record the tested
shortcuts and macOS version. For any failure, link the merged fix and green
macOS CI and repeat the device check on the resulting ZIP.
[Tagged usage instructions](https://github.com/andrew-bierman/fantasma/blob/v0.4.14/README.md) ·
[macOS CI](https://github.com/andrew-bierman/fantasma/actions/runs/47177452859)

### Publish the roadmap and release guide

**Owner:** Andrew or the explicitly authorized merge owner. Go-live needs
the roadmap and release procedure at stable paths on `main`. Verify the
required checks on the exact docs PR head, merge through the authorized
path, and check both documents and the blocker anchors on `main`. Record
the PR URL, checks and resulting SHA on dispatch source bead `ft-ngrw`.
PR #47 already proposes a roadmap and agent guidance. The publish handoff
must reconcile that PR with this roadmap, the release guide, and the
verification checklist before merge. [PR #47](https://github.com/andrew-bierman/fantasma/pull/47)

### Preflight a new release if selected

**Owner:** Andrew or the authorized release owner. A docs merge advances
`main`, and `v0.4.14` is already published. If go-live includes a new ZIP,
select a candidate with an unused version, rebind the evidence to its full
SHA, and verify its macOS CI, `publish=false` run, and device checks before
live dispatch. Record the new run and inner ZIP digest before dispatch, then
verify the published tag, checksum and install result.
[Publish procedure](RELEASING.md#publish-the-github-release)

### Confirm TestFlight if required

**Owner:** Andrew. If TestFlight is part of go-live, confirm the archive
scheme, App Store Connect app record, signing, and tester group. Verify
sandbox compatibility for terminal execution, Ghostty resources, and
updates. Record the processed version and build, tester assignment, and
a successful tester installation.
[TestFlight handoff](RELEASING.md#testflight-if-required)

## Blocker routing

The current evidence supports one new bead, `ft-fa9q`, two below the
requested minimum. Existing beads cover fresh install, upgrade and
reconnect, shortcut behavior, and shortcut test alignment. The docs PR
tracks the merge, and a new release or TestFlight needs its own track
only if Andrew selects that path.

After merge, Andrew or the authorized merge owner verifies the
[smoke anchor](#floating-terminal-accessibility-smoke) on `main`.
Apply `gasgrid-auto` to `ft-fa9q` after `ft-v6mn` is complete and
an authorized Mac operator is available. Record device results on the
respective beads.

## Later work

Revisit numbered link hints and arbitrary named themes when the pinned
Ghostty engine exposes the APIs Fantasma needs.
[Engine limits in the tagged README](https://github.com/andrew-bierman/fantasma/blob/v0.4.14/README.md#status)

## PR triage ledger

December 7, 2026 at 07:23:05 UTC. The open PR snapshot and the independent
REST recheck both returned **zero open PRs**. The ledger had zero
dispositions, so no fixes, merges, closures, or blocker comments were due.
PR #46 had already merged at the baseline SHA. The inventory also found
zero open GitHub issues and milestones.
[Open PRs](https://github.com/andrew-bierman/fantasma/pulls?q=is%3Apr+is%3Aopen) ·
[PR #46](https://github.com/andrew-bierman/fantasma/pull/46) ·
[Open issues](https://github.com/andrew-bierman/fantasma/issues?q=is%3Aissue+is%3Aopen)

PR #47 opened at 07:33 UTC after the snapshot. The 08:46 UTC review
recheck found it open and ready for review on head
`3d937165089ac06b576b6b0e065c0e5d18931fd7`. macOS CI and the version-bump
check passed on that head. The PR contains a roadmap and agent guidance,
and its proposed launch list already covers release references, signing,
Homebrew, the smoke runbook, CLI documentation, and installer integrity.

**Disposition.** Keep the PR open for the publication owner to reconcile
the two roadmap and guidance files, include the release guide and README
link, and verify required checks on the resulting head. Record the final
PR disposition and its receipt after reconciliation.
[PR #47](https://github.com/andrew-bierman/fantasma/pull/47) ·
[macOS CI](https://github.com/andrew-bierman/fantasma/actions/runs/47772766805) ·
[Version-bump check](https://github.com/andrew-bierman/fantasma/actions/runs/47772766820)
