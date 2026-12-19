import AppKit
import CoreFoundation
import Foundation
import GhosttyTerminal
import GhosttyTheme

/// The binary doubles as a CLI (mirroring Ghostty's `+action` convention):
/// `fantasma +new-window`, `+toggle-float`, `+show-config`, `+list-themes`,
/// `+settings`, `+reload-config`, `+verify-bundle`, `+version` (`--version` / `-v`),
/// `+help` (`--help` / `-h`).
/// Actions are posted over DistributedNotificationCenter to the running
/// instance, or handled locally and printed when no instance is needed.
enum FantasmaCLI {
    enum ParseError: Error, Equatable {
        case unknownOption(String)
        case missingValue(String)
        case invalidInteger(flag: String, value: String)
        case nonPositiveValue(flag: String, value: String)

        var message: String {
            switch self {
            case .unknownOption(let option):
                return "Unknown option: \(option)"
            case .missingValue(let flag):
                return "Missing value for \(flag)."
            case .invalidInteger(let flag, let value):
                return "Invalid integer for \(flag): \(value)"
            case .nonPositiveValue(let flag, let value):
                return "Value for \(flag) must be positive: \(value)"
            }
        }
    }

    struct GUILaunchOptions: Equatable {
        var command: String?
        var pinned: Bool
    }

    static let actions = [
        "+new-window",
        "+toggle-float",
        "+settings",
        "+show-config",
        "+list-themes",
        "+reload-config",
        "+verify-bundle",
        "+version",
        "+help",
    ]
    private static let helpFlags: Set<String> = ["+help", "--help", "-h"]
    private static let versionFlags: Set<String> = ["+version", "--version", "-v"]
    private static let frameFlagKeys: Set<String> = ["width", "height", "x", "y"]
    static let verifyBundleReexecEnvKey = "FANTASMA_VERIFY_BUNDLE_REEXEC"

    /// Returns true when a top-level help flag appears before `-e`/`--command`.
    /// Flags after `-e`/`--command` belong to the command or are validated as
    /// trailing options rather than hijacked as top-level help.
    static func isHelpRequest(_ arguments: [String]) -> Bool {
        for arg in arguments {
            if arg == "-e" || arg == "--command" || arg.hasPrefix("--command=") {
                return false
            }
            if helpFlags.contains(arg) {
                return true
            }
        }
        return false
    }

    /// Normalizes `--new-window` to `+new-window` and hoists `+new-window` to
    /// the front regardless of ordering relative to `-e`/`--command`, while
    /// skipping the argument value immediately following `-e`/`--command`.
    static func normalizeArguments(_ arguments: [String]) -> [String] {
        var normalized: [String] = []
        var hasNewWindow = false
        var index = 0
        while index < arguments.count {
            let arg = arguments[index]
            if arg == "-e" || arg == "--command" {
                normalized.append(arg)
                if index + 1 < arguments.count {
                    normalized.append(arguments[index + 1])
                    index += 2
                } else {
                    index += 1
                }
                continue
            }
            if !hasNewWindow, arg == "--new-window" || arg == "+new-window" {
                hasNewWindow = true
                index += 1
                continue
            }
            normalized.append(arg)
            index += 1
        }
        if hasNewWindow {
            normalized.insert("+new-window", at: 0)
        }
        return normalized
    }

    private static func isBlankCommand(_ value: String) -> Bool {
        value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static func parseGUILaunchOptions(_ arguments: [String]) -> GUILaunchOptions {
        var command: String?
        var pinned = false
        var index = 0
        while index < arguments.count {
            let arg = arguments[index]
            if arg == "--pin" {
                pinned = true
                index += 1
                continue
            }
            if arg == "--command" || arg == "-e" {
                if index + 1 < arguments.count {
                    let value = arguments[index + 1]
                    command = isBlankCommand(value) ? nil : value
                    index += 2
                } else {
                    index += 1
                }
                continue
            }
            if arg.hasPrefix("--command=") {
                let value = String(arg.dropFirst("--command=".count))
                command = isBlankCommand(value) ? nil : value
                index += 1
                continue
            }
            if (arg.hasPrefix("-NS") && arg.count > 3) || (arg.hasPrefix("-Apple") && arg.count > 6) {
                if index + 1 < arguments.count,
                   !arguments[index + 1].hasPrefix("-"),
                   !arguments[index + 1].hasPrefix("+") {
                    index += 2
                } else {
                    index += 1
                }
                continue
            }
            index += 1
        }
        return GUILaunchOptions(command: command, pinned: pinned)
    }

    static func parseCommandFlag(_ arguments: [String]) -> String? {
        parseGUILaunchOptions(arguments).command
    }

    static func parsePinFlag(_ arguments: [String]) -> Bool {
        parseGUILaunchOptions(arguments).pinned
    }

    static func parseFrameFlags(_ arguments: [String]) -> Result<FloatFrameState, ParseError> {
        var frame = FloatFrameState()
        var index = 0
        while index < arguments.count {
            let arg = arguments[index]
            guard arg.hasPrefix("--") else {
                return .failure(.unknownOption(arg))
            }
            let body = String(arg.dropFirst(2))
            let key: String
            let rawValue: String
            if let equalsIndex = body.firstIndex(of: "=") {
                key = String(body[..<equalsIndex])
                guard frameFlagKeys.contains(key) else {
                    return .failure(.unknownOption(arg))
                }
                rawValue = String(body[body.index(after: equalsIndex)...])
                guard !rawValue.isEmpty else {
                    return .failure(.missingValue("--\(key)"))
                }
                index += 1
            } else {
                key = body
                guard frameFlagKeys.contains(key) else {
                    return .failure(.unknownOption(arg))
                }
                guard index + 1 < arguments.count else {
                    return .failure(.missingValue(arg))
                }
                rawValue = arguments[index + 1]
                index += 2
            }
            guard let intValue = Int(rawValue) else {
                return .failure(.invalidInteger(flag: "--\(key)", value: rawValue))
            }
            switch key {
            case "width":
                guard intValue > 0 else {
                    return .failure(.nonPositiveValue(flag: "--\(key)", value: rawValue))
                }
                frame.width = intValue
            case "height":
                guard intValue > 0 else {
                    return .failure(.nonPositiveValue(flag: "--\(key)", value: rawValue))
                }
                frame.height = intValue
            case "x": frame.x = intValue
            case "y": frame.y = intValue
            default: break
            }
        }
        return .success(frame)
    }

    static func oneShotFrameUserInfo(_ frame: FloatFrameState) -> [String: String]? {
        var info: [String: String] = [:]
        if let width = frame.width { info["width"] = String(width) }
        if let height = frame.height { info["height"] = String(height) }
        if let x = frame.x { info["x"] = String(x) }
        if let y = frame.y { info["y"] = String(y) }
        return info.isEmpty ? nil : info
    }

    static func parseOneShotFrame(from userInfo: [AnyHashable: Any]?) -> FloatFrameState? {
        guard let userInfo else { return nil }
        func intValue(for key: String) -> Int? {
            guard let raw = userInfo[key] else { return nil }
            if let string = raw as? String {
                return Int(string)
            }
            if raw is Bool {
                return nil
            }
            if let number = raw as? NSNumber {
                if CFGetTypeID(number) == CFBooleanGetTypeID() {
                    return nil
                }
                let doubleValue = number.doubleValue
                guard doubleValue.isFinite, doubleValue == floor(doubleValue) else {
                    return nil
                }
                return Int(exactly: number)
            }
            return nil
        }
        let frame = FloatFrameState(
            x: intValue(for: "x"),
            y: intValue(for: "y"),
            width: intValue(for: "width").flatMap { $0 > 0 ? $0 : nil },
            height: intValue(for: "height").flatMap { $0 > 0 ? $0 : nil }
        )
        if frame.x == nil, frame.y == nil, frame.width == nil, frame.height == nil {
            return nil
        }
        return frame
    }

    /// Resolves symlinks on `executablePath` (e.g. `/opt/homebrew/bin/fantasma`
    /// or `~/.local/bin/fantasma`) to locate `<App>.app` when the binary lives at
    /// `<App>.app/Contents/MacOS/<Binary>`, falling back to `bundleURL` if it is
    /// itself a `.app` bundle.
    static func resolveAppBundleURL(executablePath: String, bundleURL: URL) -> URL? {
        if !executablePath.isEmpty {
            let resolvedExecutable = URL(fileURLWithPath: executablePath).resolvingSymlinksInPath()
            let macOSDir = resolvedExecutable.deletingLastPathComponent()
            let contentsDir = macOSDir.deletingLastPathComponent()
            let candidateApp = contentsDir.deletingLastPathComponent()
            if macOSDir.lastPathComponent == "MacOS",
               contentsDir.lastPathComponent == "Contents",
               candidateApp.pathExtension == "app" {
                return candidateApp
            }
        }
        let resolvedBundle = bundleURL.resolvingSymlinksInPath()
        return resolvedBundle.pathExtension == "app" ? resolvedBundle : nil
    }

    static func resolveVersion(
        executablePath: String = Bundle.main.executablePath ?? CommandLine.arguments.first ?? "",
        bundleURL: URL = Bundle.main.bundleURL
    ) -> String {
        if let appBundleURL = resolveAppBundleURL(executablePath: executablePath, bundleURL: bundleURL) {
            if let bundle = Bundle(url: appBundleURL),
               let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
               !version.isEmpty {
                return version
            }
            return "dev"
        }
        if bundleURL.pathExtension == "app",
           let bundle = Bundle(url: bundleURL),
           let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
           !version.isEmpty {
            return version
        }
        return "dev"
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
          +version         Show Fantasma version
          +help            Show this help message

        Flags & Aliases:
          --help, -h       Show this help message
          --version, -v    Show Fantasma version
          --new-window     Alias for +new-window
          --pin            Keep the floating terminal visible when focus is lost (launch)
          --command, -e    Run custom command instead of login shell (launch or +new-window)
          --width <n>      One-shot float width override (with +toggle-float)
          --height <n>     One-shot float height override (with +toggle-float)
          --x <n>          One-shot float X coordinate override (with +toggle-float)
          --y <n>          One-shot float Y coordinate override (with +toggle-float)
        """
    }

    /// Returns `nil` when the arguments should launch the GUI app, or an
    /// exit status (`0`, `1`, or `2`) when handled as a CLI command or error.
    static func handle(
        _ arguments: [String],
        configPath: String? = nil,
        ghosttyPath: String? = nil,
        version: String? = nil,
        executablePath: String = Bundle.main.executablePath ?? CommandLine.arguments.first ?? "",
        bundleURL: URL = Bundle.main.bundleURL,
        post: (Notification.Name, [AnyHashable: Any]?) -> Void = { name, userInfo in
            FantasmaCLI.postNotification(name, userInfo: userInfo)
        },
        stdout: (String) -> Void = { print($0) },
        stderr: (String) -> Void = { FileHandle.standardError.write(Data(($0 + "\n").utf8)) }
    ) -> Int32? {
        if isHelpRequest(arguments) {
            stdout(usageText())
            return 0
        }

        let normalized = normalizeArguments(arguments)
        guard let first = normalized.first else {
            return nil
        }

        if versionFlags.contains(first) {
            if normalized.count > 1 {
                return reportParseError(.unknownOption(normalized[1]), stderr: stderr)
            }
            let resolvedVersion = version ?? resolveVersion(
                executablePath: executablePath,
                bundleURL: bundleURL
            )
            stdout("fantasma \(resolvedVersion)")
            return 0
        }

        if actions.contains(first) {
            let rest = Array(normalized.dropFirst())
            switch first {
            case "+new-window":
                switch parseNewWindowArguments(rest) {
                case .failure(let error):
                    return reportParseError(error, stderr: stderr)
                case .success(let command):
                    let userInfo: [AnyHashable: Any]? = command.map { ["command": $0] }
                    post(.fantasmaNewWindow, userInfo)
                    return 0
                }
            case "+toggle-float":
                switch parseFrameFlags(rest) {
                case .failure(let error):
                    return reportParseError(error, stderr: stderr)
                case .success(let frame):
                    let userInfo: [AnyHashable: Any]? = oneShotFrameUserInfo(frame)
                    post(.fantasmaToggleFloat, userInfo)
                    return 0
                }
            case "+settings":
                if let extra = rest.first {
                    return reportParseError(.unknownOption(extra), stderr: stderr)
                }
                post(.fantasmaOpenSettings, nil)
                return 0
            case "+reload-config":
                if let extra = rest.first {
                    return reportParseError(.unknownOption(extra), stderr: stderr)
                }
                post(.fantasmaReloadConfig, nil)
                return 0
            case "+show-config":
                if let extra = rest.first {
                    return reportParseError(.unknownOption(extra), stderr: stderr)
                }
                return printShowConfig(
                    configPath: configPath,
                    ghosttyPath: ghosttyPath,
                    stdout: stdout,
                    stderr: stderr
                )
            case "+list-themes":
                if let extra = rest.first {
                    return reportParseError(.unknownOption(extra), stderr: stderr)
                }
                printThemes(stdout: stdout)
                return 0
            case "+verify-bundle":
                if let extra = rest.first {
                    return reportParseError(.unknownOption(extra), stderr: stderr)
                }
                return verifyBundle(
                    executablePath: executablePath,
                    bundleURL: bundleURL,
                    stdout: stdout,
                    stderr: stderr
                )
            case "+help":
                stdout(usageText())
                return 0
            default:
                return reportParseError(.unknownOption(first), stderr: stderr)
            }
        }

        if let error = validateGUILaunchArguments(normalized) {
            return reportParseError(error, stderr: stderr)
        }
        return nil
    }

    static func verifyBundle(
        executablePath: String = Bundle.main.executablePath ?? CommandLine.arguments.first ?? "",
        bundleURL: URL = Bundle.main.bundleURL,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        initializeTerminal: (() -> Void)? = nil,
        resourceDirectories: (() -> [URL?])? = nil,
        stdout: (String) -> Void = { print($0) },
        stderr: (String) -> Void = { FileHandle.standardError.write(Data(($0 + "\n").utf8)) }
    ) -> Int32 {
        guard let appBundleURL = resolveAppBundleURL(executablePath: executablePath, bundleURL: bundleURL) else {
            stderr("Run this check from the executable inside Fantasma.app.")
            return 1
        }

        // When invoked via a symlink outside the .app (e.g. /opt/homebrew/bin/fantasma
        // or ~/.local/bin/fantasma), Bundle.main resolves to the symlink's directory,
        // so SwiftPM's Bundle.module cannot locate Contents/Resources/*.bundle in-process.
        // Re-execute the resolved bundle executable at most once so Bundle.main matches Fantasma.app.
        if initializeTerminal == nil,
           resourceDirectories == nil,
           bundleURL.resolvingSymlinksInPath().pathExtension != "app",
           !executablePath.isEmpty {
            let resolvedExecutable = URL(fileURLWithPath: executablePath).resolvingSymlinksInPath()
            if resolvedExecutable.path != executablePath {
                if environment[verifyBundleReexecEnvKey] == "1" {
                    stderr("Bundle verification re-execution already attempted for \(resolvedExecutable.path).")
                    return 1
                }
                return runResolvedBundleCheck(
                    executableURL: resolvedExecutable,
                    environment: environment,
                    stdout: stdout,
                    stderr: stderr
                )
            }
        }

        let resources = appBundleURL
            .appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("Resources", isDirectory: true)

        // Exercise the same Ghostty initialization as the first terminal window.
        if let initializeTerminal {
            initializeTerminal()
        } else {
            MainActor.assumeIsolated {
                _ = TerminalController(configSource: .none)
            }
        }

        let directories: [URL?]
        if let resourceDirectories {
            directories = resourceDirectories()
        } else {
            directories = MainActor.assumeIsolated {
                [GhosttyRuntimeResources.directoryURL, GhosttyRuntimeResources.terminfoDirectoryURL]
            }
        }

        guard !directories.isEmpty else {
            stderr("Ghostty resources must resolve inside the app bundle.")
            return 1
        }

        let resourcePath = resources.resolvingSymlinksInPath().path + "/"
        for directory in directories {
            guard let directory else {
                stderr("Ghostty resources must resolve inside the app bundle.")
                return 1
            }
            let resolvedPath = directory.resolvingSymlinksInPath().path
            var isDirectory: ObjCBool = false
            guard resolvedPath.hasPrefix(resourcePath),
                  FileManager.default.fileExists(atPath: resolvedPath, isDirectory: &isDirectory),
                  isDirectory.boolValue else {
                stderr("Ghostty resources must resolve inside the app bundle.")
                return 1
            }
        }
        stdout("Ghostty initialized using packaged resources.")
        return 0
    }

    private final class PipeReader: @unchecked Sendable {
        private let handle: FileHandle
        private let lock = NSLock()
        private var data = Data()

        init(handle: FileHandle) {
            self.handle = handle
        }

        func readToEnd() {
            let collected = (try? handle.readToEnd()) ?? Data()
            lock.lock()
            data = collected
            lock.unlock()
        }

        var result: Data {
            lock.lock()
            defer { lock.unlock() }
            return data
        }
    }

    private static func runResolvedBundleCheck(
        executableURL: URL,
        environment: [String: String],
        stdout: (String) -> Void,
        stderr: (String) -> Void
    ) -> Int32 {
        let process = Process()
        process.executableURL = executableURL
        process.arguments = ["+verify-bundle"]
        var childEnvironment = environment
        childEnvironment[verifyBundleReexecEnvKey] = "1"
        process.environment = childEnvironment
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        do {
            try process.run()
        } catch {
            stderr("Failed to execute \(executableURL.path): \(error.localizedDescription)")
            return 1
        }

        let stdoutReader = PipeReader(handle: stdoutPipe.fileHandleForReading)
        let stderrReader = PipeReader(handle: stderrPipe.fileHandleForReading)
        let group = DispatchGroup()
        DispatchQueue.global().async(group: group) {
            stdoutReader.readToEnd()
        }
        DispatchQueue.global().async(group: group) {
            stderrReader.readToEnd()
        }
        group.wait()
        process.waitUntilExit()

        let outData = stdoutReader.result
        let errData = stderrReader.result
        if !outData.isEmpty {
            let outText = String(decoding: outData, as: UTF8.self)
            let trimmed = outText.hasSuffix("\n") ? String(outText.dropLast()) : outText
            stdout(trimmed)
        }
        if !errData.isEmpty {
            let errText = String(decoding: errData, as: UTF8.self)
            let trimmed = errText.hasSuffix("\n") ? String(errText.dropLast()) : errText
            stderr(trimmed)
        }
        return process.terminationStatus
    }

    private static func parseNewWindowArguments(_ arguments: [String]) -> Result<String?, ParseError> {
        var command: String?
        var index = 0
        while index < arguments.count {
            let arg = arguments[index]
            if arg == "-e" || arg == "--command" {
                guard index + 1 < arguments.count, !isBlankCommand(arguments[index + 1]) else {
                    return .failure(.missingValue(arg))
                }
                command = arguments[index + 1]
                index += 2
                continue
            }
            if arg.hasPrefix("--command=") {
                let value = String(arg.dropFirst("--command=".count))
                guard !isBlankCommand(value) else {
                    return .failure(.missingValue("--command"))
                }
                command = value
                index += 1
                continue
            }
            return .failure(.unknownOption(arg))
        }
        return .success(command)
    }

    private static func validateGUILaunchArguments(_ arguments: [String]) -> ParseError? {
        var index = 0
        while index < arguments.count {
            let arg = arguments[index]
            if arg == "--pin" {
                index += 1
                continue
            }
            if arg == "-e" || arg == "--command" {
                guard index + 1 < arguments.count, !isBlankCommand(arguments[index + 1]) else {
                    return .missingValue(arg)
                }
                index += 2
                continue
            }
            if arg.hasPrefix("--command=") {
                let value = String(arg.dropFirst("--command=".count))
                guard !isBlankCommand(value) else {
                    return .missingValue("--command")
                }
                index += 1
                continue
            }
            if arg.hasPrefix("-psn_"), arg.count > 5 {
                index += 1
                continue
            }
            if (arg.hasPrefix("-NS") && arg.count > 3) || (arg.hasPrefix("-Apple") && arg.count > 6) {
                if index + 1 < arguments.count,
                   !arguments[index + 1].hasPrefix("-"),
                   !arguments[index + 1].hasPrefix("+") {
                    index += 2
                } else {
                    index += 1
                }
                continue
            }
            return .unknownOption(arg)
        }
        return nil
    }

    private static func reportParseError(_ error: ParseError, stderr: (String) -> Void) -> Int32 {
        stderr(error.message)
        stderr("Run 'fantasma --help' for usage.")
        return 2
    }

    static func postNotification(_ name: Notification.Name, userInfo: [AnyHashable: Any]? = nil) {
        // deliverImmediately is required: default posts are tied to the
        // poster's app context and get dropped by the fast-exiting CLI
        // process before notifyd delivers them.
        DistributedNotificationCenter.default().postNotificationName(
            name, object: nil, userInfo: userInfo, deliverImmediately: true
        )
        // Only IPC posts need a brief settle before exit; local commands return immediately.
        usleep(20_000)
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
