import AppKit
import GhosttyTerminal

/// Pure decisions for Tile Float (promoting the float's live surface into a
/// normal tiled window, and back). Kept window-free so the rules are
/// unit-testable; `AppDelegate` owns the actual reparenting.
enum TileFloat {
    enum FocusKind: Equatable, Sendable {
        case float
        case normal
        case none
    }

    enum Direction: Equatable, Sendable {
        case tileFloat
        case floatWindow
    }

    /// Which way the toggle goes for the focused window: the float tiles,
    /// a tiled window floats back, nothing focused does nothing.
    static func direction(for focus: FocusKind) -> Direction? {
        switch focus {
        case .float: return .tileFloat
        case .normal: return .floatWindow
        case .none: return nil
        }
    }

    static func menuTitle(for focus: FocusKind) -> String {
        direction(for: focus) == .floatWindow ? "Float Window" : "Tile Float"
    }

    /// The toggle is offered when there is a float session to tile or a
    /// tiled window to float back.
    static func isEnabled(hasFloatSurface: Bool, focusedIsNormal: Bool) -> Bool {
        hasFloatSurface || focusedIsNormal
    }

    /// Why a tiled window cannot float back right now, or nil when it can.
    /// An idle float shell may be released; a running command may not.
    static func floatWindowRefusal(
        hasFloatSurface: Bool,
        isRunningCommand: Bool,
        foregroundName: String?
    ) -> String? {
        guard hasFloatSurface, isRunningCommand else { return nil }
        let name = foregroundName.flatMap { $0.isEmpty ? nil : $0 } ?? "a command"
        return "The float is busy: “\(name)” is still running. Wait for it to finish before moving a window back."
    }

    /// Whether a secondary click should open Fantasma's menu instead of
    /// reaching the engine. A program that captured the mouse owns every
    /// click; Shift forces the menu even then.
    static func shouldShowSecondaryMenu(mouseCaptured: Bool, isShiftPressed: Bool) -> Bool {
        isShiftPressed || !mouseCaptured
    }

    /// Ctrl-click arrives as `otherMouseDown` with button 1 (middle is 2).
    static func isSecondaryOtherMouse(buttonNumber: Int) -> Bool {
        buttonNumber == 1
    }

    /// ⌘⇧T, matched with the same tolerance as the other Cmd shortcuts.
    static func isTileFloatShortcut(characters: String?, modifierFlags: NSEvent.ModifierFlags) -> Bool {
        let flags = modifierFlags
            .intersection(.deviceIndependentFlagsMask)
            .subtracting([.function, .capsLock])
        return flags == [.command, .shift] && characters?.lowercased() == "t"
    }

    /// Pairs mouse-down/drag/up events for one secondary-click button so a
    /// menu never leaves a TUI with an unpaired press or swallowed release.
    ///
    /// Tracks whether the *most recent down event* was forwarded to the engine
    /// rather than whether a menu was shown: `NSMenu.popUpContextMenu` consumes
    /// the matching mouse-up inside its modal tracking loop, so a `menuShown`
    /// flag would stay stuck `true` and swallow the next captured click's
    /// release.
    struct ButtonPairState {
        private(set) var forwardedDown = false

        /// Returns true when the down event should be forwarded to the engine.
        mutating func handleDown(
            mouseCaptured: Bool,
            isShiftPressed: Bool,
            showMenu: () -> Bool
        ) -> Bool {
            if TileFloat.shouldShowSecondaryMenu(
                mouseCaptured: mouseCaptured,
                isShiftPressed: isShiftPressed
            ), showMenu() {
                forwardedDown = false
                return false
            }
            forwardedDown = true
            return true
        }

        /// Returns true when a drag event should be forwarded to the engine.
        func shouldForwardDrag() -> Bool {
            forwardedDown
        }

        /// Returns true when the up event should be forwarded to the engine.
        mutating func handleUp() -> Bool {
            let forward = forwardedDown
            forwardedDown = false
            return forward
        }
    }
}

/// Intercepts secondary clicks (right-click, Ctrl-click) before the engine
/// sees them, so Fantasma can offer its context menu. When the handler
/// declines or the program captured the mouse (without Shift), the entire
/// down/drag/up sequence passes through untouched.
final class TerminalContextView: TerminalView {
    /// Returns true when the click was consumed by a menu.
    var onSecondaryClick: ((NSEvent) -> Bool)?

    private var rightButton = TileFloat.ButtonPairState()
    private var otherRightButton = TileFloat.ButtonPairState()
    private var suppressingCtrlLeft = false
    private var menuActive = false

    private func invokeMenu(with event: NSEvent) -> Bool {
        menuActive = true
        defer { menuActive = false }
        return onSecondaryClick?(event) == true
    }

    override func mouseDown(with event: NSEvent) {
        suppressingCtrlLeft = false
        if event.modifierFlags.contains(.control),
           TileFloat.shouldShowSecondaryMenu(
               mouseCaptured: isMouseCaptured,
               isShiftPressed: event.modifierFlags.contains(.shift)
           ),
           invokeMenu(with: event) {
            suppressingCtrlLeft = true
            return
        }
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        if suppressingCtrlLeft { return }
        super.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        if suppressingCtrlLeft {
            suppressingCtrlLeft = false
            return
        }
        super.mouseUp(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        if rightButton.handleDown(
            mouseCaptured: isMouseCaptured,
            isShiftPressed: event.modifierFlags.contains(.shift),
            showMenu: { invokeMenu(with: event) }
        ) {
            super.rightMouseDown(with: event)
        }
    }

    override func rightMouseDragged(with event: NSEvent) {
        if rightButton.shouldForwardDrag() {
            super.rightMouseDragged(with: event)
        }
    }

    override func rightMouseUp(with event: NSEvent) {
        if rightButton.handleUp() {
            super.rightMouseUp(with: event)
        }
    }

    override func otherMouseDown(with event: NSEvent) {
        guard TileFloat.isSecondaryOtherMouse(buttonNumber: event.buttonNumber) else {
            super.otherMouseDown(with: event)
            return
        }
        if otherRightButton.handleDown(
            mouseCaptured: isMouseCaptured,
            isShiftPressed: event.modifierFlags.contains(.shift),
            showMenu: { invokeMenu(with: event) }
        ) {
            super.otherMouseDown(with: event)
        }
    }

    override func otherMouseDragged(with event: NSEvent) {
        if TileFloat.isSecondaryOtherMouse(buttonNumber: event.buttonNumber),
           !otherRightButton.shouldForwardDrag() {
            return
        }
        super.otherMouseDragged(with: event)
    }

    override func otherMouseUp(with event: NSEvent) {
        if TileFloat.isSecondaryOtherMouse(buttonNumber: event.buttonNumber) {
            if otherRightButton.handleUp() {
                super.otherMouseUp(with: event)
            }
            return
        }
        super.otherMouseUp(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        menuActive ? nil : super.menu(for: event)
    }
}
