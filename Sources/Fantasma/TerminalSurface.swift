import AppKit
import GhosttyTerminal
import GhosttyTheme

@MainActor
final class TerminalSurface: NSObject {
    private static var themeCache: [String: TerminalTheme] = [:]

    let terminalView: TerminalView
    private let controller: TerminalController
    var backgroundColor: NSColor {
        let color = controller.backgroundColor
        return NSColor(srgbRed: CGFloat(color.red) / 255, green: CGFloat(color.green) / 255,
                       blue: CGFloat(color.blue) / 255, alpha: 1)
    }
    /// Font zoom state for this surface (⌘=/⌘+/⌘−/⌘0); 0 is the config
    /// default the surface booted with.
    let fontZoom: FontZoom
    /// Names this terminal in a notification.
    let id = UUID().uuidString
    private(set) var shellHasExited = false
    private var activity: ForegroundActivity
    /// Last directory the shell reported (OSC 7).
    private(set) var directory: String?
    /// Set before programmatic release so the close delegate does not route
    /// an expected teardown (clear-on-open dismissal, window close) to the
    /// quit path (KTD14 close-cause discipline).
    private(set) var isTearingDown = false
    /// Fired only on *spontaneous* shell death; expected teardowns never
    /// reach it.
    var onShellExit: (() -> Void)?
    /// Fired on every OSC 7 report from the shell; the owner feeds it to
    /// the shared LastWorkingDirectory tracker so later summons and new
    /// windows can spawn where this surface last was.
    var onWorkingDirectoryChange: ((String) -> Void)?
    /// Exit code (nil when unknown) and run time in seconds.
    var onCommandFinished: ((Int?, Double) -> Void)?
    /// Secondary (right / Ctrl) click, before the engine sees it. Returning
    /// true consumes the click (a context menu was shown); false passes it
    /// through untouched, including the engine's selection Copy menu.
    var onSecondaryClick: ((NSEvent) -> Bool)?

    /// The `link_url` gate, captured at surface creation like the other
    /// engine-side settings: false keeps links rendered (that lives in the
    /// engine) but the open path below drops every request.
    private let allowsLinkOpen: Bool
    /// Whether this surface currently switched the cursor to a pointing hand
    /// for a hovered link; uses `.set()` instead of AppKit's global push/pop
    /// stack so multiple windows and text fields cannot corrupt each other.
    private var showingLinkCursor = false
    /// Whether the pointer is currently hovering an openable terminal link.
    var isHoveringLink: Bool { showingLinkCursor }

    private static let termName = "xterm-256color"

    init(
        frame: NSRect,
        config: FantasmaConfig,
        workingDirectory: String? = nil,
        commandOverride: String? = nil
    ) {
        let command = commandOverride ?? config.command
        let loadsZshIntegration = Self.loadsZshIntegration(
            enabled: config.shellIntegration, command: command, loginShell: Self.loginShellPath()
        )
        let theme = TerminalSurface.cachedTheme(named: TerminalSurface.effectiveThemeName(for: config))
        controller = TerminalController(
            configSource: .none,
            theme: theme,
            terminalConfiguration: TerminalConfiguration { builder in
                builder.withCursorStyle(.block)
                // The engine returns to this size on ⌘0 and on every config
                // update, theme changes included; without it, it uses 14.
                builder.withFontSize(Float(config.fontSize))
                builder.withWindowPaddingX(config.padding)
                builder.withWindowPaddingY(config.padding)
                if let family = config.fontFamily {
                    builder.withFontFamily(family)
                }
                builder.withCustom("window-padding-balance", "true")
                builder.withCustom("scrollbar", "never")
                builder.withCustom("macos-option-as-alt", "true")
                builder.withCustom("scrollback-limit", "10000000")
                builder.withCustom("term", TerminalSurface.termName)
                builder.withCustom("clipboard-read", "deny")
                builder.withCustom("clipboard-write", "allow")
                builder.withCustom("clipboard-paste-protection", "false")
                builder.withCustom("copy-on-select", config.copyOnSelect ? "true" : "false")
                if loadsZshIntegration {
                    // The engine guesses the shell from the command's first word,
                    // which is always /bin/sh here (see surfaceCommand).
                    builder.withCustom("shell-integration", "zsh")
                    builder.withCustom("shell-integration-features", "no-cursor")
                }
            }
        )
        terminalView = TerminalContextView(frame: frame)
        fontZoom = FontZoom(defaultFontSize: config.fontSize)
        allowsLinkOpen = config.linkUrl
        activity = ForegroundActivity(
            shellName: (Self.loginShellPath() as NSString).lastPathComponent,
            hasCustomCommand: Self.isCustom(command)
        )
        super.init()

        if let contextView = terminalView as? TerminalContextView {
            contextView.onSecondaryClick = { [weak self] event in
                self?.onSecondaryClick?(event) ?? false
            }
        }
        terminalView.delegate = self
        terminalView.configuration = TerminalSurfaceOptions(
            backend: .exec,
            fontSize: Float(config.fontSize),
            // Nil means "spawn at home" — the long-standing behaviour when
            // no directory was carried over from a live surface.
            workingDirectory: workingDirectory ?? NSHomeDirectory(),
            envVars: Self.surfaceEnvironment(),
            command: Self.surfaceCommand(custom: command)
        )
        terminalView.controller = controller
        if !activity.hasCustomCommand { learnShell() }
    }

    /// Asks the system what has the terminal right now.
    func sampleForeground() -> ForegroundActivity.Sample {
        let pid = shellHasExited ? nil : terminalView.foregroundPid
        return activity.sample(pid: pid, name: pid.flatMap(BusyTitle.processName(for:)))
    }

    /// Watches a new terminal until its shell is known, so a script started
    /// soon after can't be mistaken for the shell.
    private func learnShell(checksLeft: Int = 100) {
        guard checksLeft > 0, activity.shellPid == nil, !isTearingDown, !shellHasExited else { return }
        _ = sampleForeground()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.learnShell(checksLeft: checksLeft - 1)
        }
    }

    func focus() {
        _ = terminalView.acquireProgrammaticFocus()
    }

    func fitToSize() {
        terminalView.fitToSize()
    }

    /// Routes a font-zoom keypress (⌘=/⌘+/⌘−/⌘0) to this surface's view.
    func applyFontZoom(_ direction: FontZoom.Direction) {
        fontZoom.apply(direction, on: terminalView)
    }

    /// Swaps the theme in place for system appearance changes; the live
    /// shell survives (the surface-rebuild path would kill it). No-ops when
    /// the controller already holds the theme.
    func applyTheme(named name: String) {
        controller.setTheme(TerminalSurface.cachedTheme(named: name))
    }

    /// Theme pair resolution for a config: `theme_light`/`theme_dark` win
    /// on their matching system appearance, everything else falls back to
    /// `theme` (ThemePair).
    static func effectiveThemeName(for config: FantasmaConfig) -> String {
        ThemePair.effectiveName(
            theme: config.theme,
            light: config.themeLight,
            dark: config.themeDark,
            isDarkAppearance: systemPrefersDarkAppearance()
        )
    }

    /// The app's effective interface appearance maps to the ThemePair side.
    /// Increased-contrast variants resolve to their base appearance.
    static func systemPrefersDarkAppearance() -> Bool {
        NSApp?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    func teardown() {
        guard !isTearingDown else { return }
        isTearingDown = true
        shellHasExited = true
        onShellExit = nil
        onWorkingDirectoryChange = nil
        onCommandFinished = nil
        onSecondaryClick = nil
        if showingLinkCursor {
            NSCursor.arrow.set()
            showingLinkCursor = false
        }
        terminalView.delegate = nil
        terminalView.controller = nil
    }

    /// Repeated summons and appearance swaps reuse one build per name.
    private static func cachedTheme(named name: String) -> TerminalTheme {
        if let cached = themeCache[name] {
            return cached
        }
        let built = ThemeCatalog.bundled.resolve(name).toTerminalTheme()
        themeCache[name] = built
        return built
    }

    private nonisolated static func isCustom(_ command: String?) -> Bool {
        !(command ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// A custom command may never reach a prompt, so only a plain zsh gets it.
    nonisolated static func loadsZshIntegration(enabled: Bool, command: String?, loginShell: String) -> Bool {
        enabled
            && !isCustom(command)
            && (loginShell as NSString).lastPathComponent == "zsh"
    }

    static func surfaceCommand(custom: String?, loginShell: String = loginShellPath()) -> String {
        let trimmed = custom?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            return loginShellCommand(shell: loginShell)
        }
        let quotedShell = shellSingleQuote(loginShell)
        let quotedCustom = shellSingleQuote(trimmed)
        return "/bin/sh -c \(shellSingleQuote("exec \(quotedShell) -l -c \(quotedCustom)"))"
    }

    private static func loginShellCommand(shell: String = loginShellPath()) -> String {
        let quoted = shellSingleQuote(shell)
        return "/bin/sh -c \(shellSingleQuote("exec \(quoted) -l"))"
    }

    private static func shellSingleQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// The user's login shell path.
    static func loginShellPath() -> String {
        if let pw = getpwuid(getuid()), let shell = pw.pointee.pw_shell {
            let path = String(cString: shell)
            if !path.isEmpty { return path }
        }
        return ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
    }

    /// Resolves `CFBundleShortVersionString` from the resolved `.app` bundle
    /// (handling symlinked CLI launches), falling back to `Bundle.main`.
    nonisolated static func resolvedProgramVersion(
        executablePath: String = Bundle.main.executablePath ?? CommandLine.arguments.first ?? "",
        bundleURL: URL = Bundle.main.bundleURL
    ) -> String? {
        if let appBundleURL = FantasmaCLI.resolveAppBundleURL(
            executablePath: executablePath,
            bundleURL: bundleURL
        ),
           let version = Bundle(url: appBundleURL)?.object(
               forInfoDictionaryKey: "CFBundleShortVersionString"
           ) as? String,
           !version.isEmpty {
            return version
        }
        if let version = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleShortVersionString"
        ) as? String,
           !version.isEmpty {
            return version
        }
        return nil
    }

    private static func surfaceEnvironment() -> [String: String] {
        var environment = [
            "TERM": termName,
            "COLORTERM": "truecolor",
            "TERM_PROGRAM": "Fantasma",
        ]
        if let version = Self.resolvedProgramVersion() {
            environment["TERM_PROGRAM_VERSION"] = version
        }
        if ProcessInfo.processInfo.environment["LANG"] == nil {
            environment["LANG"] = "en_US.UTF-8"
        }
        return environment
    }
}

extension TerminalSurface: TerminalSurfaceCloseDelegate {
    func terminalDidClose(processAlive: Bool) {
        guard !isTearingDown, !shellHasExited else { return }
        shellHasExited = true
        onShellExit?()
    }
}

extension TerminalSurface: TerminalSurfaceBellDelegate {
    func terminalDidRingBell() {
        guard !isTearingDown else { return }
        Self.ringBell()
    }

    static func ringBell() {
        NSSound.beep()
        // Dock attention is only meaningful when the user is somewhere
        // else; bouncing while Fantasma is frontmost is just noise.
        guard !NSApp.isActive else { return }
        NSApp.requestUserAttention(.informationalRequest)
    }
}

extension TerminalSurface: TerminalSurfaceCommandFinishedDelegate {
    func terminalDidFinishCommand(exitCode: Int?, durationNanos: UInt64) {
        guard !isTearingDown else { return }
        onCommandFinished?(exitCode, Double(durationNanos) / 1_000_000_000)
    }
}

extension TerminalSurface: TerminalSurfacePwdDelegate {
    func terminalDidChangeWorkingDirectory(_ path: String) {
        guard !isTearingDown else { return }
        directory = path
        activity.promptShown(pid: terminalView.foregroundPid)
        onWorkingDirectoryChange?(path)
    }
}

extension TerminalSurface: TerminalSurfaceOpenURLDelegate {
    /// Schemes Fantasma will hand to the system opener. A terminal must
    /// never become a launcher for arbitrary URL schemes, so anything
    /// outside this allowlist is dropped silently. `file:` is deliberately
    /// absent: NSWorkspace.open on a file URL executes whatever LaunchServices
    /// handler claims that file type, which is exactly the launcher-shaped
    /// hole this gate exists to keep shut.
    private nonisolated static let openURLSchemes: Set<String> = ["http", "https", "mailto"]

    /// Parses and validates a link the engine surfaced for opening. Pure
    /// (no NSWorkspace, no state) so the allowlist is unit-testable. Network
    /// schemes must carry a host and `mailto:` an address — the engine's
    /// text scanner can surface degenerate URLs like bare `https://`, and
    /// opening one is pointless at best.
    nonisolated static func openableURL(from raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        for scalar in trimmed.unicodeScalars {
            if scalar.value <= 0x20
                || scalar.value == 0x7F
                || CharacterSet.whitespacesAndNewlines.contains(scalar)
                || CharacterSet.controlCharacters.contains(scalar) {
                return nil
            }
        }
        guard let parsed = URL(string: trimmed),
              let scheme = parsed.scheme?.lowercased(),
              Self.openURLSchemes.contains(scheme)
        else { return nil }
        switch scheme {
        case "http", "https":
            guard let host = parsed.host, !host.isEmpty else { return nil }
        case "mailto":
            guard parsed.host == nil,
                  !parsed.path.isEmpty,
                  !parsed.path.hasPrefix("/")
            else { return nil }
            let parts = parsed.path.split(separator: "@", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count == 2,
                  !parts[0].isEmpty,
                  !parts[1].isEmpty,
                  !parts[1].contains("/")
            else { return nil }
        default:
            return nil
        }
        return parsed
    }

    nonisolated static func shouldShowLinkCursor(for url: String?, allowsLinkOpen: Bool) -> Bool {
        allowsLinkOpen && url.flatMap(openableURL(from:)) != nil
    }

    func terminalDidRequestOpenURL(_ url: String, kind: TerminalOpenURLKind) {
        guard !isTearingDown else { return }
        // `kind` selects upstream styling (plain text vs OSC 8 vs HTML; the
        // wrapper maps every non-text/html kind to .unknown). Safety lives
        // in the scheme allowlist, so every kind flows through it alike.
        guard allowsLinkOpen, let parsed = Self.openableURL(from: url) else { return }
        NSWorkspace.shared.open(parsed)
    }
}

extension TerminalSurface: TerminalSurfaceHoverLinkDelegate {
    func terminalDidUpdateHoverLink(_ url: String?) {
        guard !isTearingDown else { return }
        // With link_url off or a non-openable URL the gate drops opens, so
        // the affordance must not advertise them. Set cursors directly rather
        // than mutating the process-global NSCursor stack, which other
        // windows and fields share.
        if Self.shouldShowLinkCursor(for: url, allowsLinkOpen: allowsLinkOpen) {
            if !showingLinkCursor {
                NSCursor.pointingHand.set()
                showingLinkCursor = true
            }
        } else if showingLinkCursor {
            NSCursor.iBeam.set()
            showingLinkCursor = false
        }
    }
}
