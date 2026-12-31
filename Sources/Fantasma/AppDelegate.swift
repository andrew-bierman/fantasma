import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: OverlayWindow?
    var surface: TerminalSurface?
    private weak var dragBar: OverlayDragBar?
    private var findBar: FindBarController?
    private var gate = SummonGate()
    private var activationRetry: DispatchWorkItem?
    private var armHold: DispatchWorkItem?
    private var summonGeneration: UInt64 = 0
    private var focusGeneration: UInt64 = 0
    private var lsReopenFired = false
    private var finalActivationRetryUsed = false
    private var keyMonitor: Any?
    private var statusItem: NSStatusItem?
    private var settingsWindow: NSWindow?
    private var updateCheckInFlight = false
    private var reopenTimestamp: TimeInterval?
    private var isQuitting = false
    private var isAskingToQuit = false
    /// A command was running when the float was hidden, and the float has not
    /// been shown since.
    private var floatHasUnseenOutput = false
    /// A long command ended in the hidden float; the menu-bar ghost shows a dot.
    private var floatHasFinishedCommand = false {
        didSet { if floatHasFinishedCommand != oldValue { updateStatusIcon() } }
    }
    private lazy var finishNotifier = FinishNotifier(
        center: SystemNoticeCenter { [weak self] id in self?.bringForward(terminal: id) },
        ringBell: { TerminalSurface.ringBell() }
    )
    private var normalWindows: [NormalWindowController] = []
    /// Keeps the float up when it loses focus. Starts from `--pin`.
    private(set) var pinned: Bool
    private let launchCommandOverride: String?
    private var config = FantasmaConfigLoader.load()
    private lazy var globalHotkey = GlobalHotkey { [weak self] in self?.toggle() }
    private var appearanceObservation: NSKeyValueObservation?
    private var ipcServer: FantasmaIPCServer?
    /// True while an updated instance is starting: the socket and hotkey
    /// belong to it unless its launch fails.
    private var handedOffToUpdate = false
    /// Binding macOS refused at launch, kept so it can be retried once a
    /// previous instance has exited.
    private var refusedLaunchHotkey: String?
    /// OSC 7 reports from every live surface; new float shells and new
    /// normal windows spawn in the most recently active surface's cwd.
    private var cwdTracker = LastWorkingDirectory()

    private let cornerRadius: CGFloat = 14

    /// Returns whether Fantasma can safely downgrade from `.regular` back to
    /// `.accessory` without hiding the menu bar out from under an active
    /// normal window, visible float, or visible Settings window.
    nonisolated static func shouldDowngradeToAccessory(
        hasNormalWindows: Bool,
        floatVisible: Bool,
        settingsVisible: Bool
    ) -> Bool {
        !hasNormalWindows && !floatVisible && !settingsVisible
    }

    /// Resolves the next live config on reload, preserving `previous.hotkey`
    /// when the reloaded file had an invalid `hotkey` value (which the config
    /// loader drops to `""` alongside an `.invalidValue` diagnostic).
    nonisolated static func resolvedReloadConfig(
        previous: FantasmaConfig,
        loaded: FantasmaConfigLoadResult
    ) -> FantasmaConfig? {
        guard loaded.primaryReadable else { return nil }
        var next = loaded.config
        // `hasInvalidHotkey` tracks the last `hotkey` line, so an invalid line
        // followed by an explicit `hotkey =` still clears the binding.
        if next.hotkey.isEmpty, loaded.hasInvalidHotkey {
            next.hotkey = previous.hotkey
        }
        return next
    }

    /// What a reload must report to its caller for problems visible in the
    /// loaded file. Nil when the file was read and its hotkey is usable.
    nonisolated static func reloadFailure(for loaded: FantasmaConfigLoadResult) -> String? {
        guard loaded.primaryReadable else {
            return "The config file could not be read. The previous settings are still active."
        }
        guard loaded.hasInvalidHotkey else { return nil }
        let detail = loaded.diagnostics
            .last(where: { $0.key == "hotkey" && $0.kind == .invalidValue })?
            .message ?? "Invalid value for 'hotkey'"
        return "Settings were reloaded, but the hotkey was rejected. \(detail)"
    }

    /// Whether a reload changed something the float can only pick up from a
    /// new surface. Themes are excluded because they apply in place, and
    /// `command` is ignored while a launch override decides what runs.
    nonisolated static func floatNeedsRebuild(
        previous: FantasmaConfig,
        current: FantasmaConfig,
        hasCommandOverride: Bool
    ) -> Bool {
        current.fontSize != previous.fontSize
            || current.padding != previous.padding
            || current.fontFamily != previous.fontFamily
            || current.copyOnSelect != previous.copyOnSelect
            || current.linkUrl != previous.linkUrl
            || current.shellIntegration != previous.shellIntegration
            || (!hasCommandOverride && current.command != previous.command)
    }

    enum FloatShellExitAction: Equatable, Sendable {
        case quit
        case retireFloat
    }

    /// The float's shell exiting quits the app (R10), except while tiled
    /// windows are open: quitting would kill their running shells.
    nonisolated static func floatShellExitAction(hasNormalWindows: Bool) -> FloatShellExitAction {
        hasNormalWindows ? .retireFloat : .quit
    }

    enum OccupiedSocketAction: Equatable, Sendable {
        case forward(IPCRequest)
        case launch
    }

    /// What a launch does when another instance already owns the IPC socket.
    ///
    /// A plain LaunchServices launch (parent is launchd, no options) keeps
    /// launching: updaters up to 0.4.32 start the new version while the old
    /// one still holds the socket and then quit, so forwarding and exiting
    /// would leave nothing running.
    nonisolated static func occupiedSocketAction(
        command: String?,
        pinned: Bool,
        launchedByLaunchd: Bool
    ) -> OccupiedSocketAction {
        if launchedByLaunchd, command == nil, !pinned { return .launch }
        if let command { return .forward(IPCRequest(action: .newWindow, command: command)) }
        return .forward(IPCRequest(action: .toggleFloat))
    }

    /// Bounds how long a hung running instance can stall a second launch.
    nonisolated static let forwardTimeoutSeconds = 5

    /// Only an acknowledged request lets this process exit in favour of the
    /// running instance.
    nonisolated static func forwardSucceeded(_ result: Result<IPCResponse, FantasmaIPCError>) -> Bool {
        guard case .success(let response) = result else { return false }
        return response.ok
    }

    /// Reply for a request the main thread started but has not finished.
    /// Actions that would be wrong to repeat count as accepted, so scripts do
    /// not retry them; a reload is safe to repeat and its outcome is unknown.
    nonisolated static func stillRunningResponse(for action: IPCAction) -> IPCResponse {
        switch action {
        case .newWindow, .toggleFloat, .togglePin, .openSettings, .tileFloat, .floatWindow:
            return IPCResponse(ok: true)
        case .reloadConfig:
            return IPCResponse(
                ok: false,
                error: "Fantasma is still reloading its configuration. The result is not known yet."
            )
        }
    }

    enum CommandShortcutAction: Equatable, Sendable {
        case toggleFind
        case newNormalWindow
        case closeWindow
        case openSettings
        case quit
    }

    /// The character a shortcut is matched against. `charactersIgnoringModifiers`
    /// ignores Command, so on a layout whose keys change under Command (Dvorak –
    /// QWERTY ⌘, most non-Latin ones) it names the wrong key; there the
    /// character comes from `applying` with Command, keeping Shift for ⌘+.
    /// Everywhere else, and if Command gives nothing, it is `ignoringModifiers`.
    nonisolated static func shortcutCharacters(
        ignoringModifiers: String?,
        modifierFlags: NSEvent.ModifierFlags,
        applying: (NSEvent.ModifierFlags) -> String?
    ) -> String? {
        guard applying(.command) != applying([]),
              let remapped = applying(modifierFlags.intersection(.shift).union(.command)),
              !remapped.isEmpty else { return ignoringModifiers }
        return remapped
    }

    /// Matches plain Cmd shortcuts while ignoring `.function` and `.capsLock`
    /// flags and case-folding the character (from `shortcutCharacters`) so
    /// shortcuts keep working with Caps Lock active. Cmd+N and Cmd+Q are matched
    /// here, not left to the menu bar: the engine binds both and would take them
    /// first.
    nonisolated static func commandShortcutAction(
        characters: String?,
        modifierFlags: NSEvent.ModifierFlags
    ) -> CommandShortcutAction? {
        let flags = modifierFlags
            .intersection(.deviceIndependentFlagsMask)
            .subtracting([.function, .capsLock])
        guard flags == .command else { return nil }
        switch characters?.lowercased() {
        case "f":
            return .toggleFind
        case "n":
            return .newNormalWindow
        case "w":
            return .closeWindow
        case ",":
            return .openSettings
        case "q":
            return .quit
        default:
            return nil
        }
    }

    /// Matches Shift+Cmd+P with the same tolerance as `commandShortcutAction`.
    /// Matched here for the same reason: the menu bar would get the key after
    /// the engine.
    nonisolated static func isTogglePinShortcut(
        characters: String?,
        modifierFlags: NSEvent.ModifierFlags
    ) -> Bool {
        let flags = modifierFlags
            .intersection(.deviceIndependentFlagsMask)
            .subtracting([.function, .capsLock])
        return flags == [.command, .shift] && characters?.lowercased() == "p"
    }

    /// Whether unpinning must hide the float itself. A visible float without
    /// the keyboard has no focus loss left to hide it. One still being summoned
    /// is left to the summon, which ends with the float focused.
    nonisolated static func shouldHideOnUnpin(
        floatVisible: Bool,
        floatIsKey: Bool,
        appIsActive: Bool,
        isSummoning: Bool
    ) -> Bool {
        floatVisible && !isSummoning && !(floatIsKey && appIsActive)
    }

    init(commandOverride: String? = nil, pinned: Bool = false) {
        self.launchCommandOverride = commandOverride
        self.pinned = pinned
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Accessory first: flipping the policy while active resigns active
        // immediately (KTD3).
        NSApp.setActivationPolicy(.accessory)

        // Before any window, shell or hotkey exists: a second launch hands
        // its request to the running instance and exits. Requests that arrive
        // meanwhile wait on the main queue until launching finishes.
        if startIPCServer() == .alreadyListening {
            resolveOccupiedSocket()
        }

        let visibleFrame = NSScreen.main?.visibleFrame
            ?? NSScreen.screens.first?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let frame = OverlayGeometry.frame(
            for: visibleFrame,
            // Precedence (see FloatFrameState): config wins over the
            // persisted frame, the persisted frame wins over defaults.
            config: FloatFrameState.merged(
                into: config,
                state: config.rememberFrame
                    ? FloatFrameState.load(path: FloatFrameState.defaultPath())
                    : nil,
                visibleFrame: visibleFrame
            )
        )
        let window = OverlayWindow(
            contentRect: frame,
            styleMask: [.borderless, .resizable],
            backing: .buffered,
            defer: false
        )
        // Yabai/AX-visible title for the title-scoped tile exemption (R18,
        // KTD15); invisible in the borderless window itself.
        window.title = "fantasma-float"
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.contentMinSize = OverlayGeometry.minimumSize

        attachSurface(to: window, frame: NSRect(origin: .zero, size: frame.size))

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(windowDidResize(_:)),
            name: NSWindow.didResizeNotification,
            object: window
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(windowDidEndLiveResize(_:)),
            name: NSWindow.didEndLiveResizeNotification,
            object: window
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(focusLost(_:)),
            name: NSWindow.didResignKeyNotification,
            object: window
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(windowDidBecomeKey(_:)),
            name: NSWindow.didBecomeKeyNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(focusLost(_:)),
            name: NSApplication.didResignActiveNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenParametersDidChange(_:)),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )

        // A borderless window has no menu bar to carry key equivalents
        // (KTD6); normal windows need the same treatment for Cmd+W.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            let isFloat = event.window === self.window
            let normal = isFloat ? nil : self.normalWindows.first(where: { $0.window === event.window })
            guard isFloat || normal != nil else { return event }

            let characters = Self.shortcutCharacters(
                ignoringModifiers: event.charactersIgnoringModifiers,
                modifierFlags: event.modifierFlags,
                applying: { event.characters(byApplyingModifiers: $0) }
            )

            // Zoom keys first (⌘=/⌘+/⌘−/⌘0 and numeric keypad equivalents);
            // these allow .shift (for ⌘+) and .numericPad while rejecting
            // other modifiers like Option/Control.
            if let direction = FontZoom.Direction.from(
                characters: characters,
                modifierFlags: event.modifierFlags
            ) {
                if isFloat {
                    self.surface?.applyFontZoom(direction)
                } else {
                    normal?.applyFontZoom(direction)
                }
                return nil
            }

            if Self.isTogglePinShortcut(characters: characters, modifierFlags: event.modifierFlags) {
                // A held key must not flip the pin back and forth.
                if !event.isARepeat { self.togglePinFromMenu(nil) }
                return nil
            }

            if TileFloat.isTileFloatShortcut(characters: characters, modifierFlags: event.modifierFlags) {
                if !event.isARepeat { self.toggleTileFloatFromMenu(nil) }
                return nil
            }

            guard let action = Self.commandShortcutAction(
                characters: characters,
                modifierFlags: event.modifierFlags
            ) else {
                return event
            }
            switch action {
            case .toggleFind:
                if isFloat {
                    self.toggleFloatFindBar()
                } else {
                    normal?.toggleFind()
                }
            case .newNormalWindow:
                self.openNormalWindow()
            case .closeWindow:
                if isFloat {
                    self.hide()
                } else {
                    normal?.requestClose()
                }
            case .openSettings:
                self.openSettings(nil)
            case .quit:
                NSApp.terminate(nil)
            }
            return nil
        }

        // System light/dark switch: retint theme pairs live, no restart
        // (deliverImmediately — napping accessory apps drop coalesced posts).
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(systemAppearanceChanged(_:)),
            name: .appleInterfaceThemeChanged,
            object: nil,
            suspensionBehavior: .deliverImmediately
        )
        appearanceObservation = NSApplication.shared.observe(\.effectiveAppearance, options: []) { [weak self] _, _ in
            guard let self else { return }
            Task { @MainActor in
                self.applyCurrentSystemAppearance()
            }
        }

        self.window = window
        show()
        NSApp.mainMenu = AppMenus.main(target: self)
        syncStatusMenu()
        registerGlobalHotkey()
    }

    private func syncStatusMenu() {
        guard config.menuBarIcon else {
            if let statusItem {
                NSStatusBar.system.removeStatusItem(statusItem)
                self.statusItem = nil
            }
            return
        }
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.menu = AppMenus.status(target: self)
        statusItem = item
        updateStatusIcon()
    }

    private func updateStatusIcon() {
        guard let button = statusItem?.button else { return }
        button.image = MenuBarGhost.makeImage(dot: floatHasFinishedCommand)
        button.setAccessibilityLabel(floatHasFinishedCommand ? "Fantasma, a command finished" : "Fantasma")
    }

    @objc func toggleFloatFromMenu(_ sender: Any?) {
        toggle()
    }

    @objc func togglePinFromMenu(_ sender: Any?) {
        setFloatPinned(!pinned)
    }

    @objc func newWindowFromMenu(_ sender: Any?) {
        openNormalWindow()
    }

    @objc func openSettings(_ sender: Any?) {
        if !pinned, window?.isVisible == true { hide() }
        if settingsWindow?.isVisible != true {
            if let previous = settingsWindow {
                NotificationCenter.default.removeObserver(
                    self,
                    name: NSWindow.willCloseNotification,
                    object: previous
                )
            }
            let settings = makeSettingsWindow { [weak self] () -> String? in
                guard let self else { return nil }
                if let failure = self.reloadConfig() { return failure }
                self.settingsWindow?.close()
                return nil
            }
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(settingsWindowWillClose(_:)),
                name: NSWindow.willCloseNotification,
                object: settings
            )
            settings.center()
            settingsWindow = settings
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func settingsWindowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow, closing === settingsWindow else { return }
        NotificationCenter.default.removeObserver(
            self,
            name: NSWindow.willCloseNotification,
            object: closing
        )
        settingsWindow = nil
        DispatchQueue.main.async { [weak self] in
            self?.downgradeToAccessoryIfAppropriate()
        }
    }

    private func downgradeToAccessoryIfAppropriate() {
        guard NSApp.activationPolicy() != .accessory else { return }
        if Self.shouldDowngradeToAccessory(
            hasNormalWindows: !normalWindows.isEmpty,
            floatVisible: window?.isVisible == true,
            settingsVisible: settingsWindow?.isVisible == true
        ) {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    /// Resolves the running `.app` bundle even when launched via a symlink
    /// outside the bundle (e.g. `/opt/homebrew/bin/fantasma`).
    nonisolated static func resolveRunningAppBundle(
        executablePath: String? = Bundle.main.executablePath ?? CommandLine.arguments.first,
        bundleURL: URL = Bundle.main.bundleURL
    ) -> URL? {
        FantasmaCLI.resolveAppBundleURL(
            executablePath: executablePath ?? "",
            bundleURL: bundleURL
        )
    }

    /// Runs a modal alert from an async context; true when the first button
    /// was chosen.
    private static func confirm(_ alert: NSAlert) async -> Bool {
        await runOutsideMainQueue { alert.runModal() == .alertFirstButtonReturn }
    }

    /// Runs `body` from the run loop instead of a main-queue job. A modal
    /// loop nested in a main-actor task never drains the main queue, which
    /// would stall terminals, summons and IPC until the alert is dismissed.
    static func runOutsideMainQueue(_ body: @escaping @MainActor @Sendable () -> Bool) async -> Bool {
        await withCheckedContinuation { continuation in
            RunLoop.main.perform(inModes: [.common]) {
                continuation.resume(returning: MainActor.assumeIsolated { body() })
            }
        }
    }

    @objc func checkForUpdates(_ sender: Any?) {
        guard !updateCheckInFlight else { return }
        guard let appBundleURL = Self.resolveRunningAppBundle() else {
            let alert = NSAlert()
            alert.messageText = "Couldn’t check for updates"
            alert.informativeText = "Updates can only be installed when running Fantasma.app."
            alert.addButton(withTitle: "OK")
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
            return
        }
        updateCheckInFlight = true
        let menuItem = sender as? NSMenuItem
        let menuTitle = menuItem?.title
        menuItem?.title = "Checking for Updates…"
        let current = Bundle(url: appBundleURL)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
        Task {
            defer {
                updateCheckInFlight = false
                if let menuTitle { menuItem?.title = menuTitle }
            }
            let alert = NSAlert()
            var installing = false
            do {
                switch try await UpdateChecker.check(currentVersion: current) {
                case .available(let release):
                    alert.messageText = "Fantasma \(release.version) is available"
                    alert.informativeText = "Save any terminal work before installing. Fantasma will relaunch to finish the update."
                    alert.addButton(withTitle: "Install and Relaunch")
                    alert.addButton(withTitle: "Later")
                    NSApp.activate(ignoringOtherApps: true)
                    guard await Self.confirm(alert) else { return }
                    installing = true
                    menuItem?.title = "Installing Update…"
                    try await UpdateInstaller.install(
                        release,
                        replacing: appBundleURL,
                        willLaunch: { [weak self] in self?.handOffToUpdate() },
                        launchFailed: { [weak self] in self?.resumeAfterFailedUpdate() }
                    )
                    NSApp.terminate(nil)
                    return
                case .current:
                    alert.messageText = "Fantasma is up to date"
                    alert.informativeText = "You have Fantasma \(current)."
                }
            } catch {
                let errorAlert = NSAlert()
                errorAlert.messageText = installing ? "Couldn’t install the update" : "Couldn’t check for updates"
                errorAlert.informativeText = error.localizedDescription
                errorAlert.addButton(withTitle: "OK")
                NSApp.activate(ignoringOtherApps: true)
                _ = await Self.confirm(errorAlert)
                return
            }
            alert.addButton(withTitle: "OK")
            NSApp.activate(ignoringOtherApps: true)
            _ = await Self.confirm(alert)
        }
    }

    /// Frees the socket and hotkey so the updated instance can claim them.
    private func handOffToUpdate() {
        handedOffToUpdate = true
        ipcServer?.stop()
        globalHotkey.unregister()
    }

    private func resumeAfterFailedUpdate() {
        handedOffToUpdate = false
        startIPCServer()
        registerGlobalHotkey()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // An ended float shell and an installed update have both decided already.
        guard !isQuitting, !handedOffToUpdate else { return .terminateNow }
        guard !isAskingToQuit else { return .terminateCancel }
        let surfaces = [surface].compactMap { $0 } + normalWindows.map(\.surface)
        let running = surfaces.map { $0.sampleForeground() }.filter(\.isRunningCommand)
        guard !running.isEmpty else { return .terminateNow }
        isAskingToQuit = true
        // The float must neither fight the question for focus nor hide behind it.
        cancelSummonTimers()
        let alert = ForegroundActivity.stopAlert(
            question: "Quit Fantasma?", action: "Quit", names: running.map(\.name)
        )
        // Read before the question takes it. Nil while another app is active.
        let previousKey = sender.keyWindow
        sender.activate(ignoringOtherApps: true)
        Task {
            let quit = await Self.confirm(alert)
            isAskingToQuit = false
            sender.reply(toApplicationShouldTerminate: quit)
            if !quit { restoreKeyboard(to: previousKey) }
        }
        return .terminateLater
    }

    /// Gives the keyboard back after a cancelled quit. The float goes through
    /// `show()`, which restarts the summon the question interrupted; it is also
    /// the fallback when no window had the keyboard or that window has closed.
    private func restoreKeyboard(to previous: NSWindow?) {
        if let previous, previous !== window, previous.isVisible {
            previous.makeKeyAndOrderFront(nil)
        } else if window?.isVisible == true {
            show()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        isQuitting = true
        ipcServer?.stop()
        DistributedNotificationCenter.default().removeObserver(self)
        appearanceObservation?.invalidate()
        appearanceObservation = nil
        globalHotkey.unregister()
        // Last frame of the session; earlier writes already captured
        // hides and resize-ends, this covers quit-without-hide.
        persistFloatFrame()
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        findBar?.close()
        findBar = nil
        if let surface {
            cwdTracker.remove(ObjectIdentifier(surface))
        }
        surface?.teardown()
        surface = nil
        // Snapshot + clear before closing: close() mutates normalWindows
        // through onClosed, and mutating during enumeration traps.
        let closing = normalWindows
        normalWindows.removeAll()
        for controller in closing {
            controller.window.delegate = nil
            controller.close()
        }
    }

    @objc private func windowDidResize(_ notification: Notification) {
        surface?.fitToSize()
    }

    @objc private func windowDidEndLiveResize(_ notification: Notification) {
        // A drag-resize is a deliberate size choice; remember it even if
        // the app never hides before quitting.
        persistFloatFrame()
    }

    @objc private func focusLost(_ notification: Notification) {
        guard !pinned, !isAskingToQuit else { return }
        switch gate.focusLost() {
        case .hide:
            fantasmaLog("focus lost → hide")
            hide()
        case .reattempt:
            // Never resurrect a hidden window; only fight back while visible.
            guard let window, window.isVisible, activationRetry == nil, armHold == nil else { return }
            fantasmaLog("focus lost during summon → re-activate")
            activateAttempt()
        case .ignore:
            break
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        // Cmd-Tab back to a hidden Fantasma must re-summon the float —
        // activation alone leaves the app active with no visible window
        // and dead input. Ignore activation during our own hide path or
        // when a normal tiled window is already visible.
        guard !pinned, !isQuitting, !isAskingToQuit, settingsWindow?.isVisible != true, let window else { return }
        if !window.isVisible {
            guard !normalWindows.contains(where: { $0.window.isVisible }) else { return }
            show()
        } else if !gate.armed, activationRetry == nil, armHold == nil {
            // Fresh launch: LaunchServices activation arrived after show()'s
            // handshake ran; complete it now.
            activateAttempt()
        }
    }

    private func makeIPCServer() -> FantasmaIPCServer {
        FantasmaIPCServer(socketPath: FantasmaIPC.defaultSocketPath()) { [weak self] request in
            IPCMainThreadBridge.run(
                notRun: IPCResponse(
                    ok: false,
                    error: "Fantasma is busy and did not run this request. Try again."
                ),
                stillRunning: AppDelegate.stillRunningResponse(for: request.action),
                work: { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self, !self.isQuitting else {
                            return IPCResponse(ok: false, error: "Fantasma is shutting down.")
                        }
                        return self.handleIPCRequest(request)
                    }
                }
            )
        }
    }

    /// Starts (or restarts) the IPC server; nil on success.
    @discardableResult
    private func startIPCServer() -> FantasmaIPCError? {
        let server = ipcServer ?? makeIPCServer()
        ipcServer = server
        do {
            try server.start()
            return nil
        } catch {
            let failure = error as? FantasmaIPCError ?? .ioError(error.localizedDescription)
            if failure != .alreadyListening {
                fantasmaLog("ipc server failed to start: \(failure.localizedDescription)")
            }
            return failure
        }
    }

    /// Another instance owns the socket: hand it this launch and exit, or
    /// keep launching and take the socket over once that instance is gone.
    private func resolveOccupiedSocket() {
        fantasmaLog("another instance is listening on the ipc socket")
        let action = Self.occupiedSocketAction(
            command: launchCommandOverride,
            pinned: pinned,
            launchedByLaunchd: getppid() == 1
        )
        if case .forward(let request) = action {
            let result = FantasmaIPCClient.send(
                request,
                timeoutSeconds: Self.forwardTimeoutSeconds
            )
            if Self.forwardSucceeded(result) {
                exit(0)
            }
            fantasmaLog("could not forward launch to the running instance: \(result)")
        }
        scheduleIPCTakeover(attemptsLeft: 30)
    }

    private func scheduleIPCTakeover(attemptsLeft: Int) {
        guard attemptsLeft > 0 else {
            fantasmaLog("ipc socket still in use; running without ipc")
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            guard let self, !self.isQuitting, !self.handedOffToUpdate else { return }
            guard self.startIPCServer() == nil else {
                self.scheduleIPCTakeover(attemptsLeft: attemptsLeft - 1)
                return
            }
            fantasmaLog("ipc socket taken over")
            if let hotkey = self.refusedLaunchHotkey, self.config.hotkey.isEmpty {
                self.config.hotkey = hotkey
                self.registerGlobalHotkey()
            }
        }
    }

    private func handleIPCRequest(_ request: IPCRequest) -> IPCResponse {
        switch request.action {
        case .newWindow:
            openNormalWindow(commandOverride: request.command)
            return IPCResponse(ok: true)
        case .toggleFloat:
            toggle(oneShotFrame: request.frame?.toFloatFrameState())
            return IPCResponse(ok: true)
        case .togglePin:
            setFloatPinned(!pinned)
            return IPCResponse(ok: true)
        case .openSettings:
            openSettings(nil)
            return IPCResponse(ok: true)
        case .reloadConfig:
            let failure = reloadConfig()
            return IPCResponse(ok: failure == nil, error: failure)
        case .tileFloat:
            return tileFloatResponse()
        case .floatWindow:
            return floatWindowResponse()
        }
    }

    /// Tile Float / Float Window over IPC: `ok` on success, the refusal
    /// reason as `error` otherwise (no float session, busy float, …).
    private func tileFloatResponse() -> IPCResponse {
        if let error = tileFloat() {
            return IPCResponse(ok: false, error: error)
        }
        return IPCResponse(ok: true)
    }

    private func floatWindowResponse() -> IPCResponse {
        if let error = floatWindow() {
            return IPCResponse(ok: false, error: error)
        }
        return IPCResponse(ok: true)
    }

    /// System appearance flipped: apply the pair's matching side to every
    /// live surface in place (shells keep running). The controller no-ops
    /// on repeated identical themes, so duplicate posts are harmless.
    @objc private func systemAppearanceChanged(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            self?.applyCurrentSystemAppearance()
        }
    }

    private func applyCurrentSystemAppearance() {
        let name = TerminalSurface.effectiveThemeName(for: config)
        if let surface {
            surface.applyTheme(named: name)
            dragBar?.terminalBackground = surface.backgroundColor
        }
        for controller in normalWindows {
            controller.applyTheme(named: name)
        }
    }

    /// Applies the config file to the running app. Returns what went wrong
    /// (unreadable file, rejected or unavailable hotkey), or nil.
    private func reloadConfig() -> String? {
        let previous = config
        let loaded = FantasmaConfigLoader.loadWithDiagnostics()
        // An unreadable primary config is a transient failure, not the
        // user clearing their settings — keep the previous config intact.
        guard let nextConfig = Self.resolvedReloadConfig(previous: previous, loaded: loaded) else {
            fantasmaLog("config read failed; keeping previous config")
            return Self.reloadFailure(for: loaded)
        }
        var failure = Self.reloadFailure(for: loaded)
        if loaded.config.hotkey.isEmpty, loaded.hasInvalidHotkey,
           let invalidHotkey = loaded.diagnostics.last(where: { $0.key == "hotkey" && $0.kind == .invalidValue }) {
            fantasmaLog("ignoring invalid hotkey during reload (\(invalidHotkey.message)); keeping previous binding \"\(previous.hotkey)\"")
        }
        config = nextConfig
        guard config != previous else { return failure }
        syncStatusMenu()
        // Before the early returns below: a hotkey-only edit must rebind too.
        if HotkeyParser.changed(previous: previous.hotkey, current: config.hotkey) {
            refusedLaunchHotkey = nil
            let rebound = globalHotkey.rebind(from: previous.hotkey, to: config.hotkey)
            config.hotkey = rebound.active
            failure = rebound.failure ?? failure
        }
        let themeChanged = config.theme != previous.theme
            || config.themeLight != previous.themeLight
            || config.themeDark != previous.themeDark
        if themeChanged {
            let themeName = TerminalSurface.effectiveThemeName(for: config)
            for controller in normalWindows {
                controller.applyTheme(named: themeName)
            }
            if let surface {
                surface.applyTheme(named: themeName)
                dragBar?.terminalBackground = surface.backgroundColor
            }
        }
        // Hard rule: live shells survive a reload. New windows already read
        // `config` at creation, so every future surface picks up the new
        // values with no further work. Theme changes apply in place above;
        // the one safe full rebuild is an idle float's surface under
        // clear_on_open — that shell dies on the next hide anyway, so
        // rebuilding it now honors font/padding/link/command changes
        // immediately. A busy float picks them up after that hide.
        guard let window, mayReleaseFloatSurface() else { return failure }
        if !window.isVisible {
            releaseFloatSurface()
            return failure
        }
        let needsRebuild = Self.floatNeedsRebuild(
            previous: previous,
            current: config,
            hasCommandOverride: launchCommandOverride != nil
        )
        guard needsRebuild, surface != nil else { return failure }
        releaseFloatSurface()
        attachSurface(to: window, frame: NSRect(origin: .zero, size: window.frame.size))
        // Re-anchor input only when the float already owns it; never steal
        // focus from another app because a config file changed.
        if window.isKeyWindow {
            focusContent()
        }
        return failure
    }

    private func openNormalWindow(commandOverride: String? = nil) {
        let spawnDirectory = cwdTracker.spawnDirectory()
        if !pinned, window?.isVisible == true {
            hide()
        }
        let controller = NormalWindowController(
            config: config,
            workingDirectory: spawnDirectory,
            commandOverride: commandOverride ?? launchCommandOverride
        )
        trackWorkingDirectory(of: controller.surface)
        trackFinishedCommands(of: controller.surface)
        wireNormalController(controller)
        // The shell can report its directory before the window becomes key.
        cwdTracker.activate(ObjectIdentifier(controller.surface))
        controller.show()
    }

    /// Registers a normal window with the app: close/detach bookkeeping
    /// and the secondary-click menu. Shared by fresh windows and Tile
    /// Float promotions.
    private func wireNormalController(_ controller: NormalWindowController) {
        controller.surface.onSecondaryClick = { [weak self, weak controller] event in
            guard let self, let controller else { return false }
            return self.showTerminalContextMenu(for: event, in: controller.surface.terminalView)
        }
        controller.onClosed = { [weak self] finished in
            guard let self else { return }
            self.normalWindows.removeAll { $0 === finished }
            // Drop the closed window's surface entry so its identifier is
            // not retained after close.
            self.cwdTracker.remove(ObjectIdentifier(finished.surface))
            // Last normal window closed: drop the menu bar by returning to
            // accessory only when neither the float nor Settings is visible.
            self.downgradeToAccessoryIfAppropriate()
        }
        controller.onDetached = { [weak self] detached in
            guard let self else { return }
            self.normalWindows.removeAll { $0 === detached }
            // Do not downgrade to .accessory here: floatWindow() immediately
            // shows the float, and flipping policy while active resigns active
            // immediately (KTD3). hide() handles downgrading when the float closes.
        }
        normalWindows.append(controller)
    }

    @objc private func windowDidBecomeKey(_ notification: Notification) {
        // Menu bar presence follows the focused window: a normal window
        // upgrades to .regular (menu bar appears); the overlay never
        // downgrades while active — losing the menu bar mid-activation
        // would resign and self-hide.
        guard let focused = notification.object as? NSWindow else { return }
        // Key status also marks the cwd-tracking "last active" surface:
        // whichever window the user is typing in is where new shells open.
        if focused === window, let surface {
            cwdTracker.activate(ObjectIdentifier(surface))
        } else if let normal = normalWindows.first(where: { $0.window === focused }) {
            cwdTracker.activate(ObjectIdentifier(normal.surface))
        }
        if normalWindows.contains(where: { $0.window === focused }) {
            NSApp.setActivationPolicy(.regular)
        }
    }

    private func floatShellExited(_ exited: TerminalSurface) {
        guard !isQuitting else { return }
        switch Self.floatShellExitAction(hasNormalWindows: !normalWindows.isEmpty) {
        case .quit:
            isQuitting = true
            NSApp.terminate(nil)
        case .retireFloat:
            // Next turn: this runs inside the surface's own close callback.
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.isQuitting, self.surface === exited else { return }
                fantasmaLog("float shell exited with tiled windows open → hide")
                self.hide()
                // hide() keeps the surface under clear_on_open = false; the
                // dead one must go so the next summon starts a new shell.
                self.releaseFloatSurface()
            }
        }
    }

    /// Whether the float's shell may end now. Everything short of quitting
    /// and an exited shell asks this before `releaseFloatSurface()`.
    private func mayReleaseFloatSurface() -> Bool {
        ForegroundActivity.mayReleaseFloat(
            requested: config.clearOnOpen,
            isRunningCommand: surface?.sampleForeground().isRunningCommand == true,
            hasUnseenOutput: floatHasUnseenOutput
        )
    }

    /// Ends the float's shell and drops its views; the next summon attaches
    /// a fresh surface.
    private func releaseFloatSurface() {
        guard let surface else { return }
        floatHasUnseenOutput = false
        floatHasFinishedCommand = false
        findBar?.close()
        findBar = nil
        cwdTracker.remove(ObjectIdentifier(surface))
        surface.teardown()
        self.surface = nil
        // Release the dead Metal view tree instead of retaining it as
        // invisible contentView content between summons.
        window?.contentView = nil
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let settingsWindow, settingsWindow.isVisible {
            settingsWindow.makeKeyAndOrderFront(nil)
            return false
        }
        // Our own LS activation request (see activateAttempt) lands here
        // while the summon handshake is running: do not treat it as a
        // toggle — it would hide the float we are trying to summon.
        if let window, window.isVisible, !gate.armed {
            return false
        }
        // Launcher double-fire debounce (~200 ms) so one hotkey tap cannot
        // toggle twice (KTD4).
        let now = ProcessInfo.processInfo.systemUptime
        if let last = reopenTimestamp, now - last < 0.2 {
            return false
        }
        reopenTimestamp = now
        toggle()
        return false
    }

    // MARK: - Surface lifecycle

    /// Creates a fresh float surface and wires its callbacks. The view is
    /// not mounted yet — `mountFloatSurface` puts it in the float window.
    private func makeFloatSurface() -> TerminalSurface {
        let surface = TerminalSurface(
            frame: NSRect(origin: .zero, size: window?.frame.size ?? OverlayGeometry.defaultSize),
            config: config,
            // Summon continuity: spawn where the most recently active
            // surface last was (its last OSC 7 report), else home.
            workingDirectory: cwdTracker.spawnDirectory(),
            commandOverride: launchCommandOverride
        )
        trackWorkingDirectory(of: surface)
        trackFinishedCommands(of: surface)
        surface.onShellExit = { [weak self, weak surface] in
            guard let surface else { return }
            self?.floatShellExited(surface)
        }
        surface.onSecondaryClick = { [weak self] event in
            guard let self, let surface = self.surface else { return false }
            return self.showTerminalContextMenu(for: event, in: surface.terminalView)
        }
        return surface
    }

    private func attachSurface(to window: NSWindow, frame: NSRect) {
        mountFloatSurface(makeFloatSurface(), to: window, frame: frame)
    }

    /// Mounts an existing surface into the float window: rounded container,
    /// drag bar, edge resizer and a fresh find bar. Reparenting the
    /// terminal view does not rebuild the Ghostty surface (verified in
    /// libghostty-spm: `viewDidMoveToWindow` only synchronizes metrics
    /// when a surface already exists), so the shell, scrollback, cwd,
    /// font zoom and theme all survive the move.
    private func mountFloatSurface(_ surface: TerminalSurface, to window: NSWindow, frame: NSRect) {
        // The terminal view renders into its own Metal layer, which does not
        // inherit corner clipping; a plain container owns the rounded mask.
        let container = NSView(frame: frame)
        container.wantsLayer = true
        container.layer?.cornerRadius = cornerRadius
        container.layer?.masksToBounds = true
        container.autoresizingMask = [.width, .height]
        let terminalHeight = max(0, frame.height - OverlayDragBar.height)
        surface.terminalView.frame = NSRect(x: 0, y: 0, width: frame.width, height: terminalHeight)
        surface.terminalView.autoresizingMask = [.width, .height]
        container.addSubview(surface.terminalView)
        let dragBar = OverlayDragBar(
            frame: NSRect(x: 0, y: terminalHeight, width: frame.width, height: OverlayDragBar.height)
        )
        dragBar.terminalBackground = surface.backgroundColor
        dragBar.autoresizingMask = [.width, .minYMargin]
        container.addSubview(dragBar)
        self.dragBar = dragBar
        window.contentView = container

        let edgeResizer = EdgeResizeControllerView(frame: frame)
        edgeResizer.translatesAutoresizingMaskIntoConstraints = false
        edgeResizer.shouldPassThroughCommandClick = { [weak self, weak edgeResizer] localPoint in
            guard let self else { return false }
            if self.surface?.isHoveringLink == true {
                return true
            }
            if let findBar = self.findBar, findBar.isShown, let edgeResizer {
                let panelRect = edgeResizer.convert(findBar.panel.bounds, from: findBar.panel)
                if panelRect.contains(localPoint) {
                    return true
                }
            }
            return false
        }
        container.addSubview(edgeResizer)
        NSLayoutConstraint.activate([
            edgeResizer.topAnchor.constraint(equalTo: container.topAnchor),
            edgeResizer.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            edgeResizer.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            edgeResizer.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        ])

        self.surface = surface
        // A surface returning from a tiled window (Float Window) still
        // carries the normal window's onShellExit / onSecondaryClick;
        // restore the float's so a spontaneous shell death hides the
        // float instead of closing a detached controller.
        surface.onShellExit = { [weak self, weak surface] in
            guard let surface else { return }
            self?.floatShellExited(surface)
        }
        surface.onSecondaryClick = { [weak self] event in
            guard let self, let surface = self.surface else { return false }
            return self.showTerminalContextMenu(for: event, in: surface.terminalView)
        }
        // When attaching into an already-key float (e.g. re-summon after
        // clear_on_open teardown or live reloadConfig rebuild), windowDidBecomeKey
        // already fired while surface was nil; activate now so OSC 7 updates
        // advance lastKnown.
        if window.isKeyWindow {
            cwdTracker.activate(ObjectIdentifier(surface))
        }
        // Find bar rides the surface lifecycle: a torn-down surface ended
        // its engine search thread, so every mount starts with a fresh,
        // closed bar bound to the new surface.
        let findBar = FindBarController(surface: surface)
        findBar.attach(to: surface.terminalView)
        self.findBar = findBar
    }

    /// Feeds this surface's OSC 7 reports into the shared tracker, keyed
    /// by identity; activation and spawn paths read the same identity.
    private func trackWorkingDirectory(of surface: TerminalSurface) {
        let id = ObjectIdentifier(surface)
        surface.onWorkingDirectoryChange = { [weak self] path in
            self?.cwdTracker.record(id, directory: path)
        }
    }

    private func trackFinishedCommands(of surface: TerminalSurface) {
        surface.onCommandFinished = { [weak self, weak surface] exitCode, seconds in
            guard let self, let surface else { return }
            self.commandFinished(in: surface, exitCode: exitCode, seconds: seconds)
        }
    }

    private func commandFinished(in terminal: TerminalSurface, exitCode: Int?, seconds: Double) {
        let isFocused = NSApp.isActive && terminal.terminalView.window?.isKeyWindow == true
        let notice = FinishNotice.decide(
            exitCode: exitCode, seconds: seconds, notifyAfter: config.notifyAfter, isFocused: isFocused
        )
        fantasmaLog("command finished: \(notice?.title ?? "no notice")")
        guard let notice else { return }
        if terminal === surface, window?.isVisible != true { floatHasFinishedCommand = true }
        let folder = terminal.directory.map { ($0 as NSString).lastPathComponent } ?? ""
        Task { await finishNotifier.send(notice, folder: folder, id: terminal.id) }
    }

    /// Shows the terminal a clicked notice came from; one that has closed since
    /// is ignored.
    func bringForward(terminal id: String) {
        if surface?.id == id {
            if window?.isVisible == true { activateAttempt() } else { show() }
        } else if let controller = normalWindows.first(where: { $0.surface.id == id }) {
            // Clicking activates the app, which may have summoned the float.
            if !pinned, window?.isVisible == true { hide() }
            controller.window.deminiaturize(nil)
            controller.window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private var preOneShotFrame: NSRect?

    @objc private func screenParametersDidChange(_ notification: Notification) {
        guard let window, window.isVisible else { return }
        clampFloatToVisibleScreens()
    }

    private func clampFloatToVisibleScreens() {
        guard let window else { return }
        let visibleFrames = NSScreen.screens.map(\.visibleFrame)
        guard let preferred = NSScreen.main?.visibleFrame
            ?? window.screen?.visibleFrame
            ?? visibleFrames.first else { return }
        let clamped = OverlayGeometry.clampedFrame(
            window.frame,
            visibleFrames: visibleFrames,
            preferredVisibleFrame: preferred
        )
        if clamped != window.frame {
            window.setFrame(clamped, display: window.isVisible)
        }
    }

    /// Best-effort snapshot of the float's current frame into the state
    /// file. Called on hide, live-resize end, and quit; a failed write is
    /// logged, never fatal. Skips persisting if the window is orphaned
    /// off-screen (`window.screen == nil`).
    private func persistFloatFrame() {
        guard config.rememberFrame, preOneShotFrame == nil, let window else { return }
        guard let visibleFrame = window.screen?.visibleFrame else { return }
        let state = FloatFrameState.from(frame: window.frame, visibleFrame: visibleFrame)
        do {
            try state.store(path: FloatFrameState.defaultPath())
        } catch {
            fantasmaLog("float frame persist failed: \(error)")
        }
    }

    // MARK: - Show / hide / toggle

    private func toggle(oneShotFrame: FloatFrameState? = nil) {
        guard let window else { return }
        if window.isVisible {
            hide()
        } else {
            show(oneShotFrame: oneShotFrame)
        }
    }

    /// Pins or unpins the float for the rest of this run. A hidden float stays
    /// hidden either way.
    func setFloatPinned(_ on: Bool) {
        guard on != pinned else { return }
        pinned = on
        fantasmaLog(on ? "float pinned" : "float unpinned")
        guard !on, let window, window.isVisible else { return }
        let isSummoning = activationRetry != nil || armHold != nil
        if Self.shouldHideOnUnpin(
            floatVisible: window.isVisible,
            floatIsKey: window.isKeyWindow,
            appIsActive: NSApp.isActive,
            isSummoning: isSummoning
        ) {
            hide()
        } else if !gate.armed, !isSummoning {
            // Clicking into a pinned float does not finish a summon that gave
            // up; finish it now so the next focus loss hides the float.
            activateAttempt()
        }
    }

    private func show(oneShotFrame: FloatFrameState? = nil) {
        guard !isAskingToQuit, let window else { return }
        summonGeneration &+= 1
        let generation = summonGeneration
        gate.showRequested()
        cancelSummonTimers()
        finalActivationRetryUsed = false
        lsReopenFired = false
        if let oneShotFrame {
            applyOneShotFrame(oneShotFrame)
        }
        clampFloatToVisibleScreens()
        // Present the window in this pass. Building the surface (SPM config
        // parse ×2 + PTY + login shell fork) blocks the main thread for
        // ~100–200 ms; making the window key first puts the rounded float
        // on screen within a frame and the shell streams in right after.
        window.makeKeyAndOrderFront(nil)
        fantasmaLog("show: window presented")
        DispatchQueue.main.async { [weak self] in
            guard let self,
                  self.summonGeneration == generation,
                  let window = self.window,
                  window.isVisible else { return }
            if self.surface == nil {
                self.attachSurface(
                    to: window,
                    frame: NSRect(origin: .zero, size: window.frame.size)
                )
            }
            self.focusContent()
            fantasmaLog("show: surface attached")
            self.activateAttempt(generation: generation)
        }
    }

    /// One-shot frame override from the CLI (`+toggle-float --width …`).
    /// Delivered over the authenticated local IPC socket; wins over config and
    /// persisted state for a single summon without overwriting `state.toml`.
    private func applyOneShotFrame(_ oneShot: FloatFrameState) {
        guard let window,
              let visible = NSScreen.main?.visibleFrame
                  ?? window.screen?.visibleFrame
                  ?? NSScreen.screens.first?.visibleFrame else { return }
        if preOneShotFrame == nil {
            preOneShotFrame = window.frame
        }
        let target = OverlayGeometry.oneShotFrame(
            current: window.frame,
            override: oneShot,
            visibleFrame: visible
        )
        window.setFrame(target, display: false)
        fantasmaLog("one-shot frame: \(Int(target.width))x\(Int(target.height)) @ \(Int(target.minX)),\(Int(target.minY))")
    }

    /// Fight for focus until it actually sticks, instead of assuming a fixed
    /// latch is long enough: launch activation and WM focus bounce can both
    /// arrive later than any constant we pick.
    private func activateAttempt(generation: UInt64? = nil) {
        let generation = generation ?? summonGeneration
        guard summonGeneration == generation, let window, !gate.dismissed else { return }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        switch gate.activationCheck(isActive: NSApp.isActive, isKey: window.isKeyWindow) {
        case .focused:
            fantasmaLog("activation focused — arm hold starts")
            scheduleArmHold(generation: generation)
        case .retry:
            fantasmaLog("activation retry in \(Self.retryDelay(for: gate.attemptsLeft))s (\(gate.attemptsLeft) left)")
            // NSApp.activate is refused outright on modern macOS unless the
            // system deems us activation-eligible; LaunchServices-mediated
            // activation (reopen on our own bundle) carries real system
            // rights and is the path that reliably works. Fire it after the
            // first plain attempt fails, once per summon.
            if gate.attemptsLeft <= 4, !lsReopenFired {
                lsReopenFired = true
                if let appURL = Self.resolveRunningAppBundle() {
                    fantasmaLog("requesting LS reopen activation")
                    NSWorkspace.shared.open(appURL)
                }
            }
            activationRetry?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.summonGeneration == generation else { return }
                self.activationRetry = nil
                self.activateAttempt(generation: generation)
            }
            activationRetry = work
            DispatchQueue.main.asyncAfter(
                deadline: .now() + Self.retryDelay(for: gate.attemptsLeft),
                execute: work
            )
        case .gaveUp:
            fantasmaLog("activation gave up: active=\(NSApp.isActive) key=\(window.isKeyWindow)")
            oneFinalActivationRetry(generation: generation)
        }
    }

    /// Give-up must never end as "visible but dead": one bounded re-arm —
    /// WM focus bounce usually settles within a beat. Used once per summon.
    private func oneFinalActivationRetry(generation: UInt64) {
        guard summonGeneration == generation, !finalActivationRetryUsed else { return }
        finalActivationRetryUsed = true
        gate.grantRetry()
        activationRetry?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.summonGeneration == generation else { return }
            self.activationRetry = nil
            self.activateAttempt(generation: generation)
        }
        activationRetry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    /// First retry lands quickly (a refused activate settles within a
    /// runloop turn); later retries back off for WM bounce.
    static func retryDelay(for attemptsLeft: Int) -> TimeInterval {
        attemptsLeft >= SummonGate().maxAttempts - 1 ? 0.07 : 0.25
    }

    private func scheduleArmHold(generation: UInt64) {
        armHold?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.summonGeneration == generation else { return }
            self.armHold = nil
            guard let window = self.window else { return }
            if self.gate.holdElapsed(isActive: NSApp.isActive, isKey: window.isKeyWindow) {
                fantasmaLog("armed")
                // Only now has anyone seen it: a float that flashes by keeps its shell.
                self.floatHasUnseenOutput = false
                self.floatHasFinishedCommand = false
            } else {
                fantasmaLog("focus lost mid-hold — re-attempting")
                self.activateAttempt(generation: generation)
            }
        }
        armHold = work
        // 1.0 s: sampled WM focus bounce (yabai restoring the terminal)
        // lands ~0.2–0.3 s AFTER a successful arm on this setup — a 0.5 s
        // hold arms right before the bounce and the float flashes away.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: work)
    }

    private func cancelSummonTimers() {
        activationRetry?.cancel()
        activationRetry = nil
        armHold?.cancel()
        armHold = nil
    }

    /// The terminal that has the keyboard, if any.
    var focusedSurface: TerminalSurface? {
        window?.isKeyWindow == true ? surface : focusedNormalWindow?.surface
    }

    var focusedNormalWindow: NormalWindowController? {
        normalWindows.first { $0.window.isKeyWindow }
    }

    func toggleFindInFocusedTerminal() {
        if window?.isKeyWindow == true {
            toggleFloatFindBar()
        } else {
            focusedNormalWindow?.toggleFind()
        }
    }

    private func toggleFloatFindBar() {
        guard let findBar else { return }
        findBar.toggle()
        if findBar.isShown {
            focusGeneration &+= 1
        }
    }

    private func focusContent() {
        // The Ghostty surface becomes first responder via its own focus
        // path; the binding lands only after the view mounts (KTD4).
        guard let window, let surface else { return }
        focusGeneration &+= 1
        let generation = focusGeneration
        scheduleFocusAttempt(
            generation: generation,
            window: window,
            surface: surface,
            remainingAttempts: 10
        )
    }

    private func scheduleFocusAttempt(
        generation: UInt64,
        window: OverlayWindow,
        surface: TerminalSurface,
        remainingAttempts: Int,
        isRetry: Bool = false
    ) {
        guard focusGeneration == generation,
              self.surface === surface,
              window.isVisible,
              findBar?.isShown != true else { return }
        if isRetry, window.firstResponder !== window {
            return
        }
        surface.focus()
        guard window.firstResponder === window, remainingAttempts > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self, weak window, weak surface] in
            guard let self, let window, let surface else { return }
            self.scheduleFocusAttempt(
                generation: generation,
                window: window,
                surface: surface,
                remainingAttempts: remainingAttempts - 1,
                isRetry: true
            )
        }
    }

    // MARK: - Tile Float / Float Window

    /// Moves the float's live surface into a fresh normal window at the
    /// float's frame. The float window is left empty and hidden; the
    /// next summon creates a fresh float shell. The float's saved frame
    /// is not persisted here — the frame did not change.
    /// Returns nil on success, or a refusal message.
    func tileFloat() -> String? {
        guard let surface else {
            return "No float session to tile. Summon the float first."
        }
        guard let window else { return "No float window." }
        let frame = window.frame
        let restoreFrame = preOneShotFrame
        preOneShotFrame = nil
        summonGeneration &+= 1
        focusGeneration &+= 1
        cancelSummonTimers()
        gate.hid()
        findBar?.close()
        findBar = nil
        window.orderOut(nil)
        if let restoreFrame {
            window.setFrame(restoreFrame, display: false)
        }
        window.contentView = nil
        self.surface = nil
        floatHasUnseenOutput = false
        floatHasFinishedCommand = false
        let clamped = OverlayGeometry.clampedFrame(
            frame,
            visibleFrames: NSScreen.screens.map(\.visibleFrame),
            preferredVisibleFrame: NSScreen.main?.visibleFrame ?? frame
        )
        let controller = NormalWindowController(config: config, surface: surface, frame: clamped)
        trackWorkingDirectory(of: surface)
        trackFinishedCommands(of: surface)
        wireNormalController(controller)
        cwdTracker.activate(ObjectIdentifier(surface))
        controller.show(at: clamped)
        return nil
    }

    /// Moves the focused normal window's surface back into the float.
    /// Refuses while the float holds a session with a running command;
    /// an idle float shell is released first. Returns nil on success,
    /// or a refusal message.
    func floatWindow() -> String? {
        guard let controller = focusedNormalWindow else {
            return "No tiled window is focused. Focus a tiled window first."
        }
        guard let window else { return "No float window." }
        if let surface {
            let sample = surface.sampleForeground()
            if let refusal = TileFloat.floatWindowRefusal(
                hasFloatSurface: true,
                isRunningCommand: sample.isRunningCommand,
                foregroundName: sample.name
            ) {
                return refusal
            }
            releaseFloatSurface()
        }
        let moving = controller.detach()
        mountFloatSurface(moving, to: window, frame: NSRect(origin: .zero, size: window.frame.size))
        show()
        return nil
    }

    /// The ⌘⇧T / menu / context-menu toggle: float → tiled, tiled → float.
    func toggleTileFloat() -> String? {
        switch TileFloat.direction(for: focusedTileFloatKind) {
        case .tileFloat: return tileFloat()
        case .floatWindow: return floatWindow()
        case nil: return "No terminal window is focused."
        }
    }

    var focusedTileFloatKind: TileFloat.FocusKind {
        if window?.isKeyWindow == true { return .float }
        if focusedNormalWindow != nil { return .normal }
        return .none
    }

    @objc func toggleTileFloatFromMenu(_ sender: Any?) {
        if let error = toggleTileFloat() {
            let alert = NSAlert()
            alert.messageText = "Couldn’t move the terminal"
            alert.informativeText = error
            alert.addButton(withTitle: "OK")
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    /// Right / Ctrl-click menu. Copy and Paste replace the engine's
    /// selection-only menu (and its right-click-to-engine behaviour when
    /// the mouse is not captured); the toggle item follows the focus.
    func showTerminalContextMenu(for event: NSEvent, in view: NSView) -> Bool {
        guard focusedSurface != nil || self.surface != nil else { return false }
        let targetKind: TileFloat.FocusKind
        if view.window === self.window {
            targetKind = .float
        } else if normalWindows.contains(where: { $0.window === view.window }) {
            targetKind = .normal
        } else {
            targetKind = focusedTileFloatKind
        }
        let menu = NSMenu()
        let copyItem = NSMenuItem(title: "Copy", action: Selector(("copy:")), keyEquivalent: "")
        copyItem.target = view
        menu.addItem(copyItem)
        let pasteItem = NSMenuItem(title: "Paste", action: Selector(("paste:")), keyEquivalent: "")
        pasteItem.target = view
        menu.addItem(pasteItem)
        menu.addItem(.separator())
        let toggleItem = NSMenuItem(
            title: TileFloat.menuTitle(for: targetKind),
            action: #selector(toggleTileFloatFromMenu(_:)),
            keyEquivalent: ""
        )
        toggleItem.target = self
        toggleItem.isEnabled = TileFloat.isEnabled(
            hasFloatSurface: self.surface != nil,
            focusedIsNormal: focusedNormalWindow != nil
        )
        menu.addItem(toggleItem)
        NSMenu.popUpContextMenu(menu, with: event, for: view)
        return true
    }

    private func hide() {
        // Dismiss the gate first: orderOut fires didResignKey, and an
        // armed gate would route that into a re-summon fight.
        summonGeneration &+= 1
        focusGeneration &+= 1
        cancelSummonTimers()
        gate.hid()
        guard let window, window.isVisible else { return }
        // Last frame before the float leaves the screen: hide is the only
        // persist point that sees a plain drag-move (no live resize).
        let restoreFrame = preOneShotFrame
        if restoreFrame == nil {
            persistFloatFrame()
        }
        fantasmaLog("hide")
        // End the search while the surface is still live; with clear_on_open
        // the bar is rebuilt fresh on the next summon anyway.
        findBar?.close()
        window.orderOut(nil)
        if let restoreFrame {
            preOneShotFrame = nil
            window.setFrame(restoreFrame, display: false)
        }
        // clear_on_open (R17): an idle shell dies here by design; the surface's
        // expected-teardown state keeps this off the quit path (KTD14).
        let isRunningCommand = surface?.sampleForeground().isRunningCommand == true
        floatHasUnseenOutput = floatHasUnseenOutput || isRunningCommand
        if mayReleaseFloatSurface() {
            releaseFloatSurface()
        } else if isRunningCommand {
            fantasmaLog("hide: kept the terminal, a command is running")
        }
        downgradeToAccessoryIfAppropriate()
    }

    /// Registers the configured hotkey from a clean state. A refused binding
    /// is dropped from the live config so the next reload tries it again
    /// instead of seeing no change.
    private func registerGlobalHotkey() {
        globalHotkey.unregister()
        refusedLaunchHotkey = nil
        guard !globalHotkey.register(config.hotkey) else { return }
        refusedLaunchHotkey = config.hotkey
        config.hotkey = ""
    }
}
