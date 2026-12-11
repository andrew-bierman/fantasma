# Fantasma go-live roadmap

On December 11, 2026 at **05:26 UTC**, GitHub reported main at
`4b10c0a70144516103ecda6da765528e78bbb6d8` with source `VERSION` **0.4.17**.
The Fantasma rig was checked at **05:26–05:27 UTC**. The working launch
candidate is the published **v0.4.14** ZIP for Apple silicon on macOS 14 or
later. Andrew owns any replacement candidate, TestFlight scope, and the
calendar date for the 08:00 Mountain Time target.
[Main baseline](https://github.com/andrew-bierman/fantasma/commit/4b10c0a70144516103ecda6da765528e78bbb6d8)

## Shipped

| Release | What shipped | Evidence |
| --- | --- | --- |
| `v0.4.14` | Native Settings and direct updates. Includes float and tiled terminals, Ghostty config import, the global hotkey, live reload, and float frame persistence. | [Release](https://github.com/andrew-bierman/fantasma/releases/tag/v0.4.14) · [PR #46](https://github.com/andrew-bierman/fantasma/pull/46) · [Tagged README](https://github.com/andrew-bierman/fantasma/blob/v0.4.14/README.md#status) |
| `v0.4.13` | Draggable floating terminal. Use this signed version as the upgrade source for a v0.4.14 receipt. | [Release](https://github.com/andrew-bierman/fantasma/releases/tag/v0.4.13) · [PR #45](https://github.com/andrew-bierman/fantasma/pull/45) |

The v0.4.14 tag resolves to `c5ba856ac0dd5ef049e17c1007a1d7d254a75242`.
The downloaded `Fantasma-0.4.14-arm64.zip` has SHA-256
`0a2eae663281bf77a1ff844ddde9bb39a7a586840d9d649c368920ccfa13fefa`,
matching the GitHub asset digest and the Homebrew cask. The tagged macOS CI
passed installer regression, Swift build and tests, and app assembly. The
publishing run passed signing, notarization, and extracted bundle
verification. The signed dry run also passed at the tagged SHA.
[Tagged CI](https://github.com/andrew-bierman/fantasma/actions/runs/47177452859) ·
[Publishing run](https://github.com/andrew-bierman/fantasma/actions/runs/47177472720) ·
[Preflight run](https://github.com/andrew-bierman/fantasma/actions/runs/47773413536)

Seven commits follow the tag on main. They include the original roadmap and
release guide, writable `/Applications` support, the borderless floater move
fix, signed preflight, installer checksum enforcement, and the Homebrew
runbook. Main CI is green at the observed SHA. A newer signed release and
companion checksum for the latest ZIP were absent at the snapshot. Follow the
[release guide](RELEASING.md#install-on-apple-silicon) for manual installation.
[Commits since v0.4.14](https://github.com/andrew-bierman/fantasma/compare/v0.4.14...4b10c0a70144516103ecda6da765528e78bbb6d8) ·
[Main CI](https://github.com/andrew-bierman/fantasma/actions/runs/48710507294)

## Launch blockers

The published ZIP can proceed through device verification independently of
the decision to sign a replacement. Each device receipt records the Apple
silicon model, macOS version, tested SHA, app version, ZIP SHA-256, installed
path when relevant, and the result or failing step.

### Fresh Apple silicon install and first launch

Andrew or an authorized Mac operator owns `ft-v6mn`. Its packaging
predecessor `ft-33pw` is closed and supplies the signed ZIP evidence. On a
clean profile, match the digest, verify the extracted app signature,
Gatekeeper, staple and bundle, then install the ZIP, launch the app and
exercise the CLI plus float and tiled terminals. Attach the command results
and first-launch receipt to `ft-v6mn`.
[Published ZIP](https://github.com/andrew-bierman/fantasma/releases/download/v0.4.14/Fantasma-0.4.14-arm64.zip) ·
[Candidate checks](RELEASING.md#prepare-and-verify-a-candidate)

### Floating terminal Accessibility smoke

Andrew or an authorized Mac operator owns `ft-fa9q`, which depends on the
verified install on `ft-v6mn`. Run the smoke script with the installed app in
a dedicated Accessibility-enabled session. Verify focus loss, reopen, and
Cmd+W dismissal while Fantasma stays running. Run the release guide's
shell-local marker check through a hide and re-summon. Attach `SMOKE OK` or
the failure step and both marker outputs. If a fix is required, link the
merged PR and green macOS CI and repeat on its signed ZIP.
[Smoke procedure](RELEASING.md#prepare-and-verify-a-candidate) ·
[Smoke script](../scripts/smoke.sh)

### Upgrade and reconnect

An authorized Mac and SSH test operator owns `ft-l38`. Start with signed
v0.4.13 and a saved profile and test connection. Replace the app with the
signed v0.4.14 ZIP, relaunch, and verify preserved settings and reconnect.
Record both candidate identities and the install path. Exercise v0.4.14's
in-app install and relaunch when a newer signed build is available. If an update
fails or loses state, link the fix PR and green macOS CI and repeat on the
corrected signed ZIP.
[Bundle recovery PR #42](https://github.com/andrew-bierman/fantasma/pull/42) ·
[Direct updates PR #46](https://github.com/andrew-bierman/fantasma/pull/46)

### Menu and tiled-window shortcuts

The macOS maintainer owns `ft-v9t`, with routing-test alignment tracked in
`ft-3e00`. Check menu access and Cmd+, from overlay and tiled focus. Verify
Cmd+N and Cmd+T create independent tiled windows and preserve the existing
terminal session. Record the tested shortcuts and Mac result. For a fix,
link the routing tests, merged PR and green macOS CI and repeat against the
resulting signed ZIP.
[Tagged usage instructions](https://github.com/andrew-bierman/fantasma/blob/v0.4.14/README.md) ·
[Tagged CI](https://github.com/andrew-bierman/fantasma/actions/runs/47177452859)

### Publish the roadmap and release guide

Andrew or the authorized merge owner reconciles the overlapping drafts in
the [PR triage ledger](#pr-triage-ledger) into one reviewed update. PR #47
merged the original guide and roadmap. Check the configured rules and green
macOS and version-bump checks for the final refresh PR head. After the
authorized merge, verify both files and the blocker anchors on remote
`main` and record the PR URL and merge SHA for the Fantasma queue operator.
[PR #47](https://github.com/andrew-bierman/fantasma/pull/47)

### Preflight a new release if selected

Andrew or the authorized release owner chooses whether a replacement ZIP
is needed. If selected, use the existing signed preflight and distribution
trackers below. Record the owner's decision before dispatch.

### Signed candidate preflight

The authorized release operator owns `ft-uf78n`. Its documentation
predecessor `ft-i1dmy` is closed, and the tracker also requires a roadmap
merge receipt and any launch-required fixes on main. Select an unused
version, bind green macOS CI and `publish=false` to the exact SHA, and
record the inner ZIP and sidecar digest, signing and extracted bundle
checks, plus device evidence for the selected candidate. Repeat candidate
verification if main moves.
[Candidate procedure](RELEASING.md#prepare-and-verify-a-candidate) ·
[Signed preflight runbook](release-dry-run.md)

### Published distribution verification

The authorized release owner owns `ft-5zm7z`, which depends on
`ft-uf78n` and release authorization. The current main installer expects
`Fantasma-<version>-arm64.zip.sha256`, which the live v0.4.14 release lacks.
A replacement release must publish the ZIP and sidecar. Compare both with
the publishing run, then verify installation, first launch, and the CLI
link on an authorized Mac. If Homebrew is in scope, verify the tap commit,
ZIP digest and cask install receipt.
[Publish procedure](RELEASING.md#publish-the-github-release) ·
[Homebrew verification](RELEASING.md#homebrew-release-and-verification)

### Confirm TestFlight if required

Andrew owns the channel decision. If selected, confirm archive and App
Store Connect prerequisites, sandbox compatibility, signing, and tester
access. Record the processed build and a successful tester installation.
[TestFlight handoff](RELEASING.md#testflight-if-required)

## Blocker routing

The December 11 reconciliation found **zero new distinct blockers**, three
below the requested minimum. The four device gates already have trackers,
and `ft-uf78n` and `ft-5zm7z` cover conditional replacement signing and
distribution. The docs refresh runs through the publication handoff.
After the merge, the authorized Fantasma operator rechecks active work,
records reused IDs and dependency state, and reports the verified count.
An authorized Mac is needed for `ft-v6mn`, and `ft-fa9q` waits on its
same-candidate install receipt.

## Later work

Revisit numbered link hints and arbitrary named themes when the pinned
Ghostty engine exposes the required APIs.
[Engine limits in the tagged README](https://github.com/andrew-bierman/fantasma/blob/v0.4.14/README.md#status)

## PR triage ledger

The December 11 GitHub snapshot found zero open issues, zero open milestones,
and three open PRs. PR #47 merged at
`17bf4a1b8e621f44768538327f0ff99b6a498322`.
[Open issues](https://github.com/andrew-bierman/fantasma/issues?q=is%3Aissue+is%3Aopen) ·
[Open milestones](https://github.com/andrew-bierman/fantasma/milestones) ·
[Open PRs](https://github.com/andrew-bierman/fantasma/pulls?q=is%3Apr+is%3Aopen)

| PR | Observed state | Disposition for this slice |
| --- | --- | --- |
| [#53](https://github.com/andrew-bierman/fantasma/pull/53) | Open, macOS build-test failed | CLI/config work is outside the current signed ZIP gate unless Andrew makes it a prerequisite. |
| [#54](https://github.com/andrew-bierman/fantasma/pull/54) | Draft, checks green on the observed head, merge conflicts | Reconcile its installer and release-guide coverage and reuse its existing preflight/distribution trackers. |
| [#55](https://github.com/andrew-bierman/fantasma/pull/55) | Draft, checks green on the observed head | Use as the publication reconciliation point for the overlapping roadmap. Verify checks again on the final head. |
