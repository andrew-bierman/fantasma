import Foundation

struct SettingsValues: Equatable {
    var menuBarIcon: Bool
    var keepShell: Bool
    var rememberFrame: Bool
    var hotkey: String
    var width: String
    var height: String
    var x: String
    var y: String
    var command: String

    init(_ config: FantasmaConfig) {
        menuBarIcon = config.menuBarIcon
        keepShell = !config.clearOnOpen
        rememberFrame = config.rememberFrame
        hotkey = config.hotkey
        width = config.floatWidth.map(String.init) ?? ""
        height = config.floatHeight.map(String.init) ?? ""
        x = config.floatX.map(String.init) ?? ""
        y = config.floatY.map(String.init) ?? ""
        command = config.command ?? ""
    }

    func changes(from original: Self) throws -> [String: String] {
        if hotkey != original.hotkey, case .invalid = HotkeyParser.parse(hotkey) {
            throw ValidationError("Enter a shortcut such as cmd+grave, or leave it blank.")
        }
        if x != original.x || y != original.y {
            try Self.validateNumber(x, label: "Left offset")
            try Self.validateNumber(y, label: "Top offset")
            guard Self.trim(x).isEmpty == Self.trim(y).isEmpty else {
                throw ValidationError("Enter both offsets or leave both blank.")
            }
        }
        if width != original.width {
            try Self.validateNumber(width, label: "Width", minimum: 200)
        }
        if height != original.height {
            try Self.validateNumber(height, label: "Height", minimum: 150)
        }

        var result: [String: String] = [:]
        for (key, new, old) in [
            ("menu-bar-icon", String(menuBarIcon), String(original.menuBarIcon)),
            ("clear-on-open", String(!keepShell), String(!original.keepShell)),
            ("remember-frame", String(rememberFrame), String(original.rememberFrame)),
            ("hotkey", hotkey, original.hotkey),
            ("float-width", width, original.width),
            ("float-height", height, original.height),
            ("float-x", x, original.x),
            ("float-y", y, original.y),
            ("command", command, original.command),
        ] where Self.trim(new) != Self.trim(old) {
            result[key] = Self.trim(new)
        }
        return result
    }

    private static func trim(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func validateNumber(_ raw: String, label: String, minimum: Int? = nil) throws {
        let value = trim(raw)
        guard !value.isEmpty else { return }
        guard let number = Int(value), number >= (minimum ?? Int.min) else {
            if let minimum {
                throw ValidationError("\(label) must be a whole number of at least \(minimum).")
            }
            throw ValidationError("\(label) must be a whole number.")
        }
    }

    private struct ValidationError: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }
}
