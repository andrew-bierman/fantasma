import AppKit
import XCTest
@testable import Fantasma

@MainActor
final class TileFloatTests: XCTestCase {
    func testSecondaryMenuPassthrough() {
        // Captured mouse: the program owns the click.
        XCTAssertFalse(TileFloat.shouldShowSecondaryMenu(mouseCaptured: true, isShiftPressed: false))
        // Shift always opens the menu, captured or not.
        XCTAssertTrue(TileFloat.shouldShowSecondaryMenu(mouseCaptured: true, isShiftPressed: true))
        XCTAssertTrue(TileFloat.shouldShowSecondaryMenu(mouseCaptured: false, isShiftPressed: true))
        // Uncaptured: Fantasma's menu replaces the engine's right-click.
        XCTAssertTrue(TileFloat.shouldShowSecondaryMenu(mouseCaptured: false, isShiftPressed: false))
    }

    func testSecondaryOtherMouseIsButtonOneOnly() {
        XCTAssertTrue(TileFloat.isSecondaryOtherMouse(buttonNumber: 1))
        XCTAssertFalse(TileFloat.isSecondaryOtherMouse(buttonNumber: 2))
        XCTAssertFalse(TileFloat.isSecondaryOtherMouse(buttonNumber: 3))
    }

    func testDirectionAndTitleFollowFocus() {
        XCTAssertEqual(TileFloat.direction(for: .float), .tileFloat)
        XCTAssertEqual(TileFloat.direction(for: .normal), .floatWindow)
        XCTAssertNil(TileFloat.direction(for: .none))
        XCTAssertEqual(TileFloat.menuTitle(for: .float), "Tile Float")
        XCTAssertEqual(TileFloat.menuTitle(for: .normal), "Float Window")
        XCTAssertEqual(TileFloat.menuTitle(for: .none), "Tile Float")
    }

    func testEnablementNeedsAFloatSessionOrAFocusedNormalWindow() {
        XCTAssertTrue(TileFloat.isEnabled(hasFloatSurface: true, focusedIsNormal: false))
        XCTAssertTrue(TileFloat.isEnabled(hasFloatSurface: false, focusedIsNormal: true))
        XCTAssertFalse(TileFloat.isEnabled(hasFloatSurface: false, focusedIsNormal: false))
    }

    func testFloatWindowRefusalOnlyForRunningFloatCommand() {
        XCTAssertNil(TileFloat.floatWindowRefusal(hasFloatSurface: false, isRunningCommand: true, foregroundName: "make"))
        XCTAssertNil(TileFloat.floatWindowRefusal(hasFloatSurface: true, isRunningCommand: false, foregroundName: nil))
        XCTAssertEqual(
            TileFloat.floatWindowRefusal(hasFloatSurface: true, isRunningCommand: true, foregroundName: "make"),
            "The float is busy: “make” is still running. Wait for it to finish before moving a window back."
        )
        XCTAssertTrue(
            TileFloat.floatWindowRefusal(hasFloatSurface: true, isRunningCommand: true, foregroundName: nil)?
                .contains("a command") == true
        )
    }

    func testTileFloatShortcutIsCommandShiftT() {
        XCTAssertTrue(TileFloat.isTileFloatShortcut(characters: "t", modifierFlags: [.command, .shift]))
        XCTAssertTrue(TileFloat.isTileFloatShortcut(characters: "T", modifierFlags: [.command, .shift, .capsLock]))
        XCTAssertFalse(TileFloat.isTileFloatShortcut(characters: "t", modifierFlags: .command))
        XCTAssertFalse(TileFloat.isTileFloatShortcut(characters: "t", modifierFlags: [.command, .shift, .option]))
        XCTAssertFalse(TileFloat.isTileFloatShortcut(characters: "n", modifierFlags: [.command, .shift]))
    }

    func testTileFloatAndFloatWindowIPCRequestsRoundTrip() throws {
        for action in [IPCAction.tileFloat, IPCAction.floatWindow] {
            let request = IPCRequest(action: action)
            let decoded = try JSONDecoder().decode(IPCRequest.self, from: JSONEncoder().encode(request))
            XCTAssertEqual(decoded, request)
            XCTAssertEqual(request.validated(), .success(request))
            XCTAssertEqual(
                IPCRequest(action: action, command: "ls").validated(),
                .failure(.invalidRequest("Action \(action.rawValue) does not accept extra fields."))
            )
            XCTAssertEqual(
                IPCRequest(action: action, frame: IPCFrameOverride(width: 500)).validated(),
                .failure(.invalidRequest("Action \(action.rawValue) does not accept extra fields."))
            )
        }
    }

    func testCLIParsesTileFloatAndFloatWindow() {
        var sent: [IPCRequest] = []
        let send: (IPCRequest) -> Result<IPCResponse, FantasmaIPCError> = { request in
            sent.append(request)
            return .success(IPCResponse(ok: true))
        }
        XCTAssertEqual(FantasmaCLI.handle(["+tile-float"], send: send, stdout: { _ in }, stderr: { _ in }), 0)
        XCTAssertEqual(FantasmaCLI.handle(["+float-window"], send: send, stdout: { _ in }, stderr: { _ in }), 0)
        XCTAssertEqual(sent, [IPCRequest(action: .tileFloat), IPCRequest(action: .floatWindow)])
        XCTAssertEqual(FantasmaCLI.handle(["+tile-float", "--width", "500"], send: send, stdout: { _ in }, stderr: { _ in }), 2)
        XCTAssertEqual(FantasmaCLI.handle(["+float-window", "extra"], send: send, stdout: { _ in }, stderr: { _ in }), 2)
        XCTAssertTrue(FantasmaCLI.actions.contains("+tile-float"))
        XCTAssertTrue(FantasmaCLI.actions.contains("+float-window"))
        XCTAssertTrue(FantasmaCLI.usageText().contains("+tile-float"))
        XCTAssertTrue(FantasmaCLI.usageText().contains("+float-window"))
    }

    func testCLIReportsServerRejection() {
        var stderrLines: [String] = []
        let exitCode = FantasmaCLI.handle(
            ["+tile-float"],
            send: { _ in .success(IPCResponse(ok: false, error: "No float session to tile. Summon the float first.")) },
            stdout: { _ in },
            stderr: { stderrLines.append($0) }
        )
        XCTAssertEqual(exitCode, 1)
        XCTAssertTrue(stderrLines.joined(separator: "\n").contains("No float session"))
    }

    func testAdoptingControllerKeepsTheSameSurfaceObject() {
        let surface = TerminalSurface(
            frame: NSRect(origin: .zero, size: NSSize(width: 560, height: 360)),
            config: FantasmaConfig()
        )
        let controller = NormalWindowController(
            config: FantasmaConfig(),
            surface: surface,
            frame: NSRect(origin: .zero, size: NSSize(width: 560, height: 360))
        )
        XCTAssertTrue(controller.surface === surface)
        XCTAssertTrue(controller.window.contentView === surface.terminalView)
        // The frame carries the title bar on top of the requested content size.
        let expected = NSWindow.frameRect(
            forContentRect: NSRect(origin: .zero, size: NSSize(width: 560, height: 360)),
            styleMask: [.titled, .closable, .miniaturizable, .resizable]
        )
        XCTAssertEqual(controller.window.frame.size, expected.size)
        // Detach (Float Window) returns the identical surface, un-torn-down.
        let detached = controller.detach()
        XCTAssertTrue(detached === surface)
        XCTAssertFalse(surface.isTearingDown)
        XCTAssertFalse(surface.shellHasExited)
    }

    func testButtonPairStateNeverStallsAfterMenuEatsMouseUp() {
        var state = TileFloat.ButtonPairState()
        var menuCalls = 0

        // Uncaptured right-click opens menu; AppKit consumes the matching mouseUp
        // inside popUpContextMenu, so handleUp() never runs.
        XCTAssertFalse(state.handleDown(mouseCaptured: false, isShiftPressed: false) {
            menuCalls += 1
            return true
        })
        XCTAssertEqual(menuCalls, 1)
        XCTAssertFalse(state.shouldForwardDrag())

        // Next right-click happens with mouse captured: down, drag and up must
        // ALL reach the TUI so it never sees an unpaired press.
        XCTAssertTrue(state.handleDown(mouseCaptured: true, isShiftPressed: false) {
            menuCalls += 1
            return true
        })
        XCTAssertEqual(menuCalls, 1)
        XCTAssertTrue(state.shouldForwardDrag())
        XCTAssertTrue(state.handleUp())
        XCTAssertFalse(state.shouldForwardDrag())
    }

    func testButtonPairStateSuppressesDragAndUpForConsumedClick() {
        var state = TileFloat.ButtonPairState()

        // Shift+right-click while captured still opens the menu.
        XCTAssertFalse(state.handleDown(mouseCaptured: true, isShiftPressed: true) { true })
        XCTAssertFalse(state.shouldForwardDrag())
        XCTAssertFalse(state.handleUp())

        // Declining the menu forwards the full down/drag/up sequence.
        XCTAssertTrue(state.handleDown(mouseCaptured: false, isShiftPressed: false) { false })
        XCTAssertTrue(state.shouldForwardDrag())
        XCTAssertTrue(state.handleUp())

        // A stray up without a forwarded down is suppressed.
        XCTAssertFalse(state.handleUp())
    }

    func testTeardownClearsSecondaryClickClosure() {
        let surface = TerminalSurface(
            frame: NSRect(origin: .zero, size: NSSize(width: 400, height: 240)),
            config: FantasmaConfig()
        )
        surface.onSecondaryClick = { _ in true }
        XCTAssertNotNil(surface.onSecondaryClick)
        surface.teardown()
        XCTAssertNil(surface.onSecondaryClick)
    }

    func testDetachEndsAttachedSheet() {
        let surface = TerminalSurface(
            frame: NSRect(origin: .zero, size: NSSize(width: 400, height: 240)),
            config: FantasmaConfig()
        )
        let controller = NormalWindowController(
            config: FantasmaConfig(),
            surface: surface,
            frame: NSRect(origin: .zero, size: NSSize(width: 400, height: 240))
        )
        let sheet = NSWindow(
            contentRect: NSRect(origin: .zero, size: NSSize(width: 200, height: 100)),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        controller.window.beginSheet(sheet)
        XCTAssertTrue(controller.window.attachedSheet === sheet)

        _ = controller.detach()
        XCTAssertNil(controller.window.attachedSheet)
    }
}
