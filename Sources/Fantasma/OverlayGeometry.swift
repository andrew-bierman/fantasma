import AppKit

/// Placement math for the overlay frame (KTD10): configured size (or the
/// 560×360 default), centered horizontally with a fixed top inset, or at
/// explicitly configured coordinates — always inside the visible frame.
/// The minimum size floor governs interactive resizing (contentMinSize),
/// not placement.
enum OverlayGeometry {
    static let defaultSize = NSSize(width: 560, height: 360)
    static let minimumSize = NSSize(width: 320, height: 180)
    static let topInset: CGFloat = 110

    static func frame(for visibleFrame: NSRect) -> NSRect {
        frame(for: visibleFrame, config: FantasmaConfig())
    }

    static func frame(for visibleFrame: NSRect, config: FantasmaConfig) -> NSRect {
        let width = CGFloat(config.floatWidth ?? Int(defaultSize.width))
        let height = CGFloat(config.floatHeight ?? Int(defaultSize.height))
        let size = NSSize(
            width: min(width, visibleFrame.width),
            height: min(height, visibleFrame.height)
        )

        let rawX: CGFloat
        if let x = config.floatX {
            rawX = visibleFrame.minX + CGFloat(x)
        } else {
            rawX = visibleFrame.midX - size.width / 2
        }

        let rawY: CGFloat
        if let y = config.floatY {
            rawY = visibleFrame.maxY - CGFloat(y) - size.height
        } else {
            rawY = visibleFrame.maxY - topInset - size.height
        }

        let maxOriginX = visibleFrame.maxX - size.width
        let maxOriginY = visibleFrame.maxY - size.height
        return NSRect(
            x: min(max(rawX, visibleFrame.minX), maxOriginX),
            y: min(max(rawY, visibleFrame.minY), maxOriginY),
            width: size.width,
            height: size.height
        )
    }
}
