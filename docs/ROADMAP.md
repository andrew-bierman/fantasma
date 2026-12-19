# Fantasma roadmap

Fantasma targets Apple silicon with macOS 14 or later. The latest published
signed GitHub release is **v0.4.19** (including `Fantasma-0.4.19-arm64.zip`,
its `.sha256` sidecar, and matching Homebrew cask `0.4.19`), and `VERSION` on
`main` is **0.4.21**.
[Current distribution evidence](RELEASING.md#current-distribution)

## Shipped

| State | What landed | Evidence |
| --- | --- | --- |
| Merged on main (`0.4.21`) | Unit tests for `UpdateInstaller` (`Tests/FantasmaTests/UpdateInstallerTests.swift`). | [Issue #69](https://github.com/andrew-bierman/fantasma/issues/69) · [PR #71](https://github.com/andrew-bierman/fantasma/pull/71) |
| Merged on main (`0.4.20`) | Roadmap refresh for `v0.4.19` / `0.4.20` and removal of stale Beads IDs. | [Issue #68](https://github.com/andrew-bierman/fantasma/issues/68) · [PR #70](https://github.com/andrew-bierman/fantasma/pull/70) |
| Verified on macOS (`v0.4.19`) | Live Homebrew cask `0.4.19` install and `docs/screenshots/float.png` capture verified on Apple M4 macOS `27.3` (`Homebrew 7.0.21`). | [Issue #62](https://github.com/andrew-bierman/fantasma/issues/62) · [Homebrew receipt](RELEASING.md#v0419-artifact-comparison-and-homebrew-install) |
| Merged on main (`0.4.20`) | Live installer E2E (`.github/scripts/test-live-installer.sh`), release asset + `.sha256` verification, and version drift CI checks (`.github/scripts/check-release-drift.py`). | [Issue #63](https://github.com/andrew-bierman/fantasma/issues/63) · [PR #67](https://github.com/andrew-bierman/fantasma/pull/67) |
| Merged on main (`0.4.20`) | Codified QA walkthrough E2E coverage: `scripts/e2e.sh` (`--bundle-only` in CI + Accessibility GUI mode for Mac mini) and `Tests/FantasmaTests/E2EIntegrationTests.swift`. | [Issue #64](https://github.com/andrew-bierman/fantasma/issues/64) · [PR #66](https://github.com/andrew-bierman/fantasma/pull/66) |
| Published in `v0.4.19` | Ghostty-compatible custom `command` support (`command = ...`, `--command` / `-e`, Settings UI, login-shell wrapping) and signed ZIP + `.sha256` release assets. | [Release](https://github.com/andrew-bierman/fantasma/releases/tag/v0.4.19) · [PR #65](https://github.com/andrew-bierman/fantasma/pull/65) |
| Merged before `v0.4.19` | README de-slop, GitHub About metadata, and reference docs split (`docs/configuration.md`, `docs/RELEASING.md`). | [Issue #60](https://github.com/andrew-bierman/fantasma/issues/60) · [PR #61](https://github.com/andrew-bierman/fantasma/pull/61) |
| Published in `v0.4.14` – `v0.4.19` | Native Settings, direct updates, floating and tiled terminals, Ghostty config import, writable `/Applications` install, borderless floater fix, `.sha256` enforcement, CLI help/diagnostics, and release runbooks. | [v0.4.14](https://github.com/andrew-bierman/fantasma/releases/tag/v0.4.14) · [PR #49](https://github.com/andrew-bierman/fantasma/pull/49) · [PR #50](https://github.com/andrew-bierman/fantasma/pull/50) · [PR #51](https://github.com/andrew-bierman/fantasma/pull/51) · [PR #52](https://github.com/andrew-bierman/fantasma/pull/52) · [PR #53](https://github.com/andrew-bierman/fantasma/pull/53) |

`origin/main` at `427023f87b34af69090c72cd71b1a1f83f5e505b` (`VERSION` **0.4.21**)
is covered by macOS CI (`swift build`, `swift test`,
`scripts/e2e.sh --bundle-only`, live installer E2E against `v0.4.19`, and
release drift checks).
[Main baseline](https://github.com/andrew-bierman/fantasma/commit/427023f87b34af69090c72cd71b1a1f83f5e505b) ·
[Commits since v0.4.19](https://github.com/andrew-bierman/fantasma/compare/v0.4.19...427023f87b34af69090c72cd71b1a1f83f5e505b)

## Remaining macOS-only items

Automated CI covers building, unit tests, bundle verification, and live
installer verification against the latest release. Live Homebrew cask `0.4.19`
installation and `docs/screenshots/float.png` capture
([Issue #62](https://github.com/andrew-bierman/fantasma/issues/62)) were
verified on Apple M4 macOS `27.3` (`Homebrew 7.0.21`; see the
[Homebrew receipt](RELEASING.md#v0419-artifact-comparison-and-homebrew-install)),
leaving Mac mini Accessibility GUI E2E (`scripts/e2e.sh`) as the remaining
macOS-only validation item.

### Mac mini Accessibility GUI E2E Flows 2–6 (#64)

**Pending Mac mini execution.** `scripts/e2e.sh` (merged in [PR #66](https://github.com/andrew-bierman/fantasma/pull/66))
codifies the Accessibility-dependent GUI flows from [Issue #64](https://github.com/andrew-bierman/fantasma/issues/64),
which cannot run on `macos-latest` CI runners without Accessibility permission:

- **Flow 2 — Launch and overlay:** single process, menu bar item, global summon hotkey focus within 500 ms, and 10x summon/dismiss window-leak check.
- **Flow 3 — Terminal works:** real PTY output and `LastWorkingDirectory` preservation across hide and re-summon.
- **Flow 4 — Tiled windows, find, zoom:** `+new-window` tiled mode, Find bar (`Cmd+F`), and font zoom (`Cmd+=` / `Cmd+-` / `Cmd+0`) persistence.
- **Flow 5 — Settings and config:** hotkey/theme persistence across relaunch.
- **Flow 6 — Update check:** `Check for Updates…` menu item and non-destructive cancel.
[GUI runbook](local-gui-smoke.md)

## Published distribution verification

Release integrity and live install verification for `v0.4.19` are automated in
CI via [PR #67](https://github.com/andrew-bierman/fantasma/pull/67):

- `.github/workflows/release.yml` verifies `Fantasma-<v>-arm64.zip` and `.sha256` after publishing.
- `.github/scripts/test-live-installer.sh` tests `install.sh` against the latest GitHub release (`codesign`, `spctl`, CLI symlink, `+verify-bundle`).
- `.github/scripts/check-release-drift.py` enforces `.sha256` presence and flags when `VERSION` is more than one patch ahead of the latest release for over 7 days.
[Publish procedure](RELEASING.md#publish-the-github-release) ·
[Signed preflight runbook](release-dry-run.md)

## Later work

- Revisit numbered link hints and arbitrary named themes when the pinned Ghostty engine exposes the required APIs ([Engine limits](configuration.md#known-engine-limits)).

## PR triage ledger

| PR | State | Summary |
| --- | --- | --- |
| [#71](https://github.com/andrew-bierman/fantasma/pull/71) | Merged | Unit tests for `UpdateInstaller` (`Tests/FantasmaTests/UpdateInstallerTests.swift`, closes [#69](https://github.com/andrew-bierman/fantasma/issues/69)). |
| [#70](https://github.com/andrew-bierman/fantasma/pull/70) | Merged | Refresh roadmap for `v0.4.19`/`0.4.20` and remove stale Beads IDs (closes [#68](https://github.com/andrew-bierman/fantasma/issues/68)). |
| [#67](https://github.com/andrew-bierman/fantasma/pull/67) | Merged | Live installer E2E, release asset verification, and version drift CI checks (fixes [#63](https://github.com/andrew-bierman/fantasma/issues/63)). |
| [#66](https://github.com/andrew-bierman/fantasma/pull/66) | Merged | QA walkthrough E2E coverage (`scripts/e2e.sh` + `E2EIntegrationTests.swift`, closes [#64](https://github.com/andrew-bierman/fantasma/issues/64)). |
| [#65](https://github.com/andrew-bierman/fantasma/pull/65) | Merged | Ghostty-compatible custom `command` support and `v0.4.19` release. |
| [#61](https://github.com/andrew-bierman/fantasma/pull/61) | Merged | De-slop README, update GitHub About, and split reference docs (fixes [#60](https://github.com/andrew-bierman/fantasma/issues/60)). |
