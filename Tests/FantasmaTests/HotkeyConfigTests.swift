import XCTest
import Carbon.HIToolbox
@testable import Fantasma

final class HotkeyConfigTests: XCTestCase {
    private func parse(_ raw: String) -> HotkeyParseResult {
        HotkeyParser.parse(raw)
    }

    private func changed(_ previous: String, _ current: String) -> Bool {
        HotkeyParser.changed(previous: previous, current: current)
    }

    func testChangedIsFalseWhenBindingUnchanged() {
        XCTAssertFalse(changed("cmd+grave", "cmd+grave"))
        XCTAssertFalse(changed("", ""))
    }

    func testChangedIsTrueWhenBindingChanges() {
        XCTAssertTrue(changed("", "cmd+grave"))
        XCTAssertTrue(changed("cmd+grave", ""))
        XCTAssertTrue(changed("cmd+grave", "ctrl+space"))
    }

    func testRollbackBindingForPreviousRaw() {
        // A previous usable combo can be re-registered on rollback; empty
        // and invalid previous bindings have nothing to roll back to.
        XCTAssertNotNil(HotkeyParser.rollbackBinding(for: "cmd+grave"))
        XCTAssertNil(HotkeyParser.rollbackBinding(for: ""))
        XCTAssertNil(HotkeyParser.rollbackBinding(for: "bogus+keys"))
        XCTAssertNil(HotkeyParser.rollbackBinding(for: "cmd++grave"))
    }

    func testEmptyAndWhitespaceAreDisabled() {
        XCTAssertEqual(parse(""), .disabled)
        XCTAssertEqual(parse("   "), .disabled)
    }

    func testCmdGraveParses() {
        XCTAssertEqual(
            parse("cmd+grave"),
            .hotkey(HotkeyBinding(modifiers: UInt32(cmdKey), keyCode: UInt32(kVK_ANSI_Grave)))
        )
    }

    func testCtrlShiftSpaceParses() {
        XCTAssertEqual(
            parse("ctrl+shift+space"),
            .hotkey(HotkeyBinding(
                modifiers: UInt32(controlKey | shiftKey),
                keyCode: UInt32(kVK_Space)
            ))
        )
    }

    func testAltOptOptionAreAliases() {
        XCTAssertEqual(parse("alt+e"), parse("opt+e"))
        XCTAssertEqual(parse("alt+e"), parse("option+e"))
        XCTAssertEqual(parse("alt+e"), parse("ALT+E"))
        XCTAssertEqual(
            parse("alt+e"),
            .hotkey(HotkeyBinding(modifiers: UInt32(optionKey), keyCode: UInt32(kVK_ANSI_E)))
        )
    }

    func testNamedKeysParse() {
        let expected: [String: Int] = [
            "grave": kVK_ANSI_Grave,
            "escape": kVK_Escape,
            "tab": kVK_Tab,
            "space": kVK_Space,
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
            "return": kVK_Return,
            "delete": kVK_Delete,
            "forwarddelete": kVK_ForwardDelete,
            "up": kVK_UpArrow,
            "down": kVK_DownArrow,
            "left": kVK_LeftArrow,
            "right": kVK_RightArrow,
            "home": kVK_Home,
            "end": kVK_End,
            "pageup": kVK_PageUp,
            "pagedown": kVK_PageDown,
        ]
        for (name, code) in expected {
            XCTAssertEqual(
                parse("cmd+\(name)"),
                .hotkey(HotkeyBinding(modifiers: UInt32(cmdKey), keyCode: UInt32(code))),
                name
            )
        }
    }

    func testFunctionKeysParseWithAndWithoutModifiers() {
        let expected: [String: Int] = [
            "f1": kVK_F1, "f2": kVK_F2, "f3": kVK_F3, "f4": kVK_F4, "f5": kVK_F5,
            "f6": kVK_F6, "f7": kVK_F7, "f8": kVK_F8, "f9": kVK_F9, "f10": kVK_F10,
            "f11": kVK_F11, "f12": kVK_F12, "f13": kVK_F13, "f14": kVK_F14, "f15": kVK_F15,
            "f16": kVK_F16, "f17": kVK_F17, "f18": kVK_F18, "f19": kVK_F19, "f20": kVK_F20,
        ]
        for (name, code) in expected {
            XCTAssertEqual(
                parse(name),
                .hotkey(HotkeyBinding(modifiers: 0, keyCode: UInt32(code))),
                name
            )
            XCTAssertEqual(
                parse("cmd+shift+\(name)"),
                .hotkey(HotkeyBinding(modifiers: UInt32(cmdKey | shiftKey), keyCode: UInt32(code))),
                name
            )
        }
        XCTAssertEqual(parse(" F12 "), parse("f12"))
        for raw in ["f0", "f21", "cmd+f21", "f01", "+f12", "f12+"] {
            XCTAssertEqual(parse(raw), .invalid(raw))
        }
    }

    func testAliasesMatchTheirCanonicalNames() {
        let aliases = [
            "esc": "escape",
            "backtick": "grave",
            "backquote": "grave",
            "enter": "return",
            "backspace": "delete",
        ]
        for (alias, name) in aliases {
            // Two unknown names carry different raw values, so equality
            // also proves that both parse.
            XCTAssertEqual(parse("cmd+\(alias)"), parse("cmd+\(name)"), alias)
        }
        XCTAssertEqual(parse("super+grave"), parse("cmd+grave"))
        XCTAssertEqual(parse("super+cmd+grave"), .invalid("super+cmd+grave"))
    }

    func testLettersAndDigitsParse() {
        // Full a–z / 0–9 coverage: ANSI virtual key codes follow the
        // physical layout (not ASCII order), so every entry is asserted
        // against its own kVK constant.
        let expected: [String: Int] = [
            "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D,
            "e": kVK_ANSI_E, "f": kVK_ANSI_F, "g": kVK_ANSI_G, "h": kVK_ANSI_H,
            "i": kVK_ANSI_I, "j": kVK_ANSI_J, "k": kVK_ANSI_K, "l": kVK_ANSI_L,
            "m": kVK_ANSI_M, "n": kVK_ANSI_N, "o": kVK_ANSI_O, "p": kVK_ANSI_P,
            "q": kVK_ANSI_Q, "r": kVK_ANSI_R, "s": kVK_ANSI_S, "t": kVK_ANSI_T,
            "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X,
            "y": kVK_ANSI_Y, "z": kVK_ANSI_Z,
            "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3,
            "4": kVK_ANSI_4, "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7,
            "8": kVK_ANSI_8, "9": kVK_ANSI_9,
        ]
        for (key, code) in expected {
            XCTAssertEqual(
                parse("shift+\(key)"),
                .hotkey(HotkeyBinding(modifiers: UInt32(shiftKey), keyCode: UInt32(code))),
                key
            )
        }
    }

    func testInvalidInputCarriesRawValue() {
        XCTAssertEqual(parse("hyper+e"), .invalid("hyper+e"))
        XCTAssertEqual(parse("cmd+f21"), .invalid("cmd+f21"))
        XCTAssertEqual(parse("cmd+e+more"), .invalid("cmd+e+more"))
    }

    func testDuplicateAndEdgePlusDelimitersAreInvalid() {
        XCTAssertEqual(parse("cmd++grave"), .invalid("cmd++grave"))
        XCTAssertEqual(parse("+cmd+grave"), .invalid("+cmd+grave"))
        XCTAssertEqual(parse("cmd+grave+"), .invalid("cmd+grave+"))
        XCTAssertEqual(parse("cmd+shift++space"), .invalid("cmd+shift++space"))
        XCTAssertEqual(parse("+"), .invalid("+"))
        XCTAssertEqual(parse("++"), .invalid("++"))
    }

    func testBareKeyWithoutModifierIsInvalid() {
        // A modifierless global key would swallow that keystroke in
        // every app. Only function keys may stand alone.
        for raw in ["e", "a", "1", "return", "escape", "space", "grave", "up", "pagedown", "backslash", "f"] {
            XCTAssertEqual(parse(raw), .invalid(raw))
        }
        XCTAssertEqual(parse("cmd+"), .invalid("cmd+"))
    }

    func testSurroundingNewlinesTrimAndEmbeddedNewlinesAreInvalid() {
        XCTAssertEqual(parse("\n\t \r\n"), .disabled)
        XCTAssertEqual(
            parse("  cmd+grave\r\n"),
            .hotkey(HotkeyBinding(modifiers: UInt32(cmdKey), keyCode: UInt32(kVK_ANSI_Grave)))
        )
        XCTAssertEqual(parse("cmd+\ngrave"), .invalid("cmd+\ngrave"))
        XCTAssertEqual(
            parse("cmd+grave\nmenu_bar_icon = false"),
            .invalid("cmd+grave\nmenu_bar_icon = false")
        )
    }

    func testSpacesAroundPlusAreIgnored() {
        XCTAssertEqual(
            parse("cmd + grave"),
            .hotkey(HotkeyBinding(modifiers: UInt32(cmdKey), keyCode: UInt32(kVK_ANSI_Grave)))
        )
        XCTAssertEqual(parse("Ctrl +\tShift+ Space"), parse("ctrl+shift+space"))

        // Blank tokens, spaces inside a token and duplicates stay invalid.
        for raw in ["cmd + + grave", "cmd +", "+ grave", "cmd grave", "c md + grave", "cmd + command + grave", "cmd + shift"] {
            XCTAssertEqual(parse(raw), .invalid(raw))
        }
    }

    func testDuplicateModifiersAreInvalid() {
        XCTAssertEqual(parse("cmd+cmd+grave"), .invalid("cmd+cmd+grave"))
        XCTAssertEqual(parse("cmd+command+grave"), .invalid("cmd+command+grave"))
        XCTAssertEqual(parse("alt+opt+e"), .invalid("alt+opt+e"))
        XCTAssertEqual(parse("opt+option+e"), .invalid("opt+option+e"))
        XCTAssertEqual(parse("ctrl+control+space"), .invalid("ctrl+control+space"))
        XCTAssertEqual(parse("shift+SHIFT+a"), .invalid("shift+SHIFT+a"))
    }

    func testConfigDefaultIsDisabled() {
        XCTAssertEqual(FantasmaConfig().hotkey, "")
    }

    func testConfigLoadsHotkeyValueAndValidatesDiagnostics() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("fantasma-hotkey-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appendingPathComponent("fantasma.conf").path
        let missingGhostty = dir.appendingPathComponent("missing-ghostty.conf").path

        try "hotkey = ctrl+grave".write(toFile: path, atomically: true, encoding: .utf8)
        let valid = FantasmaConfigLoader.loadWithDiagnostics(path: path, ghosttyPath: missingGhostty)
        XCTAssertEqual(valid.config.hotkey, "ctrl+grave")
        XCTAssertTrue(valid.diagnostics.isEmpty)

        for hotkey in ["f12", "ctrl+backslash", "cmd+shift+return"] {
            try "hotkey = \(hotkey)".write(toFile: path, atomically: true, encoding: .utf8)
            let loaded = FantasmaConfigLoader.loadWithDiagnostics(path: path, ghosttyPath: missingGhostty)
            XCTAssertEqual(loaded.config.hotkey, hotkey)
            XCTAssertTrue(loaded.diagnostics.isEmpty, hotkey)
        }

        // Invalid values emit a diagnostic and fall back to disabled.
        try "hotkey = hyper+q".write(toFile: path, atomically: true, encoding: .utf8)
        let invalid = FantasmaConfigLoader.loadWithDiagnostics(path: path, ghosttyPath: missingGhostty)
        XCTAssertEqual(invalid.config.hotkey, "")
        XCTAssertEqual(HotkeyParser.parse(invalid.config.hotkey), .disabled)
        XCTAssertEqual(invalid.diagnostics.count, 1)
        XCTAssertEqual(invalid.diagnostics.first?.kind, .invalidValue)
        XCTAssertEqual(invalid.diagnostics.first?.key, "hotkey")
    }
}
