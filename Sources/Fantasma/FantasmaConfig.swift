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
}

struct ConfigDiagnostic: Equatable {
    enum Kind: String, Equatable {
        case unreadableFile
        case missingSeparator
        case emptyKey
        case emptyValue
        case unknownKey
        case invalidValue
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
}

enum FantasmaConfigLoader {
    static let defaultPath = "~/.config/fantasma/fantasma.conf"
    static let ghosttyPath = "~/.config/ghostty/config"

    /// Default commented configuration template written when creating a new
    /// `fantasma.conf` file.
    static func defaultTemplateText() -> String {
        """
        # fantasma configuration
        # theme = Dracula          # any bundled catalog name
        # font_size = 13
        # padding = 8
        # clear_on_open = true     # false keeps the float's shell alive
        # copy_on_select = true
        # normal_title_bar = true  # false hides normal windows' title bar
        # menu_bar_icon = true      # false hides Fantasma's menu bar icon
        # float_width = 560
        # float_height = 360
        # float_x = 200            # omitted: centered horizontally
        # float_y = 110            # omitted: 110pt from the top
        # link_url = true          # false: links still render but cmd-click never opens
        # remember_frame = true    # false: float always places from config/defaults
        # command =                # custom command instead of login shell
        """
    }

    /// Expands the tilde-prefixed path and creates the file with a
    /// commented template when absent so Finder can reveal it.
    static func ensureDefaultFile(path: String = defaultPath) throws -> URL {
        let resolved = (path as NSString).expandingTildeInPath
        if !FileManager.default.fileExists(atPath: resolved) {
            try FileManager.default.createDirectory(
                atPath: (resolved as NSString).deletingLastPathComponent,
                withIntermediateDirectories: true
            )
            try defaultTemplateText().write(toFile: resolved, atomically: true, encoding: .utf8)
        }
        return URL(fileURLWithPath: resolved)
    }

    static func load(path: String? = nil, ghosttyPath: String? = nil) -> FantasmaConfig {
        loadWithStatus(path: path, ghosttyPath: ghosttyPath).config
    }

    static func saveSettings(_ changes: [String: String], path: String = defaultPath) throws {
        guard !changes.isEmpty else { return }
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath).resolvingSymlinksInPath()
        let text: String
        do {
            text = try String(contentsOf: url, encoding: .utf8)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            text = ""
        }
        var lines = (text as NSString).components(separatedBy: "\n")
        for (key, value) in changes.sorted(by: { $0.key < $1.key }) {
            let matches = lines.indices.filter { index in
                let line = lines[index].trimmingCharacters(in: .whitespaces)
                guard !line.hasPrefix("#"), let equals = line.firstIndex(of: "=") else { return false }
                return keyNormalize(String(line[..<equals]).trimmingCharacters(in: .whitespaces)) == keyNormalize(key)
            }
            if value.isEmpty {
                for index in matches.reversed() { lines.remove(at: index) }
            } else if let last = matches.last {
                // Keep earlier assignments and preserve the file's line endings.
                let ending = lines[last].hasSuffix("\r") ? "\r" : ""
                lines[last] = "\(key) = \(value)\(ending)"
            } else {
                let ending = text.contains("\r\n") ? "\r" : ""
                if lines.last != "" { lines.append("") }
                lines.insert("\(key) = \(value)\(ending)", at: lines.count - 1)
            }
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    /// Load plus a primary-config readability signal. `primaryReadable` is
    /// false only when the fantasma.conf file exists but could not be read —
    /// the reload path keeps the previous config in that case instead of
    /// silently applying defaults.
    static func loadWithStatus(path: String? = nil, ghosttyPath: String? = nil)
        -> (config: FantasmaConfig, primaryReadable: Bool) {
        let result = loadWithDiagnostics(path: path, ghosttyPath: ghosttyPath)
        return (result.config, result.primaryReadable)
    }

    /// Load configuration together with readability status and 1-based
    /// diagnostics for `fantasma.conf`. Unknown Ghostty directives are
    /// dropped silently without emitting diagnostics.
    static func loadWithDiagnostics(path: String? = nil, ghosttyPath: String? = nil)
        -> FantasmaConfigLoadResult {
        var values: [String: String] = [:]
        merge_ghostty(into: &values, path: ghosttyPath)
        let (primaryReadable, diagnostics) = merge_fantasma(into: &values, path: path)
        return FantasmaConfigLoadResult(
            config: resolve(values),
            primaryReadable: primaryReadable,
            diagnostics: diagnostics
        )
    }

    // MARK: - Layers

    /// Returns false only when the primary file exists but could not be
    /// read — a transient failure the caller may want to distinguish from
    /// a missing file (which is a legitimate "use defaults").
    private static func merge_fantasma(
        into values: inout [String: String],
        path: String?
    ) -> (primaryReadable: Bool, diagnostics: [ConfigDiagnostic]) {
        let resolved = ((path ?? defaultPath) as NSString).expandingTildeInPath
        guard FileManager.default.fileExists(atPath: resolved) else { return (true, []) }
        guard let text = try? String(contentsOfFile: resolved, encoding: .utf8) else {
            return (
                false,
                [ConfigDiagnostic(
                    line: nil,
                    kind: .unreadableFile,
                    key: nil,
                    message: "Could not read config file at \(resolved)"
                )]
            )
        }
        let diagnostics = parseLines(text, into: &values, validateFantasmaKeys: true)
        return (true, diagnostics)
    }

    private static func merge_ghostty(into values: inout [String: String], path: String?) {
        let resolved = ((path ?? ghosttyPath) as NSString).expandingTildeInPath
        guard let text = try? String(contentsOfFile: resolved, encoding: .utf8) else { return }
        var ghosttyValues: [String: String] = [:]
        _ = parseLines(text, into: &ghosttyValues, validateFantasmaKeys: false)
        // Map recognized Ghostty keys onto Fantasma's names; unrecognized
        // directives are dropped.
        let keyMap = [
            "theme": "theme",
            "font_size": "font_size",
            "window_padding_x": "padding",
            "window_padding_y": "padding",
            "copy_on_select": "copy_on_select",
            "font_family": "font_family",
            "command": "command",
        ]
        for (ghosttyKey, value) in ghosttyValues {
            if let fantasmaKey = keyMap[ghosttyKey] {
                values[fantasmaKey] = value
            }
        }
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
    ]

    private static func isValidValue(_ value: String, for key: String) -> Bool {
        switch key {
        case "font_size":
            return positiveInt(value, minimum: 1) != nil
        case "padding":
            return nonNegativeInt(value) != nil
        case "float_width":
            return positiveInt(value, minimum: 200) != nil
        case "float_height":
            return positiveInt(value, minimum: 150) != nil
        case "float_x", "float_y":
            return Int(value) != nil
        case "clear_on_open", "copy_on_select", "normal_title_bar", "menu_bar_icon", "link_url", "remember_frame":
            return bool(value) != nil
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
    ) -> [ConfigDiagnostic] {
        var diagnostics: [ConfigDiagnostic] = []
        let rawLines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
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
            var value = line[line.index(after: separator)...].trimmingCharacters(in: .whitespaces)
            // Strip one layer of wrapping quotes (ghostty allows quoted values).
            if value.count >= 2,
               (value.hasPrefix("\"") && value.hasSuffix("\"")) ||
               (value.hasPrefix("'") && value.hasSuffix("'")) {
                value = String(value.dropFirst().dropLast())
            }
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
                    diagnostics.append(ConfigDiagnostic(
                        line: lineNumber,
                        kind: .invalidValue,
                        key: key,
                        message: "Line \(lineNumber): invalid value '\(value)' for '\(key)'"
                    ))
                    continue
                }
            }
            values[key] = value
        }
        return diagnostics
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
        if let width = positiveInt(values["float_width"], minimum: 200) {
            config.floatWidth = width
        }
        if let height = positiveInt(values["float_height"], minimum: 150) {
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
            config.hotkey = hotkey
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
        if let command = values["command"]?.trimmingCharacters(in: .whitespaces), !command.isEmpty {
            config.command = command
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
}
