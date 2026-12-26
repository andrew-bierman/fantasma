import AppKit
import XCTest
@testable import Fantasma

@MainActor
final class AppMenusTests: XCTestCase {
    private func items(in menu: NSMenu) -> [NSMenuItem] {
        menu.items.flatMap { [$0] + ($0.submenu.map(items(in:)) ?? []) }
    }

    private func shortcut(_ item: NSMenuItem) -> String {
        "\(item.keyEquivalentModifierMask.rawValue) \(item.keyEquivalent)"
    }

    func testEveryKeyboardShortcutHasAMenuItem() {
        let keys = items(in: AppMenus.main(target: AppDelegate()))
            .filter { $0.keyEquivalentModifierMask == .command }
            .map(\.keyEquivalent)
        var handled = 0
        for character in (UInt8(33)...126).map({ String(UnicodeScalar($0)) }) {
            // Shift+= is the same key as =, and capitals are Caps Lock.
            guard character != "+", character == character.lowercased() else { continue }
            let action = AppDelegate.commandShortcutAction(
                charactersIgnoringModifiers: character, modifierFlags: .command, isFloat: true
            )
            let zoom = FontZoom.Direction.from(charactersIgnoringModifiers: character, modifierFlags: .command)
            guard action != nil || zoom != nil else { continue }
            handled += 1
            XCTAssertTrue(keys.contains(character), "no menu item for Cmd+\(character)")
        }
        XCTAssertEqual(handled, 8)
    }

    func testNoTwoItemsShareAKey() {
        let shortcuts = items(in: AppMenus.main(target: AppDelegate()))
            .filter { !$0.keyEquivalent.isEmpty }
            .map(shortcut)
        XCTAssertEqual(shortcuts.count, Set(shortcuts).count, "\(shortcuts)")
    }

    func testTerminalItemsAreDisabledWithoutATerminal() throws {
        let delegate = AppDelegate()
        let all = items(in: AppMenus.main(target: delegate))
        for title in ["Find", "Bigger", "Smaller", "Actual Size", "Clear", "Previous Prompt", "Next Prompt"] {
            let item = try XCTUnwrap(all.first { $0.title == title }, title)
            XCTAssertFalse(delegate.validateMenuItem(item), title)
        }
        let settings = try XCTUnwrap(all.first { $0.title == "Settings…" })
        XCTAssertTrue(delegate.validateMenuItem(settings))
    }
}
