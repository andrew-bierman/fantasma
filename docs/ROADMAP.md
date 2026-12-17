# Fantasma go-live roadmap

The working launch candidate is the signed GitHub ZIP for **v0.4.14** on
Apple silicon with macOS 14 or later. Andrew owns candidate and channel
selection, the calendar date for the 08:00 Mountain Time target, and Mac
operator assignment. Go-live still needs device receipts for the selected
ZIP. [Current distribution evidence](RELEASING.md#current-distribution)

## Shipped

| State | What landed | Evidence |
| --- | --- | --- |
| Published in v0.4.14 | Native Settings and direct updates, with floating and tiled terminals, Ghostty config import, a global hotkey, live reload and floating window frame persistence. | [Release](https://github.com/andrew-bierman/fantasma/releases/tag/v0.4.14) · [PR #46](https://github.com/andrew-bierman/fantasma/pull/46) · [Tagged README](https://github.com/andrew-bierman/fantasma/blob/v0.4.14/README.md#status) |
| Published in v0.4.13 | Draggable floating terminal. This signed ZIP is the upgrade starting point for a v0.4.14 device receipt. | [Release](https://github.com/andrew-bierman/fantasma/releases/tag/v0.4.13) · [PR #45](https://github.com/andrew-bierman/fantasma/pull/45) |
| Merged after v0.4.14 | Writable `/Applications` install, borderless floater correction, signed release preflight and checksum enforcement. These changes await a new signed release. | [Install #49](https://github.com/andrew-bierman/fantasma/pull/49) · [Floater #50](https://github.com/andrew-bierman/fantasma/pull/50) · [Preflight #51](https://github.com/andrew-bierman/fantasma/pull/51) · [Checksum #52](https://github.com/andrew-bierman/fantasma/pull/52) |
| Merged after v0.4.14 | CLI help and config diagnostics, plus the roadmap, Homebrew verification and local GUI smoke guidance. | [CLI #53](https://github.com/andrew-bierman/fantasma/pull/53) · [Roadmap #47](https://github.com/andrew-bierman/fantasma/pull/47) · [Homebrew #56](https://github.com/andrew-bierman/fantasma/pull/56) · [Evidence #57](https://github.com/andrew-bierman/fantasma/pull/57) · [GUI #58](https://github.com/andrew-bierman/fantasma/pull/58) |

The December 15, 2026 fetch at **16:31:05 UTC** resolved `origin/main` to
`aeacda44aaffe5b6a014c9f24dcc5881b7d66992` with `VERSION` **0.4.18**.
The macOS `build-test` job passed the installer regression, Swift build and
unit tests, and app assembly at that SHA. The remote tag lookup returned no
`v0.4.18`, and the Actions inventory returned no release dispatch at that SHA.
[Main baseline](https://github.com/andrew-bierman/fantasma/commit/aeacda44aaffe5b6a014c9f24dcc5881b7d66992) ·
[Main CI](https://github.com/andrew-bierman/fantasma/actions/runs/49572441566) ·
[Commits since v0.4.14](https://github.com/andrew-bierman/fantasma/compare/v0.4.14...aeacda44aaffe5b6a014c9f24dcc5881b7d66992)

The v0.4.14 tag resolves to `c5ba856ac0dd5ef049e17c1007a1d7d254a75242`.
The downloaded `Fantasma-0.4.14-arm64.zip` passed archive integrity and
matched the GitHub asset digest and publishing-run ZIP. The public release
has one asset and the installer on `main` requires a checksum sidecar. Use the
manual ZIP path for v0.4.14. The [release guide](RELEASING.md#current-distribution)
records the digest, publishing and preflight evidence, and Mac handoff.

## Launch blockers

Start the v0.4.14 device checks with the verified public ZIP. Check
Accessibility after the same-candidate install receipt. Upgrade and shortcut
checks can proceed independently when the operators have the signed ZIP and
test setup. A replacement candidate requires fresh checks at its own SHA and
digest. Record each result in the named tracker.

### Fresh Apple silicon install and first launch

**Pending.** Andrew assigns an authorized Apple silicon Mac operator for
`ft-v6mn`. Its dependency `ft-33pw` is closed with the release-path evidence.
On a clean profile, compare the ZIP digest, verify the extracted app signature,
Gatekeeper, staple and bundle, then install and launch the app. Exercise
the bundled CLI and usable floating and tiled terminals. Attach the command
results, Mac model and macOS version, app version and path, candidate SHA and
ZIP digest to `ft-v6mn`.
[Published ZIP](https://github.com/andrew-bierman/fantasma/releases/download/v0.4.14/Fantasma-0.4.14-arm64.zip) ·
[Mac operator handoff](RELEASING.md#apple-silicon-operator-handoff)

### Floating terminal Accessibility smoke

**Pending.** Andrew or the authorized Mac operator owns `ft-fa9q`, which
depends on `ft-v6mn`. In a dedicated Accessibility-enabled session, verify
focus, reopen and Cmd+W dismissal while Fantasma stays running. Capture
`SMOKE OK` or the failing step, both shell marker outputs through hide and
re-summon, and config and state restoration. If a fix is required, link
the merged PR and green macOS CI and repeat on the corrected signed ZIP.
[Smoke procedure](RELEASING.md#prepare-and-verify-a-candidate) ·
[GUI runbook](local-gui-smoke.md#smoke-receipt)

### Upgrade and reconnect

**Pending.** Andrew assigns an authorized Mac and SSH test operator for
`ft-l38`. Start with signed v0.4.13, a saved profile and a test connection.
Replace the app with the signed v0.4.14 ZIP, relaunch, and verify retained
settings and reconnect. Record both versions, commit SHAs, ZIP digests and
install paths. Exercise the in-app install and relaunch when a newer signed
build is available. If a fix is required, link the merged PR and green
macOS CI and repeat on the corrected signed ZIP.
[Bundle recovery PR #42](https://github.com/andrew-bierman/fantasma/pull/42) ·
[Direct updates PR #46](https://github.com/andrew-bierman/fantasma/pull/46)

### Menu and tiled-window shortcuts

**Pending.** The macOS maintainer owns `ft-v9t`. Routing-test alignment is
tracked in `ft-3e00`. On the selected ZIP, check menu access and Cmd+, from
floating and tiled focus. Verify Cmd+N and Cmd+T create independent tiled
windows and preserve the existing terminal session. Attach the Mac result.
If a fix is required, link the routing tests, merged PR and green macOS CI,
then repeat the checks on its signed ZIP.
[Tagged usage instructions](https://github.com/andrew-bierman/fantasma/blob/v0.4.14/README.md) ·
[Tagged CI](https://github.com/andrew-bierman/fantasma/actions/runs/47177452859)

### Publish the roadmap and release guide

**Pending.** The publisher hands the focused docs and `AGENTS.md` PR to the
authorized merge owner, identified as `run-operator` on source request `ft-ngrw`.
Record the PR URL, draft or ready state, exact head SHA and current review and
check results. Recheck branch rules and verify macOS `build-test` and
`enforce-bump` for the final head before merge. The receipt owner refreshes
`origin/main` after merge, checks both documents and their cross-links, and
comments on `ft-ngrw` with the PR URL, merged SHA and guidance PR state.
[Previous roadmap reconciliation #57](https://github.com/andrew-bierman/fantasma/pull/57)

### Preflight a new release if selected

**Decision pending.** Andrew confirms whether to keep v0.4.14 or authorize
a new signed candidate. A replacement follows the preflight and
distribution gates below. Andrew also confirms Homebrew and TestFlight
scope before the operators schedule those checks.

### Signed candidate preflight

**Conditional.** Andrew or the authorized release operator owns `ft-uf78n`.
Its documentation predecessor `ft-i1dmy` is closed. After the roadmap
refresh and any required fixes merge, confirm remote `main`, an unused
version and green macOS CI at the proposed SHA. Run `publish=false`, compare
the inner ZIP and sidecar, and attach the signing, staple, Gatekeeper and
bundle evidence. Coordinate the same-candidate install and device checks
with the operator for `ft-v6mn`. Refresh the evidence if `main` advances.
[Candidate procedure](RELEASING.md#prepare-and-verify-a-candidate) ·
[Signed preflight runbook](release-dry-run.md)

### Published distribution verification

**Conditional.** The authorized release owner owns `ft-5zm7z`. It waits on
`ft-uf78n` and release authorization. Publish the ZIP and checksum sidecar
for an approved replacement. Compare the tag, publishing SHA, ZIP, GitHub
digest and sidecar. Attach the live installer, first launch and CLI link
receipt from an authorized Mac. If Homebrew is selected, verify the tap
revision and attach a same-version cask install or upgrade receipt.
[Publish procedure](RELEASING.md#publish-the-github-release) ·
[Homebrew procedure](RELEASING.md#homebrew-release-and-verification)

### Confirm TestFlight if required

**Decision pending.** Andrew selects the channel and names the account and
archive owner. If selected, confirm the app target and signing, sandbox and
App Store Connect prerequisites. Completion requires the processed build,
tester assignment and successful tester install and launch.
[TestFlight handoff](RELEASING.md#testflight-if-required)

## Blocker routing

The Fantasma rig review on December 15, 2026 at **16:31–16:33 UTC** found
**zero new eligible blockers**, three below the requested minimum. Source
request `ft-ngrw` is open and its prior queue `ft-07lc` and release-path
check `ft-33pw` are closed. The four device gates, shortcut test alignment
and the two conditional release gates already have the trackers above.
The Mac and Apple account actions need authorized operators. Andrew confirms
the shortfall, assigns the operators and decides whether to resume the
existing preflight and distribution work. Keep any fix identified by a failed
device check in its own work item. Inspect the referenced records with
`gc bd show <bead-id> --json`.

## Later work

Revisit numbered link hints and arbitrary named themes when the pinned
Ghostty engine exposes the required APIs.
[Engine limits in the tagged README](https://github.com/andrew-bierman/fantasma/blob/v0.4.14/README.md#status)

## PR triage ledger

Successful GitHub queries on December 15, 2026 found **zero open issues**
and **zero open milestones** at 16:31 UTC. The open PR query returned
**zero** at 16:31:22 UTC and again at 16:35:38 UTC. No open PR needed
review, a merge route or a blocker comment at that snapshot.
[Open issues](https://github.com/andrew-bierman/fantasma/issues?q=is%3Aissue+is%3Aopen) ·
[Milestones](https://github.com/andrew-bierman/fantasma/milestones) ·
[Open PRs](https://github.com/andrew-bierman/fantasma/pulls?q=is%3Apr+is%3Aopen)

| PR | Final head | Disposition and receipt |
| --- | --- | --- |
| [#53](https://github.com/andrew-bierman/fantasma/pull/53) | `a63112f932cbb8240f1dd3c97fe3b38bc587ee74` | Merged to `81963529f1b7fb1840f25db36ff1d1f2ca241fc1` at 06:48 UTC. [Passing macOS CI](https://github.com/andrew-bierman/fantasma/actions/runs/49481454142) |
| [#54](https://github.com/andrew-bierman/fantasma/pull/54) | `d567cecf9b9d538d6db87fe06ea992ae39bb549b` | Andrew closed at 15:17 UTC after coverage landed in #57. [Closure comment](https://github.com/andrew-bierman/fantasma/pull/54#issuecomment-7739775256) |
| [#55](https://github.com/andrew-bierman/fantasma/pull/55) | `dd773012194ff5b49cb4030108e2bb2b0d7c90ae` | Andrew closed at 15:17 UTC after coverage landed in #57. [Closure comment](https://github.com/andrew-bierman/fantasma/pull/55#issuecomment-7739776918) |
| [#57](https://github.com/andrew-bierman/fantasma/pull/57) | `8751bee756cb055ed8298b69c4672cde4b755073` | Merged to the refreshed baseline at 15:10 UTC. [Passing macOS CI](https://github.com/andrew-bierman/fantasma/actions/runs/48729901720) |
