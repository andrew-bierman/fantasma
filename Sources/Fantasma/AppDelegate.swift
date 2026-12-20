import AppKit
import Carbon.HIToolbox

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: OverlayWindow?
    private var surface: TerminalSurface?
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
    private var normalWindows: [NormalWindowController] = []
    private let pinned: Bool
    private let launchCommandOverride: String?
    private var config = FantasmaConfigLoader.load()
    private var hotkeyRef: EventHotKeyRef?
    private var hotkeyHandler: EventHandlerRef?
    private var appearanceObservation: NSKeyValueObservation?
    private var ipcServer: FantasmaIPCServer?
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
        if next.hotkey.isEmpty,
           loaded.diagnostics.contains(where: { $0.key == "hotkey" && $0.kind == .invalidValue }) {
            next.hotkey = previous.hotkey
        }
        return next
    }

    enum CommandShortcutAction: Equatable, Sendable {
        case toggleFind
        case newNormalWindow
        case closeWindow
        case openSettings
        case quit
    }

    /// Matches plain Cmd shortcuts while ignoring `.function` and `.capsLock`
    /// flags and case-folding `charactersIgnoringModifiers` so shortcuts keep
    /// working with Caps Lock active.
    nonisolated static func commandShortcutAction(
        charactersIgnoringModifiers: String?,
        modifierFlags: NSEvent.ModifierFlags,
        isFloat: Bool
    ) -> CommandShortcutAction? {
        let flags = modifierFlags
            .intersection(.deviceIndependentFlagsMask)
            .subtracting([.function, .capsLock])
        guard flags == .command else { return nil }
        switch charactersIgnoringModifiers?.lowercased() {
        case "f":
            return .toggleFind
        case "n":
            return isFloat ? .newNormalWindow : nil
        case "w":
            return .closeWindow
        case ",":
            return .openSettings
        case "q":
            return isFloat ? .quit : nil
        default:
            return nil
        }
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

            // Zoom keys first (⌘=/⌘+/⌘−/⌘0 and numeric keypad equivalents);
            // these allow .shift (for ⌘+) and .numericPad while rejecting
            // other modifiers like Option/Control.
            if let direction = FontZoom.Direction.from(
                charactersIgnoringModifiers: event.charactersIgnoringModifiers,
                modifierFlags: event.modifierFlags
            ) {
                if isFloat {
                    self.surface?.applyFontZoom(direction)
                } else {
                    normal?.applyFontZoom(direction)
                }
                return nil
            }

            guard let action = Self.commandShortcutAction(
                charactersIgnoringModifiers: event.charactersIgnoringModifiers,
                modifierFlags: event.modifierFlags,
                isFloat: isFloat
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
                    normal?.close()
                }
            case .openSettings:
                self.openSettings(nil)
            case .quit:
                NSApp.terminate(nil)
            }
            return nil
        }

        startIPCServer()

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
        installMainMenu()
        syncStatusMenu()
        registerGlobalHotkey()
    }

    /// The menu bar only exists while Fantasma runs with the regular
    /// activation policy (a normal window is focused); the float returns to
    /// accessory, which hides it again.
    private func installMainMenu() {
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(
            title: "About Fantasma",
            action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            keyEquivalent: ""
        ))
        appMenu.addItem(.separator())
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettings(_:)), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(settingsItem)
        let updatesItem = NSMenuItem(title: "Check for Updates…", action: #selector(checkForUpdates(_:)), keyEquivalent: "")
        updatesItem.target = self
        appMenu.addItem(updatesItem)
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(
            title: "Quit Fantasma",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        ))
        appItem.submenu = appMenu

        let editItem = NSMenuItem()
        mainMenu.addItem(editItem)
        let editMenu = NSMenu(title: "Edit")
        editItem.submenu = editMenu
        editMenu.addItem(NSMenuItem(
            title: "Undo",
            action: Selector(("undo:")),
            keyEquivalent: "z"
        ))
        let redoItem = NSMenuItem(
            title: "Redo",
            action: Selector(("redo:")),
            keyEquivalent: "z"
        )
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)
        editMenu.addItem(.separator())
        editMenu.addItem(NSMenuItem(
            title: "Cut",
            action: #selector(NSText.cut(_:)),
            keyEquivalent: "x"
        ))
        editMenu.addItem(NSMenuItem(
            title: "Copy",
            action: #selector(NSText.copy(_:)),
            keyEquivalent: "c"
        ))
        editMenu.addItem(NSMenuItem(
            title: "Paste",
            action: #selector(NSText.paste(_:)),
            keyEquivalent: "v"
        ))
        editMenu.addItem(NSMenuItem(
            title: "Select All",
            action: #selector(NSText.selectAll(_:)),
            keyEquivalent: "a"
        ))

        let windowItem = NSMenuItem()
        mainMenu.addItem(windowItem)
        let windowMenu = NSMenu(title: "Window")
        windowItem.submenu = windowMenu
        let newWindowItem = NSMenuItem(title: "New Tiled Window", action: #selector(newWindowFromMenu(_:)), keyEquivalent: "n")
        newWindowItem.target = self
        windowMenu.addItem(newWindowItem)
        windowMenu.addItem(NSMenuItem(
            title: "Close Window",
            action: #selector(NSWindow.performClose(_:)),
            keyEquivalent: "w"
        ))
        windowMenu.addItem(NSMenuItem(
            title: "Minimize",
            action: #selector(NSWindow.performMiniaturize(_:)),
            keyEquivalent: "m"
        ))

        NSApp.mainMenu = mainMenu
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
        if let button = item.button {
            button.image = MenuBarGhost.makeImage()
            button.setAccessibilityLabel("Fantasma")
        }
        let menu = NSMenu()
        let toggleItem = NSMenuItem(title: "Show/Hide Float", action: #selector(toggleFloatFromMenu(_:)), keyEquivalent: "")
        toggleItem.target = self
        menu.addItem(toggleItem)
        let newWindowItem = NSMenuItem(title: "New Tiled Window", action: #selector(newWindowFromMenu(_:)), keyEquivalent: "")
        newWindowItem.target = self
        menu.addItem(newWindowItem)
        menu.addItem(.separator())
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettings(_:)), keyEquivalent: "")
        settingsItem.target = self
        menu.addItem(settingsItem)
        let updatesItem = NSMenuItem(title: "Check for Updates…", action: #selector(checkForUpdates(_:)), keyEquivalent: "")
        updatesItem.target = self
        menu.addItem(updatesItem)
        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: "Quit Fantasma", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        quitItem.target = NSApp
        menu.addItem(quitItem)
        item.menu = menu
        statusItem = item
    }

    @objc private func toggleFloatFromMenu(_ sender: Any?) {
        toggle()
    }

    @objc private func newWindowFromMenu(_ sender: Any?) {
        openNormalWindow()
    }

    @objc private func openSettings(_ sender: Any?) {
        if !pinned, window?.isVisible == true { hide() }
        if settingsWindow?.isVisible != true {
            if let previous = settingsWindow {
                NotificationCenter.default.removeObserver(
                    self,
                    name: NSWindow.willCloseNotification,
                    object: previous
                )
            }
            let settings = makeSettingsWindow { [weak self] in
                self?.reloadConfig()
                self?.settingsWindow?.close()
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

    @objc private func checkForUpdates(_ sender: Any?) {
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
                    guard alert.runModal() == .alertFirstButtonReturn else { return }
                    installing = true
                    menuItem?.title = "Installing Update…"
                    try await UpdateInstaller.install(release, replacing: appBundleURL)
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
                errorAlert.runModal()
                return
            }
            alert.addButton(withTitle: "OK")
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        isQuitting = true
        ipcServer?.stop()
        ipcServer = nil
        DistributedNotificationCenter.default().removeObserver(self)
        appearanceObservation?.invalidate()
        appearanceObservation = nil
        unregisterGlobalHotkey()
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
        guard !pinned else { return }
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
        guard !pinned, !isQuitting, settingsWindow?.isVisible != true, let window else { return }
        if !window.isVisible {
            guard !normalWindows.contains(where: { $0.window.isVisible }) else { return }
            show()
        } else if !gate.armed, activationRetry == nil, armHold == nil {
            // Fresh launch: LaunchServices activation arrived after show()'s
            // handshake ran; complete it now.
            activateAttempt()
        }
    }

    private final class IPCResultBox: @unchecked Sendable {
        private let lock = NSLock()
        private var value: IPCResponse

        init(_ initial: IPCResponse) {
            self.value = initial
        }

        func set(_ newValue: IPCResponse) {
            lock.lock()
            value = newValue
            lock.unlock()
        }

        func get() -> IPCResponse {
            lock.lock()
            defer { lock.unlock() }
            return value
        }
    }

    private func startIPCServer() {
        let server = FantasmaIPCServer(socketPath: FantasmaIPC.defaultSocketPath()) { [weak self] request in
            let fallback = IPCResponse(ok: false, error: "Fantasma is shutting down.")
            let box = IPCResultBox(IPCResponse(ok: false, error: "Fantasma did not respond to the IPC request in time."))
            let done = DispatchSemaphore(value: 0)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, !self.isQuitting else {
                        box.set(fallback)
                        done.signal()
                        return
                    }
                    box.set(self.handleIPCRequest(request))
                    done.signal()
                }
            }
            _ = done.wait(timeout: .now() + 5.0)
            return box.get()
        }
        do {
            try server.start()
            ipcServer = server
        } catch {
            fantasmaLog("ipc server failed to start: \(error.localizedDescription)")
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
        case .openSettings:
            openSettings(nil)
            return IPCResponse(ok: true)
        case .reloadConfig:
            reloadConfig()
            return IPCResponse(ok: true)
        }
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

    private func reloadConfig() {
        let previous = config
        let loaded = FantasmaConfigLoader.loadWithDiagnostics()
        // An unreadable primary config is a transient failure, not the
        // user clearing their settings — keep the previous config intact.
        guard let nextConfig = Self.resolvedReloadConfig(previous: previous, loaded: loaded) else {
            fantasmaLog("config read failed; keeping previous config")
            return
        }
        if loaded.config.hotkey.isEmpty,
           let invalidHotkey = loaded.diagnostics.first(where: { $0.key == "hotkey" && $0.kind == .invalidValue }) {
            fantasmaLog("ignoring invalid hotkey during reload (\(invalidHotkey.message)); keeping previous binding \"\(previous.hotkey)\"")
        }
        config = nextConfig
        guard config != previous else { return }
        syncStatusMenu()
        rebindHotkeyIfNeeded(previous: previous)
        let themeChanged = config.theme != previous.theme
            || config.themeLight != previous.themeLight
            || config.themeDark != previous.themeDark
        if themeChanged {
            let themeName = TerminalSurface.effectiveThemeName(for: config)
            for controller in normalWindows {
                controller.applyTheme(named: themeName)
            }
            if !config.clearOnOpen, let surface {
                surface.applyTheme(named: themeName)
                dragBar?.terminalBackground = surface.backgroundColor
            }
        }
        // Hard rule: live shells survive a reload. New windows already read
        // `config` at creation, so every future surface picks up the new
        // values with no further work. Theme changes apply in place above;
        // the one safe full rebuild is the float's surface under clear_on_open
        // — that shell dies on the next hide anyway, so rebuilding it now
        // honors theme/font/padding/link/command changes immediately.
        guard config.clearOnOpen, let window else { return }
        if !window.isVisible {
            if let surface {
                findBar?.close()
                findBar = nil
                cwdTracker.remove(ObjectIdentifier(surface))
                surface.teardown()
                self.surface = nil
                window.contentView = nil
            }
            return
        }
        let surfaceChanged = themeChanged
            || config.fontSize != previous.fontSize
            || config.padding != previous.padding
            || config.fontFamily != previous.fontFamily
            || config.copyOnSelect != previous.copyOnSelect
            || config.linkUrl != previous.linkUrl
            || config.command != previous.command
        guard surfaceChanged, let surface else { return }
        findBar?.close()
        findBar = nil
        cwdTracker.remove(ObjectIdentifier(surface))
        surface.teardown()
        self.surface = nil
        attachSurface(to: window, frame: NSRect(origin: .zero, size: window.frame.size))
        // Re-anchor input only when the float already owns it; never steal
        // focus from another app because a config file changed.
        if window.isKeyWindow {
            focusContent()
        }
    }

    /// Named phase: rebind the global hotkey when a reload changed it.
    /// Runs before the reload's early-return guards — a hotkey-only edit
    /// must rebind even when `clear_on_open` or a surface no-op would
    /// otherwise return. Invalid edits are rejected before tearing down the
    /// live hotkey, and Carbon register failure rolls back to the previous
    /// working combo so a live hotkey is never left dead.
    private func rebindHotkeyIfNeeded(previous: FantasmaConfig) {
        guard HotkeyParser.changed(previous: previous.hotkey, current: config.hotkey) else { return }
        if case .invalid(let rawValue) = HotkeyParser.parse(config.hotkey) {
            config.hotkey = previous.hotkey
            fantasmaLog("hotkey config \"\(rawValue)\" is invalid; keeping previous binding \"\(previous.hotkey)\"")
            return
        }
        unregisterGlobalHotkey()
        if registerHotkeyBinding(config.hotkey) {
            fantasmaLog("hotkey rebound: \"\(previous.hotkey)\" → \"\(config.hotkey)\"")
            return
        }
        if case .hotkey = HotkeyParser.parse(previous.hotkey),
           registerHotkeyBinding(previous.hotkey) {
            // Roll back the config field too, so +show-config and the next
            // reload compare against the binding that is actually live.
            config.hotkey = previous.hotkey
            fantasmaLog("rebind failed; kept previous binding \"\(previous.hotkey)\"")
        } else {
            config.hotkey = ""
            fantasmaLog("rebind failed; hotkey disabled")
        }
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
        normalWindows.append(controller)
        controller.show()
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

    private func quitFromShellExit() {
        guard !isQuitting else { return }
        isQuitting = true
        NSApp.terminate(nil)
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

    private func attachSurface(to window: NSWindow, frame: NSRect) {
        let surface = TerminalSurface(
            frame: frame,
            config: config,
            // Summon continuity: spawn where the most recently active
            // surface last was (its last OSC 7 report), else home.
            workingDirectory: cwdTracker.spawnDirectory(),
            commandOverride: launchCommandOverride
        )
        trackWorkingDirectory(of: surface)
        surface.onShellExit = { [weak self] in
            self?.quitFromShellExit()
        }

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

    private func show(oneShotFrame: FloatFrameState? = nil) {
        guard let window else { return }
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
        // clear_on_open (R17): the shell dies here by design; the surface's
        // expected-teardown state keeps this off the quit path (KTD14).
        if config.clearOnOpen {
            findBar = nil
            if let surface {
                cwdTracker.remove(ObjectIdentifier(surface))
            }
            surface?.teardown()
            surface = nil
            // Release the dead Metal view tree instead of retaining it as
            // invisible contentView content between summons.
            window.contentView = nil
        }
        downgradeToAccessoryIfAppropriate()
    }

    // MARK: - Global hotkey

    /// Registers the configured binding. Returns false only when Carbon
    /// rejected the install/register — a disabled or invalid config is a
    /// carried-out "off" state, not a failure.
    @discardableResult
    private func registerHotkeyBinding(_ raw: String) -> Bool {
        switch HotkeyParser.parse(raw) {
        case .disabled:
            return true
        case .invalid(let rawValue):
            fantasmaLog("hotkey config \"\(rawValue)\" is invalid — disabled (expected e.g. cmd+grave)")
            return true
        case .hotkey(let binding):
            var eventTypes = [EventTypeSpec(
                eventClass: OSType(kEventClassKeyboard),
                eventKind: UInt32(kEventHotKeyPressed)
            )]
            // The C callback cannot capture; the AppDelegate lives for the
            // whole process (main() retains it), so an unretained pointer
            // is safe. Carbon dispatches hotkey events on the main thread.
            let userData = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())
            let installStatus = InstallEventHandler(
                GetApplicationEventTarget(),
                { _, _, userData in
                    guard let userData else { return noErr }
                    let delegate = Unmanaged<AppDelegate>.fromOpaque(userData).takeUnretainedValue()
                    MainActor.assumeIsolated {
                        delegate.hotkeyFired()
                    }
                    return noErr
                },
                eventTypes.count,
                &eventTypes,
                userData,
                &hotkeyHandler
            )
            guard installStatus == noErr else {
                fantasmaLog("hotkey handler install failed: \(installStatus)")
                return false
            }
            var ref: EventHotKeyRef?
            let registerStatus = RegisterEventHotKey(
                binding.keyCode,
                binding.modifiers,
                EventHotKeyID(signature: OSType(0x4648_4B59), id: 1), // 'FHKY'
                GetApplicationEventTarget(),
                0,
                &ref
            )
            guard registerStatus == noErr else {
                fantasmaLog("hotkey register failed: \(registerStatus)")
                // Clean the half-installed handler so the next attempt or
                // rollback starts from a known-empty state.
                unregisterGlobalHotkey()
                return false
            }
            hotkeyRef = ref
            fantasmaLog("hotkey registered")
            return true
        }
    }

    private func registerGlobalHotkey() {
        registerHotkeyBinding(config.hotkey)
    }

    private func unregisterGlobalHotkey() {
        if let ref = hotkeyRef {
            UnregisterEventHotKey(ref)
            hotkeyRef = nil
        }
        if let handler = hotkeyHandler {
            RemoveEventHandler(handler)
            hotkeyHandler = nil
        }
    }

    private func hotkeyFired() {
        toggle()
    }
}
