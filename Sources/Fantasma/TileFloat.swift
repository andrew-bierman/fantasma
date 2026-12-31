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
}

/// Intercepts secondary clicks (right-click, Ctrl-click) before the engine
/// sees them, so Fantasma can offer its context menu. When the handler
/// declines, the click passes through untouched — including the engine's
/// selection Copy menu on `rightMouseUp`.
final class TerminalContextView: TerminalView {
    /// Returns true when the click was consumed by a menu.
    var onSecondaryClick: ((NSEvent) -> Bool)?

    private var menuShown = false

    override func rightMouseDown(with event: NSEvent) {
        // A program that captured the mouse owns every click; Shift forces
        // the menu even then. Uncaptured clicks open Fantasma's menu
        // instead of reaching the engine (its selection Copy menu).
        if TileFloat.shouldShowSecondaryMenu(
            mouseCaptured: isMouseCaptured,
            isShiftPressed: event.modifierFlags.contains(.shift)
        ), onSecondaryClick?(event) == true {
            menuShown = true
            return
        }
        super.rightMouseDown(with: event)
    }

    override func rightMouseUp(with event: NSEvent) {
        if menuShown {
            menuShown = false
            return
        }
        super.rightMouseUp(with: event)
    }

    override func otherMouseDown(with event: NSEvent) {
        if TileFloat.isSecondaryOtherMouse(buttonNumber: event.buttonNumber),
           TileFloat.shouldShowSecondaryMenu(
               mouseCaptured: isMouseCaptured,
               isShiftPressed: event.modifierFlags.contains(.shift)
           ),
           onSecondaryClick?(event) == true {
            menuShown = true
            return
        }
        super.otherMouseDown(with: event)
    }

    override func otherMouseUp(with event: NSEvent) {
        if TileFloat.isSecondaryOtherMouse(buttonNumber: event.buttonNumber), menuShown {
            menuShown = false
            return
        }
        super.otherMouseUp(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        menuShown ? nil : super.menu(for: event)
    }
}
