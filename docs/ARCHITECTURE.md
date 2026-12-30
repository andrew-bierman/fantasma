# Architecture

Fantasma is a macOS 14+ terminal application built in Swift 6.2 around AppKit and [`libghostty-spm`](https://github.com/Lakr233/libghostty-spm) (`GhosttyTerminal` and `GhosttyTheme`, pinned to `1.6.20261003` in `Package.resolved`). One binary serves both the GUI app and the `+action` CLI, running two distinct window modes:

- **Float (`OverlayWindow`):** a borderless, floating, all-Spaces overlay (`title = "fantasma-float"`) that hides on focus loss and optionally clears idle shells on dismiss.
- **Tiled windows (`NormalWindowController`):** standard macOS windows that tiling window managers (such as `yabai`) manage like any other app.

---

## System overview

```mermaid
flowchart TB
    subgraph Entry["Entry & CLI (main.swift)"]
        CLI["FantasmaCLI (+actions / flags)"]
        IPCClient["FantasmaIPCClient"]
        App["NSApplication -> AppDelegate (@MainActor)"]
    end

    subgraph Triggers["Triggers & OS Integration"]
        Hotkey["GlobalHotkey (Carbon RegisterEventHotKey)"]
        IPCServer["FantasmaIPCServer (ipc.sock)"]
        Bridge["IPCMainThreadBridge (Ticket)"]
        Menus["AppMenus + MenuBarGhost (NSStatusItem)"]
        KeyMon["NSEvent local .keyDown monitor"]
        Appearance["AppleInterfaceThemeChangedNotification + KVO"]
    end

    subgraph Windows["Window Management"]
        Float["OverlayWindow (fantasma-float)"]
        Drag["OverlayDragBar + EdgeResizeControllerView"]
        Gate["SummonGate + OverlayGeometry"]
        Tiled["NormalWindowController[] + BusyTitle"]
        Settings["SettingsWindow (SwiftUI SettingsForm + ThemePicker)"]
    end

    subgraph Engine["Terminal & Runtime (libghostty)"]
        Surface["TerminalSurface (TerminalController + TerminalView)"]
        Find["FindBarController"]
        Zoom["FontZoom"]
        Activity["ForegroundActivity"]
        CWD["LastWorkingDirectory (OSC 7)"]
        Notice["FinishNotice + FinishNotifier (UNUserNotificationCenter)"]
        Themes["ThemeCatalog + ThemePair (GhosttyTheme)"]
    end

    subgraph Persistence["Config, State, Logs & Updates"]
        Config["FantasmaConfigLoader (~/.config/ghostty/config + fantasma.conf)"]
        State["FloatFrameState (state.toml)"]
        Log["DebugLog (fantasma.log)"]
        Updater["UpdateChecker + UpdateInstaller"]
    end

    CLI -->|"local actions (+show-config, +list-themes, +verify-bundle)"| Config
    CLI -->|"remote actions (+toggle-float, +new-window, +settings, +reload-config)"| IPCClient
    IPCClient -.->|"AF_UNIX NDJSON + LOCAL_PEERTOKEN"| IPCServer
    IPCServer --> Bridge --> App
    CLI -->|"no CLI exit code"| App

    Hotkey --> App
    Menus --> App
    KeyMon --> App
    Appearance --> App

    App --> Float
    Float --> Drag
    Float --> Gate
    App --> Tiled
    App --> Settings

    Float --> Surface
    Tiled --> Surface
    Surface --> Find
    Surface --> Zoom
    Surface --> Activity
    Surface --> CWD
    Surface --> Notice
    Surface --> Themes

    App --> Config
    App --> State
    App --> Log
    App --> Updater
    Settings --> Config
```

### Dual-mode executable (`Sources/Fantasma/main.swift`)

`main.swift` routes CLI invocations before initializing AppKit or touching app state:

1. `FantasmaCLI.handle(_:)` inspects `CommandLine.arguments.dropFirst()`.
   - Local actions (`+help`/`--help`/`-h`, `+version`/`--version`/`-v`, `+show-config`, `+list-themes`, `+verify-bundle`) execute synchronously and return exit code `0` or `1`.
   - Remote actions (`+toggle-float`, `+new-window`/`--new-window`, `+settings`, `+reload-config`) send a peer-authenticated request over `FantasmaIPCClient` and return `0` on `ok: true` or `1` on failure.
   - Invalid flags or arguments return exit code `2` before launching any GUI state.
2. If `FantasmaCLI.handle(_:)` returns `nil`, `FantasmaCLI.parseGUILaunchOptions(_:)` extracts `--command`/`-e` and `--pin`, and `main.swift` enters `NSApplication.shared` with `AppDelegate`.

### App bundle packaging (`scripts/build-app.sh`)

`scripts/build-app.sh` compiles the release binary with `swift build --build-system swiftbuild -c release` and packages `Fantasma.app` with:

- `Contents/MacOS/Fantasma` — executable binary (also symlinked to `~/.local/bin/fantasma` or Homebrew's `bin/fantasma`).
- `Contents/Resources/*.bundle` — SwiftPM resource bundles from `libghostty-spm` (shell integration scripts and terminfo database). Missing bundles crash `ghostty_init`, so `fantasma +verify-bundle` checks that `GhosttyRuntimeResources.directoryURL` and `GhosttyRuntimeResources.terminfoDirectoryURL` resolve inside `Contents/Resources/`.
- `Contents/Info.plist` — bundle identifier `com.andrewbierman.fantasma`, `LSMinimumSystemVersion = 14.0`, `LSUIElement = true` (accessory by default), and `NSAppSleepDisabled = true` (keeps background hotkey/IPC/appearance delivery responsive).

---

## Summon and IPC flow

### Remote summon & focus handshake

```mermaid
sequenceDiagram
    participant CLI as FantasmaCLI / Client
    participant Srv as FantasmaIPCServer
    participant Br as IPCMainThreadBridge
    participant App as AppDelegate (@MainActor)
    participant Win as OverlayWindow
    participant Gate as SummonGate
    participant Surf as TerminalSurface

    CLI->>Srv: connect(ipc.sock) + validateClientSocketPath
    Note over CLI,Srv: Mutual peer auth via getpeereid + LOCAL_PEERTOKEN + SecCodeCheckValidity
    CLI->>Srv: {"version":1,"action":"toggle-float","frame":...} (LF)
    Srv->>Br: run(claimTimeout: 3s, finishTimeout: 1s)
    Br->>App: DispatchQueue.main.async { handleIPCRequest }
    App->>Gate: showRequested()
    App->>Win: applyOneShotFrame / clampFloatToVisibleScreens
    App->>Win: makeKeyAndOrderFront(nil)
    Note over Win: Rounded float paints in current run-loop turn
    App-->>Br: IPCResponse(ok: true)
    Br-->>Srv: response
    Srv-->>CLI: {"ok":true} (LF)

    App->>App: DispatchQueue.main.async (same summonGeneration)
    opt surface == nil (cold summon under clear_on_open)
        App->>Surf: TerminalSurface(frame, config, cwdTracker.spawnDirectory)
        App->>Win: attach container (14pt mask) + OverlayDragBar + EdgeResizeControllerView + FindBar
    end
    App->>Surf: focusContent() -> acquireProgrammaticFocus()
    App->>Gate: activateAttempt() -> NSApp.activate + activationCheck(isActive, isKey)
    alt focused immediately
        App->>App: scheduleArmHold(1.0s)
        App->>Gate: holdElapsed(isActive, isKey) -> armed = true
    else activation refused or WM focus bounce
        App->>App: retry (0.07s, then 0.25s; LS reopen at attemptsLeft <= 4)
        Note over App,Gate: Up to 6 retries + 1 bounded 0.3s final retry
    end
```

### Float hide & `clear_on_open` protection

```mermaid
sequenceDiagram
    participant Trigger as Focus loss / Cmd+W / Hotkey
    participant Gate as SummonGate
    participant App as AppDelegate
    participant Act as ForegroundActivity
    participant Surf as TerminalSurface
    participant State as FloatFrameState

    Trigger->>Gate: focusLost() (if focus loss)
    alt gate.armed == false
        Gate-->>App: .reattempt (stay visible, re-activate)
    else gate.armed == true (or explicit hide)
        Gate-->>App: .hide
        App->>Gate: hid() (dismissed = true, cancel timers)
        opt preOneShotFrame == nil && config.rememberFrame
            App->>State: persistFloatFrame() -> state.toml
        end
        App->>App: findBar?.close(), window.orderOut(nil)
        App->>Surf: sampleForeground() -> tcgetpgrp + proc_pidpath
        Surf-->>Act: isRunningCommand
        App->>Act: mayReleaseFloat(requested: clearOnOpen, isRunningCommand, floatHasUnseenOutput)
        alt idle & clear_on_open == true
            App->>Surf: releaseFloatSurface() (isTearingDown = true, teardown(), contentView = nil)
        else running command or unseen output or clear_on_open == false
            Note over App,Surf: Shell survives hidden; long finish triggers FinishNotifier + menu-bar dot
        end
        App->>App: downgradeToAccessoryIfAppropriate()
    end
```

---

## Module map (`Sources/Fantasma/`)

Fantasma separates AppKit/IO orchestration from pure, unit-testable value types (`SummonGate`, `OverlayGeometry`, `FloatFrameState`, `HotkeyParser`, `ThemeCatalog`, `ThemePair`, `BusyTitle`, `ForegroundActivity`, `FinishNotice`, `LastWorkingDirectory`, `SettingsValues`, `IPCMainThreadBridge`). All 33 source files in `Sources/Fantasma/`:

### Entry, lifecycle & menus

| File | Primary symbols | Responsibility |
| --- | --- | --- |
| [`main.swift`](../Sources/Fantasma/main.swift) | top-level entry | Routes CLI arguments via `FantasmaCLI.handle(_:)` before creating `NSApplication` and `AppDelegate`. |
| [`AppDelegate.swift`](../Sources/Fantasma/AppDelegate.swift) | `AppDelegate` | Application coordinator: activation policy, float & tiled windows, local `.keyDown` monitor, IPC dispatch, single-instance handoff, appearance observation, live config reload, update flow, quit confirmation. |
| [`AppMenus.swift`](../Sources/Fantasma/AppMenus.swift) | `AppMenus`, `AppDelegate+NSMenuItemValidation` | Builds the `.regular` main menu bar (`App`, `Edit`, `View`, `Shell`, `Window`) and the menu-bar ghost status menu; routes menu actions to `focusedSurface`. |
| [`MenuBarGhost.swift`](../Sources/Fantasma/MenuBarGhost.swift) | `MenuBarGhost` | Draws the 16×16 template `NSImage` ghost icon with an optional finished-command badge dot (`dot: Bool`). |
| [`Constants.swift`](../Sources/Fantasma/Constants.swift) | `Notification.Name.appleInterfaceThemeChanged` | Typed name for macOS's distributed `AppleInterfaceThemeChangedNotification`. |
| [`DebugLog.swift`](../Sources/Fantasma/DebugLog.swift) | `fantasmaLog`, `DebugLog` | Non-blocking, symlink-safe `0600` transition logger at `~/Library/Logs/fantasma.log` with a 1 MB (`1_000_000` bytes) truncation cap. |

### Float & tiled window management

| File | Primary symbols | Responsibility |
| --- | --- | --- |
| [`OverlayWindow.swift`](../Sources/Fantasma/OverlayWindow.swift) | `OverlayWindow` | Borderless `NSWindow` subclass overriding `canBecomeKey` and `canBecomeMain` to `true`. |
| [`OverlayGeometry.swift`](../Sources/Fantasma/OverlayGeometry.swift) | `OverlayGeometry` | Pure geometry math: default `560×360` size, `320×180` minimum size, `110 pt` top inset, multi-display `clampedFrame`, and CLI `oneShotFrame`. |
| [`OverlayDragBar.swift`](../Sources/Fantasma/OverlayDragBar.swift) | `OverlayDragBar` | `22 pt` top drag grip above the float terminal with sRGB luminance-adaptive grip contrast (`gripColor(for:)`). |
| [`EdgeResizeControllerView.swift`](../Sources/Fantasma/EdgeResizeControllerView.swift) | `EdgeResizeControllerView` | Full-frame overlay handling `8 pt` edge/corner resizing and interior `⌘`-drag window movement, with pass-through for hovered links and the open find bar. |
| [`SummonGate.swift`](../Sources/Fantasma/SummonGate.swift) | `SummonGate` | Pure state machine guarding float summons against premature focus-loss dismissal, WM focus bounce, and dead-input visible windows. |
| [`FloatFrameState.swift`](../Sources/Fantasma/FloatFrameState.swift) | `FloatFrameState` | Parses, serializes, merges, clamps, and persists the float's relative frame in `~/Library/Application Support/Fantasma/state.toml`. |
| [`NormalWindowController.swift`](../Sources/Fantasma/NormalWindowController.swift) | `NormalWindowController` | Owns one standard tiled window (`900×600`), optional chrome-less titlebar mode, per-window `FindBarController`, occlusion-gated `BusyTitle` polling, and busy-close sheet prompt. |

### Terminal surface, themes & shell ergonomics

| File | Primary symbols | Responsibility |
| --- | --- | --- |
| [`TerminalSurface.swift`](../Sources/Fantasma/TerminalSurface.swift) | `TerminalSurface` | Wraps `GhosttyTerminal.TerminalController` + `TerminalView`, manages shell exec, theme caching, live retinting, OSC 7/bell/command-finish/close callbacks, and URL open/hover allowlist gating. |
| [`FindBar.swift`](../Sources/Fantasma/FindBar.swift) | `FindBarController` | Per-surface `⌘F` `NSVisualEffectView` search overlay driving Ghostty's search thread via `search:`, `navigate_search:`, and `end_search` binding actions. |
| [`FontZoom.swift`](../Sources/Fantasma/FontZoom.swift) | `FontZoom` | Tracks signed per-surface font zoom steps (`4...64 pt`) and dispatches `increase_font_size:1` / `decrease_font_size:1` / `reset_font_size` without rebuilding the surface. |
| [`BusyTitle.swift`](../Sources/Fantasma/BusyTitle.swift) | `BusyTitle` | Pure busy-state policy (`pollInterval = 0.5 s`), login-shell PID locking, `proc_pidpath`/`proc_name` resolution, and `"fantasma — <cmd|dir>"` title formatting. |
| [`ForegroundActivity.swift`](../Sources/Fantasma/ForegroundActivity.swift) | `ForegroundActivity` | Per-surface running-command tracker, `mayReleaseFloat` rule, and close/quit confirmation alert formatting. |
| [`FinishNotice.swift`](../Sources/Fantasma/FinishNotice.swift) | `FinishNotice`, `FinishNotifier`, `SystemNoticeCenter` | Decides when long unfocused commands (`>= notify_after`, `exitCode != 130`) post a `UNUserNotificationCenter` notification (clicking brings that surface forward) or fall back to the bell. |
| [`LastWorkingDirectory.swift`](../Sources/Fantasma/LastWorkingDirectory.swift) | `LastWorkingDirectory` | Tracks validated OSC 7 working directories per surface (`ObjectIdentifier`), preserving `lastKnown` across float teardowns so new shells inherit the last active folder. |
| [`ThemeCatalog.swift`](../Sources/Fantasma/ThemeCatalog.swift) | `ThemeCatalog` | Indexed lookup (`byName`, normalized `byKey`), prefix-ranked substring search, Dracula fallback, and Levenshtein edit-distance typo suggestions across `GhosttyThemeCatalog.allThemes`. |
| [`ThemePair.swift`](../Sources/Fantasma/ThemePair.swift) | `ThemePair` | Pure light/dark theme selector (`theme_light` / `theme_dark` falling back to `theme`). |
| [`ThemePicker.swift`](../Sources/Fantasma/ThemePicker.swift) | `ThemePicker` | SwiftUI searchable popover theme selector with 16-color ANSI preview and AppKit `NSSearchField` keyboard navigation (`↑`/`↓`/Return). |

### CLI, IPC & global hotkeys

| File | Primary symbols | Responsibility |
| --- | --- | --- |
| [`FantasmaCLI.swift`](../Sources/Fantasma/FantasmaCLI.swift) | `FantasmaCLI` | Argument normalization, `+action` routing, symlink-aware `.app` bundle resolution, `+verify-bundle` re-exec check, `+show-config` diagnostics formatting. |
| [`FantasmaIPC.swift`](../Sources/Fantasma/FantasmaIPC.swift) | `FantasmaIPC`, `FantasmaIPCServer`, `FantasmaIPCClient`, `FantasmaIPCPeerAuthenticator`, `IPCRequest`, `IPCResponse` | Per-user Unix domain socket server/client, NDJSON framing, startup locking, non-blocking deadline I/O, and mutual `LOCAL_PEERTOKEN` code-signature authentication. |
| [`IPCMainThreadBridge.swift`](../Sources/Fantasma/IPCMainThreadBridge.swift) | `IPCMainThreadBridge` | Synchronizes concurrent IPC worker threads onto `DispatchQueue.main` with an atomic `queued -> claimed | withdrawn` ticket so timed-out requests never run late. |
| [`GlobalHotkey.swift`](../Sources/Fantasma/GlobalHotkey.swift) | `GlobalHotkey` | Registers and live-rebinds the Carbon `RegisterEventHotKey` (`'FHKY'`) shortcut with automatic rollback if macOS refuses a new binding. |
| [`HotkeyConfig.swift`](../Sources/Fantasma/HotkeyConfig.swift) | `HotkeyParser`, `HotkeyBinding`, `HotkeyParseResult` | Pure parser mapping strings like `"cmd+grave"` or `"ctrl+shift+space"` to Carbon modifiers and `kVK_*` virtual key codes. |

### Configuration, settings UI & updates

| File | Primary symbols | Responsibility |
| --- | --- | --- |
| [`FantasmaConfig.swift`](../Sources/Fantasma/FantasmaConfig.swift) | `FantasmaConfig`, `FantasmaConfigLoader`, `ConfigDiagnostic`, `FantasmaConfigLoadResult` | Three-layer config loader (defaults → Ghostty config → `fantasma.conf`), validation diagnostics, symlink-preserving atomic `saveSettings`, and commented template generator. |
| [`SettingsValues.swift`](../Sources/Fantasma/SettingsValues.swift) | `SettingsValues` | Pure Settings form state, input validation, and minimal diff generator (`changes(from:)`). |
| [`SettingsWindow.swift`](../Sources/Fantasma/SettingsWindow.swift) | `makeSettingsWindow` | Hosts the `470×560` SwiftUI `SettingsForm` in an `NSWindow` (`NSHostingView`), saving changes to `fantasma.conf` and invoking live `AppDelegate.reloadConfig()`. |
| [`UpdateChecker.swift`](../Sources/Fantasma/UpdateChecker.swift) | `UpdateChecker`, `UpdateRelease`, `FantasmaVersion`, `UpdateCheckResult` | Queries GitHub's latest release API, enforces strict semantic version increase and exact arm64 asset URL + `sha256:` digest presence. |
| [`UpdateInstaller.swift`](../Sources/Fantasma/UpdateInstaller.swift) | `UpdateInstaller` | Staged download, streaming SHA-256, binary ZIP inspection, `codesign -R`, `syspolicy_check`/`spctl`, `+verify-bundle`, atomic `renamex_np` swap, relaunch, and rollback. |

---

## AppKit + `libghostty` lifecycle

### Surface creation and engine configuration (`TerminalSurface.swift`)

Each terminal window owns a `TerminalSurface`, which pairs a `GhosttyTerminal.TerminalController` with a `GhosttyTerminal.TerminalView`:

1. **Engine config:** `TerminalController(configSource: .none, ...)` ignores external Ghostty config files directly so Fantasma remains the single source of truth (having already merged `~/.config/ghostty/config` in `FantasmaConfigLoader`). `TerminalConfiguration` sets:
   - `cursorStyle = .block`, `fontSize`, `windowPaddingX/Y`, optional `fontFamily`
   - `window-padding-balance = true`, `scrollbar = never`, `macos-option-as-alt = true`, `scrollback-limit = 10000000` (10 MB), `term = xterm-256color`
   - `clipboard-read = deny`, `clipboard-write = allow`, `clipboard-paste-protection = false`, `copy-on-select`
   - When `loadsZshIntegration` holds (`config.shellIntegration == true`, no custom command, and the user's login shell basename is `"zsh"`), `shell-integration = zsh` and `shell-integration-features = no-cursor`. (Because Fantasma launches via `/bin/sh -c 'exec <shell> -l'`, `libghostty` cannot auto-detect zsh from argv[0], so Fantasma passes `shell-integration = zsh` explicitly.)
2. **Process execution:** `TerminalSurfaceOptions(backend: .exec, ...)` runs `surfaceCommand(custom:loginShell:)` in `workingDirectory ?? NSHomeDirectory()` with `TERM=xterm-256color`, `COLORTERM=truecolor`, `TERM_PROGRAM=Fantasma`, `TERM_PROGRAM_VERSION` (from the resolved `.app` bundle's `CFBundleShortVersionString`), and `LANG=en_US.UTF-8` when unset.
3. **Delegate callbacks:** `TerminalSurface` conforms to six `GhosttyTerminal` delegates:
   - `TerminalSurfaceCloseDelegate` — fires `onShellExit` only when `!isTearingDown && !shellHasExited`, separating spontaneous shell exit from intentional teardowns (`clear_on_open` hide, window close, reload rebuild, app quit).
   - `TerminalSurfaceBellDelegate` — plays `NSSound.beep()` and requests Dock attention (`.informationalRequest`) only when `!NSApp.isActive`.
   - `TerminalSurfaceCommandFinishedDelegate` — converts `durationNanos` to seconds and forwards `(exitCode, seconds)` to `AppDelegate.commandFinished`.
   - `TerminalSurfacePwdDelegate` — updates `directory`, locks `activity.promptShown(pid:)`, and reports to `LastWorkingDirectory`.
   - `TerminalSurfaceOpenURLDelegate` & `TerminalSurfaceHoverLinkDelegate` — gates clicked and hovered links through `openableURL(from:)` (`http`, `https`, `mailto` only) and switches cursors directly via `NSCursor.pointingHand.set()` / `NSCursor.iBeam.set()` rather than mutating the global cursor stack.
4. **Live updates without killing shells:**
   - **Theme changes & appearance flips:** `applyTheme(named:)` calls `controller.setTheme(_:)` in place; `OverlayDragBar.terminalBackground` updates to match.
   - **Font zoom:** `FontZoom` dispatches `increase_font_size:1`, `decrease_font_size:1`, and `reset_font_size` binding actions because modifying `TerminalSurfaceOptions.fontSize` would trigger a coordinator rebuild and kill the running shell.
   - **Scrollback search:** `FindBarController` dispatches `search:<needle>`, `navigate_search:next|previous`, and `end_search`.
   - **Config reload (`AppDelegate.reloadConfig()`):** updates `menu_bar_icon`, rebinds `GlobalHotkey` (rolling back on refusal), retints every live surface in place, and only rebuilds the float surface when `mayReleaseFloatSurface()` permits teardown and `floatNeedsRebuild(...)` detects non-live changes (`fontSize`, `padding`, `fontFamily`, `copyOnSelect`, `linkUrl`, `shellIntegration`, or `command` without a CLI override).
5. **Teardown (`TerminalSurface.teardown()`):** sets `isTearingDown = true` and `shellHasExited = true`, clears closures, resets link cursor to `.arrow` if needed, detaches `terminalView.delegate = nil` and `terminalView.controller = nil`. When releasing the float surface (`releaseFloatSurface()`), `AppDelegate` also sets `window?.contentView = nil` so the Metal view tree is freed rather than retained invisibly.
6. **Nested modal safety (`AppDelegate.runOutsideMainQueue`):** `NSAlert.runModal()` for quit confirmation and update prompts is scheduled via `RunLoop.main.perform(inModes: [.common])` rather than inside a main-actor dispatch job, because running a modal loop from a main-queue job blocks all subsequent main-queue work (terminal callbacks, summons, and IPC).

---

## Float vs tiled window management

| Aspect | Float (`OverlayWindow`) | Tiled (`NormalWindowController`) |
| --- | --- | --- |
| Style mask | `[.borderless, .resizable]` | `[.titled, .closable, .miniaturizable, .resizable]` (+ `.fullSizeContentView`, hidden title & buttons when `normal_title_bar = false`) |
| Window level & Spaces | `.floating`, `[.canJoinAllSpaces, .fullScreenAuxiliary]` | Standard level; managed by tiling WMs (`yabai`) |
| Title | Fixed `"fantasma-float"` (AX / `yabai` rule match target) | Dynamic via `BusyTitle` (`"fantasma — <cmd>"` or `"fantasma — <dir>"`) |
| Chrome & resize | `14 pt` rounded container mask (clips Metal layer), `22 pt` `OverlayDragBar`, `8 pt` `EdgeResizeControllerView` + `⌘`-drag move | Standard AppKit window frame / resize |
| Default & min size | Default `560×360` (`110 pt` top inset, centered); min `320×180`; remembers frame in `state.toml` | Default `900×600`, centered |
| Focus loss | Dismisses once `SummonGate.armed == true` (unless `--pin`) | Stays open like a standard macOS window |
| Shell exit (`floatShellExitAction`) | Quits app if no tiled windows exist; retires float otherwise | Closes only that window |
| Close / hide while busy | Hide preserves surface & sets `floatHasUnseenOutput` | Close presents sheet confirmation (`ForegroundActivity.stopAlert`) |

### Activation policy transitions

Fantasma starts in `.accessory` (`applicationDidFinishLaunching`) so launching the float does not steal the macOS menu bar or add a Dock icon.

- Focusing or showing any `NormalWindowController` upgrades `NSApp` to `.regular` (`AppMenus.main` becomes visible).
- Closing the last tiled window, hiding the float, or closing Settings calls `downgradeToAccessoryIfAppropriate()`, which checks `AppDelegate.shouldDowngradeToAccessory(hasNormalWindows:floatVisible:settingsVisible:)`. Fantasma only returns to `.accessory` when **no** normal windows, float, or Settings window are visible—downgrading while a window is active causes AppKit to resign activation immediately and self-hide the float.

### Local keyboard shortcut monitor

Because a borderless float has no active menu bar, and because `libghostty` binds `⌘N` and `⌘Q` internally, `AppDelegate` installs `NSEvent.addLocalMonitorForEvents(matching: .keyDown)` scoped to the float and `normalWindows`:

- `AppDelegate.shortcutCharacters` resolves layout-remapped Command shortcuts (such as Dvorak – QWERTY ⌘ or non-Latin layouts) via `event.characters(byApplyingModifiers:)`.
- `FontZoom.Direction.from` handles `⌘=`, `⌘+`, `⌘-`, `⌘0` (and numeric keypad equivalents) before `commandShortcutAction` dispatches `⌘F` (Find), `⌘N` (New Tiled Window), `⌘W` (Hide float / close tiled window), `⌘,` (Settings), and `⌘Q` (Quit).

### Single-instance launch & socket takeover

When a second Fantasma process starts and `startIPCServer()` returns `.alreadyListening`, `AppDelegate.occupiedSocketAction(command:pinned:launchedByLaunchd:)` decides:

- **CLI / interactive relaunch (`getppid() != 1`, or `--command` / `--pin` passed):** forwards `IPCRequest(action: .newWindow, command:)` or `IPCRequest(action: .toggleFloat)` with `forwardTimeoutSeconds = 5` and calls `exit(0)` on `ok: true`.
- **Plain LaunchServices launch (`getppid() == 1`, no command/pin):** stays alive (required when an older updater launches the new bundle before quitting) and calls `scheduleIPCTakeover(attemptsLeft: 30)` every `1.0 s`, claiming `ipc.sock` and retrying any `refusedLaunchHotkey` once the outgoing instance exits.

---

## Local Unix-socket IPC framing

All remote CLI commands and single-instance forwards use `FantasmaIPC` over `~/Library/Application Support/Fantasma/ipc.sock`:

- **Transport:** `AF_UNIX`, `SOCK_STREAM`, non-blocking `poll`-driven reads/writes with `FD_CLOEXEC` and `SO_NOSIGPIPE`.
- **Startup lock:** `ipc.sock.lock` (`flock(LOCK_EX | LOCK_NB)`, bounded 1 s) prevents two launching instances from unlinking each other's freshly bound socket before `listen(fd, 16)` completes.
- **Framing:** single newline-terminated (`0x0A`) UTF-8 JSON message per direction per connection, followed by `shutdown(fd, SHUT_WR)`.
- **Bounds & timeouts:**
  - `FantasmaIPC.protocolVersion = 1`
  - `maxRequestBytes = 16_384` (16 KiB), `maxResponseBytes = 8_192` (8 KiB)
  - `maxConcurrentConnections = 8` (non-blocking `DispatchSemaphore` on `acceptQueue`; excess connections receive an immediate `ok: false` error)
  - Server per-line I/O deadline: `ioTimeoutSeconds = 2`; Client total timeout: `defaultTimeoutSeconds = 10` (exceeding server worst-case `2 s read + 4 s bridge + 2 s write`).
- **Message schemas:**

```json
// Request (IPCRequest)
{"version": 1, "action": "toggle-float", "frame": {"width": 640, "height": 400, "x": 120, "y": 80}}
{"version": 1, "action": "new-window", "command": "htop"}
{"version": 1, "action": "open-settings"}
{"version": 1, "action": "reload-config"}

// Response (IPCResponse)
{"ok": true}
{"ok": false, "error": "Invalid IPC request: ..."}
```

`IPCRequest.validated()` enforces version `1` and action-specific field rules (for example, `frame` is accepted only on `toggle-float` with positive width/height; `command` is accepted only on `new-window` and must be non-blank).

### Exactly-once main-thread handoff (`IPCMainThreadBridge.swift`)

Socket handlers run on the concurrent `com.andrewbierman.fantasma.ipc.worker` queue and dispatch UI work onto `DispatchQueue.main` via `IPCMainThreadBridge.run`:

- A thread-safe `Ticket` transitions atomically from `.queued` to either `.claimed` (main thread began execution) or `.withdrawn` (`claimTimeout = 3 s` expired before the main thread picked it up).
- If withdrawn, the worker returns `notRun` (`ok: false`, `"Fantasma is busy..."`), and the queued main-thread closure becomes a guaranteed no-op—scripts can safely retry without duplicating actions.
- If already claimed, the worker waits up to `finishTimeout = 1 s`; if still running, `AppDelegate.stillRunningResponse(for:)` returns `ok: true` for non-idempotent UI actions (`newWindow`, `toggleFloat`, `openSettings`) and `ok: false` for `reloadConfig`.

For peer authentication and socket permission invariants, see [SECURITY.md](SECURITY.md#local-ipc-authentication).

---

## Config and state persistence

### Three-layer configuration (`FantasmaConfig.swift`)

`FantasmaConfigLoader.loadWithDiagnostics()` resolves settings from lowest to highest precedence:

1. **Built-in defaults** (`FantasmaConfig` struct defaults).
2. **Imported Ghostty config** (`~/.config/ghostty/config`): imports recognized directives (`theme` including `light:...,dark:...` pairs, `font-size` rounded to whole points, `window-padding-x`/`window-padding-y` with `x` taking precedence when valid, `copy-on-select`, first primary `font-family`, `command` stripping `direct:`/`shell:`, and `shell-integration = none`). Unrecognized Ghostty keys are silently dropped.
3. **Fantasma config** (`~/.config/fantasma/fantasma.conf`): validates 20 `knownKeys` (dash/snake normalized via `keyNormalize`), supports 5 `clearableKeys` (`hotkey`, `command`, `font_family`, `theme_light`, `theme_dark`), unquotes single-wrapped values, overrides inherited Ghostty light/dark pairs if base `theme` is set explicitly, and emits 1-based `ConfigDiagnostic` entries (including up to three Levenshtein theme-name suggestions from `ThemeCatalog.suggestions(for:)`).

If `fantasma.conf` exists but is temporarily unreadable during `+reload-config`, `primaryReadable` is `false` and `AppDelegate.resolvedReloadConfig` keeps the previous in-memory configuration intact. Similarly, an invalid `hotkey` line during reload preserves the previous active hotkey unless explicitly cleared with `hotkey =`.

`FantasmaConfigLoader.saveSettings(_:)` (called from `SettingsWindow`) computes minimal diffs via `SettingsValues.changes(from:)`, preserves UTF-8 BOMs, comments, and line endings (`\n`, `\r\n`, `\r`), updates the last active assignment in place (removing earlier active duplicates), follows symlink chains up to 40 hops (`resolveSymlinkTarget`), and writes atomically.

### Float frame state (`FloatFrameState.swift`)

When `remember_frame = true`, Fantasma persists the float's last position and size to `~/Library/Application Support/Fantasma/state.toml` in `key = value` integer format:

- **Coordinate system:** `x` is points from `visibleFrame.minX`, `y` is points downward from `visibleFrame.maxY` (top-left relative, matching `fantasma.conf` so geometry adapts across displays and menu-bar/Dock changes).
- **Placement precedence (`FloatFrameState.merged`):** explicit `float_*` config values > `state.toml` values (clamped to `[minimumSize, visibleFrame]` and kept fully on-screen) > `OverlayGeometry` defaults (`560×360`, centered horizontally, `110 pt` top inset).
- **Write triggers:** `AppDelegate.persistFloatFrame()` writes only on `windowDidEndLiveResize`, `hide()`, and `applicationWillTerminate`—never during drag frames, never while a CLI one-shot frame (`preOneShotFrame`) is active, and never when `window.screen == nil`.

### Runtime file layout

| Path | Owner | Purpose |
| --- | --- | --- |
| `~/.config/fantasma/fantasma.conf` | `FantasmaConfigLoader` | Primary user configuration (symlink-preserving atomic saves) |
| `~/.config/ghostty/config` | `FantasmaConfigLoader` | Read-only fallback layer for shared Ghostty keys |
| `~/Library/Application Support/Fantasma/ipc.sock` | `FantasmaIPCServer` | Peer-authenticated `0600` local IPC Unix socket (`0700` parent) |
| `~/Library/Application Support/Fantasma/ipc.sock.lock` | `FantasmaIPCServer` | `0600` `flock` startup lock serializing socket bind/cleanup |
| `~/Library/Application Support/Fantasma/state.toml` | `FloatFrameState` | Persisted float window frame (`x`, `y`, `width`, `height`) |
| `~/Library/Logs/fantasma.log` | `DebugLog` | `0600` transition & timing log (truncated at 1 MB) |

---

## Related documentation

- [Configuration reference](configuration.md)
- [Security model and verification](SECURITY.md)
- [Performance budgets and profiling](PERFORMANCE.md)
- [Releasing and signing](RELEASING.md)
