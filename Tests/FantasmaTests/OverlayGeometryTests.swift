import AppKit
import XCTest
@testable import Fantasma

final class OverlayGeometryTests: XCTestCase {
    @MainActor
    func testDragGripMovesWithoutModifierAndLeavesOuterEdgeForResizing() async throws {
        let frame = NSRect(x: 100, y: 200, width: 560, height: 360)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        let container = NSView(frame: NSRect(origin: .zero, size: frame.size))
        window.contentView = container
        let bar = OverlayDragBar(frame: NSRect(x: 0, y: 338, width: 560, height: 22))
        let resize = EdgeResizeControllerView(frame: NSRect(origin: .zero, size: frame.size))
        container.addSubview(bar)
        container.addSubview(resize)

        let grip = NSPoint(x: 280, y: 347)
        XCTAssertTrue(container.hitTest(grip) === bar)
        XCTAssertTrue(container.hitTest(NSPoint(x: 280, y: 358)) === resize)

        let down = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown, location: grip, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
        let up = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseUp, location: grip, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 0
        ))
        NSApp.postEvent(up, atStart: false)
        container.hitTest(grip)?.mouseDown(with: down)

        let moved = EdgeResizeControllerView.movedOrigin(
            from: frame.origin,
            startMouse: NSPoint(x: 400, y: 500),
            currentMouse: NSPoint(x: 435, y: 460)
        )
        XCTAssertEqual(moved.x, 135, accuracy: 0.5)
        XCTAssertEqual(moved.y, 160, accuracy: 0.5)
    }

    func testDefaultFrameCentersHorizontallyWithTopInset() {
        let visible = NSRect(x: 0, y: 0, width: 1728, height: 1117)
        let frame = OverlayGeometry.frame(for: visible)
        XCTAssertEqual(frame.width, 560)
        XCTAssertEqual(frame.height, 360)
        XCTAssertEqual(frame.midX, visible.midX, accuracy: 0.5)
        XCTAssertEqual(frame.maxY, visible.maxY - 110, accuracy: 0.5)
    }

    func testFrameFitsVisibleFrameBetweenMinimumAndDefault() {
        // Visible frame larger than the minimum but smaller than the default:
        // the window fills what fits rather than overhanging.
        let visible = NSRect(x: 0, y: 0, width: 400, height: 240)
        let frame = OverlayGeometry.frame(for: visible)
        XCTAssertEqual(frame.width, 400)
        XCTAssertEqual(frame.height, 240)
    }

    func testScreenSmallerThanMinimumStaysOnScreen() {
        // A screen smaller than the minimum cannot host the floor size;
        // staying fully on-screen wins over the floor (the floor governs
        // user resizing, which cannot shrink below the screen anyway).
        let visible = NSRect(x: 0, y: 0, width: 200, height: 150)
        let frame = OverlayGeometry.frame(for: visible)
        XCTAssertGreaterThanOrEqual(frame.minX, visible.minX)
        XCTAssertGreaterThanOrEqual(frame.minY, visible.minY)
        XCTAssertLessThanOrEqual(frame.maxX, visible.maxX)
        XCTAssertLessThanOrEqual(frame.maxY, visible.maxY)
    }

    func testFrameOnShortVisibleFrameClampsToWhatFits() {
        // Visible frame taller than the minimum but shorter than the default:
        // the window fits the available height instead of overhanging.
        let visible = NSRect(x: 0, y: 0, width: 1728, height: 500)
        let frame = OverlayGeometry.frame(for: visible)
        XCTAssertEqual(frame.height, 360)
        XCTAssertGreaterThanOrEqual(frame.minY, visible.minY)
    }

    func testFrameWithOversizedHeightUsesClampedHeightForDefaultY() {
        let visible = NSRect(x: 20, y: 30, width: 1000, height: 400)
        var config = FantasmaConfig()
        config.floatHeight = 900
        let frame = OverlayGeometry.frame(for: visible, config: config)
        XCTAssertEqual(frame.height, visible.height)
        XCTAssertEqual(frame.minY, visible.minY, accuracy: 0.5)
        XCTAssertEqual(frame.maxY, visible.maxY, accuracy: 0.5)
        XCTAssertEqual(frame.midX, visible.midX, accuracy: 0.5)
    }

    func testFrameClampsExplicitOffScreenCoordinatesInsideVisibleFrame() {
        let visible = NSRect(x: 40, y: 30, width: 1200, height: 800)

        var farBottomRight = FantasmaConfig()
        farBottomRight.floatWidth = 500
        farBottomRight.floatHeight = 300
        farBottomRight.floatX = 10_000
        farBottomRight.floatY = 10_000
        let clampedBR = OverlayGeometry.frame(for: visible, config: farBottomRight)
        XCTAssertEqual(clampedBR.minX, visible.maxX - 500, accuracy: 0.5)
        XCTAssertEqual(clampedBR.maxX, visible.maxX, accuracy: 0.5)
        XCTAssertEqual(clampedBR.minY, visible.minY, accuracy: 0.5)
        XCTAssertEqual(clampedBR.maxY, visible.minY + 300, accuracy: 0.5)

        var farTopLeft = FantasmaConfig()
        farTopLeft.floatWidth = 500
        farTopLeft.floatHeight = 300
        farTopLeft.floatX = -500
        farTopLeft.floatY = -500
        let clampedTL = OverlayGeometry.frame(for: visible, config: farTopLeft)
        XCTAssertEqual(clampedTL.minX, visible.minX, accuracy: 0.5)
        XCTAssertEqual(clampedTL.maxY, visible.maxY, accuracy: 0.5)
        XCTAssertEqual(clampedTL.minY, visible.maxY - 300, accuracy: 0.5)
    }

    func testFrameSupportsIndependentFloatXAndFloatY() {
        let visible = NSRect(x: 40, y: 30, width: 1200, height: 800)

        var onlyX = FantasmaConfig()
        onlyX.floatX = 100
        let frameX = OverlayGeometry.frame(for: visible, config: onlyX)
        XCTAssertEqual(frameX.minX, visible.minX + 100, accuracy: 0.5)
        XCTAssertEqual(frameX.maxY, visible.maxY - OverlayGeometry.topInset, accuracy: 0.5)

        var onlyY = FantasmaConfig()
        onlyY.floatY = 50
        let frameY = OverlayGeometry.frame(for: visible, config: onlyY)
        XCTAssertEqual(frameY.midX, visible.midX, accuracy: 0.5)
        XCTAssertEqual(frameY.maxY, visible.maxY - 50, accuracy: 0.5)

        var offScreenOnlyX = FantasmaConfig()
        offScreenOnlyX.floatX = 10_000
        let clampedX = OverlayGeometry.frame(for: visible, config: offScreenOnlyX)
        XCTAssertEqual(clampedX.maxX, visible.maxX, accuracy: 0.5)
        XCTAssertEqual(clampedX.maxY, visible.maxY - OverlayGeometry.topInset, accuracy: 0.5)

        var offScreenOnlyY = FantasmaConfig()
        offScreenOnlyY.floatY = -200
        let clampedY = OverlayGeometry.frame(for: visible, config: offScreenOnlyY)
        XCTAssertEqual(clampedY.midX, visible.midX, accuracy: 0.5)
        XCTAssertEqual(clampedY.maxY, visible.maxY, accuracy: 0.5)
    }

    func testEdgeDetectionAllFourSidesAndCorners() {
        let bounds = NSRect(x: 0, y: 0, width: 960, height: 620)
        XCTAssertEqual(EdgeResizeControllerView.edges(at: NSPoint(x: 2, y: 310), in: bounds), [.left])
        XCTAssertEqual(EdgeResizeControllerView.edges(at: NSPoint(x: 957, y: 310), in: bounds), [.right])
        XCTAssertEqual(EdgeResizeControllerView.edges(at: NSPoint(x: 480, y: 618), in: bounds), [.top])
        XCTAssertEqual(EdgeResizeControllerView.edges(at: NSPoint(x: 480, y: 2), in: bounds), [.bottom])
        XCTAssertEqual(
            EdgeResizeControllerView.edges(at: NSPoint(x: 1, y: 619), in: bounds),
            [.left, .top]
        )
        XCTAssertEqual(
            EdgeResizeControllerView.edges(at: NSPoint(x: 480, y: 310), in: bounds),
            []
        )
    }

    @MainActor
    func testWindowResizeClampsToLeftEdgeDrag() {
        let startFrame = NSRect(x: 100, y: 100, width: 960, height: 620)
        let window = OverlayWindow(
            contentRect: startFrame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        // Drag the left edge far past the minimum: the right edge stays
        // anchored and the width clamps to the floor.
        EdgeResizeControllerView.resize(
            window,
            from: startFrame,
            delta: NSPoint(x: 700, y: 0),
            edges: [.left],
            minSize: OverlayGeometry.minimumSize
        )
        XCTAssertEqual(window.frame.width, OverlayGeometry.minimumSize.width, accuracy: 0.5)
        XCTAssertEqual(window.frame.maxX, startFrame.maxX, accuracy: 0.5)

        // Dragging the left edge outward grows width while keeping right edge anchored.
        EdgeResizeControllerView.resize(
            window,
            from: startFrame,
            delta: NSPoint(x: -60, y: 0),
            edges: [.left],
            minSize: OverlayGeometry.minimumSize
        )
        XCTAssertEqual(window.frame.width, 1020, accuracy: 0.5)
        XCTAssertEqual(window.frame.minX, 40, accuracy: 0.5)
        XCTAssertEqual(window.frame.maxX, startFrame.maxX, accuracy: 0.5)
    }

    @MainActor
    func testWindowResizeTopEdgeAnchorsBottom() {
        let startFrame = NSRect(x: 100, y: 100, width: 960, height: 620)
        let window = OverlayWindow(
            contentRect: startFrame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        // In AppKit (+Y up), dragging the top edge upward increases height
        // and anchors the bottom edge (minY).
        EdgeResizeControllerView.resize(
            window,
            from: startFrame,
            delta: NSPoint(x: 0, y: 120),
            edges: [.top],
            minSize: OverlayGeometry.minimumSize
        )
        XCTAssertEqual(window.frame.height, 740, accuracy: 0.5)
        XCTAssertEqual(window.frame.minY, startFrame.minY, accuracy: 0.5)
        XCTAssertEqual(window.frame.maxY, startFrame.maxY + 120, accuracy: 0.5)

        // Dragging the top edge downward past the floor clamps to minSize
        // while keeping the bottom edge anchored.
        EdgeResizeControllerView.resize(
            window,
            from: startFrame,
            delta: NSPoint(x: 0, y: -500),
            edges: [.top],
            minSize: OverlayGeometry.minimumSize
        )
        XCTAssertEqual(window.frame.height, OverlayGeometry.minimumSize.height, accuracy: 0.5)
        XCTAssertEqual(window.frame.minY, startFrame.minY, accuracy: 0.5)
    }

    @MainActor
    func testWindowResizeBottomEdgeAnchorsTop() {
        let startFrame = NSRect(x: 100, y: 100, width: 560, height: 360)
        let window = OverlayWindow(
            contentRect: startFrame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        // Dragging the bottom edge downward (delta.y < 0) increases height
        // and anchors the top edge (maxY).
        EdgeResizeControllerView.resize(
            window,
            from: startFrame,
            delta: NSPoint(x: 0, y: -80),
            edges: [.bottom],
            minSize: OverlayGeometry.minimumSize
        )
        XCTAssertEqual(window.frame.height, 440, accuracy: 0.5)
        XCTAssertEqual(window.frame.minY, 20, accuracy: 0.5)
        XCTAssertEqual(window.frame.maxY, startFrame.maxY, accuracy: 0.5)

        // Dragging the bottom edge upward past minimum clamps height and anchors maxY.
        EdgeResizeControllerView.resize(
            window,
            from: startFrame,
            delta: NSPoint(x: 0, y: 300),
            edges: [.bottom],
            minSize: OverlayGeometry.minimumSize
        )
        XCTAssertEqual(window.frame.height, OverlayGeometry.minimumSize.height, accuracy: 0.5)
        XCTAssertEqual(window.frame.minY, startFrame.maxY - OverlayGeometry.minimumSize.height, accuracy: 0.5)
        XCTAssertEqual(window.frame.maxY, startFrame.maxY, accuracy: 0.5)
    }

    @MainActor
    func testWindowResizeRightEdgeAnchorsLeft() {
        let startFrame = NSRect(x: 100, y: 100, width: 560, height: 360)
        let window = OverlayWindow(
            contentRect: startFrame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        EdgeResizeControllerView.resize(
            window,
            from: startFrame,
            delta: NSPoint(x: 100, y: 0),
            edges: [.right],
            minSize: OverlayGeometry.minimumSize
        )
        XCTAssertEqual(window.frame.width, 660, accuracy: 0.5)
        XCTAssertEqual(window.frame.minX, startFrame.minX, accuracy: 0.5)

        EdgeResizeControllerView.resize(
            window,
            from: startFrame,
            delta: NSPoint(x: -400, y: 0),
            edges: [.right],
            minSize: OverlayGeometry.minimumSize
        )
        XCTAssertEqual(window.frame.width, OverlayGeometry.minimumSize.width, accuracy: 0.5)
        XCTAssertEqual(window.frame.minX, startFrame.minX, accuracy: 0.5)
    }

    @MainActor
    func testWindowResizeCornersAnchorOppositeEdges() {
        let startFrame = NSRect(x: 200, y: 100, width: 560, height: 360)
        let window = OverlayWindow(
            contentRect: startFrame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        // Top-left corner anchors right (maxX) and bottom (minY).
        EdgeResizeControllerView.resize(
            window,
            from: startFrame,
            delta: NSPoint(x: -50, y: 60),
            edges: [.left, .top],
            minSize: OverlayGeometry.minimumSize
        )
        XCTAssertEqual(window.frame.width, 610, accuracy: 0.5)
        XCTAssertEqual(window.frame.minX, 150, accuracy: 0.5)
        XCTAssertEqual(window.frame.maxX, startFrame.maxX, accuracy: 0.5)
        XCTAssertEqual(window.frame.height, 420, accuracy: 0.5)
        XCTAssertEqual(window.frame.minY, startFrame.minY, accuracy: 0.5)

        // Bottom-right corner anchors left (minX) and top (maxY).
        EdgeResizeControllerView.resize(
            window,
            from: startFrame,
            delta: NSPoint(x: 40, y: -50),
            edges: [.right, .bottom],
            minSize: OverlayGeometry.minimumSize
        )
        XCTAssertEqual(window.frame.width, 600, accuracy: 0.5)
        XCTAssertEqual(window.frame.minX, startFrame.minX, accuracy: 0.5)
        XCTAssertEqual(window.frame.height, 410, accuracy: 0.5)
        XCTAssertEqual(window.frame.minY, 50, accuracy: 0.5)
        XCTAssertEqual(window.frame.maxY, startFrame.maxY, accuracy: 0.5)
    }

    @MainActor
    func testEdgeResizeTracksScreenDeltaAndPostsDidEndLiveResizeNotification() throws {
        let delta = EdgeResizeControllerView.dragDelta(
            from: NSPoint(x: 400, y: 500),
            to: NSPoint(x: 360, y: 545)
        )
        XCTAssertEqual(delta.x, -40, accuracy: 0.5)
        XCTAssertEqual(delta.y, 45, accuracy: 0.5)

        let frame = NSRect(x: 100, y: 200, width: 560, height: 360)
        let window = OverlayWindow(
            contentRect: frame,
            styleMask: [.borderless, .resizable],
            backing: .buffered,
            defer: false
        )
        let resize = EdgeResizeControllerView(frame: NSRect(origin: .zero, size: frame.size))
        window.contentView = resize

        let observer = ResizeEndObserver()
        NotificationCenter.default.addObserver(
            observer,
            selector: #selector(ResizeEndObserver.handleDidEndLiveResize(_:)),
            name: NSWindow.didEndLiveResizeNotification,
            object: window
        )
        defer { NotificationCenter.default.removeObserver(observer) }

        let topEdge = NSPoint(x: 280, y: 358)
        let clickDown = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown, location: topEdge, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
        let clickUp = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseUp, location: topEdge, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 0
        ))
        NSApplication.shared.postEvent(clickUp, atStart: false)
        resize.mouseDown(with: clickDown)
        XCTAssertEqual(observer.count, 0)

        let dragDown = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown, location: topEdge, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 2, clickCount: 1, pressure: 1
        ))
        let dragged = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDragged, location: NSPoint(x: 280, y: 378), modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 3, clickCount: 1, pressure: 1
        ))
        let dragUp = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseUp, location: NSPoint(x: 280, y: 378), modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 4, clickCount: 1, pressure: 0
        ))
        NSApplication.shared.postEvent(dragged, atStart: false)
        NSApplication.shared.postEvent(dragUp, atStart: false)
        resize.mouseDown(with: dragDown)
        XCTAssertEqual(observer.count, 1)
    }

    @MainActor
    func testOverlayDragBarGripColorHandlesNonRGBColors() {
        XCTAssertEqual(OverlayDragBar.gripColor(for: .white), .black)
        XCTAssertEqual(OverlayDragBar.gripColor(for: .black), .white)
        XCTAssertEqual(OverlayDragBar.gripColor(for: NSColor(white: 0.9, alpha: 1)), .black)
        XCTAssertEqual(OverlayDragBar.gripColor(for: NSColor(white: 0.1, alpha: 1)), .white)

        let catalogGrip = OverlayDragBar.gripColor(for: .windowBackgroundColor)
        XCTAssertTrue(catalogGrip == .black || catalogGrip == .white)

        let pattern = NSColor(patternImage: NSImage(size: NSSize(width: 2, height: 2)))
        XCTAssertEqual(OverlayDragBar.gripColor(for: pattern), .white)
    }
}

@MainActor
private final class ResizeEndObserver: NSObject {
    var count = 0

    @objc func handleDidEndLiveResize(_ notification: Notification) {
        count += 1
    }
}
