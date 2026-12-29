import Carbon.HIToolbox
import Foundation

/// A parsed global hotkey: a Carbon virtual key code plus modifier flags,
/// the shape `RegisterEventHotKey` consumes.
struct HotkeyBinding: Equatable {
    let modifiers: UInt32
    let keyCode: UInt32
}

/// Result of parsing the `hotkey` config value.
enum HotkeyParseResult: Equatable {
    /// Empty or unset: the hotkey feature is off (the default).
    case disabled
    /// A usable binding.
    case hotkey(HotkeyBinding)
    /// Unparseable input; the raw value is carried so the caller can warn.
    case invalid(String)
}

/// Pure parser turning "cmd+grave"-style strings into Carbon key codes.
/// No I/O and no side effects, so it is directly unit-testable.
enum HotkeyParser {
    /// "cmd+grave", "ctrl+shift+space", "f12" → binding. Tokens are
    /// case-insensitive and may have spaces around `+` ("cmd + grave");
    /// modifiers are OR'd. Only a function key may stand alone: any other
    /// modifierless global key would swallow that keystroke in every app.
    /// Anything unrecognized yields `.invalid`.
    static func parse(_ raw: String) -> HotkeyParseResult {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .disabled }
        guard !trimmed.contains(where: \.isNewline) else { return .invalid(trimmed) }
        var modifiers: UInt32 = 0
        var tokens = trimmed.lowercased()
            .split(separator: "+", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard let keyToken = tokens.popLast(), !keyToken.isEmpty else {
            return .invalid(trimmed)
        }
        for token in tokens {
            guard let flag = modifier(token), modifiers & flag == 0 else {
                return .invalid(trimmed)
            }
            modifiers |= flag
        }
        guard let keyCode = keyCode(for: keyToken),
              modifiers != 0 || functionKeyCodes[keyToken] != nil
        else {
            return .invalid(trimmed)
        }
        return .hotkey(HotkeyBinding(modifiers: modifiers, keyCode: keyCode))
    }

    private static func modifier(_ token: String) -> UInt32? {
        switch token {
        case "cmd", "command", "super": return UInt32(cmdKey)
        case "ctrl", "control": return UInt32(controlKey)
        case "alt", "opt", "option": return UInt32(optionKey)
        case "shift": return UInt32(shiftKey)
        default: return nil
        }
    }

    // ANSI virtual key codes follow the physical keyboard layout, not
    // ASCII order (e=0x0E, z=0x06, digits are scattered) — every key maps
    // through an explicit kVK constant.
    private static let keyCodes: [String: Int] = [
        "a": kVK_ANSI_A,
        "b": kVK_ANSI_B,
        "c": kVK_ANSI_C,
        "d": kVK_ANSI_D,
        "e": kVK_ANSI_E,
        "f": kVK_ANSI_F,
        "g": kVK_ANSI_G,
        "h": kVK_ANSI_H,
        "i": kVK_ANSI_I,
        "j": kVK_ANSI_J,
        "k": kVK_ANSI_K,
        "l": kVK_ANSI_L,
        "m": kVK_ANSI_M,
        "n": kVK_ANSI_N,
        "o": kVK_ANSI_O,
        "p": kVK_ANSI_P,
        "q": kVK_ANSI_Q,
        "r": kVK_ANSI_R,
        "s": kVK_ANSI_S,
        "t": kVK_ANSI_T,
        "u": kVK_ANSI_U,
        "v": kVK_ANSI_V,
        "w": kVK_ANSI_W,
        "x": kVK_ANSI_X,
        "y": kVK_ANSI_Y,
        "z": kVK_ANSI_Z,
        "0": kVK_ANSI_0,
        "1": kVK_ANSI_1,
        "2": kVK_ANSI_2,
        "3": kVK_ANSI_3,
        "4": kVK_ANSI_4,
        "5": kVK_ANSI_5,
        "6": kVK_ANSI_6,
        "7": kVK_ANSI_7,
        "8": kVK_ANSI_8,
        "9": kVK_ANSI_9,
        "grave": kVK_ANSI_Grave,
        "backtick": kVK_ANSI_Grave,
        "backquote": kVK_ANSI_Grave,
        "escape": kVK_Escape,
        "esc": kVK_Escape,
        "tab": kVK_Tab,
        "space": kVK_Space,
        "return": kVK_Return,
        "enter": kVK_Return,
        "delete": kVK_Delete,
        "backspace": kVK_Delete,
        "forwarddelete": kVK_ForwardDelete,
        "up": kVK_UpArrow,
        "down": kVK_DownArrow,
        "left": kVK_LeftArrow,
        "right": kVK_RightArrow,
        "home": kVK_Home,
        "end": kVK_End,
        "pageup": kVK_PageUp,
        "pagedown": kVK_PageDown,
        "minus": kVK_ANSI_Minus,
        "equal": kVK_ANSI_Equal,
        "comma": kVK_ANSI_Comma,
        "period": kVK_ANSI_Period,
        "slash": kVK_ANSI_Slash,
        "backslash": kVK_ANSI_Backslash,
        "semicolon": kVK_ANSI_Semicolon,
        "quote": kVK_ANSI_Quote,
        "leftbracket": kVK_ANSI_LeftBracket,
        "rightbracket": kVK_ANSI_RightBracket,
    ]

    /// Kept apart from `keyCodes` because these need no modifier.
    private static let functionKeyCodes: [String: Int] = [
        "f1": kVK_F1,
        "f2": kVK_F2,
        "f3": kVK_F3,
        "f4": kVK_F4,
        "f5": kVK_F5,
        "f6": kVK_F6,
        "f7": kVK_F7,
        "f8": kVK_F8,
        "f9": kVK_F9,
        "f10": kVK_F10,
        "f11": kVK_F11,
        "f12": kVK_F12,
        "f13": kVK_F13,
        "f14": kVK_F14,
        "f15": kVK_F15,
        "f16": kVK_F16,
        "f17": kVK_F17,
        "f18": kVK_F18,
        "f19": kVK_F19,
        "f20": kVK_F20,
    ]

    private static func keyCode(for token: String) -> UInt32? {
        (keyCodes[token] ?? functionKeyCodes[token]).map { UInt32($0) }
    }

    /// Whether a config reload must rebind the global hotkey. Compares the
    /// raw config strings: parse-equivalent variants (whitespace, case)
    /// still differ, so a whitespace-only edit rebinds conservatively.
    static func changed(previous: String, current: String) -> Bool {
        previous != current
    }

    /// The previous binding, when it was a usable combo — the rollback
    /// target for the reload path's register-failure case. Nil for empty
    /// (feature was off) and invalid (nothing was ever registered) values.
    static func rollbackBinding(for raw: String) -> HotkeyBinding? {
        if case .hotkey(let binding) = parse(raw) {
            return binding
        }
        return nil
    }
}
