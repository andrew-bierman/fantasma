import AppKit
import XCTest
@testable import Fantasma

final class FindBarTests: XCTestCase {
    func testSearchActionPrefixesNeedle() {
        XCTAssertEqual(FindBarController.Action.search(needle: "error"), "search:error")
    }

    func testSearchActionKeepsNeedleVerbatim() {
        // The engine splits an action at the first colon only: spaces,
        // further colons and unicode reach the needle untouched.
        XCTAssertEqual(FindBarController.Action.search(needle: "a:b c:d"), "search:a:b c:d")
        XCTAssertEqual(FindBarController.Action.search(needle: "foo bar"), "search:foo bar")
        XCTAssertEqual(FindBarController.Action.search(needle: "∃x"), "search:∃x")
    }

    func testEmptyNeedleIsTheEngineCancelPath() {
        // Zero-length needle stops the engine's search thread.
        XCTAssertEqual(FindBarController.Action.search(needle: ""), "search:")
    }

    func testNavigateActions() {
        XCTAssertEqual(FindBarController.Action.navigate(.next), "navigate_search:next")
        XCTAssertEqual(FindBarController.Action.navigate(.previous), "navigate_search:previous")
    }

    func testDirectionRawValuesAreEngineParameters() {
        // The raw values are the engine's `NavigateSearch` enum cases.
        XCTAssertEqual(FindBarController.Direction.next.rawValue, "next")
        XCTAssertEqual(FindBarController.Direction.previous.rawValue, "previous")
    }

    func testEndSearchAction() {
        XCTAssertEqual(FindBarController.Action.endSearch, "end_search")
    }

    // MARK: - Headless FindBarController behavior

    @MainActor
    func testOpenToggleRefocusAndCloseLifecycle() {
        _ = NSApplication.shared
        var actions: [String] = []
        var focusCount = 0
        let controller = FindBarController(
            performAction: { actions.append($0) },
            focusTerminal: { focusCount += 1 }
        )

        let window = OverlayWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 360),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        defer {
            window.orderOut(nil)
            window.close()
        }
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 560, height: 360))
        window.contentView = host
        controller.attach(to: host)
        host.layoutSubtreeIfNeeded()

        XCTAssertFalse(controller.isShown)
        XCTAssertTrue(controller.panel.isHidden)

        // Closing when already closed is a no-op.
        controller.close()
        XCTAssertTrue(actions.isEmpty)
        XCTAssertEqual(focusCount, 0)

        // Toggle opens the bar and focuses its text field.
        controller.toggle()
        XCTAssertTrue(controller.isShown)
        XCTAssertFalse(controller.panel.isHidden)
        XCTAssertNotNil(controller.field.currentEditor())

        // Opening again while already shown is a no-op.
        controller.open()
        XCTAssertTrue(controller.isShown)

        // Moving focus elsewhere and toggling again refocuses the field without closing.
        controller.field.stringValue = "needle"
        window.makeFirstResponder(window)
        XCTAssertNil(controller.field.currentEditor())
        controller.toggle()
        XCTAssertTrue(controller.isShown)
        XCTAssertNotNil(controller.field.currentEditor())
        XCTAssertEqual(controller.field.stringValue, "needle")
        XCTAssertTrue(actions.isEmpty)

        // Toggling while focused closes the bar, stops search, clears field, and refocuses terminal.
        controller.toggle()
        XCTAssertFalse(controller.isShown)
        XCTAssertTrue(controller.panel.isHidden)
        XCTAssertEqual(controller.field.stringValue, "")
        XCTAssertEqual(actions, [FindBarController.Action.endSearch])
        XCTAssertEqual(focusCount, 1)
    }

    @MainActor
    func testTextChangeEnterShiftEnterAndEscapeCommands() {
        _ = NSApplication.shared
        var actions: [String] = []
        var focusCount = 0
        var shiftPressed = false
        let controller = FindBarController(
            performAction: { actions.append($0) },
            focusTerminal: { focusCount += 1 },
            isShiftPressed: { shiftPressed }
        )

        let window = OverlayWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 360),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        defer {
            window.orderOut(nil)
            window.close()
        }
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 560, height: 360))
        window.contentView = host
        controller.attach(to: host)
        host.layoutSubtreeIfNeeded()
        controller.open()

        // Live text changes dispatch search actions.
        controller.field.stringValue = "warning: failed"
        controller.controlTextDidChange(
            Notification(name: NSControl.textDidChangeNotification, object: controller.field)
        )
        controller.field.stringValue = ""
        controller.controlTextDidChange(
            Notification(name: NSControl.textDidChangeNotification, object: controller.field)
        )

        let editor = NSTextView()
        // Enter -> navigate next
        shiftPressed = false
        XCTAssertTrue(controller.control(
            controller.field,
            textView: editor,
            doCommandBy: #selector(NSTextView.insertNewline(_:))
        ))
        // Shift+Enter -> navigate previous
        shiftPressed = true
        XCTAssertTrue(controller.control(
            controller.field,
            textView: editor,
            doCommandBy: #selector(NSTextView.insertNewline(_:))
        ))
        // Unhandled command returns false without emitting actions.
        XCTAssertFalse(controller.control(
            controller.field,
            textView: editor,
            doCommandBy: #selector(NSTextView.moveUp(_:))
        ))
        XCTAssertTrue(controller.isShown)

        // Escape -> cancelOperation closes the bar and refocuses terminal.
        controller.field.stringValue = "cleanup"
        XCTAssertTrue(controller.control(
            controller.field,
            textView: editor,
            doCommandBy: #selector(NSResponder.cancelOperation(_:))
        ))
        XCTAssertFalse(controller.isShown)
        XCTAssertTrue(controller.panel.isHidden)
        XCTAssertEqual(controller.field.stringValue, "")
        XCTAssertEqual(focusCount, 1)
        XCTAssertEqual(actions, [
            "search:warning: failed",
            "search:",
            "navigate_search:next",
            "navigate_search:previous",
            "end_search",
        ])
    }
}
