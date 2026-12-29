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
                characters: character, modifierFlags: .command
            )
            let zoom = FontZoom.Direction.from(characters: character, modifierFlags: .command)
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

    func testBothMenusShowAndChangeThePin() throws {
        let delegate = AppDelegate()
        for menu in [AppMenus.main(target: delegate), AppMenus.status(target: delegate)] {
            let item = try XCTUnwrap(items(in: menu).first { $0.title == "Keep Float Visible" })
            XCTAssertTrue(item.target === delegate)
            XCTAssertEqual(item.action, #selector(AppDelegate.togglePinFromMenu(_:)))

            for pinned in [false, true, false] {
                delegate.setFloatPinned(pinned)
                XCTAssertTrue(delegate.validateMenuItem(item))
                XCTAssertEqual(item.state, pinned ? .on : .off)
            }
        }
    }

    func testPinShortcutIsShownOnceAndMatchesTheHandledKey() throws {
        let delegate = AppDelegate()
        let pinItems = items(in: AppMenus.main(target: delegate)).filter {
            AppDelegate.isTogglePinShortcut(
                characters: $0.keyEquivalent, modifierFlags: $0.keyEquivalentModifierMask
            )
        }
        XCTAssertEqual(pinItems.map(\.title), ["Keep Float Visible"])

        let statusItem = try XCTUnwrap(
            items(in: AppMenus.status(target: delegate)).first { $0.title == "Keep Float Visible" }
        )
        XCTAssertEqual(statusItem.keyEquivalent, "")
    }
}
