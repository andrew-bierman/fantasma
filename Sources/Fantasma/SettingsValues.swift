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
    var notifyAfter: String
    /// While the pair is off, a side that matches `theme` follows it, so turning
    /// the pair on starts from the theme just picked.
    var theme: String {
        didSet {
            guard !usesThemePair else { return }
            if themeLight == oldValue { themeLight = theme }
            if themeDark == oldValue { themeDark = theme }
        }
    }
    /// A side the config leaves out starts as `theme`.
    var themeLight: String
    var themeDark: String
    var usesThemePair: Bool
    var fontSize: String
    /// Empty means the engine's own font.
    var fontFamily: String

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
        notifyAfter = String(config.notifyAfter)
        theme = config.theme
        themeLight = config.themeLight ?? config.theme
        themeDark = config.themeDark ?? config.theme
        usesThemePair = config.themeLight != nil || config.themeDark != nil
        fontSize = String(config.fontSize)
        fontFamily = config.fontFamily ?? ""
    }

    func changes(from original: Self) throws -> [String: String] {
        let sanitizedHotkey = Self.sanitize(hotkey)
        let sanitizedOriginalHotkey = Self.sanitize(original.hotkey)
        if sanitizedHotkey != sanitizedOriginalHotkey, case .invalid = HotkeyParser.parse(sanitizedHotkey) {
            throw ValidationError("Enter a shortcut such as cmd+grave, or leave it blank.")
        }
        if x != original.x || y != original.y {
            try Self.validateNumber(x, label: "Left offset")
            try Self.validateNumber(y, label: "Top offset")
            guard Self.sanitize(x).isEmpty == Self.sanitize(y).isEmpty else {
                throw ValidationError("Enter both offsets or leave both blank.")
            }
        }
        if width != original.width {
            try Self.validateNumber(
                width,
                label: "Width",
                minimum: FantasmaConfigLoader.minimumFloatWidth
            )
        }
        if height != original.height {
            try Self.validateNumber(
                height,
                label: "Height",
                minimum: FantasmaConfigLoader.minimumFloatHeight
            )
        }

        if notifyAfter != original.notifyAfter {
            try Self.validateNumber(notifyAfter, label: "Notify after", minimum: 0)
        }
        if fontSize != original.fontSize {
            try Self.validateNumber(fontSize, label: "Font size", minimum: 1)
        }

        var result: [String: String] = [:]
        for (key, new, old) in [
            ("menu_bar_icon", String(menuBarIcon), String(original.menuBarIcon)),
            ("clear_on_open", String(!keepShell), String(!original.keepShell)),
            ("remember_frame", String(rememberFrame), String(original.rememberFrame)),
            ("hotkey", hotkey, original.hotkey),
            ("float_width", width, original.width),
            ("float_height", height, original.height),
            ("float_x", x, original.x),
            ("float_y", y, original.y),
            ("command", command, original.command),
            ("notify_after", notifyAfter, original.notifyAfter),
            ("theme", theme, original.theme),
            ("theme_light", usesThemePair ? themeLight : "", original.usesThemePair ? original.themeLight : ""),
            ("theme_dark", usesThemePair ? themeDark : "", original.usesThemePair ? original.themeDark : ""),
            ("font_size", fontSize, original.fontSize),
            ("font_family", fontFamily, original.fontFamily),
        ] {
            let sanitizedNew = Self.sanitize(new)
            let sanitizedOld = Self.sanitize(old)
            if sanitizedNew != sanitizedOld {
                result[key] = sanitizedNew
            }
        }
        return result
    }

    private static func sanitize(_ value: String) -> String {
        FantasmaConfigLoader.sanitizeSettingValue(value)
    }

    private static func validateNumber(_ raw: String, label: String, minimum: Int? = nil) throws {
        let value = sanitize(raw)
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
