import AppKit
import XCTest
@testable import Fantasma

final class FontZoomTests: XCTestCase {
    func testZoomKeyCharactersMapToDirections() {
        XCTAssertEqual(FontZoom.Direction(matching: "="), .increase)
        XCTAssertEqual(FontZoom.Direction(matching: "+"), .increase)
        XCTAssertEqual(FontZoom.Direction(matching: "-"), .decrease)
        XCTAssertEqual(FontZoom.Direction(matching: "0"), .reset)
    }

    func testOtherKeysDoNotMap() {
        XCTAssertNil(FontZoom.Direction(matching: "w"))
        XCTAssertNil(FontZoom.Direction(matching: "q"))
        XCTAssertNil(FontZoom.Direction(matching: "_"))
        XCTAssertNil(FontZoom.Direction(matching: ""))
        XCTAssertNil(FontZoom.Direction(matching: nil))
    }

    func testKeyEventHelperSupportsCmdPlusAndKeypadVariants() {
        // Plain Cmd shortcuts
        XCTAssertEqual(
            FontZoom.Direction.from(charactersIgnoringModifiers: "=", modifierFlags: .command),
            .increase
        )
        XCTAssertEqual(
            FontZoom.Direction.from(charactersIgnoringModifiers: "-", modifierFlags: .command),
            .decrease
        )
        XCTAssertEqual(
            FontZoom.Direction.from(charactersIgnoringModifiers: "0", modifierFlags: .command),
            .reset
        )

        // Cmd+ on US keyboards carries .shift
        XCTAssertEqual(
            FontZoom.Direction.from(charactersIgnoringModifiers: "+", modifierFlags: [.command, .shift]),
            .increase
        )
        XCTAssertEqual(
            FontZoom.Direction.from(charactersIgnoringModifiers: "=", modifierFlags: [.command, .shift]),
            .increase
        )

        // Numeric keypad variants carry .numericPad
        XCTAssertEqual(
            FontZoom.Direction.from(charactersIgnoringModifiers: "+", modifierFlags: [.command, .numericPad]),
            .increase
        )
        XCTAssertEqual(
            FontZoom.Direction.from(charactersIgnoringModifiers: "=", modifierFlags: [.command, .numericPad]),
            .increase
        )
        XCTAssertEqual(
            FontZoom.Direction.from(charactersIgnoringModifiers: "-", modifierFlags: [.command, .numericPad]),
            .decrease
        )
        XCTAssertEqual(
            FontZoom.Direction.from(charactersIgnoringModifiers: "0", modifierFlags: [.command, .numericPad]),
            .reset
        )

        // Ignored non-semantic flags (.function, .capsLock) do not break zoom
        XCTAssertEqual(
            FontZoom.Direction.from(charactersIgnoringModifiers: "=", modifierFlags: [.command, .function, .capsLock]),
            .increase
        )
    }

    func testKeyEventHelperRejectsExtraModifiersAndNonZoomShiftedKeys() {
        // Missing Cmd
        XCTAssertNil(FontZoom.Direction.from(charactersIgnoringModifiers: "=", modifierFlags: []))
        XCTAssertNil(FontZoom.Direction.from(charactersIgnoringModifiers: "+", modifierFlags: .shift))

        // Option or Control held alongside Cmd
        XCTAssertNil(FontZoom.Direction.from(charactersIgnoringModifiers: "=", modifierFlags: [.command, .option]))
        XCTAssertNil(FontZoom.Direction.from(charactersIgnoringModifiers: "=", modifierFlags: [.command, .control]))
        XCTAssertNil(FontZoom.Direction.from(charactersIgnoringModifiers: "+", modifierFlags: [.command, .shift, .option]))
        XCTAssertNil(FontZoom.Direction.from(charactersIgnoringModifiers: "-", modifierFlags: [.command, .option]))
        XCTAssertNil(FontZoom.Direction.from(charactersIgnoringModifiers: "0", modifierFlags: [.command, .control]))

        // Shift combined with non-increase keys (including keypad) or app shortcuts
        XCTAssertNil(FontZoom.Direction.from(charactersIgnoringModifiers: "-", modifierFlags: [.command, .shift, .numericPad]))
        XCTAssertNil(FontZoom.Direction.from(charactersIgnoringModifiers: "0", modifierFlags: [.command, .shift, .numericPad]))
        XCTAssertNil(FontZoom.Direction.from(charactersIgnoringModifiers: "_", modifierFlags: [.command, .shift]))
        XCTAssertNil(FontZoom.Direction.from(charactersIgnoringModifiers: "F", modifierFlags: [.command, .shift]))
        XCTAssertNil(FontZoom.Direction.from(charactersIgnoringModifiers: "W", modifierFlags: [.command, .shift]))
    }

    @MainActor
    func testIncreaseDecreaseAndResetTrackStep() {
        let zoom = FontZoom(defaultFontSize: 13)
        var actions: [String] = []
        let dispatch: (String) -> Bool = { action in
            actions.append(action)
            return true
        }

        XCTAssertEqual(zoom.step, 0)
        zoom.apply(.increase, performAction: dispatch)
        zoom.apply(.increase, performAction: dispatch)
        XCTAssertEqual(zoom.step, 2)

        zoom.apply(.decrease, performAction: dispatch)
        XCTAssertEqual(zoom.step, 1)

        zoom.apply(.reset, performAction: dispatch)
        XCTAssertEqual(zoom.step, 0)
        XCTAssertEqual(actions, [
            "increase_font_size:1",
            "increase_font_size:1",
            "decrease_font_size:1",
            "reset_font_size",
        ])
    }

    @MainActor
    func testClampsAtMinAndMaxFontSize() {
        let small = FontZoom(defaultFontSize: 5)
        var smallActions: [String] = []
        small.apply(.decrease, performAction: { smallActions.append($0); return true })
        small.apply(.decrease, performAction: { smallActions.append($0); return true })
        XCTAssertEqual(small.step, -1)
        XCTAssertEqual(smallActions, ["decrease_font_size:1"])

        let large = FontZoom(defaultFontSize: 63)
        var largeActions: [String] = []
        large.apply(.increase, performAction: { largeActions.append($0); return true })
        large.apply(.increase, performAction: { largeActions.append($0); return true })
        XCTAssertEqual(large.step, 1)
        XCTAssertEqual(largeActions, ["increase_font_size:1"])
    }

    @MainActor
    func testFailedBindingActionDoesNotDriftStep() {
        let zoom = FontZoom(defaultFontSize: 13)
        zoom.apply(.increase, performAction: { _ in false })
        XCTAssertEqual(zoom.step, 0)
        zoom.apply(.decrease, performAction: { _ in false })
        XCTAssertEqual(zoom.step, 0)

        zoom.apply(.increase, performAction: { _ in true })
        XCTAssertEqual(zoom.step, 1)
        zoom.apply(.reset, performAction: { _ in false })
        XCTAssertEqual(zoom.step, 1)
    }
}
