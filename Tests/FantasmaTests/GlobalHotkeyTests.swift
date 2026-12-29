import XCTest
@testable import Fantasma

@MainActor
final class GlobalHotkeyTests: XCTestCase {
    func testAnInvalidShortcutKeepsThePreviousOne() {
        let result = GlobalHotkey {}.rebind(from: "cmd+grave", to: "cmd+f21")
        XCTAssertEqual(result.active, "cmd+grave")
        XCTAssertEqual(result.failure, "The hotkey \"cmd+f21\" is invalid.")
    }

    func testTurningTheShortcutOffIsNotAFailure() {
        let result = GlobalHotkey {}.rebind(from: "cmd+grave", to: "")
        XCTAssertEqual(result.active, "")
        XCTAssertNil(result.failure)
    }
}
