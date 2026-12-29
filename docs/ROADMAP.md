# Fantasma roadmap

Fantasma targets Apple silicon with macOS 14 or later. The latest published
signed GitHub release is **v0.4.32** (including `Fantasma-0.4.32-arm64.zip`,
its `.sha256` sidecar, and matching Homebrew cask `0.4.32`). `VERSION` on
`main` stays `0.0.0`; each merge tags the next version.
[Current distribution evidence](RELEASING.md#current-distribution)

## Shipped

| State | What landed | Evidence |
| --- | --- | --- |
| Merged on main (`v0.5.1`) | Preserve keyboard focus after a cancelled quit, match shortcuts under the Command keyboard layout (including Dvorak – QWERTY ⌘), and cover both in the hosted Mac walkthrough. | [PR #111](https://github.com/andrew-bierman/fantasma/pull/111) |
| Merged on main (`v0.5.0`) | Hosted macOS GUI walkthrough on every pull request (`gui-e2e`), all 485 bundled themes usable and pickable in Settings, zsh integration, running commands survive hiding the float, finish notices, View and Shell menus, and `fantasmasay` newline normalization. | [PR #105](https://github.com/andrew-bierman/fantasma/pull/105) · [PR #107](https://github.com/andrew-bierman/fantasma/pull/107) · [PR #108](https://github.com/andrew-bierman/fantasma/pull/108) · [PR #109](https://github.com/andrew-bierman/fantasma/pull/109) · [PR #110](https://github.com/andrew-bierman/fantasma/pull/110) |
| Merged on main (`v0.4.33`) | IPC/app lifecycle/updater/installer hardening with `ProcessE2ETests` and `scripts/e2e-live-ipc.sh`, plus automated tag-on-merge versioning (`VERSION` stays `0.0.0` on `main`). | [PR #104](https://github.com/andrew-bierman/fantasma/pull/104) · [PR #106](https://github.com/andrew-bierman/fantasma/pull/106) |
| Published in `v0.4.32` | Peer-authenticated per-user Unix domain socket CLI IPC (`FantasmaIPC`) replacing `DistributedNotificationCenter`, plus `v0.4.31` config, release, and roadmap docs refresh. | [Release](https://github.com/andrew-bierman/fantasma/releases/tag/v0.4.32) · [Issue #89](https://github.com/andrew-bierman/fantasma/issues/89) · [PR #102](https://github.com/andrew-bierman/fantasma/pull/102) · [PR #103](https://github.com/andrew-bierman/fantasma/pull/103) |
| Merged on main (`0.4.31`) | Hardening batch across CLI, `DebugLog`, `LastWorkingDirectory`, updater ZIP/target/timeout guards, `install.sh` signature/Gatekeeper checks, `e2e.sh` dotfile safety, release/CI workflows, app/geometry/terminal/FindBar lifecycle, and config/Ghostty/BOM/symlink handling. | [PR #96](https://github.com/andrew-bierman/fantasma/pull/96) · [PR #97](https://github.com/andrew-bierman/fantasma/pull/97) · [PR #98](https://github.com/andrew-bierman/fantasma/pull/98) · [PR #99](https://github.com/andrew-bierman/fantasma/pull/99) · [PR #100](https://github.com/andrew-bierman/fantasma/pull/100) |
| Merged on main (`0.4.29`) | App Store Connect API key authentication for `notarytool` in `scripts/notarize.sh` and `.github/workflows/release.yml`. | [PR #101](https://github.com/andrew-bierman/fantasma/pull/101) |
| Merged on main (`0.4.27`) | `DebugLog` newline sanitization, `DebugLogTests`, and CI shell/Python syntax checks. | [PR #88](https://github.com/andrew-bierman/fantasma/pull/88) |
| Merged on main (`0.4.22` – `0.4.26`) | Hardening across updater (`spctl` fallback, streaming SHA-256), packaging/release scripts, geometry resize/drag/clamping, CLI symlink `+verify-bundle`/`--version`, app cwd/zoom/BusyTitle/FindBar, and config/hotkey/Settings write safety. | [PR #80](https://github.com/andrew-bierman/fantasma/pull/80) · [PR #81](https://github.com/andrew-bierman/fantasma/pull/81) · [PR #82](https://github.com/andrew-bierman/fantasma/pull/82) · [PR #83](https://github.com/andrew-bierman/fantasma/pull/83) · [PR #84](https://github.com/andrew-bierman/fantasma/pull/84) · [PR #85](https://github.com/andrew-bierman/fantasma/pull/85) · [PR #86](https://github.com/andrew-bierman/fantasma/pull/86) |
| Merged on main (`0.4.21`) | Unit tests for `UpdateInstaller` (`Tests/FantasmaTests/UpdateInstallerTests.swift`). | [Issue #69](https://github.com/andrew-bierman/fantasma/issues/69) · [PR #71](https://github.com/andrew-bierman/fantasma/pull/71) |
| Merged on main (`0.4.20`) | Roadmap refresh for `v0.4.19` / `0.4.20` and removal of stale Beads IDs. | [Issue #68](https://github.com/andrew-bierman/fantasma/issues/68) · [PR #70](https://github.com/andrew-bierman/fantasma/pull/70) |
| Verified on macOS (`v0.4.19`) | Live Homebrew cask `0.4.19` install and `docs/screenshots/float.png` capture verified on Apple M4 macOS `27.3` (`Homebrew 7.0.21`). | [Issue #62](https://github.com/andrew-bierman/fantasma/issues/62) · [Homebrew receipt](RELEASING.md#v0419-artifact-comparison-and-homebrew-install) |
| Merged on main (`0.4.20`) | Live installer E2E (`.github/scripts/test-live-installer.sh`), release asset + `.sha256` verification, and version drift CI checks (`.github/scripts/check-release-drift.py`). | [Issue #63](https://github.com/andrew-bierman/fantasma/issues/63) · [PR #67](https://github.com/andrew-bierman/fantasma/pull/67) |
| Merged on main (`0.4.20`) | Codified QA walkthrough E2E coverage: `scripts/e2e.sh` (`--bundle-only` in CI + Accessibility GUI mode for Mac mini) and `Tests/FantasmaTests/E2EIntegrationTests.swift`. | [Issue #64](https://github.com/andrew-bierman/fantasma/issues/64) · [PR #66](https://github.com/andrew-bierman/fantasma/pull/66) |
| Published in `v0.4.19` | Ghostty-compatible custom `command` support (`command = ...`, `--command` / `-e`, Settings UI, login-shell wrapping) and signed ZIP + `.sha256` release assets. | [Release](https://github.com/andrew-bierman/fantasma/releases/tag/v0.4.19) · [PR #65](https://github.com/andrew-bierman/fantasma/pull/65) |
| Merged before `v0.4.19` | README de-slop, GitHub About metadata, and reference docs split (`docs/configuration.md`, `docs/RELEASING.md`). | [Issue #60](https://github.com/andrew-bierman/fantasma/issues/60) · [PR #61](https://github.com/andrew-bierman/fantasma/pull/61) |
| Published in `v0.4.14` – `v0.4.19` | Native Settings, direct updates, floating and tiled terminals, Ghostty config import, writable `/Applications` install, borderless floater fix, `.sha256` enforcement, CLI help/diagnostics, and release runbooks. | [v0.4.14](https://github.com/andrew-bierman/fantasma/releases/tag/v0.4.14) · [PR #49](https://github.com/andrew-bierman/fantasma/pull/49) · [PR #50](https://github.com/andrew-bierman/fantasma/pull/50) · [PR #51](https://github.com/andrew-bierman/fantasma/pull/51) · [PR #52](https://github.com/andrew-bierman/fantasma/pull/52) · [PR #53](https://github.com/andrew-bierman/fantasma/pull/53) |

`origin/main` at `a4525cff55f9b0805ed8e91a40ee8a4e0c1e9fc0` (latest tag
**v0.5.1**; `VERSION` **0.0.0** on `main`) is covered by macOS CI (`swift build`,
`swift test`, `scripts/e2e.sh --bundle-only`, `scripts/e2e-live-ipc.sh`,
hosted `gui-e2e` walkthrough, live installer E2E against `v0.4.32`, and
release drift checks).
[Main baseline](https://github.com/andrew-bierman/fantasma/commit/a4525cff55f9b0805ed8e91a40ee8a4e0c1e9fc0) ·
[Commits since v0.4.32](https://github.com/andrew-bierman/fantasma/compare/v0.4.32...a4525cff55f9b0805ed8e91a40ee8a4e0c1e9fc0)

## GUI walkthrough (#64)

Done. `scripts/e2e.sh` drives the built app on a hosted Mac in the `gui-e2e`
job of every pull request: launch and overlay, the terminal, tiled windows,
find, zoom, menus, Settings, the update item and quitting.
[First full run](https://github.com/andrew-bierman/fantasma/actions/runs/51964344534) ·
[GUI runbook](local-gui-smoke.md)

These still need a person at a Mac: the notification banner and clicking it, a
tiling window manager, more than one display, and a notarized build.

## Published distribution verification

Release integrity and live install verification against the latest published
release (`v0.4.32`, automated since `v0.4.19`) run in CI via
[PR #67](https://github.com/andrew-bierman/fantasma/pull/67) and
[PR #106](https://github.com/andrew-bierman/fantasma/pull/106):

- `.github/workflows/release.yml` verifies `Fantasma-<v>-arm64.zip` and `.sha256` after publishing.
- `.github/scripts/test-live-installer.sh` tests `install.sh` against the latest GitHub release (`codesign`, `spctl`, CLI symlink, `+verify-bundle`).
- `.github/scripts/check-release-drift.py` enforces `.sha256` presence and flags when the newest version tag is more than one patch ahead of the latest release for over 7 days.
[Publish procedure](RELEASING.md#publish-the-github-release) ·
[Signed preflight runbook](release-dry-run.md)

## Later work

- Revisit numbered link hints when the pinned Ghostty engine exposes the required API ([Engine limits](configuration.md#known-engine-limits)).

## PR triage ledger

| PR | State | Summary |
| --- | --- | --- |
| [#111](https://github.com/andrew-bierman/fantasma/pull/111) | Merged | Keep keyboard focus after a cancelled quit, match shortcuts under the Command keyboard layout (including Dvorak – QWERTY ⌘), and cover both in `gui-e2e`. |
| [#110](https://github.com/andrew-bierman/fantasma/pull/110) | Merged | Strip trailing newlines from `extras/fantasmasay` argument input to match stdin normalization and add regression coverage. |
| [#109](https://github.com/andrew-bierman/fantasma/pull/109) | Merged | Add View (Find, Bigger, Smaller, Actual Size, Clear) and Shell (Previous/Next Prompt) menus, extract `AppMenus` and `GlobalHotkey`, and update roadmap/walkthrough coverage. |
| [#108](https://github.com/andrew-bierman/fantasma/pull/108) | Merged | Add zsh shell integration (`shell_integration`), keep running commands alive when hiding the float, add finish notices (`notify_after`), and fix `⌘Q`/`⌘N` in tiled windows. |
| [#107](https://github.com/andrew-bierman/fantasma/pull/107) | Merged | Expose all 485 bundled themes in `+list-themes` and config loading, add Settings → Appearance theme picker and light/dark pairs, and suggest close names in `+show-config`. |
| [#106](https://github.com/andrew-bierman/fantasma/pull/106) | Merged | Tag versions automatically on merge via reusable `version.yml`, keep `VERSION` at `0.0.0` on `main`, remove `version-bump.yml`, and check tags in release/drift scripts. |
| [#105](https://github.com/andrew-bierman/fantasma/pull/105) | Merged | Run `scripts/e2e.sh` against the packaged app in hosted macOS `gui-e2e` CI, expand real-ZIP updater tests, and preserve configured font size on `⌘0` and theme changes. |
| [#104](https://github.com/andrew-bierman/fantasma/pull/104) | Merged | Harden IPC deadlines/socket ownership, app lifecycle and update handoff, ZIP local-header validation, and CLI/config edge cases; add `ProcessE2ETests` and `scripts/e2e-live-ipc.sh`. |
| [#103](https://github.com/andrew-bierman/fantasma/pull/103) | Merged | Replace `DistributedNotificationCenter` CLI IPC with a mutually peer-authenticated per-user Unix domain socket (`FantasmaIPC`, closes [#89](https://github.com/andrew-bierman/fantasma/issues/89)). |
| [#102](https://github.com/andrew-bierman/fantasma/pull/102) | Merged | Refresh `docs/configuration.md`, `docs/RELEASING.md`, and `docs/ROADMAP.md` for `v0.4.31` (closes [#95](https://github.com/andrew-bierman/fantasma/issues/95)). |
| [#101](https://github.com/andrew-bierman/fantasma/pull/101) | Merged | Authenticate `notarytool` via App Store Connect API key in `notarize.sh` and `release.yml`. |
| [#100](https://github.com/andrew-bierman/fantasma/pull/100) | Merged | Resolve symlinked `.app` bundle, fix Cmd-click URLs, `BusyTitle` `proc_name`, summon timers, multi-monitor clamping, and `FindBar` tests (closes [#92](https://github.com/andrew-bierman/fantasma/issues/92)). |
| [#99](https://github.com/andrew-bierman/fantasma/pull/99) | Merged | Verify signatures in `install.sh`, protect `e2e.sh` symlinked dotfiles, harden release/CI scripts and offline tests (closes [#91](https://github.com/andrew-bierman/fantasma/issues/91)). |
| [#98](https://github.com/andrew-bierman/fantasma/pull/98) | Merged | Guard updater ZIP extraction, validate `.app` targets, add timeouts, and harden `UpdateChecker` (closes [#90](https://github.com/andrew-bierman/fantasma/issues/90)). |
| [#97](https://github.com/andrew-bierman/fantasma/pull/97) | Merged | Harden config command quoting, Ghostty import, CR/CRLF/BOM & symlink saves, `hasInvalidHotkey`, and `ThemePair` (closes [#93](https://github.com/andrew-bierman/fantasma/issues/93)). |
| [#96](https://github.com/andrew-bierman/fantasma/pull/96) | Merged | Harden `+verify-bundle`, CLI flag parsing, `DebugLog`, and `LastWorkingDirectory` (closes [#94](https://github.com/andrew-bierman/fantasma/issues/94)). |
| [#88](https://github.com/andrew-bierman/fantasma/pull/88) | Merged | Sanitize `DebugLog` newlines, add `DebugLogTests`, and add CI syntax checks. |
| [#86](https://github.com/andrew-bierman/fantasma/pull/86) | Merged | Resolve `+verify-bundle` symlinks, add `--version`, and harden CLI parsing (closes [#75](https://github.com/andrew-bierman/fantasma/issues/75)). |
| [#85](https://github.com/andrew-bierman/fantasma/pull/85) | Merged | Deterministic Ghostty padding, hotkey validation, and safe Settings writes (closes [#78](https://github.com/andrew-bierman/fantasma/issues/78)). |
| [#84](https://github.com/andrew-bierman/fantasma/pull/84) | Merged | Preserve float cwd, fix Cmd+ zoom, activation, `BusyTitle`, and `FindBar` (closes [#77](https://github.com/andrew-bierman/fantasma/issues/77)). |
| [#83](https://github.com/andrew-bierman/fantasma/pull/83) | Merged | Fix top-edge resize, drag oscillation, float clamping, and CRLF state (closes [#76](https://github.com/andrew-bierman/fantasma/issues/76)). |
| [#82](https://github.com/andrew-bierman/fantasma/pull/82) | Merged | Refresh release, roadmap, config, and agent docs for `v0.4.19+` (closes [#72](https://github.com/andrew-bierman/fantasma/issues/72)). |
| [#81](https://github.com/andrew-bierman/fantasma/pull/81) | Merged | Harden release, build, installer, and E2E scripts (closes [#73](https://github.com/andrew-bierman/fantasma/issues/73)). |
| [#80](https://github.com/andrew-bierman/fantasma/pull/80) | Merged | Add macOS 14 `spctl` fallback, streaming SHA-256, and symlink validation in updater (closes [#74](https://github.com/andrew-bierman/fantasma/issues/74)). |
| [#79](https://github.com/andrew-bierman/fantasma/pull/79) | Merged | Capture `float.png` screenshot on macOS and verify Homebrew cask (closes [#62](https://github.com/andrew-bierman/fantasma/issues/62)). |
| [#71](https://github.com/andrew-bierman/fantasma/pull/71) | Merged | Unit tests for `UpdateInstaller` (`Tests/FantasmaTests/UpdateInstallerTests.swift`, closes [#69](https://github.com/andrew-bierman/fantasma/issues/69)). |
| [#70](https://github.com/andrew-bierman/fantasma/pull/70) | Merged | Refresh roadmap for `v0.4.19`/`0.4.20` and remove stale Beads IDs (closes [#68](https://github.com/andrew-bierman/fantasma/issues/68)). |
| [#67](https://github.com/andrew-bierman/fantasma/pull/67) | Merged | Live installer E2E, release asset verification, and version drift CI checks (fixes [#63](https://github.com/andrew-bierman/fantasma/issues/63)). |
| [#66](https://github.com/andrew-bierman/fantasma/pull/66) | Merged | QA walkthrough E2E coverage (`scripts/e2e.sh` + `E2EIntegrationTests.swift`, closes [#64](https://github.com/andrew-bierman/fantasma/issues/64)). |
| [#65](https://github.com/andrew-bierman/fantasma/pull/65) | Merged | Ghostty-compatible custom `command` support and `v0.4.19` release. |
| [#61](https://github.com/andrew-bierman/fantasma/pull/61) | Merged | De-slop README, update GitHub About, and split reference docs (fixes [#60](https://github.com/andrew-bierman/fantasma/issues/60)). |
