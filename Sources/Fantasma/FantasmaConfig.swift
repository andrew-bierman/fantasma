import Foundation

/// Resolved user configuration. Values merge from three layers, lowest to
/// highest: built-in defaults, the user's existing Ghostty config
/// (`~/.config/ghostty/config`, recognized keys only), and Fantasma's own
/// `~/.config/fantasma/fantasma.conf` (explicit overrides).
struct FantasmaConfig: Equatable {
    var theme = "Dracula"
    var fontSize = 13
    var padding = 8
    var clearOnOpen = true
    var copyOnSelect = true
    var fontFamily: String? = nil
    var floatWidth: Int? = nil
    var floatHeight: Int? = nil
    var floatX: Int? = nil
    var floatY: Int? = nil
    var normalTitleBar = true
    var menuBarIcon = true
    /// Raw `hotkey` binding string, e.g. "cmd+grave". Empty (the default)
    /// disables the global hotkey; the raw value is parsed at registration.
    var hotkey = ""
    var themeLight: String? = nil
    var themeDark: String? = nil
    var linkUrl = true
    /// When false, the float ignores the persisted frame state file on
    /// launch and skips writing it — placement comes from config/defaults.
    var rememberFrame = true
    /// Optional command to run instead of the user's login shell (Ghostty
    /// `command` directive).
    var command: String? = nil
    /// Loads the engine's zsh integration, which reports the directory and
    /// marks prompts. Other shells are left alone.
    var shellIntegration = true
    /// Seconds a command must run before its end is announced; 0 is never.
    var notifyAfter = 10

    enum CursorStyle: String, Equatable, CaseIterable {
        case block
        case bar
        case underline
    }

    var cursorStyle: CursorStyle = .block
    var backgroundOpacity: Double = 1.0
}

struct ConfigDiagnostic: Equatable {
    enum Kind: String, Equatable {
        case unreadableFile
        case missingSeparator
        case emptyKey
        case emptyValue
        case unknownKey
        case invalidValue
        /// Kept as written; the terminal shows the fallback theme.
        case unknownTheme
    }

    let line: Int?
    let kind: Kind
    let key: String?
    let message: String
}

struct FantasmaConfigLoadResult: Equatable {
    let config: FantasmaConfig
    let primaryReadable: Bool
    let diagnostics: [ConfigDiagnostic]
    let hasInvalidHotkey: Bool

    init(
        config: FantasmaConfig,
        primaryReadable: Bool,
        diagnostics: [ConfigDiagnostic],
        hasInvalidHotkey: Bool = false
    ) {
        self.config = config
        self.primaryReadable = primaryReadable
        self.diagnostics = diagnostics
        self.hasInvalidHotkey = hasInvalidHotkey
    }
}

enum FantasmaConfigLoader {
    static let defaultPath = "~/.config/fantasma/fantasma.conf"
    static let ghosttyPath = "~/.config/ghostty/config"
    static let minimumFloatWidth = Int(OverlayGeometry.minimumSize.width)
    static let minimumFloatHeight = Int(OverlayGeometry.minimumSize.height)

    /// Expands a leading `~` against `homeDirectory` (defaulting to the
    /// process home directory so tests can isolate tilde expansion).
    static func resolvePath(_ path: String, homeDirectory: String = NSHomeDirectory()) -> String {
        if path == "~" {
            return homeDirectory
        }
        if path.hasPrefix("~/") {
            return (homeDirectory as NSString).appendingPathComponent(String(path.dropFirst(2)))
        }
        return (path as NSString).expandingTildeInPath
    }

    /// Collapses embedded newlines and surrounding whitespace so string
    /// values written to `fantasma.conf` stay on a single line and cannot
    /// inject additional config directives.
    static func sanitizeSettingValue(_ value: String) -> String {
        value
            .split(omittingEmptySubsequences: true, whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// Default commented configuration template written when creating a new
    /// `fantasma.conf` file. Every commented setting line parses cleanly if
    /// uncommented directly.
    static func defaultTemplateText() -> String {
        """
        # fantasma configuration
        # Uncomment any setting line below to override the default.

        # Theme name; `fantasma +list-themes` prints them all
        # theme = Dracula
        # Per-appearance themes; unset sides fall back to theme
        # theme_light = iTerm2 Solarized Light
        # theme_dark = Dracula

        # Font size (whole number, at least 1) and optional monospace family name
        # font_size = 13
        # font_family = Menlo
        # Window padding in points (whole number, at least 0)
        # padding = 8

        # Set to false to keep an idle float's shell when hidden (a running
        # command is always kept)
        # clear_on_open = true
        # Copy selections to the clipboard automatically
        # copy_on_select = true
        # Set to false to hide normal windows' title bar
        # normal_title_bar = true
        # Set to false to hide Fantasma's menu bar icon
        # menu_bar_icon = true
        # Global summon shortcut (e.g. cmd+grave, ctrl+shift+space); empty disables
        # hotkey = cmd+grave

        # Default float size in points (minimum 320x180)
        # float_width = 560
        # float_height = 360
        # Default float position in points; omitted centers horizontally, 110pt from top
        # float_x = 200
        # float_y = 110

        # Set to false so links still render but cmd-click never opens
        # link_url = true
        # Set to false so the float always places from config/defaults
        # remember_frame = true
        # Custom command to run instead of the default login shell
        # command = /bin/zsh
        # Set to false to start zsh without Fantasma's directory and prompt reporting
        # shell_integration = true
        # Notify when a command that ran this many seconds ends while you are
        # elsewhere (0 turns it off)
        # notify_after = 10

        # Cursor shape (block, bar, or underline)
        # cursor_style = block
        # Terminal background opacity (0.1 to 1.0)
        # background_opacity = 1.0
        """
    }

    /// Expands the tilde-prefixed path and creates the file with a
    /// commented template when absent so Finder can reveal it.
    static func ensureDefaultFile(
        path: String = defaultPath,
        homeDirectory: String = NSHomeDirectory()
    ) throws -> URL {
        let resolved = resolvePath(path, homeDirectory: homeDirectory)
        let targetURL = try resolveSymlinkTarget(atPath: resolved)
        if !FileManager.default.fileExists(atPath: targetURL.path) {
            try FileManager.default.createDirectory(
                at: targetURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try defaultTemplateText().write(to: targetURL, atomically: true, encoding: .utf8)
        }
        return URL(fileURLWithPath: resolved)
    }

    static func load(
        path: String? = nil,
        ghosttyPath: String? = nil,
        homeDirectory: String = NSHomeDirectory()
    ) -> FantasmaConfig {
        loadWithStatus(path: path, ghosttyPath: ghosttyPath, homeDirectory: homeDirectory).config
    }

    static func saveSettings(
        _ changes: [String: String],
        path: String = defaultPath,
        homeDirectory: String = NSHomeDirectory()
    ) throws {
        guard !changes.isEmpty else { return }
        let url = try resolveSymlinkTarget(atPath: resolvePath(path, homeDirectory: homeDirectory))
        let utf8BOM: [UInt8] = [0xEF, 0xBB, 0xBF]
        let rawData: Data
        do {
            rawData = try Data(contentsOf: url)
        } catch let error as CocoaError
            where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            rawData = Data()
        } catch let error as POSIXError where error.code == .ENOENT {
            rawData = Data()
        }
        let hasDataBOM = rawData.starts(with: utf8BOM)
        let payloadData = hasDataBOM ? Data(rawData.dropFirst(utf8BOM.count)) : rawData
        guard let decoded = String(data: payloadData, encoding: .utf8) else {
            throw CocoaError(.fileReadInapplicableStringEncoding)
        }
        let (body, hasTextBOM) = strippingUTF8BOM(decoded)
        let hasBOM = hasDataBOM || hasTextBOM
        var lines = splitLinesPreservingEndings(body)
        let defaultEnding = lines.first(where: { !$0.ending.isEmpty })?.ending ?? "\n"
        for (rawKey, rawValue) in changes.sorted(by: { $0.key < $1.key }) {
            guard !rawKey.contains(where: \.isNewline) else { continue }
            let key = keyNormalize(rawKey.trimmingCharacters(in: .whitespaces))
            guard !key.isEmpty,
                  !key.hasPrefix("#"),
                  !key.contains("="),
                  key.rangeOfCharacter(from: .whitespacesAndNewlines) == nil
            else { continue }
            let value = sanitizeSettingValue(rawValue)
            let matches = lines.indices.filter { index in
                let line = lines[index].content.trimmingCharacters(in: .whitespaces)
                guard !line.hasPrefix("#"), let equals = line.firstIndex(of: "=") else { return false }
                return keyNormalize(String(line[..<equals]).trimmingCharacters(in: .whitespaces)) == key
            }
            let renderedAssignment: String?
            if value.isEmpty {
                renderedAssignment = clearableKeys.contains(key) ? "\(key) =" : nil
            } else {
                renderedAssignment = "\(key) = \(formatSettingValue(value))"
            }
            if let assignment = renderedAssignment {
                if let last = matches.last {
                    // Update the winning assignment in place and drop earlier active
                    // duplicates (including dash/snake aliases) while preserving line endings.
                    lines[last].content = assignment
                    for index in matches.dropLast().reversed() {
                        lines.remove(at: index)
                    }
                } else {
                    if let lastIndex = lines.indices.last, lines[lastIndex].ending.isEmpty {
                        lines[lastIndex].ending = defaultEnding
                    }
                    lines.append(ConfigFileLine(content: assignment, ending: defaultEnding))
                }
            } else {
                for index in matches.reversed() { lines.remove(at: index) }
            }
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var output = Data()
        if hasBOM {
            output.append(contentsOf: utf8BOM)
        }
        output.append(Data(lines.map { $0.content + $0.ending }.joined().utf8))
        try output.write(to: url, options: .atomic)
    }

    /// Load plus a primary-config readability signal. `primaryReadable` is
    /// false only when the fantasma.conf file exists but could not be read —
    /// the reload path keeps the previous config in that case instead of
    /// silently applying defaults.
    static func loadWithStatus(
        path: String? = nil,
        ghosttyPath: String? = nil,
        homeDirectory: String = NSHomeDirectory()
    ) -> (config: FantasmaConfig, primaryReadable: Bool) {
        let result = loadWithDiagnostics(
            path: path,
            ghosttyPath: ghosttyPath,
            homeDirectory: homeDirectory
        )
        return (result.config, result.primaryReadable)
    }

    /// Load configuration together with readability status and 1-based
    /// diagnostics for `fantasma.conf`. Unknown Ghostty directives are
    /// dropped silently; an unknown theme imported from there is reported.
    static func loadWithDiagnostics(
        path: String? = nil,
        ghosttyPath: String? = nil,
        homeDirectory: String = NSHomeDirectory()
    ) -> FantasmaConfigLoadResult {
        var ghosttyValues: [String: String] = [:]
        merge_ghostty(into: &ghosttyValues, path: ghosttyPath, homeDirectory: homeDirectory)
        var fantasmaValues: [String: String] = [:]
        let (primaryReadable, diagnostics, hasInvalidHotkey) = merge_fantasma(
            into: &fantasmaValues,
            path: path,
            homeDirectory: homeDirectory
        )
        var values = ghosttyValues
        if fantasmaValues["theme"] != nil {
            // An explicit base `theme` in fantasma.conf overrides a Ghostty
            // light/dark pair rather than remaining shadowed by it.
            values.removeValue(forKey: "theme_light")
            values.removeValue(forKey: "theme_dark")
        }
        for (key, value) in fantasmaValues {
            values[key] = value
        }
        let importedThemes = themeKeys.compactMap { key -> ConfigDiagnostic? in
            guard fantasmaValues[key] == nil, let name = values[key] else { return nil }
            return unknownTheme(name, key: key, line: nil)
        }
        return FantasmaConfigLoadResult(
            config: resolve(values),
            primaryReadable: primaryReadable,
            diagnostics: diagnostics + importedThemes,
            hasInvalidHotkey: hasInvalidHotkey
        )
    }

    private static let maxSymlinkHops = 40

    /// Follows symbolic links up to `maxHops` times, resolving relative
    /// destinations against each link's parent directory. Returns the final
    /// target URL even when it does not yet exist (dangling symlink), and
    /// throws `ELOOP` on cyclic links.
    private static func resolveSymlinkTarget(
        atPath path: String,
        maxHops: Int = maxSymlinkHops
    ) throws -> URL {
        let fm = FileManager.default
        var current = URL(fileURLWithPath: path).standardizedFileURL.path
        var hops = 0
        while true {
            let attributes: [FileAttributeKey: Any]
            do {
                attributes = try fm.attributesOfItem(atPath: current)
            } catch let error as CocoaError
                where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
                return URL(fileURLWithPath: current)
            } catch let error as POSIXError where error.code == .ENOENT {
                return URL(fileURLWithPath: current)
            }
            guard (attributes[.type] as? FileAttributeType) == .typeSymbolicLink else {
                return URL(fileURLWithPath: current)
            }
            guard hops < maxHops else {
                throw NSError(
                    domain: NSPOSIXErrorDomain,
                    code: Int(POSIXErrorCode.ELOOP.rawValue),
                    userInfo: [
                        NSLocalizedDescriptionKey: "Too many levels of symbolic links at \(path)",
                    ]
                )
            }
            let destination = try fm.destinationOfSymbolicLink(atPath: current)
            if destination.hasPrefix("/") {
                current = URL(fileURLWithPath: destination).standardizedFileURL.path
            } else {
                let resolvedParent = URL(fileURLWithPath: current)
                    .deletingLastPathComponent()
                    .resolvingSymlinksInPath()
                let parentURL = URL(fileURLWithPath: resolvedParent.path, isDirectory: true)
                current = URL(fileURLWithPath: destination, relativeTo: parentURL)
                    .standardizedFileURL.path
            }
            hops += 1
        }
    }

    // MARK: - Layers

    /// Returns false only when the primary file exists but could not be
    /// read — a transient failure the caller may want to distinguish from
    /// a missing file (which is a legitimate "use defaults").
    private static func merge_fantasma(
        into values: inout [String: String],
        path: String?,
        homeDirectory: String
    ) -> (primaryReadable: Bool, diagnostics: [ConfigDiagnostic], hasInvalidHotkey: Bool) {
        let resolved = resolvePath(path ?? defaultPath, homeDirectory: homeDirectory)
        let text: String
        do {
            text = try String(contentsOfFile: resolved, encoding: .utf8)
        } catch let error as CocoaError
            where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return (true, [], false)
        } catch let error as POSIXError where error.code == .ENOENT {
            return (true, [], false)
        } catch {
            return (
                false,
                [ConfigDiagnostic(
                    line: nil,
                    kind: .unreadableFile,
                    key: nil,
                    message: "Could not read config file at \(resolved)"
                )],
                false
            )
        }
        let parsed = parseLines(text, into: &values, validateFantasmaKeys: true)
        return (true, parsed.diagnostics, parsed.hasInvalidHotkey)
    }

    private static func merge_ghostty(
        into values: inout [String: String],
        path: String?,
        homeDirectory: String
    ) {
        let resolved = resolvePath(path ?? ghosttyPath, homeDirectory: homeDirectory)
        guard let text = try? String(contentsOfFile: resolved, encoding: .utf8) else { return }
        var ghosttyValues: [String: String] = [:]
        _ = parseLines(text, into: &ghosttyValues, validateFantasmaKeys: false)
        // Map recognized Ghostty keys onto Fantasma's names; unrecognized
        // directives are dropped.
        let directKeyMap: [(ghostty: String, fantasma: String)] = [
            ("copy_on_select", "copy_on_select"),
            ("font_family", "font_family"),
        ]
        for (ghosttyKey, fantasmaKey) in directKeyMap {
            if let value = ghosttyValues[ghosttyKey] {
                values[fantasmaKey] = value
            }
        }
        if let fontSize = parseGhosttyFontSize(ghosttyValues["font_size"]) {
            values["font_size"] = String(fontSize)
        }
        if let rawTheme = ghosttyValues["theme"] {
            let parsedTheme = parseGhosttyTheme(rawTheme)
            if let theme = parsedTheme.theme {
                values["theme"] = theme
            }
            if let light = parsedTheme.light {
                values["theme_light"] = light
            }
            if let dark = parsedTheme.dark {
                values["theme_dark"] = dark
            }
        }
        if ghosttyValues["shell_integration"]?.lowercased() == "none" {
            values["shell_integration"] = "false"
        }
        if let rawCommand = ghosttyValues["command"],
           let command = normalizeGhosttyCommand(rawCommand) {
            values["command"] = command
        }
        // Deterministic precedence: window-padding-x wins over window-padding-y
        // when valid; fall back to window-padding-y whenever window-padding-x is invalid.
        if let paddingX = parseGhosttyPadding(ghosttyValues["window_padding_x"]) {
            values["padding"] = String(paddingX)
        } else if let paddingY = parseGhosttyPadding(ghosttyValues["window_padding_y"]) {
            values["padding"] = String(paddingY)
        }
        if let cursorStyle = parseCursorStyle(ghosttyValues["cursor_style"]) {
            values["cursor_style"] = cursorStyle.rawValue
        }
        if let opacity = parseBackgroundOpacity(ghosttyValues["background_opacity"]) {
            values["background_opacity"] = String(opacity)
        }
    }

    private static func normalizeGhosttyCommand(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        let stripped: String
        if trimmed.hasPrefix("direct:") {
            stripped = String(trimmed.dropFirst("direct:".count))
                .trimmingCharacters(in: .whitespaces)
        } else if trimmed.hasPrefix("shell:") {
            stripped = String(trimmed.dropFirst("shell:".count))
                .trimmingCharacters(in: .whitespaces)
        } else {
            stripped = trimmed
        }
        return stripped.isEmpty ? nil : stripped
    }

    private static func parseGhosttyTheme(
        _ raw: String
    ) -> (theme: String?, light: String?, dark: String?) {
        let parts = raw.split(separator: ",", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        var light: String?
        var dark: String?
        var recognizedPair = true
        for part in parts {
            if part.hasPrefix("light:") {
                let name = String(part.dropFirst("light:".count)).trimmingCharacters(in: .whitespaces)
                if !name.isEmpty { light = name }
            } else if part.hasPrefix("dark:") {
                let name = String(part.dropFirst("dark:".count)).trimmingCharacters(in: .whitespaces)
                if !name.isEmpty { dark = name }
            } else {
                recognizedPair = false
                break
            }
        }
        if recognizedPair {
            return (nil, light, dark)
        }
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        return (trimmed.isEmpty ? nil : trimmed, nil, nil)
    }

    /// Ghostty accepts fractional point sizes (`font-size = 13.5`); Fantasma
    /// sizes are whole points, so round to the nearest one.
    private static func parseGhosttyFontSize(_ raw: String?) -> Int? {
        guard let raw else { return nil }
        if let whole = Int(raw) { return whole }
        guard let size = Double(raw) else { return nil }
        return Int(exactly: size.rounded())
    }

    private static func parseGhosttyPadding(_ raw: String?) -> Int? {
        guard let raw else { return nil }
        let parts = raw.split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count == 1 || parts.count == 2 else { return nil }
        for part in parts {
            let trimmed = part.trimmingCharacters(in: .whitespaces)
            if let number = nonNegativeInt(trimmed) {
                return number
            }
        }
        return nil
    }

    private static let knownKeys: Set<String> = [
        "theme",
        "font_size",
        "padding",
        "clear_on_open",
        "copy_on_select",
        "font_family",
        "float_width",
        "float_height",
        "float_x",
        "float_y",
        "normal_title_bar",
        "menu_bar_icon",
        "hotkey",
        "theme_light",
        "theme_dark",
        "link_url",
        "remember_frame",
        "command",
        "shell_integration",
        "notify_after",
        "cursor_style",
        "background_opacity",
    ]

    /// Keys where an explicit empty assignment (`key =` or `key = ""`) is
    /// valid and clears/overrides any inherited Ghostty or prior value.
    private static let clearableKeys: Set<String> = [
        "hotkey",
        "command",
        "font_family",
        "theme_light",
        "theme_dark",
    ]

    private static let themeKeys = ["theme", "theme_light", "theme_dark"]

    /// Nil when the catalog has `name`. A nil `line` means the name was
    /// imported from the Ghostty config.
    private static func unknownTheme(_ name: String, key: String, line: Int?) -> ConfigDiagnostic? {
        guard ThemeCatalog.bundled.theme(named: name) == nil else { return nil }
        let place = line.map { "Line \($0)" } ?? "Ghostty config"
        let close = ThemeCatalog.bundled.suggestions(for: name)
        let hint = close.isEmpty ? "" : ". Close names: \(close.joined(separator: ", "))"
        return ConfigDiagnostic(
            line: line,
            kind: .unknownTheme,
            key: key,
            message: "\(place): unknown theme '\(name)' for '\(key)', using \(ThemeCatalog.fallback.name)\(hint)"
        )
    }

    private static func isValidValue(_ value: String, for key: String) -> Bool {
        switch key {
        case "font_size":
            return positiveInt(value, minimum: 1) != nil
        case "padding", "notify_after":
            return nonNegativeInt(value) != nil
        case "float_width":
            return positiveInt(value, minimum: minimumFloatWidth) != nil
        case "float_height":
            return positiveInt(value, minimum: minimumFloatHeight) != nil
        case "float_x", "float_y":
            return Int(value) != nil
        case "clear_on_open", "copy_on_select", "normal_title_bar", "menu_bar_icon", "link_url", "remember_frame",
             "shell_integration":
            return bool(value) != nil
        case "hotkey":
            if case .invalid = HotkeyParser.parse(value) {
                return false
            }
            return true
        case "cursor_style":
            return parseCursorStyle(value) != nil
        case "background_opacity":
            return parseBackgroundOpacity(value) != nil
        default:
            return true
        }
    }

    /// Parses `key = value` lines, skipping blanks and `#` comments. Ghostty
    /// directives that take no value or multi-token values we don't model
    /// still parse as strings; unknown keys are dropped at resolve time.
    private static func parseLines(
        _ text: String,
        into values: inout [String: String],
        validateFantasmaKeys: Bool
    ) -> (diagnostics: [ConfigDiagnostic], hasInvalidHotkey: Bool) {
        var diagnostics: [ConfigDiagnostic] = []
        var lastHotkeyInvalid = false
        let (body, _) = strippingUTF8BOM(text)
        let rawLines = body.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        for (index, rawLine) in rawLines.enumerated() {
            let lineNumber = index + 1
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else {
                continue
            }
            guard let separator = line.firstIndex(of: "=") else {
                if validateFantasmaKeys {
                    diagnostics.append(ConfigDiagnostic(
                        line: lineNumber,
                        kind: .missingSeparator,
                        key: nil,
                        message: "Line \(lineNumber): expected 'key = value'"
                    ))
                }
                continue
            }
            let key = keyNormalize(line[..<separator].trimmingCharacters(in: .whitespaces))
            let rawValue = line[line.index(after: separator)...].trimmingCharacters(in: .whitespaces)
            let value = unquote(rawValue).trimmingCharacters(in: .whitespaces)
            if key.isEmpty {
                if validateFantasmaKeys {
                    diagnostics.append(ConfigDiagnostic(
                        line: lineNumber,
                        kind: .emptyKey,
                        key: nil,
                        message: "Line \(lineNumber): empty key before '='"
                    ))
                }
                continue
            }
            if value.isEmpty {
                if clearableKeys.contains(key) {
                    values[key] = ""
                    if validateFantasmaKeys && key == "hotkey" {
                        lastHotkeyInvalid = false
                    }
                    continue
                }
                if validateFantasmaKeys {
                    diagnostics.append(ConfigDiagnostic(
                        line: lineNumber,
                        kind: .emptyValue,
                        key: key,
                        message: "Line \(lineNumber): empty value for '\(key)'"
                    ))
                }
                continue
            }
            if validateFantasmaKeys {
                guard knownKeys.contains(key) else {
                    diagnostics.append(ConfigDiagnostic(
                        line: lineNumber,
                        kind: .unknownKey,
                        key: key,
                        message: "Line \(lineNumber): unknown key '\(key)'"
                    ))
                    continue
                }
                guard isValidValue(value, for: key) else {
                    if key == "hotkey" {
                        lastHotkeyInvalid = true
                    }
                    diagnostics.append(ConfigDiagnostic(
                        line: lineNumber,
                        kind: .invalidValue,
                        key: key,
                        message: "Line \(lineNumber): invalid value '\(value)' for '\(key)'"
                    ))
                    continue
                }
                if key == "hotkey" {
                    lastHotkeyInvalid = false
                }
                if themeKeys.contains(key), let unknown = unknownTheme(value, key: key, line: lineNumber) {
                    diagnostics.append(unknown)
                }
            }
            // Ghostty's repeated `font-family` lines list the primary font first
            // and fallbacks after it; an empty value (handled above) resets.
            if !validateFantasmaKeys, key == "font_family",
               let primary = values[key], !primary.isEmpty {
                continue
            }
            values[key] = value
        }
        return (diagnostics, lastHotkeyInvalid)
    }

    private struct ConfigFileLine {
        var content: String
        var ending: String
    }

    private static func strippingUTF8BOM(_ text: String) -> (body: String, hasBOM: Bool) {
        if text.unicodeScalars.first == "\u{FEFF}" {
            return (String(text.unicodeScalars.dropFirst()), true)
        }
        return (text, false)
    }

    private static func splitLinesPreservingEndings(_ text: String) -> [ConfigFileLine] {
        guard !text.isEmpty else { return [] }
        var result: [ConfigFileLine] = []
        let scalars = text.unicodeScalars
        var lineStart = scalars.startIndex
        var index = scalars.startIndex
        while index < scalars.endIndex {
            let scalar = scalars[index]
            if scalar == "\r" {
                let content = String(scalars[lineStart..<index])
                let next = scalars.index(after: index)
                if next < scalars.endIndex && scalars[next] == "\n" {
                    result.append(ConfigFileLine(content: content, ending: "\r\n"))
                    index = scalars.index(after: next)
                } else {
                    result.append(ConfigFileLine(content: content, ending: "\r"))
                    index = next
                }
                lineStart = index
            } else if scalar == "\n" {
                let content = String(scalars[lineStart..<index])
                result.append(ConfigFileLine(content: content, ending: "\n"))
                index = scalars.index(after: index)
                lineStart = index
            } else {
                index = scalars.index(after: index)
            }
        }
        if lineStart < scalars.endIndex {
            result.append(ConfigFileLine(content: String(scalars[lineStart..<scalars.endIndex]), ending: ""))
        }
        return result
    }

    /// Unwraps a single outer double-quoted or single-quoted string.
    /// Multi-quoted expressions like `"/path/a" "/path/b"` or `'/a' '/b'`
    /// are returned verbatim so shell command arguments stay intact.
    private static func unquote(_ raw: String) -> String {
        guard raw.count >= 2 else { return raw }
        if raw.first == "\"", raw.last == "\"" {
            var result = ""
            var index = raw.index(after: raw.startIndex)
            let lastIndex = raw.index(before: raw.endIndex)
            while index < lastIndex {
                let ch = raw[index]
                if ch == "\\" {
                    let next = raw.index(after: index)
                    guard next < lastIndex else {
                        return raw
                    }
                    let escaped = raw[next]
                    if escaped == "\"" || escaped == "\\" {
                        result.append(escaped)
                    } else {
                        result.append("\\")
                        result.append(escaped)
                    }
                    index = raw.index(after: next)
                } else if ch == "\"" {
                    return raw
                } else {
                    result.append(ch)
                    index = raw.index(after: index)
                }
            }
            return result
        }
        if raw.first == "'", raw.last == "'" {
            let inner = raw.dropFirst().dropLast()
            if !inner.contains("'") {
                return String(inner)
            }
        }
        return raw
    }

    /// Quotes and escapes a setting value when it would otherwise be altered
    /// by unquoting or whitespace trimming on reload, keeping plain values
    /// unquoted for human-readable config files.
    private static func formatSettingValue(_ value: String) -> String {
        guard let first = value.first, let last = value.last else { return value }
        let needsQuotes = first == "\"" || first == "'" || last == "\"" || last == "'"
            || first.isWhitespace || last.isWhitespace
        guard needsQuotes else { return value }
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }

    /// Fantasma keys are already snake_case; Ghostty keys are dash-case and
    /// may carry spaces in values. Normalizes both so a Ghostty `font-size`
    /// and a Fantasma `font_size` resolve identically.
    private static func keyNormalize(_ key: String) -> String {
        key.lowercased().replacingOccurrences(of: "-", with: "_")
    }

    /// Exposed for tests: the ghostty→fantasma key normalization.
    static func parse_key(_ key: String) -> String {
        keyNormalize(key)
    }

    // MARK: - Resolution

    private static func resolve(_ values: [String: String]) -> FantasmaConfig {
        var config = FantasmaConfig()
        if let theme = values["theme"] { config.theme = theme }
        if let size = positiveInt(values["font_size"], minimum: 1) {
            config.fontSize = size
        }
        if let padding = nonNegativeInt(values["padding"]) {
            config.padding = padding
        }
        if let clear = bool(values["clear_on_open"]) {
            config.clearOnOpen = clear
        }
        if let copy = bool(values["copy_on_select"]) {
            config.copyOnSelect = copy
        }
        if let family = values["font_family"], !family.isEmpty {
            config.fontFamily = family
        }
        if let width = positiveInt(values["float_width"], minimum: minimumFloatWidth) {
            config.floatWidth = width
        }
        if let height = positiveInt(values["float_height"], minimum: minimumFloatHeight) {
            config.floatHeight = height
        }
        if let x = values["float_x"].flatMap(Int.init) { config.floatX = x }
        if let y = values["float_y"].flatMap(Int.init) { config.floatY = y }
        if let titleBar = bool(values["normal_title_bar"]) {
            config.normalTitleBar = titleBar
        }
        if let menuBarIcon = bool(values["menu_bar_icon"]) {
            config.menuBarIcon = menuBarIcon
        }
        if let hotkey = values["hotkey"] {
            let trimmed = hotkey.trimmingCharacters(in: .whitespacesAndNewlines)
            if case .hotkey = HotkeyParser.parse(trimmed) {
                config.hotkey = trimmed
            } else {
                config.hotkey = ""
            }
        }
        if let light = values["theme_light"], !light.isEmpty {
            config.themeLight = light
        }
        if let dark = values["theme_dark"], !dark.isEmpty {
            config.themeDark = dark
        }
        if let link = bool(values["link_url"]) {
            config.linkUrl = link
        }
        if let remember = bool(values["remember_frame"]) {
            config.rememberFrame = remember
        }
        if let integration = bool(values["shell_integration"]) {
            config.shellIntegration = integration
        }
        if let seconds = nonNegativeInt(values["notify_after"]) {
            config.notifyAfter = seconds
        }
        if let command = values["command"]?.trimmingCharacters(in: .whitespaces), !command.isEmpty {
            config.command = command
        }
        if let style = parseCursorStyle(values["cursor_style"]) {
            config.cursorStyle = style
        }
        if let opacity = parseBackgroundOpacity(values["background_opacity"]) {
            config.backgroundOpacity = opacity
        }
        return config
    }

    private static func bool(_ value: String?) -> Bool? {
        switch value?.lowercased() {
        case "true", "yes", "1":
            return true
        case "false", "no", "0":
            return false
        default:
            return nil
        }
    }

    private static func positiveInt(_ value: String?, minimum: Int) -> Int? {
        guard let number = value.flatMap(Int.init), number >= minimum else { return nil }
        return number
    }

    private static func nonNegativeInt(_ value: String?) -> Int? {
        guard let number = value.flatMap(Int.init), number >= 0 else { return nil }
        return number
    }

    private static func parseCursorStyle(_ value: String?) -> FantasmaConfig.CursorStyle? {
        guard let raw = value?.trimmingCharacters(in: .whitespaces).lowercased() else {
            return nil
        }
        return FantasmaConfig.CursorStyle(rawValue: raw)
    }

    private static func parseBackgroundOpacity(_ value: String?) -> Double? {
        guard let raw = value?.trimmingCharacters(in: .whitespaces),
              let number = Double(raw),
              number.isFinite,
              (0.1...1.0).contains(number)
        else { return nil }
        return number
    }
}
