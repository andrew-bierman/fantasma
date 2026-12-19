import AppKit

final class OverlayDragBar: NSView {
    static let height: CGFloat = 22
    var terminalBackground = NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1) {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        terminalBackground.setFill()
        bounds.fill()

        Self.gripColor(for: terminalBackground).withAlphaComponent(0.48).setFill()
        let grip = NSRect(x: bounds.midX - 15, y: 8, width: 30, height: 3)
        NSBezierPath(roundedRect: grip, xRadius: 1.5, yRadius: 1.5).fill()
    }

    static func gripColor(for background: NSColor) -> NSColor {
        guard let srgb = background.usingColorSpace(.sRGB) else {
            return .white
        }
        let brightness = srgb.redComponent * 0.2126
            + srgb.greenComponent * 0.7152
            + srgb.blueComponent * 0.0722
        return brightness > 0.5 ? .black : .white
    }

    override var mouseDownCanMoveWindow: Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        EdgeResizeControllerView.dragMove(window)
    }
}
