import Darwin
import Foundation

/// A named terminal session profile loaded from `~/.config/fantasma/profiles.conf`
/// or constructed from a built-in preset. Nil fields inherit from the user's
/// resolved `FantasmaConfig` when merged via `SessionProfileCatalog.resolve(profile:over:)`.
struct SessionProfile: Sendable, Equatable, Identifiable, Codable {
    var name: String
    /// Working directory for newly spawned shells (tilde-expanded when parsed
    /// from `profiles.conf`, or via `resolvedWorkingDirectory(homeDirectory:)`).
    var workingDirectory: String?
    /// Custom command to execute instead of the default login shell.
    var command: String?
    /// Theme override; when set, overrides any base light/dark pair on `FantasmaConfig`.
    var theme: String?
    /// Font size in points (`SessionProfileCatalog.fontSizeRange`, 4...64).
    var fontSize: Int?
    /// Float width override in points (`>= SessionProfileCatalog.minimumFloatWidth`).
    var floatWidth: Int?
    /// Float height override in points (`>= SessionProfileCatalog.minimumFloatHeight`).
    var floatHeight: Int?
    /// Additional environment variables applied when spawning this profile.
    var env: [String: String]
    /// Override for `FantasmaConfig.clearOnOpen`.
    var clearOnOpen: Bool?

    var id: String { name }

    enum CodingKeys: String, CodingKey {
        case name
        case workingDirectory
        case command
        case theme
        case fontSize
        case floatWidth
        case floatHeight
        case env
        case clearOnOpen
    }

    init(
        name: String,
        workingDirectory: String? = nil,
        command: String? = nil,
        theme: String? = nil,
        fontSize: Int? = nil,
        floatWidth: Int? = nil,
        floatHeight: Int? = nil,
        env: [String: String] = [:],
        clearOnOpen: Bool? = nil
    ) {
        self.name = name
        self.workingDirectory = workingDirectory
        self.command = command
        self.theme = theme
        self.fontSize = fontSize
        self.floatWidth = floatWidth
        self.floatHeight = floatHeight
        self.env = env
        self.clearOnOpen = clearOnOpen
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        workingDirectory = try container.decodeIfPresent(String.self, forKey: .workingDirectory)
        command = try container.decodeIfPresent(String.self, forKey: .command)
        theme = try container.decodeIfPresent(String.self, forKey: .theme)
        fontSize = try container.decodeIfPresent(Int.self, forKey: .fontSize)
        floatWidth = try container.decodeIfPresent(Int.self, forKey: .floatWidth)
        floatHeight = try container.decodeIfPresent(Int.self, forKey: .floatHeight)
        env = try container.decodeIfPresent([String: String].self, forKey: .env) ?? [:]
        clearOnOpen = try container.decodeIfPresent(Bool.self, forKey: .clearOnOpen)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        try container.encodeIfPresent(workingDirectory, forKey: .workingDirectory)
        try container.encodeIfPresent(command, forKey: .command)
        try container.encodeIfPresent(theme, forKey: .theme)
        try container.encodeIfPresent(fontSize, forKey: .fontSize)
        try container.encodeIfPresent(floatWidth, forKey: .floatWidth)
        try container.encodeIfPresent(floatHeight, forKey: .floatHeight)
        try container.encode(env, forKey: .env)
        try container.encodeIfPresent(clearOnOpen, forKey: .clearOnOpen)
    }

    /// Expands a leading `~` in `workingDirectory` against `homeDirectory`.
    /// Returns `nil` when unset, whitespace-only, or containing an embedded NUL
    /// byte or newline.
    func resolvedWorkingDirectory(homeDirectory: String = NSHomeDirectory()) -> String? {
        guard let raw = workingDirectory?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              !raw.contains("\0"),
              !raw.contains(where: \.isNewline)
        else {
            return nil
        }
        return FantasmaConfigLoader.resolvePath(raw, homeDirectory: homeDirectory)
    }
}

struct SessionProfileDiagnostic: Equatable, Sendable {
    enum Kind: String, Equatable, Sendable {
        case unreadableFile
        case malformedSection
        case keyOutsideSection
        case invalidProfileName
        case duplicateProfile
        case missingSeparator
        case emptyKey
        case emptyValue
        case unknownKey
        case invalidEnvKey
        case invalidValue
        /// Kept as written; the terminal falls back to the default theme.
        case unknownTheme
    }

    let line: Int?
    let kind: Kind
    let profile: String?
    let key: String?
    let message: String
}

struct SessionProfileLoadResult: Equatable, Sendable {
    let profiles: [SessionProfile]
    let primaryReadable: Bool
    let diagnostics: [SessionProfileDiagnostic]

    init(
        profiles: [SessionProfile],
        primaryReadable: Bool = true,
        diagnostics: [SessionProfileDiagnostic] = []
    ) {
        self.profiles = profiles
        self.primaryReadable = primaryReadable
        self.diagnostics = diagnostics
    }

    /// Looks up a loaded profile by exact name.
    func profile(named name: String) -> SessionProfile? {
        profiles.first { $0.name == name }
    }
}

enum SessionProfileError: Error, LocalizedError, Equatable, Sendable {
    case invalidProfileName(String)
    case duplicateProfileName(String)
    case invalidEnvKey(profile: String, key: String)
    case invalidEnvValue(profile: String, key: String)
    case invalidFontSize(profile: String, value: Int)
    case invalidFloatWidth(profile: String, value: Int)
    case invalidFloatHeight(profile: String, value: Int)
    case invalidWorkingDirectory(profile: String)
    case invalidCommand(profile: String)
    case invalidTheme(profile: String)
    case symlinkLoop(String)
    case ioFailure(path: String, code: Int32)

    var errorDescription: String? {
        switch self {
        case .invalidProfileName(let name):
            return "Invalid profile name '\(name)'; names must match ^[A-Za-z0-9._-]+$."
        case .duplicateProfileName(let name):
            return "Duplicate profile name '\(name)'."
        case .invalidEnvKey(let profile, let key):
            return "Profile '\(profile)' has invalid environment variable name '\(key)'."
        case .invalidEnvValue(let profile, let key):
            return "Profile '\(profile)' has invalid value for environment variable '\(key)'."
        case .invalidFontSize(let profile, let value):
            return "Profile '\(profile)' font_size \(value) must be between \(SessionProfileCatalog.minimumFontSize) and \(SessionProfileCatalog.maximumFontSize)."
        case .invalidFloatWidth(let profile, let value):
            return "Profile '\(profile)' float_width \(value) must be at least \(SessionProfileCatalog.minimumFloatWidth)."
        case .invalidFloatHeight(let profile, let value):
            return "Profile '\(profile)' float_height \(value) must be at least \(SessionProfileCatalog.minimumFloatHeight)."
        case .invalidWorkingDirectory(let profile):
            return "Profile '\(profile)' has an invalid working_directory."
        case .invalidCommand(let profile):
            return "Profile '\(profile)' has an invalid command."
        case .invalidTheme(let profile):
            return "Profile '\(profile)' has an invalid theme."
        case .symlinkLoop(let path):
            return "Too many levels of symbolic links at \(path)."
        case .ioFailure(let path, let code):
            let detail = POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO).localizedDescription
            return "Failed to write profiles at \(path): \(detail) (errno \(code))."
        }
    }
}

/// Parses, validates, serializes, persists, and resolves named session
/// profiles stored in `~/.config/fantasma/profiles.conf`.
enum SessionProfileCatalog: Sendable {
    static let defaultPath = "~/.config/fantasma/profiles.conf"
    /// Font size bounds mirror `FontZoom` / libghostty's clamp (`4...64`).
    static let minimumFontSize = 4
    static let maximumFontSize = 64
    static let fontSizeRange = minimumFontSize...maximumFontSize
    static let minimumFloatWidth = FantasmaConfigLoader.minimumFloatWidth
    static let minimumFloatHeight = FantasmaConfigLoader.minimumFloatHeight
    static let presetNames = ["default", "focus", "logs", "scratch"]

    private static let maxSymlinkHops = 40
    private static let utf8BOM: [UInt8] = [0xEF, 0xBB, 0xBF]
    private static let knownKeys: Set<String> = [
        "working_directory",
        "command",
        "theme",
        "font_size",
        "float_width",
        "float_height",
        "clear_on_open",
    ]

    // MARK: - Validation

    /// Validates a profile name against `^[A-Za-z0-9._-]+$`.
    static func isValidProfileName(_ name: String) -> Bool {
        guard !name.isEmpty else { return false }
        return name.unicodeScalars.allSatisfy { scalar in
            switch scalar.value {
            case 0x30...0x39, // 0-9
                 0x41...0x5A, // A-Z
                 0x61...0x7A, // a-z
                 0x2D,        // -
                 0x2E,        // .
                 0x5F:        // _
                return true
            default:
                return false
            }
        }
    }

    /// Validates a POSIX environment variable key against `^[A-Za-z_][A-Za-z0-9_]*$`.
    static func isValidEnvKey(_ key: String) -> Bool {
        guard let first = key.unicodeScalars.first else { return false }
        guard isASCIIEnvLead(first) else { return false }
        return key.unicodeScalars.dropFirst().allSatisfy { isASCIIEnvBody($0) }
    }

    static func isValidFontSize(_ size: Int) -> Bool {
        fontSizeRange.contains(size)
    }

    static func validate(_ profile: SessionProfile) throws {
        guard isValidProfileName(profile.name) else {
            throw SessionProfileError.invalidProfileName(profile.name)
        }
        if let workingDirectory = profile.workingDirectory {
            let trimmed = workingDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  !workingDirectory.contains("\0"),
                  !workingDirectory.contains(where: \.isNewline)
            else {
                throw SessionProfileError.invalidWorkingDirectory(profile: profile.name)
            }
        }
        if let command = profile.command {
            let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  !command.contains("\0"),
                  !command.contains(where: \.isNewline)
            else {
                throw SessionProfileError.invalidCommand(profile: profile.name)
            }
        }
        if let theme = profile.theme {
            let trimmed = theme.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  !theme.contains("\0"),
                  !theme.contains(where: \.isNewline)
            else {
                throw SessionProfileError.invalidTheme(profile: profile.name)
            }
        }
        if let fontSize = profile.fontSize, !isValidFontSize(fontSize) {
            throw SessionProfileError.invalidFontSize(profile: profile.name, value: fontSize)
        }
        if let floatWidth = profile.floatWidth, floatWidth < minimumFloatWidth {
            throw SessionProfileError.invalidFloatWidth(profile: profile.name, value: floatWidth)
        }
        if let floatHeight = profile.floatHeight, floatHeight < minimumFloatHeight {
            throw SessionProfileError.invalidFloatHeight(profile: profile.name, value: floatHeight)
        }
        for (key, value) in profile.env.sorted(by: { $0.key < $1.key }) {
            guard isValidEnvKey(key) else {
                throw SessionProfileError.invalidEnvKey(profile: profile.name, key: key)
            }
            guard !value.contains("\0"), !value.contains(where: \.isNewline) else {
                throw SessionProfileError.invalidEnvValue(profile: profile.name, key: key)
            }
        }
    }

    static func validate(_ profiles: [SessionProfile]) throws {
        var seen: Set<String> = []
        for profile in profiles {
            try validate(profile)
            guard seen.insert(profile.name).inserted else {
                throw SessionProfileError.duplicateProfileName(profile.name)
            }
        }
    }

    // MARK: - Built-in Presets & Templates

    /// Ready-to-use workspace preset templates (`default`, `focus`, `logs`, `scratch`).
    static func builtInPresets(homeDirectory: String = NSHomeDirectory()) -> [SessionProfile] {
        let resolvedHome = FantasmaConfigLoader.resolvePath("~", homeDirectory: homeDirectory)
        return [
            SessionProfile(
                name: "default",
                workingDirectory: nil,
                command: nil,
                theme: "Dracula",
                fontSize: 13,
                floatWidth: 560,
                floatHeight: 360,
                env: [:],
                clearOnOpen: true
            ),
            SessionProfile(
                name: "focus",
                workingDirectory: resolvedHome,
                command: nil,
                theme: "Nord",
                fontSize: 15,
                floatWidth: 840,
                floatHeight: 540,
                env: [:],
                clearOnOpen: false
            ),
            SessionProfile(
                name: "logs",
                workingDirectory: resolvedHome,
                command: nil,
                theme: "Gruvbox Dark",
                fontSize: 11,
                floatWidth: 960,
                floatHeight: 420,
                env: ["LESS": "-RFX"],
                clearOnOpen: false
            ),
            SessionProfile(
                name: "scratch",
                workingDirectory: nil,
                command: nil,
                theme: "Catppuccin Mocha",
                fontSize: 13,
                floatWidth: 560,
                floatHeight: 320,
                env: [:],
                clearOnOpen: true
            ),
        ]
    }

    /// Returns a built-in preset by exact name, or `nil` when unknown.
    static func builtInPreset(
        named name: String,
        homeDirectory: String = NSHomeDirectory()
    ) -> SessionProfile? {
        builtInPresets(homeDirectory: homeDirectory).first { $0.name == name }
    }

    /// Commented configuration template for `~/.config/fantasma/profiles.conf`.
    /// Uncommenting the section and setting lines parses with zero diagnostics.
    static func defaultTemplateText() -> String {
        """
        # fantasma session profiles
        # Uncomment any [profile.<name>] section and settings below to customize.

        # [profile.default]
        # theme = Dracula
        # font_size = 13
        # float_width = 560
        # float_height = 360
        # clear_on_open = true

        # [profile.focus]
        # working_directory = ~
        # theme = Nord
        # font_size = 15
        # float_width = 840
        # float_height = 540
        # clear_on_open = false

        # [profile.logs]
        # working_directory = ~
        # theme = Gruvbox Dark
        # font_size = 11
        # float_width = 960
        # float_height = 420
        # clear_on_open = false
        # env.LESS = -RFX

        # [profile.scratch]
        # theme = Catppuccin Mocha
        # font_size = 13
        # float_width = 560
        # float_height = 320
        # clear_on_open = true
        """
    }

    // MARK: - Loading & Parsing

    static func load(
        path: String = defaultPath,
        homeDirectory: String = NSHomeDirectory()
    ) -> [SessionProfile] {
        loadWithDiagnostics(path: path, homeDirectory: homeDirectory).profiles
    }

    static func loadWithDiagnostics(
        path: String = defaultPath,
        homeDirectory: String = NSHomeDirectory()
    ) -> SessionProfileLoadResult {
        let resolved = FantasmaConfigLoader.resolvePath(path, homeDirectory: homeDirectory)
        let rawData: Data
        do {
            rawData = try Data(contentsOf: URL(fileURLWithPath: resolved))
        } catch let error as CocoaError
            where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return SessionProfileLoadResult(profiles: [], primaryReadable: true, diagnostics: [])
        } catch let error as POSIXError where error.code == .ENOENT {
            return SessionProfileLoadResult(profiles: [], primaryReadable: true, diagnostics: [])
        } catch {
            return SessionProfileLoadResult(
                profiles: [],
                primaryReadable: false,
                diagnostics: [SessionProfileDiagnostic(
                    line: nil,
                    kind: .unreadableFile,
                    profile: nil,
                    key: nil,
                    message: "Could not read profiles file at \(resolved)"
                )]
            )
        }
        let payload = rawData.starts(with: utf8BOM)
            ? Data(rawData.dropFirst(utf8BOM.count))
            : rawData
        guard let text = String(data: payload, encoding: .utf8) else {
            return SessionProfileLoadResult(
                profiles: [],
                primaryReadable: false,
                diagnostics: [SessionProfileDiagnostic(
                    line: nil,
                    kind: .unreadableFile,
                    profile: nil,
                    key: nil,
                    message: "Could not decode UTF-8 profiles file at \(resolved)"
                )]
            )
        }
        return parse(text, homeDirectory: homeDirectory)
    }

    /// Parses sectioned `[profile.<name>]` syntax with `#` comments, CRLF/LF/CR
    /// line endings, and optional UTF-8 BOM. Reports 1-based diagnostics while
    /// preserving all valid profiles and keys.
    static func parse(
        _ text: String,
        homeDirectory: String = NSHomeDirectory()
    ) -> SessionProfileLoadResult {
        enum ActiveSection {
            case none
            case valid(index: Int, name: String)
            case skipped
        }

        let body = strippingUTF8BOM(text)
        let rawLines = body.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)

        var profiles: [SessionProfile] = []
        var seenNames: Set<String> = []
        var diagnostics: [SessionProfileDiagnostic] = []
        var activeSection: ActiveSection = .none

        for (index, rawLine) in rawLines.enumerated() {
            let lineNumber = index + 1
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else {
                continue
            }

            if line.hasPrefix("[") {
                guard let closing = line.firstIndex(of: "]") else {
                    diagnostics.append(SessionProfileDiagnostic(
                        line: lineNumber,
                        kind: .malformedSection,
                        profile: nil,
                        key: nil,
                        message: "Line \(lineNumber): unclosed section header '\(line)'"
                    ))
                    activeSection = .skipped
                    continue
                }
                let trailing = line[line.index(after: closing)...]
                    .trimmingCharacters(in: .whitespaces)
                guard trailing.isEmpty || trailing.hasPrefix("#") else {
                    diagnostics.append(SessionProfileDiagnostic(
                        line: lineNumber,
                        kind: .malformedSection,
                        profile: nil,
                        key: nil,
                        message: "Line \(lineNumber): unexpected text after section header '\(line)'"
                    ))
                    activeSection = .skipped
                    continue
                }
                let header = String(line[line.index(after: line.startIndex)..<closing])
                    .trimmingCharacters(in: .whitespaces)
                guard header.hasPrefix("profile.") else {
                    diagnostics.append(SessionProfileDiagnostic(
                        line: lineNumber,
                        kind: .malformedSection,
                        profile: nil,
                        key: nil,
                        message: "Line \(lineNumber): expected '[profile.<name>]' section header, got '[\(header)]'"
                    ))
                    activeSection = .skipped
                    continue
                }
                let profileName = String(header.dropFirst("profile.".count))
                guard isValidProfileName(profileName) else {
                    diagnostics.append(SessionProfileDiagnostic(
                        line: lineNumber,
                        kind: .invalidProfileName,
                        profile: profileName,
                        key: nil,
                        message: "Line \(lineNumber): invalid profile name '\(profileName)'; names must match ^[A-Za-z0-9._-]+$"
                    ))
                    activeSection = .skipped
                    continue
                }
                guard seenNames.insert(profileName).inserted else {
                    diagnostics.append(SessionProfileDiagnostic(
                        line: lineNumber,
                        kind: .duplicateProfile,
                        profile: profileName,
                        key: nil,
                        message: "Line \(lineNumber): duplicate profile '\(profileName)'"
                    ))
                    activeSection = .skipped
                    continue
                }
                profiles.append(SessionProfile(name: profileName))
                activeSection = .valid(index: profiles.count - 1, name: profileName)
                continue
            }

            switch activeSection {
            case .skipped:
                continue
            case .none:
                diagnostics.append(SessionProfileDiagnostic(
                    line: lineNumber,
                    kind: .keyOutsideSection,
                    profile: nil,
                    key: nil,
                    message: "Line \(lineNumber): setting appears outside a '[profile.<name>]' section"
                ))
                continue
            case .valid(let profileIndex, let profileName):
                guard let separator = line.firstIndex(of: "=") else {
                    diagnostics.append(SessionProfileDiagnostic(
                        line: lineNumber,
                        kind: .missingSeparator,
                        profile: profileName,
                        key: nil,
                        message: "Line \(lineNumber): expected 'key = value'"
                    ))
                    continue
                }
                let rawKey = line[..<separator].trimmingCharacters(in: .whitespaces)
                let rawValuePart = line[line.index(after: separator)...]
                    .trimmingCharacters(in: .whitespaces)
                if rawKey.isEmpty {
                    diagnostics.append(SessionProfileDiagnostic(
                        line: lineNumber,
                        kind: .emptyKey,
                        profile: profileName,
                        key: nil,
                        message: "Line \(lineNumber): empty key before '='"
                    ))
                    continue
                }

                // Environment entries use `env.<KEY> = <value>` and preserve
                // exact casing of `<KEY>` and intentional quoted whitespace.
                if rawKey.count >= 4, rawKey.prefix(4).lowercased() == "env." {
                    let envKey = String(rawKey.dropFirst(4))
                    guard isValidEnvKey(envKey) else {
                        diagnostics.append(SessionProfileDiagnostic(
                            line: lineNumber,
                            kind: .invalidEnvKey,
                            profile: profileName,
                            key: rawKey,
                            message: "Line \(lineNumber): invalid environment variable name '\(envKey)'"
                        ))
                        continue
                    }
                    let envValue = unquote(rawValuePart)
                    guard !envValue.contains("\0") else {
                        diagnostics.append(SessionProfileDiagnostic(
                            line: lineNumber,
                            kind: .invalidValue,
                            profile: profileName,
                            key: rawKey,
                            message: "Line \(lineNumber): environment variable '\(envKey)' contains NUL byte"
                        ))
                        continue
                    }
                    profiles[profileIndex].env[envKey] = envValue
                    continue
                }

                let key = normalizeKey(rawKey)
                guard knownKeys.contains(key) else {
                    diagnostics.append(SessionProfileDiagnostic(
                        line: lineNumber,
                        kind: .unknownKey,
                        profile: profileName,
                        key: key,
                        message: "Line \(lineNumber): unknown key '\(key)' in profile '\(profileName)'"
                    ))
                    continue
                }

                let value = unquote(rawValuePart).trimmingCharacters(in: .whitespaces)
                if value.isEmpty {
                    diagnostics.append(SessionProfileDiagnostic(
                        line: lineNumber,
                        kind: .emptyValue,
                        profile: profileName,
                        key: key,
                        message: "Line \(lineNumber): empty value for '\(key)' in profile '\(profileName)'"
                    ))
                    continue
                }
                guard !value.contains("\0") else {
                    diagnostics.append(SessionProfileDiagnostic(
                        line: lineNumber,
                        kind: .invalidValue,
                        profile: profileName,
                        key: key,
                        message: "Line \(lineNumber): invalid NUL byte in value for '\(key)'"
                    ))
                    continue
                }

                switch key {
                case "working_directory":
                    profiles[profileIndex].workingDirectory = FantasmaConfigLoader.resolvePath(
                        value,
                        homeDirectory: homeDirectory
                    )
                case "command":
                    profiles[profileIndex].command = value
                case "theme":
                    profiles[profileIndex].theme = value
                    if let warning = unknownThemeDiagnostic(
                        value,
                        profile: profileName,
                        line: lineNumber
                    ) {
                        diagnostics.append(warning)
                    }
                case "font_size":
                    guard let size = Int(value), isValidFontSize(size) else {
                        diagnostics.append(SessionProfileDiagnostic(
                            line: lineNumber,
                            kind: .invalidValue,
                            profile: profileName,
                            key: key,
                            message: "Line \(lineNumber): invalid value '\(value)' for 'font_size' (expected \(minimumFontSize)...\(maximumFontSize))"
                        ))
                        continue
                    }
                    profiles[profileIndex].fontSize = size
                case "float_width":
                    guard let width = Int(value), width >= minimumFloatWidth else {
                        diagnostics.append(SessionProfileDiagnostic(
                            line: lineNumber,
                            kind: .invalidValue,
                            profile: profileName,
                            key: key,
                            message: "Line \(lineNumber): invalid value '\(value)' for 'float_width' (minimum \(minimumFloatWidth))"
                        ))
                        continue
                    }
                    profiles[profileIndex].floatWidth = width
                case "float_height":
                    guard let height = Int(value), height >= minimumFloatHeight else {
                        diagnostics.append(SessionProfileDiagnostic(
                            line: lineNumber,
                            kind: .invalidValue,
                            profile: profileName,
                            key: key,
                            message: "Line \(lineNumber): invalid value '\(value)' for 'float_height' (minimum \(minimumFloatHeight))"
                        ))
                        continue
                    }
                    profiles[profileIndex].floatHeight = height
                case "clear_on_open":
                    guard let flag = parseBool(value) else {
                        diagnostics.append(SessionProfileDiagnostic(
                            line: lineNumber,
                            kind: .invalidValue,
                            profile: profileName,
                            key: key,
                            message: "Line \(lineNumber): invalid boolean '\(value)' for 'clear_on_open'"
                        ))
                        continue
                    }
                    profiles[profileIndex].clearOnOpen = flag
                default:
                    break
                }
            }
        }

        return SessionProfileLoadResult(
            profiles: profiles,
            primaryReadable: true,
            diagnostics: diagnostics
        )
    }

    // MARK: - Serialization & Atomic Symlink-Safe Save

    /// Serializes validated profiles to deterministic `[profile.<name>]` syntax.
    static func serialize(_ profiles: [SessionProfile]) throws -> String {
        try validate(profiles)

        var lines = ["# fantasma session profiles"]
        for profile in profiles {
            lines.append("")
            lines.append("[profile.\(profile.name)]")
            if let workingDirectory = profile.workingDirectory?.trimmingCharacters(in: .whitespacesAndNewlines) {
                lines.append("working_directory = \(formatValue(workingDirectory))")
            }
            if let command = profile.command?.trimmingCharacters(in: .whitespacesAndNewlines) {
                lines.append("command = \(formatValue(command))")
            }
            if let theme = profile.theme?.trimmingCharacters(in: .whitespacesAndNewlines) {
                lines.append("theme = \(formatValue(theme))")
            }
            if let fontSize = profile.fontSize {
                lines.append("font_size = \(fontSize)")
            }
            if let floatWidth = profile.floatWidth {
                lines.append("float_width = \(floatWidth)")
            }
            if let floatHeight = profile.floatHeight {
                lines.append("float_height = \(floatHeight)")
            }
            if let clearOnOpen = profile.clearOnOpen {
                lines.append("clear_on_open = \(clearOnOpen ? "true" : "false")")
            }
            for (key, value) in profile.env.sorted(by: { $0.key < $1.key }) {
                lines.append("env.\(key) = \(formatValue(value, quoteEmpty: true))")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Validates, serializes, and atomically writes `profiles` to `path` with
    /// `0600` POSIX permissions using a sibling temporary file and `rename(2)`.
    /// Resolves symlinks (including dangling ones) so the symlink itself stays
    /// intact while rejecting cyclic symlinks with `SessionProfileError.symlinkLoop`.
    static func save(
        _ profiles: [SessionProfile],
        path: String = defaultPath,
        homeDirectory: String = NSHomeDirectory()
    ) throws {
        let serialized = try serialize(profiles)
        let expandedPath = FantasmaConfigLoader.resolvePath(path, homeDirectory: homeDirectory)
        let targetURL = try resolveSymlinkTarget(atPath: expandedPath)
        let parentDirectory = targetURL.deletingLastPathComponent()

        try FileManager.default.createDirectory(
            at: parentDirectory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        let tempURL = parentDirectory.appendingPathComponent(
            ".\(targetURL.lastPathComponent).tmp-\(UUID().uuidString)"
        )
        let tempPath = tempURL.path

        let fd = tempPath.withCString { cPath in
            Darwin.open(
                cPath,
                O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC,
                mode_t(0o600)
            )
        }
        guard fd >= 0 else {
            throw SessionProfileError.ioFailure(path: tempPath, code: errno)
        }

        var fdOpen = true
        var tempCommitted = false
        defer {
            if fdOpen {
                _ = Darwin.close(fd)
            }
            if !tempCommitted {
                _ = Darwin.unlink(tempPath)
            }
        }

        guard Darwin.fchmod(fd, mode_t(0o600)) == 0 else {
            throw SessionProfileError.ioFailure(path: tempPath, code: errno)
        }

        let data = Data(serialized.utf8)
        let writeError: Int32? = data.withUnsafeBytes { rawBuffer -> Int32? in
            guard let base = rawBuffer.baseAddress else { return nil }
            var written = 0
            while written < rawBuffer.count {
                let result = Darwin.write(fd, base.advanced(by: written), rawBuffer.count - written)
                if result > 0 {
                    written += result
                } else if result < 0 {
                    let err = errno
                    if err == EINTR { continue }
                    return err
                } else {
                    return EIO
                }
            }
            return nil
        }
        if let writeError {
            throw SessionProfileError.ioFailure(path: tempPath, code: writeError)
        }

        if Darwin.fsync(fd) != 0 {
            let err = errno
            if err != EINVAL && err != ENOTSUP {
                throw SessionProfileError.ioFailure(path: tempPath, code: err)
            }
        }

        fdOpen = false
        guard Darwin.close(fd) == 0 else {
            throw SessionProfileError.ioFailure(path: tempPath, code: errno)
        }

        guard Darwin.rename(tempPath, targetURL.path) == 0 else {
            throw SessionProfileError.ioFailure(path: targetURL.path, code: errno)
        }
        tempCommitted = true
    }

    // MARK: - Config Override Resolution

    /// Merges a profile's non-nil valid overrides on top of `base` without
    /// mutating `base`. An explicit `profile.theme` clears inherited
    /// `themeLight`/`themeDark` so it is not shadowed by the base pair.
    static func resolve(
        profile: SessionProfile,
        over base: FantasmaConfig
    ) -> FantasmaConfig {
        var resolved = base
        if let theme = profile.theme?.trimmingCharacters(in: .whitespacesAndNewlines),
           !theme.isEmpty,
           !theme.contains("\0"),
           !theme.contains(where: \.isNewline) {
            resolved.theme = theme
            resolved.themeLight = nil
            resolved.themeDark = nil
        }
        if let fontSize = profile.fontSize, isValidFontSize(fontSize) {
            resolved.fontSize = fontSize
        }
        if let floatWidth = profile.floatWidth, floatWidth >= minimumFloatWidth {
            resolved.floatWidth = floatWidth
        }
        if let floatHeight = profile.floatHeight, floatHeight >= minimumFloatHeight {
            resolved.floatHeight = floatHeight
        }
        if let command = profile.command?.trimmingCharacters(in: .whitespacesAndNewlines),
           !command.isEmpty,
           !command.contains("\0"),
           !command.contains(where: \.isNewline) {
            resolved.command = command
        }
        if let clearOnOpen = profile.clearOnOpen {
            resolved.clearOnOpen = clearOnOpen
        }
        return resolved
    }

    /// Merges a profile's valid environment overrides on top of `base` without
    /// mutating `base`. Invalid keys or NUL-containing values are ignored.
    static func resolveEnvironment(
        profile: SessionProfile,
        over base: [String: String] = [:]
    ) -> [String: String] {
        var merged = base
        for (key, value) in profile.env {
            guard isValidEnvKey(key), !value.contains("\0") else { continue }
            merged[key] = value
        }
        return merged
    }

    // MARK: - Internal Helpers

    /// Follows symbolic links up to `maxHops` times, resolving relative
    /// destinations against each link's resolved parent directory. Returns
    /// the final target URL even when dangling, and throws `.symlinkLoop` on cycles.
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
                throw SessionProfileError.symlinkLoop(path)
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

    private static func unknownThemeDiagnostic(
        _ name: String,
        profile: String,
        line: Int
    ) -> SessionProfileDiagnostic? {
        guard ThemeCatalog.bundled.theme(named: name) == nil else { return nil }
        let close = ThemeCatalog.bundled.suggestions(for: name)
        let hint = close.isEmpty ? "" : ". Close names: \(close.joined(separator: ", "))"
        return SessionProfileDiagnostic(
            line: line,
            kind: .unknownTheme,
            profile: profile,
            key: "theme",
            message: "Line \(line): unknown theme '\(name)' in profile '\(profile)', using \(ThemeCatalog.fallback.name)\(hint)"
        )
    }

    private static func strippingUTF8BOM(_ text: String) -> String {
        if text.unicodeScalars.first == "\u{FEFF}" {
            return String(text.unicodeScalars.dropFirst())
        }
        return text
    }

    private static func normalizeKey(_ key: String) -> String {
        key.lowercased().replacingOccurrences(of: "-", with: "_")
    }

    private static func parseBool(_ value: String) -> Bool? {
        switch value.lowercased() {
        case "true", "yes", "1":
            return true
        case "false", "no", "0":
            return false
        default:
            return nil
        }
    }

    private static func isASCIIEnvLead(_ scalar: UnicodeScalar) -> Bool {
        switch scalar.value {
        case 0x41...0x5A, // A-Z
             0x61...0x7A, // a-z
             0x5F:        // _
            return true
        default:
            return false
        }
    }

    private static func isASCIIEnvBody(_ scalar: UnicodeScalar) -> Bool {
        switch scalar.value {
        case 0x30...0x39, // 0-9
             0x41...0x5A, // A-Z
             0x61...0x7A, // a-z
             0x5F:        // _
            return true
        default:
            return false
        }
    }

    /// Unwraps a single outer double-quoted or single-quoted string while
    /// leaving multi-quoted shell command strings intact (matching
    /// `FantasmaConfigLoader`).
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

    /// Quotes and escapes a value when unquoting or whitespace trimming on
    /// reload would otherwise alter it.
    private static func formatValue(_ value: String, quoteEmpty: Bool = false) -> String {
        guard let first = value.first, let last = value.last else {
            return quoteEmpty ? "\"\"" : ""
        }
        let needsQuotes = first == "\"" || first == "'" || last == "\"" || last == "'"
            || first.isWhitespace || last.isWhitespace
        guard needsQuotes else { return value }
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }
}
