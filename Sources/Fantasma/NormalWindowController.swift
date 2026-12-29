import AppKit

/// One normal, titled terminal window (R19): standard level, yabai tiles
/// it like any app (KTD17), hosts its own shell. Closing the window —
/// button, Cmd+W, or the shell exiting — ends that window's shell only.
@MainActor
final class NormalWindowController: NSObject, NSWindowDelegate {
    static let defaultSize = NSSize(width: 900, height: 600)

    let window: NSWindow
    /// Internal so the app layer can wire working-directory tracking and
    /// read the surface's identity without another pass-through property.
    let surface: TerminalSurface
    private let findBar: FindBarController
    /// Polls the surface's foreground pid so the title tracks the running
    /// command. Runs only while the window can be seen.
    private var titlePollTimer: Timer?
    private var closed = false
    var onClosed: ((NormalWindowController) -> Void)?

    /// `workingDirectory` seeds the surface's shell with a starting
    /// directory (nil spawns at home) — new windows open where the most
    /// recently active surface last was.
    init(config: FantasmaConfig, workingDirectory: String? = nil, commandOverride: String? = nil) {
        window = NSWindow(
            contentRect: NSRect(origin: .zero, size: NormalWindowController.defaultSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = BusyTitle.idleTitle
        window.isReleasedWhenClosed = false
        if config.backgroundOpacity < 1.0 {
            window.isOpaque = false
            window.backgroundColor = .clear
        }
        if !config.normalTitleBar {
            // Full-size content with a transparent, hidden title bar AND
            // hidden traffic lights: "no title bar" means chrome-less. ⌘W
            // (local monitor) and ⌘M still close/miniaturize.
            window.styleMask.insert(.fullSizeContentView)
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.standardWindowButton(.closeButton)?.isHidden = true
            window.standardWindowButton(.miniaturizeButton)?.isHidden = true
            window.standardWindowButton(.zoomButton)?.isHidden = true
        }
        surface = TerminalSurface(
            frame: NSRect(origin: .zero, size: NormalWindowController.defaultSize),
            config: config,
            workingDirectory: workingDirectory,
            commandOverride: commandOverride
        )
        findBar = FindBarController(surface: surface)
        super.init()

        surface.onShellExit = { [weak self] in
            self?.close()
        }
        window.contentView = surface.terminalView
        findBar.attach(to: surface.terminalView)
        window.delegate = self
        startTitlePolling()
    }

    func show() {
        // A normal window is a full app citizen: the regular policy brings
        // the menu bar (Fantasma -> Settings…, Cmd+,) while it is focused.
        NSApp.setActivationPolicy(.regular)
        surface.fitToSize()
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        surface.focus()
    }

    /// Routes a font-zoom keypress (⌘=/⌘+/⌘−/⌘0) to this window's surface.
    func applyFontZoom(_ direction: FontZoom.Direction) {
        surface.applyFontZoom(direction)
    }

    /// Applies a theme to this window's surface in place; a system
    /// appearance switch must not kill the window's live shell.
    func applyTheme(named name: String) {
        surface.applyTheme(named: name)
    }

    /// ⌘F: open/refocus/close the scrollback find bar.
    func toggleFind() {
        findBar.toggle()
    }

    /// Closes an idle window at once and asks first when that would stop a
    /// running command.
    func requestClose() {
        guard windowShouldClose(window) else { return }
        close()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard !closed else { return true }
        let foreground = surface.sampleForeground()
        guard foreground.isRunningCommand else { return true }
        guard window.attachedSheet == nil else { return false }
        let alert = ForegroundActivity.stopAlert(
            question: "Close this window?", action: "Close", names: [foreground.name]
        )
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            self?.close()
        }
        return false
    }

    /// Explicit close: tears the surface down (expected teardown — this
    /// window's shell ends but the app stays up) and notifies the owner.
    func close() {
        guard !closed else { return }
        closed = true
        stopTitlePolling()
        // End the engine search before the surface it is bound to goes away.
        findBar.close()
        surface.teardown()
        // The shell can exit by itself while the question is still showing.
        if let sheet = window.attachedSheet { window.endSheet(sheet) }
        window.orderOut(nil)
        let finished = self
        onClosed?(finished)
    }

    func windowWillClose(_ notification: Notification) {
        close()
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        if window.occlusionState.contains(.visible) {
            startTitlePolling()
        } else {
            stopTitlePolling()
        }
    }

    // MARK: - Busy-state title (justty port)

    /// Block-based timer with `[weak self]` avoids retaining the controller
    /// across the run loop; invalidates itself automatically if the controller
    /// is deallocated without going through `close()`.
    private func startTitlePolling() {
        guard !closed, titlePollTimer == nil else { return }
        let timer = Timer(
            timeInterval: BusyTitle.pollInterval,
            repeats: true
        ) { [weak self] timer in
            guard let self else {
                timer.invalidate()
                return
            }
            MainActor.assumeIsolated {
                self.titlePollTick()
            }
        }
        timer.tolerance = BusyTitle.pollInterval / 5
        // Common mode keeps ticking while menus are tracked or a window
        // drag runs, where the default mode would pause the poll.
        RunLoop.main.add(timer, forMode: .common)
        titlePollTimer = timer
        titlePollTick()
    }

    private func stopTitlePolling() {
        titlePollTimer?.invalidate()
        titlePollTimer = nil
    }

    private func titlePollTick() {
        guard !closed else {
            stopTitlePolling()
            return
        }
        refreshTitleFromForeground()
    }

    private func refreshTitleFromForeground() {
        let foreground = surface.sampleForeground()
        let title = BusyTitle.displayTitle(
            isBusy: foreground.isBusy, foregroundName: foreground.name, directory: surface.directory
        )
        if window.title != title {
            window.title = title
        }
    }
}
