# Performance

Fantasma is designed around instant float summons (`< 50 ms` warm summon-to-focus), zero steady-state polling when windows are hidden or occluded, bounded memory and log footprints, and in-place theme and font-zoom updates that avoid rebuilding `libghostty` surfaces.

---

## Summon-to-focus latency budget

```mermaid
flowchart LR
    T["Trigger (Carbon GlobalHotkey or IPC +toggle-float)"] --> P["Phase 1: Synchronous paint (window.makeKeyAndOrderFront)"]
    P -->|"~1 frame (8-16 ms)"| A["Phase 2: Async attach (DispatchQueue.main.async)"]
    A -->|"Warm: surface != nil (~0 ms)"| F["focusContent() + activateAttempt()"]
    A -->|"Cold: surface == nil (~100-200 ms)"| S["TerminalSurface.init (Ghostty config + PTY + shell fork)"]
    S --> F
    F -->|"Immediate key + active (< 50 ms warm total)"| Ready["Keyboard input live"]
    Ready -.->|"Background 1.0 s hold"| Armed["SummonGate armed for focus-loss hide"]
```

### Warm vs cold budgets

| Summon path | Condition | Target budget | Key code path |
| --- | --- | --- | --- |
| **Warm overlay** | `clear_on_open = false`, or float surface kept alive by a running command / `floatHasUnseenOutput` | **< 50 ms** summon-to-focus | `AppDelegate.show()` skips `attachSurface`; `makeKeyAndOrderFront` → `focusContent()` → first `activateAttempt()` |
| **Cold overlay — first paint** | `clear_on_open = true`, idle float rebuilt | **1 frame** (~8–16 ms) to visible rounded window | `AppDelegate.show()` orders the window front before dispatching surface build on `DispatchQueue.main.async` |
| **Cold overlay — interactive shell** | `clear_on_open = true`, fresh `TerminalSurface` | **~100–200 ms** main-thread attach + PTY/shell spawn | `TerminalSurface.init` (SPM `TerminalConfiguration` parse ×2, `TerminalController`, PTY + `/bin/sh -c exec <shell> -l` fork) |
| **Fallback activation recovery** | macOS refuses initial `NSApp.activate` or WM steals focus | **+70 ms** first retry (`+250 ms` subsequent retries; LS reopen at `attemptsLeft <= 4`) | `AppDelegate.activateAttempt()`, `AppDelegate.retryDelay(for:)` |

### Why warm summons stay under 50 ms

1. **App Nap disabled (`scripts/build-app.sh`):** `Info.plist` sets `NSAppSleepDisabled = true` and appearance notifications register with `suspensionBehavior: .deliverImmediately`, eliminating macOS wake-up stalls when an `.accessory` process receives a global hotkey or IPC packet.
2. **Direct main-thread hotkey delivery (`GlobalHotkey.swift`):** Carbon's `InstallEventHandler` + `RegisterEventHotKey` delivers `kEventHotKeyPressed` directly on the main thread with no polling or Accessibility event-tap overhead.
3. **Paint-first two-phase `show()` (`AppDelegate.swift`):** `window.makeKeyAndOrderFront(nil)` runs immediately on the trigger turn, logging `show: window presented`. Even on cold summons, the user sees the rounded overlay immediately rather than staring at a frozen desktop during the 100–200 ms shell fork.
4. **Short-circuit warm attach:** When `surface != nil`, the `DispatchQueue.main.async` continuation performs zero allocations for Metal/Ghostty views, jumps straight to `focusContent()` (`terminalView.acquireProgrammaticFocus()`), and runs `activateAttempt()`.
5. **Non-blocking `armHold`:** The `1.0 s` `SummonGate` hold timer runs *after* keyboard focus is already live; it only delays enabling hide-on-focus-loss, never typing readiness.

### IPC dispatch latency bounds (`FantasmaIPC.swift`, `IPCMainThreadBridge.swift`)

Remote triggers (`fantasma +toggle-float`) traverse the local Unix socket (`ipc.sock`) on dedicated QoS `.userInitiated` queues (`acceptQueue` + concurrent `workerQueue`, capped at `maxConcurrentConnections = 8`):

| Stage | Bound / constant | Purpose |
| --- | --- | --- |
| Server per-line read/write | `ioTimeoutSeconds = 2 s` | Prevents slow peers from tying up a worker |
| Main-thread queue wait | `IPCMainThreadBridge.claimTimeout = 3 s` | Withdraws unstarted requests if main thread stalls |
| Main-thread completion wait | `IPCMainThreadBridge.finishTimeout = 1 s` | Bounds wait once main thread claims the ticket |
| Single-instance forward | `AppDelegate.forwardTimeoutSeconds = 5 s` | Bounds second-launch forwarding stall |
| CLI client overall timeout | `FantasmaIPCClient.defaultTimeoutSeconds = 10 s` | Exceeds server worst-case (`2 + 4 + 2 s`) so real server errors arrive cleanly |

---

## Theme memoization and in-place engine updates

- **Theme memoization (`TerminalSurface.swift`):** `TerminalSurface.themeCache: [String: TerminalTheme]` caches converted `TerminalTheme` values by theme name on `@MainActor`. Repeated cold summons under `clear_on_open = true`, opening multiple tiled windows, and system light/dark flips reuse the cached `TerminalTheme` instead of re-resolving and re-converting palette definitions.
- **O(1) catalog lookup (`ThemeCatalog.swift`):** `ThemeCatalog.bundled` sorts `GhosttyThemeCatalog.allThemes` (400+ themes) once at static initialization and builds two hash maps: `byName` (exact match) and `byKey` (lowercased, whitespace-collapsed match). Levenshtein `editDistance` in `suggestions(for:)` runs only when reporting diagnostics for an unknown theme name.
- **In-place theme switching:** `TerminalSurface.applyTheme(named:)` calls `controller.setTheme(_:)`, which no-ops on identical themes and swaps palette colors in place without rebuilding the Metal surface or killing live shells.
- **In-place font zoom (`FontZoom.swift`):** `⌘=`/`⌘+`/`⌘-`/`⌘0` dispatch Ghostty binding actions (`increase_font_size:1`, `decrease_font_size:1`, `reset_font_size`, clamped to `4...64 pt`) instead of mutating `TerminalSurfaceOptions.fontSize` (which forces a coordinator teardown and shell restart).
- **Minimal config-reload rebuilds (`AppDelegate.swift`):** `reloadConfig()` only rebuilds the float surface when `mayReleaseFloatSurface()` allows teardown *and* `floatNeedsRebuild(...)` sees a non-live change (`fontSize`, `padding`, `fontFamily`, `copyOnSelect`, `linkUrl`, `shellIntegration`, or `command` without a CLI override).

---

## `SummonGate` debounce and focus recovery

[`Sources/Fantasma/SummonGate.swift`](../Sources/Fantasma/SummonGate.swift) and [`Sources/Fantasma/AppDelegate.swift`](../Sources/Fantasma/AppDelegate.swift) replace fixed focus latches with a bounded, generation-tagged state machine:

| Mechanism | Constant / limit | Why it exists |
| --- | --- | --- |
| Reopen double-fire debounce | `0.2 s` (`ProcessInfo.processInfo.systemUptime`) in `applicationShouldHandleReopen` | Prevents launcher/hotkey double-fires from summoning and immediately hiding on one tap |
| Self-reopen guard | `!gate.armed && window.isVisible` | Prevents Fantasma's own `NSWorkspace.shared.open(appURL)` activation request from toggling the float off |
| First activation retry | `0.07 s` (`retryDelay` when `attemptsLeft >= maxAttempts - 1`) | Recovers within a run-loop beat when macOS initially rejects `NSApp.activate` |
| Subsequent activation retries | `0.25 s`, up to `maxAttempts = 6` | Rides out tiling WM (`yabai`) focus bounces without spinning the main thread |
| LaunchServices reopen escalation | Fired once when `attemptsLeft <= 4` (`lsReopenFired`) | Grants system activation eligibility when plain `NSApp.activate(ignoringOtherApps: true)` is refused |
| Final bounded recovery | `0.3 s` delay, `gate.grantRetry(attempts: 2)`, once per summon (`finalActivationRetryUsed`) | Prevents "visible window with dead input" while keeping total retries strictly finite |
| Focus-responder retry | `0.05 s` interval, max `10` attempts (`scheduleFocusAttempt`) | Waits for `TerminalView` mount until `window.firstResponder !== window`, stopping immediately on success or `findBar?.isShown == true` |
| Arm-hold stability window | `1.0 s` (`scheduleArmHold`) | Waits past observed `~0.2–0.3 s` WM focus bounce before arming focus-loss dismissal and clearing `floatHasUnseenOutput` / `floatHasFinishedCommand` |
| Stale-callback cancellation | `summonGeneration` & `focusGeneration` (`UInt64`) + `cancelSummonTimers()` | Every `show()`, `hide()`, or quit prompt immediately cancels pending `DispatchWorkItem`s and invalidates queued callbacks |

---

## `BusyTitle` and `ForegroundActivity` polling budgets

Fantasma keeps foreground-process inspection off hot paths and turns it off completely when windows are not visible:

### Normal tiled windows (`NormalWindowController.swift`, `BusyTitle.swift`)

- **Cadence:** one `Timer` per visible `NormalWindowController` at `BusyTitle.pollInterval = 0.5 s` (2 Hz) with **`tolerance = 0.1 s`** (`pollInterval / 5`), letting macOS coalesce wake-ups for energy efficiency. Added to `RunLoop.main` in `.common` mode.
- **Occlusion gating (`windowDidChangeOcclusionState`):** calls `stopTitlePolling()` as soon as `!window.occlusionState.contains(.visible)` (minimized, covered, or on another Space) and `startTitlePolling()` only when visible again. Background tiled windows incur **zero** polling CPU.
- **Per-tick work:** reads `terminalView.foregroundPid`, resolves the executable basename via `BusyTitle.processName(for:)` (`proc_pidpath` into a stack-allocated 4,096-byte buffer; fallback `proc_name` with `2 * MAXCOMLEN + 1` bytes), checks locked `shellPid` equality in O(1), and writes `window.title` **only when the formatted string changed** (`window.title != title`).

### Float window (`OverlayWindow`, `TerminalSurface.swift`)

- **Zero steady-state polling:** the float's title is permanently `"fantasma-float"` (matched by `yabai` rules), so it runs no `BusyTitle` timer.
- **Bounded startup shell discovery (`TerminalSurface.learnShell`):** for non-custom commands, checks every **`0.1 s`** up to **`100` attempts (10 s maximum)** until `activity.shellPid` locks, stopping immediately on the first match—or earlier as soon as zsh shell integration emits OSC 7 and calls `activity.promptShown(pid:)`.
- **On-demand sampling:** once `shellPid` is known, `sampleForeground()` runs only at discrete lifecycle events (`hide()`, `reloadConfig()`, `windowShouldClose`, and `applicationShouldTerminate`).

---

## `DebugLog` 1 MB truncation cap

[`Sources/Fantasma/DebugLog.swift`](../Sources/Fantasma/DebugLog.swift) writes diagnostic transitions to `~/Library/Logs/fantasma.log` with bounded disk and CPU cost:

- **Hard size cap:** `maxBytes: UInt64 = 1_000_000` (1 MB). Before appending each line, `fstat(fd, &st)` checks `st.st_size > maxBytes` and calls `ftruncate(fd, 0)` to reset the file in place.
- **Low-overhead POSIX I/O:** uses `Darwin.open(..., O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK, 0o600)` and raw `Darwin.write` without Objective-C exception wrappers or buffered streams, and reuses a single `@MainActor` `DateFormatter` (`HH:mm:ss.SSS`, `en_US_POSIX`).
- **Transition-only volume:** logs only infrequent lifecycle events (summon/focus/arm, hide, hotkey registration/rebind, config reload failures, IPC server startup/takeover, find open/close, command finish)—never per-keystroke, per-frame, or per-poll ticks.

---

## `FloatFrameState` persistence debouncing and memory reclamation

### Event-boundary frame persistence (`AppDelegate.swift`, `FloatFrameState.swift`, `EdgeResizeControllerView.swift`)

Interactive dragging (`OverlayDragBar` / `EdgeResizeControllerView.dragMove`) and edge resizing (`EdgeResizeControllerView.resize`) update `window.setFrame` / `window.setFrameOrigin` directly during mouse tracking and perform **zero disk I/O per drag event**.

`AppDelegate.persistFloatFrame()` writes `~/Library/Application Support/Fantasma/state.toml` atomically only at three coarse lifecycle boundaries:

1. `windowDidEndLiveResize(_:)` — once on mouse-up after an edge/corner resize completes.
2. `hide()` — once when the float leaves the screen (capturing plain drag-moves).
3. `applicationWillTerminate(_:)` — once on quit (capturing quit-without-hide).

Writes are skipped entirely when `config.rememberFrame == false`, while a CLI one-shot frame override is active (`preOneShotFrame != nil`), or when the float is orphaned off-screen (`window.screen == nil`).

### Metal & scrollback reclamation

Each live `TerminalSurface` configures `scrollback-limit = 10000000` (10 MB) and hosts a Ghostty Metal layer. When `clear_on_open = true` and the float hides idle, `AppDelegate.releaseFloatSurface()` tears down the `TerminalSurface`, removes its `ObjectIdentifier` from `LastWorkingDirectory`, closes `FindBarController`, and sets `window?.contentView = nil` so the Metal layer and scrollback buffers are released between summons rather than retained invisibly.

---

## Profiling runbook

### 1. Measure summon-to-focus latency via `fantasma.log`

Every summon records millisecond-resolution timestamps in `~/Library/Logs/fantasma.log` (`HH:mm:ss.SSS`).

Watch live transitions while summoning and hiding:

```bash
tail -f ~/Library/Logs/fantasma.log
```

A healthy warm summon (`clear_on_open = false`) produces:

```text
[12:34:56.102] show: window presented
[12:34:56.103] show: surface attached
[12:34:56.106] activation focused — arm hold starts
[12:34:57.108] armed
```

Compute summon-to-focus (`show: window presented` → `activation focused — arm hold starts`) and attach deltas (`show: window presented` → `show: surface attached`) directly from the log:

```bash
python3 - "$HOME/Library/Logs/fantasma.log" <<'PY'
import datetime, re, sys

pat = re.compile(r"^\[(\d\d:\d\d:\d\d\.\d\d\d)\] (.*)$")
presented = attached = None

def parse_ms(ts):
    t = datetime.datetime.strptime(ts, "%H:%M:%S.%f")
    return ((t.hour * 3600 + t.minute * 60 + t.second) * 1000) + t.microsecond / 1000.0

with open(sys.argv[1], encoding="utf-8") as fh:
    for line in fh:
        m = pat.match(line.strip())
        if not m:
            continue
        ms, msg = parse_ms(m.group(1)), m.group(2)
        if msg == "show: window presented":
            presented, attached = ms, None
        elif msg == "show: surface attached" and presented is not None:
            attached = ms - presented
        elif msg == "activation focused — arm hold starts" and presented is not None:
            total = ms - presented
            print(f"attach={attached or 0:.1f}ms  summon_to_focus={total:.1f}ms")
            presented = attached = None
PY
```

What to look for:

- **Warm `attach` > 5 ms or `summon_to_focus` > 50 ms:** check whether `activation retry` or `requesting LS reopen activation` appeared between `surface attached` and `activation focused` (indicating WM focus contention or activation refusal) or whether `clear_on_open = true` caused a cold surface rebuild.
- **Cold `attach` > 250 ms:** inspect user shell startup files (`~/.zshenv`, `~/.zshrc`) or slow `GhosttyTheme` / font lookups.

### 2. Profile CPU, hitches, and memory with Xcode Instruments (`xctrace`)

Always profile a Release app bundle (`scripts/build-app.sh`) rather than a debug build, and store trace outputs in an SSD-backed scratch directory (avoid `/tmp` on tmpfs systems):

```bash
export TMPDIR="${HOME}/.cache/fantasma/tmp"
mkdir -p "$TMPDIR"
TRACE_DIR="${HOME}/.cache/fantasma/traces"
mkdir -p "$TRACE_DIR"
```

1. **CPU hotspots (`Time Profiler`):** attach to the running `Fantasma` process while exercising 10+ summon/hide cycles, scrolling large output, opening `⌘F` find, and switching themes in Settings:
   ```bash
   PID="$(pgrep -x -U "$(id -u)" Fantasma | head -n 1)"
   xcrun xctrace record \
     --template 'Time Profiler' \
     --attach "$PID" \
     --time-limit 30s \
     --output "$TRACE_DIR/fantasma-cpu.trace"
   ```
   Verify that steady-state idle CPU (float hidden, tiled windows occluded) is near 0% and that `BusyTitle.processName(for:)` only appears when a tiled window is visible.

2. **Main-thread stalls & resize smoothness (`Animation Hitches`):** record while dragging `OverlayDragBar`, edge-resizing via `EdgeResizeControllerView` (which calls `windowDidResize` → `TerminalSurface.fitToSize()`), and running cold vs warm summons:
   ```bash
   xcrun xctrace record \
     --template 'Animation Hitches' \
     --attach "$PID" \
     --time-limit 20s \
     --output "$TRACE_DIR/fantasma-hitches.trace"
   ```

3. **Memory & Metal view reclamation (`Allocations` / `Leaks`):** record across repeated summon/hide rounds (`clear_on_open = true`) and tiled window open/close cycles:
   ```bash
   xcrun xctrace record \
     --template 'Allocations' \
     --attach "$PID" \
     --time-limit 30s \
     --output "$TRACE_DIR/fantasma-alloc.trace"
   ```
   Confirm that after hiding an idle float (`releaseFloatSurface()`) or closing a `NormalWindowController`, no stale `TerminalSurface`, `FindBarController`, `NormalWindowController`, or `LastWorkingDirectory` entries accumulate in heap snapshots.

Open traces in Instruments with `open "$TRACE_DIR/fantasma-cpu.trace"`, or export summary tables headlessly with `xcrun xctrace export --input "$TRACE_DIR/fantasma-cpu.trace" --toc`.

---

## Related documentation

- [Architecture overview](ARCHITECTURE.md)
- [Security model and verification](SECURITY.md)
- [Configuration reference](configuration.md)
- [Local GUI and Accessibility smoke test](local-gui-smoke.md)
