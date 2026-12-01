import AppKit

final class OverlayDragBar: NSView {
    static let height: CGFloat = 22

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()

        NSColor.secondaryLabelColor.setFill()
        let grip = NSRect(x: bounds.midX - 15, y: 8, width: 30, height: 3)
        NSBezierPath(roundedRect: grip, xRadius: 1.5, yRadius: 1.5).fill()
    }

    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }
}
