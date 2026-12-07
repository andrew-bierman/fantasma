# Fantasma Roadmap

Current release baseline: **v0.4.14** (`VERSION`, `c5ba856`).

## Shipped Capabilities (through v0.4.14)

- **Dual Window Modes:**
  - **Float overlay** (`fantasma +toggle-float` / `open -a Fantasma`): chrome-less, rounded overlay that summons focused, dismisses on blur or `⌘W`, includes a summon focus handshake that survives tiling window manager focus bounce, supports top-grip and `⌘`-drag repositioning (`v0.4.13`), and persists its frame to `~/Library/Application Support/Fantasma/state.toml` (`remember_frame`).
  - **Tiled windows** (`fantasma +new-window`): normal titled (or borderless via `normal_title_bar = false`) windows managed by tiling managers such as `yabai`.
- **Terminal Engine & Interaction:**
  - Powered by [`libghostty-spm`](https://github.com/Lakr233/libghostty-spm) (`>= 1.5.2`) on macOS 14+ (Swift 6.2, AppKit).
  - Scrollback find bar (`⌘F`), per-window font zoom (`⌘=` / `⌘-` / `⌘0`), busy-state titles, bell-to-attention, cwd-aware spawning via OSC 7, and allowlisted link opening (`http`, `https`, `mailto`) with hover cursor.
- **Configuration & CLI:**
  - `~/.config/fantasma/fantasma.conf` with automatic import of recognized Ghostty config keys (`theme`, `font-size`, `window-padding-x`, `copy-on-select`, `font-family`).
  - Live config reload (`fantasma +reload-config`), light/dark theme pairs (`theme_light` / `theme_dark`) following system appearance, and global summon `hotkey` with hot-reload.
  - Ghostty-style action CLI: `+toggle-float`, `+new-window`, `+settings`, `+show-config`, `+list-themes`, `+reload-config`.
- **Native Settings & Direct Updates (`v0.4.14`):**
  - Menu bar ghost icon (`menu_bar_icon`), native **Settings…** (`⌘,`), and in-app **Check for Updates…** / **Install and Relaunch**.
- **Distribution & Release Pipeline:**
  - Signed and notarized macOS arm64 ZIP via `.github/workflows/release.yml`, `install.sh`, and Homebrew cask (`andrew-bierman/tap/fantasma`).
  - Historical design plans are archived under `docs/plans/`:
    - `docs/plans/2026-11-20-1806-feat-fantasma-overlay-terminal-plan.md`
    - `docs/plans/2026-11-20-1912-feat-settings-and-windowed-mode-plan.md`
    - `docs/plans/2026-11-21-0828-feat-hotkey-hot-reload-remember-frame-plan.md`

## Known Constraints

- **macOS-only Swift/AppKit + GhosttyKit XCFramework:** `Package.swift` targets `.macOS(.v14)` with `swift-tools-version: 6.2` and downloads the ≈161 MB `GhosttyKit.xcframework` on first build.
- **macOS CI runner cost:** `.github/workflows/ci.yml` runs on `macos-latest` (10x GitHub Actions minute billing), so CI is kept to a single short `build-test` job caching `.build` and `~/Library/Caches/org.swift.swiftpm`.
- **GUI-dependent checks run locally:** Accessibility-dependent and interactive GUI checks (`scripts/smoke.sh`, global hotkey toggle, floater drag, settings persistence) are skipped in `ci.yml` and must be verified locally on macOS.
- **Current `libghostty-spm` engine limits:** Numbered link hints are unavailable (no API to enumerate on-screen links), and the runtime theme catalog registry is empty so only built-in theme statics (such as `Dracula`) resolve while arbitrary names fall back to the engine default.

## Next Go-Live Slice

Launch-blocking work is tracked in the `fantasma` Beads store under label `gasgrid-auto`:

| Bead ID | Priority | Scope |
| --- | --- | --- |
| `ft-pjfn` | P1 | Align `README.md` release links and version references with `v0.4.14+` |
| `ft-texu` | P1 | Verify macOS signing, notarization, and release dry-run pipeline |
| `ft-f1vd` | P2 | Add Homebrew tap / Cask distribution sync runbook and verification |
| `ft-nipo` | P2 | Create local GUI & Accessibility smoke-test runbook |
| `ft-6bb` | P2 | Audit Fantasma CLI help and configuration examples |
| `ft-ggg` | P2 | Verify Fantasma install and release integrity workflows |
