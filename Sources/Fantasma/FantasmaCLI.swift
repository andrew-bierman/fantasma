import AppKit
import GhosttyTerminal
import GhosttyTheme

/// The binary doubles as a CLI (mirroring Ghostty's `+action` convention):
/// `fantasma +new-window`, `+toggle-float`, `+show-config`, `+list-themes`,
/// `+settings`, `+reload-config`, `+verify-bundle`, `+help` (or `--help` / `-h`).
/// Actions are posted over DistributedNotificationCenter to the running
/// instance, or handled locally and printed when no instance is needed.
enum FantasmaCLI {
    static let actions = ["+new-window", "+toggle-float", "+settings", "+show-config", "+list-themes", "+reload-config", "+verify-bundle", "+help"]
    private static let helpFlags: Set<String> = ["+help", "--help", "-h"]

    static func isHelpRequest(_ arguments: [String]) -> Bool {
        arguments.contains(where: { helpFlags.contains($0) })
    }

    static func parseCommandFlag(_ arguments: [String]) -> String? {
        for index in arguments.indices {
            let arg = arguments[index]
            if (arg == "--command" || arg == "-e"), index + 1 < arguments.count {
                let value = arguments[index + 1]
                return value.isEmpty ? nil : value
            }
            if arg.hasPrefix("--command=") {
                let value = String(arg.dropFirst("--command=".count))
                return value.isEmpty ? nil : value
            }
        }
        return nil
    }

    static func usageText() -> String {
        """
        Usage: fantasma [<action> | <flag>]

        Actions:
          +toggle-float    Summon or dismiss the floating terminal
          +new-window      Open a new normal terminal window
          +settings        Open the Settings window
          +show-config     Print resolved configuration (diagnostics on stderr)
          +list-themes     List bundled Ghostty theme names
          +reload-config   Reload configuration in the running instance
          +verify-bundle   Verify packaged Ghostty resources inside Fantasma.app
          +help            Show this help message

        Flags & Aliases:
          --help, -h       Show this help message
          --new-window     Alias for +new-window
          --command, -e    Run custom command instead of login shell (launch or +new-window)
          --width <n>      One-shot float width override (with +toggle-float)
          --height <n>     One-shot float height override (with +toggle-float)
          --x <n>          One-shot float X coordinate override (with +toggle-float)
          --y <n>          One-shot float Y coordinate override (with +toggle-float)
        """
    }

    /// Returns `nil` when the arguments should launch the GUI app, or an
    /// exit status (`0` or `1`) when handled as a CLI command.
    static func handle(
        _ arguments: [String],
        configPath: String? = nil,
        ghosttyPath: String? = nil,
        stdout: (String) -> Void = { print($0) },
        stderr: (String) -> Void = { FileHandle.standardError.write(Data(($0 + "\n").utf8)) }
    ) -> Int32? {
        if isHelpRequest(arguments) {
            stdout(usageText())
            return 0
        }
        guard let action = arguments.first, actions.contains(action) else {
            return nil
        }
        switch action {
        case "+new-window":
            let userInfo = parseCommandFlag(Array(arguments.dropFirst())).map { ["command": $0] }
            post(.fantasmaNewWindow, userInfo: userInfo)
            return 0
        case "+toggle-float":
            post(.fantasmaToggleFloat)
            return 0
        case "+settings":
            post(.fantasmaOpenSettings)
            return 0
        case "+reload-config":
            post(.fantasmaReloadConfig)
            return 0
        case "+show-config":
            return printShowConfig(
                configPath: configPath,
                ghosttyPath: ghosttyPath,
                stdout: stdout,
                stderr: stderr
            )
        case "+list-themes":
            printThemes(stdout: stdout)
            return 0
        case "+verify-bundle":
            MainActor.assumeIsolated { verifyBundle() }
            return 0
        case "+help":
            stdout(usageText())
            return 0
        default:
            return 0
        }
    }

    @MainActor
    private static func verifyBundle() {
        let bundle = Bundle.main
        guard bundle.bundleURL.pathExtension == "app", let resources = bundle.resourceURL else {
            failBundleCheck("Run this check from the executable inside Fantasma.app.")
        }

        // Exercise the same Ghostty initialization as the first terminal window.
        _ = TerminalController(configSource: .none)
        let resourcePath = resources.resolvingSymlinksInPath().path + "/"
        for directory in [GhosttyRuntimeResources.directoryURL, GhosttyRuntimeResources.terminfoDirectoryURL] {
            guard let directory, directory.resolvingSymlinksInPath().path.hasPrefix(resourcePath) else {
                failBundleCheck("Ghostty resources must resolve inside the app bundle.")
            }
        }
        print("Ghostty initialized using packaged resources.")
    }

    private static func failBundleCheck(_ message: String) -> Never {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        exit(1)
    }

    private static func post(_ name: Notification.Name, userInfo: [AnyHashable: Any]? = nil) {
        // deliverImmediately is required: default posts are tied to the
        // poster's app context and get dropped by the fast-exiting CLI
        // process before notifyd delivers them.
        DistributedNotificationCenter.default().postNotificationName(
            name, object: nil, userInfo: userInfo, deliverImmediately: true
        )
    }

    private static func printShowConfig(
        configPath: String?,
        ghosttyPath: String?,
        stdout: (String) -> Void,
        stderr: (String) -> Void
    ) -> Int32 {
        let result = FantasmaConfigLoader.loadWithDiagnostics(path: configPath, ghosttyPath: ghosttyPath)
        let config = result.config
        let resolvedPath = ((configPath ?? FantasmaConfigLoader.defaultPath) as NSString).expandingTildeInPath
        for diagnostic in result.diagnostics {
            stderr(formatDiagnostic(diagnostic, path: resolvedPath))
        }
        var lines = [
            "theme = \(config.theme)",
            "font_size = \(config.fontSize)",
            "padding = \(config.padding)",
            "clear_on_open = \(config.clearOnOpen)",
            "copy_on_select = \(config.copyOnSelect)",
            "normal_title_bar = \(config.normalTitleBar)",
            "menu_bar_icon = \(config.menuBarIcon)",
            "link_url = \(config.linkUrl)",
            "remember_frame = \(config.rememberFrame)",
        ]
        if let family = config.fontFamily { lines.append("font_family = \(family)") }
        if let light = config.themeLight { lines.append("theme_light = \(light)") }
        if let dark = config.themeDark { lines.append("theme_dark = \(dark)") }
        if let width = config.floatWidth { lines.append("float_width = \(width)") }
        if let height = config.floatHeight { lines.append("float_height = \(height)") }
        if let x = config.floatX { lines.append("float_x = \(x)") }
        if let y = config.floatY { lines.append("float_y = \(y)") }
        if !config.hotkey.isEmpty { lines.append("hotkey = \(config.hotkey)") }
        if let command = config.command { lines.append("command = \(command)") }
        stdout(lines.joined(separator: "\n"))
        return result.primaryReadable ? 0 : 1
    }

    private static func formatDiagnostic(_ diagnostic: ConfigDiagnostic, path: String) -> String {
        let severity = diagnostic.kind == .unreadableFile ? "error" : "warning"
        if let line = diagnostic.line {
            return "\(path):\(line): \(severity): \(diagnostic.message)"
        }
        return "\(path): \(severity): \(diagnostic.message)"
    }

    private static func printThemes(stdout: (String) -> Void) {
        for definition in GhosttyThemeCatalog.search("").sorted(by: { $0.name < $1.name }) {
            stdout(definition.name)
        }
    }
}
