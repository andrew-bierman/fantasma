import AppKit

/// Supplies window movement and edge resizing for a borderless terminal
/// window: `.resizable` in the styleMask alone gives no edge affordance
/// without a title bar (KTD11), and a full-bleed terminal consumes every
/// click, so moving requires a modifier (Cmd+drag anywhere).
final class EdgeResizeControllerView: NSView {
    static let thickness: CGFloat = 8

    struct Edges: OptionSet {
        let rawValue: Int
        static let left = Edges(rawValue: 1 << 0)
        static let right = Edges(rawValue: 1 << 1)
        static let top = Edges(rawValue: 1 << 2)
        static let bottom = Edges(rawValue: 1 << 3)
    }

    /// Optional predicate evaluated for interior Cmd-clicks (point in this
    /// view's coordinates). Returning `true` passes the click through to views
    /// underneath (e.g. a hovered terminal link or the open find bar) instead
    /// of starting a window drag. Edge resize zones are always claimed.
    var shouldPassThroughCommandClick: ((NSPoint) -> Bool)?

    /// Self only where this view should own the click: edge zones for
    /// resizing, anywhere while Cmd is held for window dragging (unless the
    /// pass-through predicate claims the click). Interior unmodified clicks
    /// pass through to the terminal.
    override func hitTest(_ point: NSPoint) -> NSView? {
        hitTest(point, modifierFlags: NSEvent.modifierFlags)
    }

    func hitTest(_ point: NSPoint, modifierFlags: NSEvent.ModifierFlags) -> NSView? {
        let local = convert(point, from: superview)
        guard local.x >= bounds.minX, local.x <= bounds.maxX,
              local.y >= bounds.minY, local.y <= bounds.maxY else { return nil }
        if !Self.edges(at: local, in: bounds).isEmpty { return self }
        if modifierFlags.contains(.command) {
            if shouldPassThroughCommandClick?(local) == true {
                return nil
            }
            return self
        }
        return nil
    }

    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        let local = convert(event.locationInWindow, from: nil)
        let edges = Self.edges(at: local, in: bounds)
        if edges.isEmpty {
            Self.dragMove(window)
            return
        }
        let startFrame = window.frame
        let startMouse = NSEvent.mouseLocation
        var didDrag = false
        var dragging = true
        while dragging, let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if next.type == .leftMouseUp {
                dragging = false
                continue
            }
            let delta = Self.dragDelta(from: startMouse, to: NSEvent.mouseLocation)
            Self.resize(window, from: startFrame, delta: delta, edges: edges, minSize: OverlayGeometry.minimumSize)
            didDrag = true
        }
        if didDrag {
            NotificationCenter.default.post(name: NSWindow.didEndLiveResizeNotification, object: window)
        }
    }

    static func edges(at local: NSPoint, in bounds: NSRect) -> Edges {
        var edges: Edges = []
        if local.x <= bounds.minX + thickness { edges.insert(.left) }
        if local.x >= bounds.maxX - thickness { edges.insert(.right) }
        if local.y <= bounds.minY + thickness { edges.insert(.bottom) }
        if local.y >= bounds.maxY - thickness { edges.insert(.top) }
        return edges
    }

    /// Moves `window` by tracking screen-space mouse deltas until mouse-up.
    /// Direct frame updates avoid WindowServer's `.borderless` `performDrag`
    /// no-op while keeping drag behavior uniform across the grip bar and Cmd+drag.
    static func dragMove(_ window: NSWindow) {
        let startOrigin = window.frame.origin
        let startMouse = NSEvent.mouseLocation
        var dragging = true
        while dragging, let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if next.type == .leftMouseUp {
                dragging = false
                continue
            }
            window.setFrameOrigin(movedOrigin(
                from: startOrigin,
                startMouse: startMouse,
                currentMouse: NSEvent.mouseLocation
            ))
        }
    }

    static func movedOrigin(from startOrigin: NSPoint, startMouse: NSPoint, currentMouse: NSPoint) -> NSPoint {
        NSPoint(
            x: startOrigin.x + (currentMouse.x - startMouse.x),
            y: startOrigin.y + (currentMouse.y - startMouse.y)
        )
    }

    static func dragDelta(from startMouse: NSPoint, to currentMouse: NSPoint) -> NSPoint {
        NSPoint(
            x: currentMouse.x - startMouse.x,
            y: currentMouse.y - startMouse.y
        )
    }

    /// Computes the resized frame by applying a screen-space drag delta (`+x`
    /// right, `+y` up) to `startFrame` for `edges`, anchoring the opposite
    /// edge(s) and clamping width/height to `[minSize, maxSize]`.
    static func resizedFrame(
        from startFrame: NSRect,
        delta: NSPoint,
        edges: Edges,
        minSize: NSSize,
        maxSize: NSSize? = nil
    ) -> NSRect {
        var minX = startFrame.minX, minY = startFrame.minY
        var width = startFrame.width, height = startFrame.height

        if edges.contains(.left) {
            width = clampedLength(startFrame.width - delta.x, min: minSize.width, max: maxSize?.width)
            minX = startFrame.maxX - width
        } else if edges.contains(.right) {
            width = clampedLength(startFrame.width + delta.x, min: minSize.width, max: maxSize?.width)
        }

        if edges.contains(.bottom) {
            height = clampedLength(startFrame.height - delta.y, min: minSize.height, max: maxSize?.height)
            minY = startFrame.maxY - height
        } else if edges.contains(.top) {
            height = clampedLength(startFrame.height + delta.y, min: minSize.height, max: maxSize?.height)
        }

        return NSRect(x: minX, y: minY, width: width, height: height)
    }

    private static func clampedLength(_ value: CGFloat, min minValue: CGFloat, max maxValue: CGFloat?) -> CGFloat {
        let lowerBounded = Swift.max(minValue, value)
        if let maxValue {
            return Swift.min(Swift.max(minValue, maxValue), lowerBounded)
        }
        return lowerBounded
    }

    /// Applies a screen-space drag delta (`+x` right, `+y` up) to the start
    /// frame for the given edges, anchoring the opposite edge(s).
    static func resize(
        _ window: NSWindow,
        from startFrame: NSRect,
        delta: NSPoint,
        edges: Edges,
        minSize: NSSize,
        maxSize: NSSize? = nil
    ) {
        let frame = resizedFrame(from: startFrame, delta: delta, edges: edges, minSize: minSize, maxSize: maxSize)
        window.setFrame(frame, display: true)
    }
}
