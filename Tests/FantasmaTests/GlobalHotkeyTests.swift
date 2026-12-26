import XCTest
@testable import Fantasma

@MainActor
final class GlobalHotkeyTests: XCTestCase {
    func testAnInvalidShortcutKeepsThePreviousOne() {
        let result = GlobalHotkey {}.rebind(from: "cmd+grave", to: "cmd+f13")
        XCTAssertEqual(result.active, "cmd+grave")
        XCTAssertEqual(result.failure, "The hotkey \"cmd+f13\" is invalid.")
    }

    func testTurningTheShortcutOffIsNotAFailure() {
        let result = GlobalHotkey {}.rebind(from: "cmd+grave", to: "")
        XCTAssertEqual(result.active, "")
        XCTAssertNil(result.failure)
    }
}
