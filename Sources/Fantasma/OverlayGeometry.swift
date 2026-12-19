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

    /// Keeps `frame` on its best-intersecting connected screen clamped into
    /// that screen's `visibleFrame`, or moves and clamps it into
    /// `preferredVisibleFrame` when completely off-screen or disconnected.
    static func clampedFrame(
        _ frame: NSRect,
        visibleFrames: [NSRect],
        preferredVisibleFrame: NSRect
    ) -> NSRect {
        var bestScreen: NSRect?
        var bestArea: CGFloat = 0
        for candidate in visibleFrames {
            let overlap = frame.intersection(candidate)
            guard !overlap.isNull, !overlap.isEmpty else { continue }
            let area = overlap.width * overlap.height
            if area > bestArea {
                bestArea = area
                bestScreen = candidate
            }
        }
        let target = bestScreen ?? preferredVisibleFrame
        let width = min(max(0, frame.width), max(0, target.width))
        let height = min(max(0, frame.height), max(0, target.height))
        let maxOriginX = target.maxX - width
        let maxOriginY = target.maxY - height
        return NSRect(
            x: min(max(frame.minX, target.minX), maxOriginX),
            y: min(max(frame.minY, target.minY), maxOriginY),
            width: width,
            height: height
        )
    }

    /// Computes a one-shot frame override (`+toggle-float --width/--height/--x/--y`)
    /// relative to `visibleFrame`, preserving unspecified axes from `current`
    /// while clamping size to `[minimumSize, visibleFrame.size]` and origin
    /// fully inside `visibleFrame`.
    static func oneShotFrame(
        current: NSRect,
        override oneShot: FloatFrameState,
        visibleFrame: NSRect
    ) -> NSRect {
        var size = current.size
        if let width = oneShot.width { size.width = CGFloat(width) }
        if let height = oneShot.height { size.height = CGFloat(height) }
        size.width = min(max(size.width, minimumSize.width), visibleFrame.width)
        size.height = min(max(size.height, minimumSize.height), visibleFrame.height)

        var origin = current.origin
        if let x = oneShot.x { origin.x = visibleFrame.minX + CGFloat(x) }
        if let y = oneShot.y { origin.y = visibleFrame.maxY - CGFloat(y) - size.height }
        origin.x = min(max(origin.x, visibleFrame.minX), visibleFrame.maxX - size.width)
        origin.y = min(max(origin.y, visibleFrame.minY), visibleFrame.maxY - size.height)
        return NSRect(origin: origin, size: size)
    }
}
