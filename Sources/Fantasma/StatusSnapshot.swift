import CoreGraphics
import Foundation

/// Integer-rounded window frame snapshot for IPC status payloads and CLI display.
/// Coordinates follow macOS screen points (signed `x`/`y` for multi-display layouts)
/// with non-negative `width` and `height`.
struct RectSnapshot: Codable, Equatable, Hashable, Sendable {
    var x: Int
    var y: Int
    var width: Int
    var height: Int

    init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    /// Captures a `CGRect` (`NSRect` on macOS), rounding coordinates to nearest
    /// integer points while safely clamping non-finite or out-of-range values.
    init(rect: CGRect) {
        self.init(
            x: Self.safeRoundedInt(rect.origin.x),
            y: Self.safeRoundedInt(rect.origin.y),
            width: max(0, Self.safeRoundedInt(rect.size.width)),
            height: max(0, Self.safeRoundedInt(rect.size.height))
        )
    }

    /// Compact ASCII geometry representation (`WIDTHxHEIGHT@X,Y`).
    var formatted: String {
        "\(width)x\(height)@\(x),\(y)"
    }

    private static func safeRoundedInt(_ value: CGFloat) -> Int {
        guard value.isFinite else { return 0 }
        let rounded = Double(value.rounded())
        let lower = Double(Int32.min)
        let upper = Double(Int32.max)
        return Int(min(max(rounded, lower), upper))
    }
}

/// Snapshot of a single running Fantasma terminal window (either the overlay
/// float or a normal tiled window).
struct WindowStatusEntry: Codable, Equatable, Hashable, Sendable {
    enum Kind: String, Codable, Equatable, Hashable, Sendable {
        case float
        case tiled
    }

    var id: String
    var kind: Kind
    var visible: Bool
    var pinned: Bool
    var focused: Bool
    var title: String
    var workingDirectory: String?
    var foregroundProcess: String?
    var isBusy: Bool
    var frame: RectSnapshot

    init(
        id: String,
        kind: Kind,
        visible: Bool = true,
        pinned: Bool = false,
        focused: Bool = false,
        title: String,
        workingDirectory: String? = nil,
        foregroundProcess: String? = nil,
        isBusy: Bool = false,
        frame: RectSnapshot
    ) {
        self.id = id
        self.kind = kind
        self.visible = visible
        self.pinned = pinned
        self.focused = focused
        self.title = title
        self.workingDirectory = workingDirectory
        self.foregroundProcess = foregroundProcess
        self.isBusy = isBusy
        self.frame = frame
    }
}

/// Errors produced when validating, encoding, or decoding a `StatusSnapshot`.
enum StatusSnapshotError: Error, LocalizedError, Equatable, Sendable {
    case payloadTooLarge(actualBytes: Int, maxBytes: Int)
    case emptyPayload
    case invalidJSON(String)
    case unsupportedSchemaVersion(found: Int, expected: Int)
    case invalidField(String)
    case encodingFailed(String)

    var errorDescription: String? {
        switch self {
        case .payloadTooLarge(let actualBytes, let maxBytes):
            return "Status snapshot payload (\(actualBytes) bytes) exceeds maximum size (\(maxBytes) bytes)."
        case .emptyPayload:
            return "Status snapshot payload is empty."
        case .invalidJSON(let reason):
            return "Malformed status snapshot JSON: \(reason)"
        case .unsupportedSchemaVersion(let found, let expected):
            return "Unsupported status snapshot schema version \(found) (expected \(expected))."
        case .invalidField(let reason):
            return "Invalid status snapshot field: \(reason)"
        case .encodingFailed(let reason):
            return "Failed to encode status snapshot: \(reason)"
        }
    }
}

/// Structured status snapshot of a running Fantasma instance, designed for
/// deterministic JSON IPC transport and compact CLI table rendering.
struct StatusSnapshot: Codable, Equatable, Hashable, Sendable {
    static let currentSchemaVersion = 1

    var schemaVersion: Int
    var appVersion: String
    var pid: Int32
    var uptimeSeconds: Int
    var socketPath: String
    var hotkey: String?
    var activeTheme: String
    var configWarningCount: Int
    var windows: [WindowStatusEntry]

    init(
        schemaVersion: Int = StatusSnapshot.currentSchemaVersion,
        appVersion: String,
        pid: Int32,
        uptimeSeconds: Int,
        socketPath: String,
        hotkey: String? = nil,
        activeTheme: String,
        configWarningCount: Int = 0,
        windows: [WindowStatusEntry] = []
    ) {
        self.schemaVersion = schemaVersion
        self.appVersion = appVersion
        self.pid = pid
        self.uptimeSeconds = uptimeSeconds
        self.socketPath = socketPath
        self.hotkey = hotkey
        self.activeTheme = activeTheme
        self.configWarningCount = configWarningCount
        self.windows = windows
    }

    var busyWindowCount: Int {
        windows.filter(\.isBusy).count
    }

    var visibleWindowCount: Int {
        windows.filter(\.visible).count
    }

    var floatWindow: WindowStatusEntry? {
        windows.first(where: { $0.kind == .float })
    }

    var tiledWindows: [WindowStatusEntry] {
        windows.filter { $0.kind == .tiled }
    }

    /// Validates schema version and field invariants before presenting or
    /// acting on a snapshot decoded from IPC.
    func validated() -> Result<StatusSnapshot, StatusSnapshotError> {
        guard schemaVersion == Self.currentSchemaVersion else {
            return .failure(
                .unsupportedSchemaVersion(found: schemaVersion, expected: Self.currentSchemaVersion)
            )
        }
        guard !appVersion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .failure(.invalidField("appVersion must not be empty."))
        }
        guard pid > 0 else {
            return .failure(.invalidField("pid must be positive."))
        }
        guard uptimeSeconds >= 0 else {
            return .failure(.invalidField("uptimeSeconds must not be negative."))
        }
        guard !socketPath.isEmpty else {
            return .failure(.invalidField("socketPath must not be empty."))
        }
        guard !socketPath.contains("\0") else {
            return .failure(.invalidField("socketPath must not contain a NUL byte."))
        }
        guard configWarningCount >= 0 else {
            return .failure(.invalidField("configWarningCount must not be negative."))
        }

        var seenIDs = Set<String>()
        for window in windows {
            guard !window.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return .failure(.invalidField("Window id must not be empty."))
            }
            guard seenIDs.insert(window.id).inserted else {
                return .failure(.invalidField("Duplicate window id '\(window.id)'."))
            }
            guard window.frame.width >= 0, window.frame.height >= 0 else {
                return .failure(
                    .invalidField("Window '\(window.id)' frame dimensions must not be negative.")
                )
            }
            if let directory = window.workingDirectory, directory.contains("\0") {
                return .failure(
                    .invalidField("Window '\(window.id)' workingDirectory must not contain a NUL byte.")
                )
            }
        }

        return .success(self)
    }
}

/// Deterministic JSON codec and aligned ASCII table formatter for `StatusSnapshot`.
enum StatusSnapshotFormatter {
    /// Default byte limit for bounded status JSON decoding (64 KiB).
    static let defaultMaxPayloadBytes = 64 * 1024

    struct TableOptions: Equatable, Sendable {
        var maxPathLength: Int
        var maxTitleLength: Int
        var homeDirectory: String?

        init(
            maxPathLength: Int = 36,
            maxTitleLength: Int = 28,
            homeDirectory: String? = NSHomeDirectory()
        ) {
            self.maxPathLength = maxPathLength
            self.maxTitleLength = maxTitleLength
            self.homeDirectory = homeDirectory
        }
    }

    private struct SchemaVersionEnvelope: Decodable {
        let schemaVersion: Int
    }

    // MARK: - JSON Encoding & Bounded Decoding

    /// Encodes `snapshot` as deterministic UTF-8 JSON with lexicographically sorted
    /// object keys and unescaped forward slashes for clean filesystem paths.
    static func encodeJSON(_ snapshot: StatusSnapshot, pretty: Bool = false) throws -> Data {
        let encoder = JSONEncoder()
        var formatting: JSONEncoder.OutputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        if pretty {
            formatting.insert(.prettyPrinted)
        }
        encoder.outputFormatting = formatting
        do {
            return try encoder.encode(snapshot)
        } catch {
            throw StatusSnapshotError.encodingFailed(error.localizedDescription)
        }
    }

    /// Convenience wrapper returning the deterministic JSON encoding as a `String`.
    static func encodeJSONString(_ snapshot: StatusSnapshot, pretty: Bool = false) throws -> String {
        let data = try encodeJSON(snapshot, pretty: pretty)
        return String(decoding: data, as: UTF8.self)
    }

    /// Decodes a `StatusSnapshot` from UTF-8 JSON bytes while enforcing an upper
    /// payload size limit and validating `schemaVersion` and field invariants.
    static func decodeJSON(
        _ data: Data,
        maxBytes: Int = defaultMaxPayloadBytes
    ) throws -> StatusSnapshot {
        guard !data.isEmpty else {
            throw StatusSnapshotError.emptyPayload
        }
        let limit = max(0, maxBytes)
        guard data.count <= limit else {
            throw StatusSnapshotError.payloadTooLarge(actualBytes: data.count, maxBytes: limit)
        }

        let decoder = JSONDecoder()

        // Inspect schemaVersion before full decoding so incompatible future or
        // legacy schema payloads surface `.unsupportedSchemaVersion` cleanly.
        if let envelope = try? decoder.decode(SchemaVersionEnvelope.self, from: data),
           envelope.schemaVersion != StatusSnapshot.currentSchemaVersion {
            throw StatusSnapshotError.unsupportedSchemaVersion(
                found: envelope.schemaVersion,
                expected: StatusSnapshot.currentSchemaVersion
            )
        }

        let snapshot: StatusSnapshot
        do {
            snapshot = try decoder.decode(StatusSnapshot.self, from: data)
        } catch {
            throw StatusSnapshotError.invalidJSON(describeDecodingError(error))
        }

        switch snapshot.validated() {
        case .success(let valid):
            return valid
        case .failure(let error):
            throw error
        }
    }

    /// Convenience wrapper decoding a `StatusSnapshot` from a JSON string.
    static func decodeJSON(
        _ text: String,
        maxBytes: Int = defaultMaxPayloadBytes
    ) throws -> StatusSnapshot {
        try decodeJSON(Data(text.utf8), maxBytes: maxBytes)
    }

    // MARK: - Human-Readable Formatting

    /// Formats an uptime duration in seconds into a compact human-readable string
    /// (e.g. `0s`, `59s`, `1m`, `1h 1m 1s`, `1h 23m 4s`, `1d 1h`).
    static func formatUptime(_ seconds: Int) -> String {
        let clamped = max(0, seconds)
        if clamped == 0 {
            return "0s"
        }

        let days = clamped / 86_400
        let hours = (clamped % 86_400) / 3_600
        let minutes = (clamped % 3_600) / 60
        let remainingSeconds = clamped % 60

        var parts: [String] = []
        if days > 0 { parts.append("\(days)d") }
        if hours > 0 { parts.append("\(hours)h") }
        if minutes > 0 { parts.append("\(minutes)m") }
        if remainingSeconds > 0 { parts.append("\(remainingSeconds)s") }
        return parts.joined(separator: " ")
    }

    /// Replaces a leading `homeDirectory` prefix with `~` only when `path` equals
    /// `homeDirectory` or descends directly beneath it.
    static func abbreviateHome(_ path: String, homeDirectory: String?) -> String {
        guard let rawHome = homeDirectory, !rawHome.isEmpty else {
            return path
        }
        var home = rawHome
        while home.count > 1 && home.hasSuffix("/") {
            home.removeLast()
        }
        guard home != "/" else {
            return path
        }
        if path == home {
            return "~"
        }
        if path.hasPrefix(home + "/") {
            return "~/\(path.dropFirst(home.count + 1))"
        }
        return path
    }

    /// Truncates a filesystem path to at most `maxLength` characters using ASCII
    /// `...`, preserving a leading `~/` when space allows and preferring clean
    /// slash-aligned trailing path components so the leaf directory stays visible.
    static func truncatePath(
        _ path: String,
        maxLength: Int,
        homeDirectory: String? = NSHomeDirectory()
    ) -> String {
        let cleaned = sanitizeCellText(abbreviateHome(path, homeDirectory: homeDirectory))
        guard maxLength > 0 else { return "" }
        guard cleaned.count > maxLength else { return cleaned }
        guard maxLength > 3 else {
            return String(repeating: ".", count: maxLength)
        }

        let ellipsis = "..."
        let keepTildePrefix = cleaned.hasPrefix("~/") && maxLength >= 7
        let prefix = keepTildePrefix ? "~/" + ellipsis : ellipsis
        let tailBudget = maxLength - prefix.count
        let body = keepTildePrefix ? String(cleaned.dropFirst(2)) : cleaned

        let rawTail = String(body.suffix(tailBudget))
        if let slashIndex = rawTail.firstIndex(of: "/"),
           slashIndex < rawTail.index(before: rawTail.endIndex) {
            return prefix + String(rawTail[slashIndex...])
        }

        return prefix + rawTail
    }

    /// Truncates general single-line text to at most `maxLength` characters with
    /// a trailing ASCII `...`.
    static func truncateText(_ text: String, maxLength: Int) -> String {
        let cleaned = sanitizeCellText(text)
        guard maxLength > 0 else { return "" }
        guard cleaned.count > maxLength else { return cleaned }
        guard maxLength > 3 else {
            return String(repeating: ".", count: maxLength)
        }
        return String(cleaned.prefix(maxLength - 3)) + "..."
    }

    /// Strips ANSI CSI/OSC escape sequences and non-printable control characters
    /// while collapsing embedded tabs/newlines into single spaces so untrusted
    /// titles or paths cannot break CLI table alignment or inject escape codes.
    static func sanitizeCellText(_ value: String) -> String {
        enum State {
            case normal
            case escape
            case csi
            case osc
            case oscEscape
        }

        var state: State = .normal
        var result = ""
        result.reserveCapacity(value.count)
        var previousWasSpace = false

        for scalar in value.unicodeScalars {
            let code = scalar.value
            switch state {
            case .normal:
                if code == 0x1B {
                    state = .escape
                } else if scalar == "\n" || scalar == "\r" || scalar == "\t" {
                    if !previousWasSpace {
                        result.append(" ")
                        previousWasSpace = true
                    }
                } else if code < 0x20 || (code >= 0x7F && code <= 0x9F) {
                    continue
                } else {
                    result.unicodeScalars.append(scalar)
                    previousWasSpace = (scalar == " ")
                }
            case .escape:
                if scalar == "[" {
                    state = .csi
                } else if scalar == "]" {
                    state = .osc
                } else {
                    state = .normal
                }
            case .csi:
                if code >= 0x40 && code <= 0x7E {
                    state = .normal
                } else if code < 0x20 || code > 0x7E {
                    state = .normal
                }
            case .osc:
                if code == 0x07 {
                    state = .normal
                } else if code == 0x1B {
                    state = .oscEscape
                }
            case .oscEscape:
                if scalar == "\\" {
                    state = .normal
                } else if code != 0x1B {
                    state = .osc
                }
            }
        }

        return result.trimmingCharacters(in: .whitespaces)
    }

    /// Ordered ASCII state badges for a window row: activity (`*busy` or `idle`)
    /// followed by active `focused`, `pinned`, and `hidden` markers.
    static func stateBadges(for entry: WindowStatusEntry) -> [String] {
        var badges = [entry.isBusy ? "*busy" : "idle"]
        if entry.focused { badges.append("focused") }
        if entry.pinned { badges.append("pinned") }
        if !entry.visible { badges.append("hidden") }
        return badges
    }

    /// Renders a window's state badges as a compact comma-separated string.
    static func formatState(_ entry: WindowStatusEntry) -> String {
        stateBadges(for: entry).joined(separator: ", ")
    }

    /// Renders a compact, aligned ASCII status summary and window table for CLI output.
    static func formatTable(
        _ snapshot: StatusSnapshot,
        options: TableOptions = .init()
    ) -> String {
        let appVersion = sanitizeCellText(snapshot.appVersion)
        let versionLabel = appVersion.isEmpty ? "unknown" : appVersion
        let uptime = formatUptime(snapshot.uptimeSeconds)
        let socketDisplay = sanitizeCellText(
            abbreviateHome(snapshot.socketPath, homeDirectory: options.homeDirectory)
        )
        let themeDisplay = sanitizeCellText(snapshot.activeTheme)
        let hotkeyDisplay: String
        if let rawHotkey = snapshot.hotkey {
            let cleaned = sanitizeCellText(rawHotkey)
            hotkeyDisplay = cleaned.isEmpty ? "disabled" : cleaned
        } else {
            hotkeyDisplay = "disabled"
        }

        let windowsSummary: String
        if snapshot.windows.isEmpty {
            windowsSummary = "0"
        } else {
            windowsSummary =
                "\(snapshot.windows.count) (\(snapshot.visibleWindowCount) visible, \(snapshot.busyWindowCount) busy)"
        }

        var lines: [String] = [
            "Fantasma \(versionLabel) (pid \(snapshot.pid), uptime \(uptime))",
            "Socket:   \(cellOrDash(socketDisplay))",
            "Theme:    \(cellOrDash(themeDisplay))",
            "Hotkey:   \(hotkeyDisplay)",
            "Warnings: \(snapshot.configWarningCount)",
            "Windows:  \(windowsSummary)",
        ]

        guard !snapshot.windows.isEmpty else {
            lines.append("")
            lines.append("No active windows.")
            return lines.joined(separator: "\n")
        }

        let headers = ["ID", "KIND", "STATE", "PROC", "DIR", "FRAME", "TITLE"]
        let rows: [[String]] = snapshot.windows.map { entry in
            let idCell = cellOrDash(sanitizeCellText(entry.id))
            let kindCell = entry.kind.rawValue
            let stateCell = formatState(entry)
            let procCell = cellOrDash(entry.foregroundProcess.map(sanitizeCellText) ?? "")
            let dirCell: String
            if let directory = entry.workingDirectory {
                let truncated = truncatePath(
                    directory,
                    maxLength: options.maxPathLength,
                    homeDirectory: options.homeDirectory
                )
                dirCell = cellOrDash(truncated)
            } else {
                dirCell = "-"
            }
            let frameCell = entry.frame.formatted
            let titleCell = cellOrDash(
                truncateText(entry.title, maxLength: options.maxTitleLength)
            )
            return [idCell, kindCell, stateCell, procCell, dirCell, frameCell, titleCell]
        }

        var widths = headers.map(\.count)
        for row in rows {
            for (index, cell) in row.enumerated() where cell.count > widths[index] {
                widths[index] = cell.count
            }
        }

        lines.append("")
        lines.append(formatTableRow(headers, widths: widths))
        lines.append(widths.map { String(repeating: "-", count: $0) }.joined(separator: "  "))
        for row in rows {
            lines.append(formatTableRow(row, widths: widths))
        }

        return lines.joined(separator: "\n")
    }

    // MARK: - Private Helpers

    private static func formatTableRow(_ cells: [String], widths: [Int]) -> String {
        guard !cells.isEmpty else { return "" }
        let lastIndex = cells.count - 1
        var formatted: [String] = []
        formatted.reserveCapacity(cells.count)
        for (index, cell) in cells.enumerated() {
            if index == lastIndex {
                formatted.append(cell)
            } else {
                let padding = max(0, widths[index] - cell.count)
                formatted.append(cell + String(repeating: " ", count: padding))
            }
        }
        return formatted.joined(separator: "  ")
    }

    private static func cellOrDash(_ value: String) -> String {
        value.isEmpty ? "-" : value
    }

    private static func describeDecodingError(_ error: Error) -> String {
        guard let decodingError = error as? DecodingError else {
            return error.localizedDescription
        }
        switch decodingError {
        case .keyNotFound(let key, _):
            return "Missing required key '\(key.stringValue)'."
        case .typeMismatch(let type, let context):
            let path = codingPathString(context.codingPath)
            return path.isEmpty
                ? "Type mismatch for \(type)."
                : "Type mismatch for '\(path)' (expected \(type))."
        case .valueNotFound(let type, let context):
            let path = codingPathString(context.codingPath)
            return path.isEmpty
                ? "Missing value for \(type)."
                : "Missing value for '\(path)' (expected \(type))."
        case .dataCorrupted(let context):
            return context.debugDescription
        @unknown default:
            return error.localizedDescription
        }
    }

    private static func codingPathString(_ path: [any CodingKey]) -> String {
        path.map { key in
            if let index = key.intValue {
                return "[\(index)]"
            }
            return key.stringValue
        }.joined(separator: ".")
    }
}
