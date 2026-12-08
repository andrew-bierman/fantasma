import AppKit

final class OverlayDragBar: NSView {
    static let height: CGFloat = 22
    var terminalBackground = NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1) {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        terminalBackground.setFill()
        bounds.fill()

        let brightness = terminalBackground.redComponent * 0.2126
            + terminalBackground.greenComponent * 0.7152
            + terminalBackground.blueComponent * 0.0722
        let gripColor: NSColor = brightness > 0.5 ? .black : .white
        gripColor.withAlphaComponent(0.48).setFill()
        let grip = NSRect(x: bounds.midX - 15, y: 8, width: 30, height: 3)
        NSBezierPath(roundedRect: grip, xRadius: 1.5, yRadius: 1.5).fill()
    }

    override var mouseDownCanMoveWindow: Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        EdgeResizeControllerView.dragMove(window)
    }
}
