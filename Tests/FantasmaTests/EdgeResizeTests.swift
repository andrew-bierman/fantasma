import AppKit
import XCTest
@testable import Fantasma

@MainActor
final class EdgeResizeTests: XCTestCase {
    private let bounds = NSRect(x: 0, y: 0, width: 400, height: 300)

    func testEdgesDetectsSingleEdgesCornersAndInterior() {
        let t = EdgeResizeControllerView.thickness

        XCTAssertEqual(EdgeResizeControllerView.edges(at: NSPoint(x: 200, y: 150), in: bounds), [])

        XCTAssertEqual(EdgeResizeControllerView.edges(at: NSPoint(x: t, y: 150), in: bounds), .left)
        XCTAssertEqual(EdgeResizeControllerView.edges(at: NSPoint(x: t + 0.1, y: 150), in: bounds), [])

        XCTAssertEqual(EdgeResizeControllerView.edges(at: NSPoint(x: bounds.maxX - t, y: 150), in: bounds), .right)
        XCTAssertEqual(EdgeResizeControllerView.edges(at: NSPoint(x: bounds.maxX - t - 0.1, y: 150), in: bounds), [])

        XCTAssertEqual(EdgeResizeControllerView.edges(at: NSPoint(x: 200, y: t), in: bounds), .bottom)
        XCTAssertEqual(EdgeResizeControllerView.edges(at: NSPoint(x: 200, y: t + 0.1), in: bounds), [])

        XCTAssertEqual(EdgeResizeControllerView.edges(at: NSPoint(x: 200, y: bounds.maxY - t), in: bounds), .top)
        XCTAssertEqual(EdgeResizeControllerView.edges(at: NSPoint(x: 200, y: bounds.maxY - t - 0.1), in: bounds), [])

        XCTAssertEqual(EdgeResizeControllerView.edges(at: NSPoint(x: 4, y: 4), in: bounds), [.left, .bottom])
        XCTAssertEqual(EdgeResizeControllerView.edges(at: NSPoint(x: 396, y: 296), in: bounds), [.right, .top])
        XCTAssertEqual(EdgeResizeControllerView.edges(at: NSPoint(x: 4, y: 296), in: bounds), [.left, .top])
        XCTAssertEqual(EdgeResizeControllerView.edges(at: NSPoint(x: 396, y: 4), in: bounds), [.right, .bottom])
    }

    func testEdgesRespectsNonZeroBoundsOrigin() {
        let shifted = NSRect(x: 20, y: 10, width: 400, height: 300)
        let t = EdgeResizeControllerView.thickness

        XCTAssertEqual(EdgeResizeControllerView.edges(at: NSPoint(x: 20 + t, y: 150), in: shifted), .left)
        XCTAssertEqual(EdgeResizeControllerView.edges(at: NSPoint(x: 20 + t + 0.1, y: 150), in: shifted), [])
        XCTAssertEqual(EdgeResizeControllerView.edges(at: NSPoint(x: 200, y: 10 + t), in: shifted), .bottom)
    }

    func testHitTestClaimsEdgesAndCommandClicksRespectingPassThrough() {
        let parent = NSView(frame: bounds)
        let resizer = EdgeResizeControllerView(frame: bounds)
        parent.addSubview(resizer)

        XCTAssertNil(resizer.hitTest(NSPoint(x: -1, y: 150), modifierFlags: .command))
        XCTAssertNil(resizer.hitTest(NSPoint(x: 401, y: 150), modifierFlags: .command))

        resizer.shouldPassThroughCommandClick = { _ in true }
        XCTAssertIdentical(resizer.hitTest(NSPoint(x: 4, y: 150), modifierFlags: []), resizer)
        XCTAssertNil(resizer.hitTest(NSPoint(x: 200, y: 150), modifierFlags: []))
        XCTAssertNil(resizer.hitTest(NSPoint(x: 200, y: 150), modifierFlags: .command))

        resizer.shouldPassThroughCommandClick = { _ in false }
        XCTAssertIdentical(resizer.hitTest(NSPoint(x: 200, y: 150), modifierFlags: .command), resizer)
    }

    func testMovedOriginAndDragDelta() {
        let moved = EdgeResizeControllerView.movedOrigin(
            from: NSPoint(x: 100, y: 200),
            startMouse: NSPoint(x: 50, y: 60),
            currentMouse: NSPoint(x: 75, y: 40)
        )
        XCTAssertEqual(moved, NSPoint(x: 125, y: 180))

        let delta = EdgeResizeControllerView.dragDelta(
            from: NSPoint(x: 50, y: 60),
            to: NSPoint(x: 75, y: 40)
        )
        XCTAssertEqual(delta, NSPoint(x: 25, y: -20))
    }

    func testResizedFrameAnchorsOppositeEdges() {
        let start = NSRect(x: 100, y: 100, width: 500, height: 300)
        let minSize = NSSize(width: 320, height: 180)

        XCTAssertEqual(
            EdgeResizeControllerView.resizedFrame(from: start, delta: NSPoint(x: 50, y: 40), edges: .right, minSize: minSize),
            NSRect(x: 100, y: 100, width: 550, height: 300)
        )
        XCTAssertEqual(
            EdgeResizeControllerView.resizedFrame(from: start, delta: NSPoint(x: -50, y: 0), edges: .left, minSize: minSize),
            NSRect(x: 50, y: 100, width: 550, height: 300)
        )
        XCTAssertEqual(
            EdgeResizeControllerView.resizedFrame(from: start, delta: NSPoint(x: 0, y: 40), edges: .top, minSize: minSize),
            NSRect(x: 100, y: 100, width: 500, height: 340)
        )
        XCTAssertEqual(
            EdgeResizeControllerView.resizedFrame(from: start, delta: NSPoint(x: 0, y: -40), edges: .bottom, minSize: minSize),
            NSRect(x: 100, y: 60, width: 500, height: 340)
        )
        XCTAssertEqual(
            EdgeResizeControllerView.resizedFrame(from: start, delta: NSPoint(x: -30, y: 25), edges: [.left, .top], minSize: minSize),
            NSRect(x: 70, y: 100, width: 530, height: 325)
        )
        XCTAssertEqual(
            EdgeResizeControllerView.resizedFrame(from: start, delta: NSPoint(x: 30, y: -25), edges: [.right, .bottom], minSize: minSize),
            NSRect(x: 100, y: 75, width: 530, height: 325)
        )
    }

    func testResizedFrameClampsToMinimumSizeWithoutDriftingAnchoredEdges() {
        let start = NSRect(x: 100, y: 100, width: 500, height: 300)
        let minSize = NSSize(width: 320, height: 180)

        let leftClamped = EdgeResizeControllerView.resizedFrame(
            from: start,
            delta: NSPoint(x: 400, y: 0),
            edges: .left,
            minSize: minSize
        )
        XCTAssertEqual(leftClamped, NSRect(x: 280, y: 100, width: 320, height: 300))
        XCTAssertEqual(leftClamped.maxX, start.maxX)

        let bottomClamped = EdgeResizeControllerView.resizedFrame(
            from: start,
            delta: NSPoint(x: 0, y: 300),
            edges: .bottom,
            minSize: minSize
        )
        XCTAssertEqual(bottomClamped, NSRect(x: 100, y: 220, width: 500, height: 180))
        XCTAssertEqual(bottomClamped.maxY, start.maxY)

        let topRightClamped = EdgeResizeControllerView.resizedFrame(
            from: start,
            delta: NSPoint(x: -400, y: -300),
            edges: [.right, .top],
            minSize: minSize
        )
        XCTAssertEqual(topRightClamped, NSRect(x: 100, y: 100, width: 320, height: 180))
    }

    func testResizedFrameClampsToMaximumSize() {
        let start = NSRect(x: 100, y: 100, width: 500, height: 300)
        let minSize = NSSize(width: 320, height: 180)
        let maxSize = NSSize(width: 700, height: 450)

        let bottomLeftClamped = EdgeResizeControllerView.resizedFrame(
            from: start,
            delta: NSPoint(x: -400, y: -300),
            edges: [.left, .bottom],
            minSize: minSize,
            maxSize: maxSize
        )
        XCTAssertEqual(bottomLeftClamped, NSRect(x: -100, y: -50, width: 700, height: 450))
        XCTAssertEqual(bottomLeftClamped.maxX, start.maxX)
        XCTAssertEqual(bottomLeftClamped.maxY, start.maxY)

        let topRightClamped = EdgeResizeControllerView.resizedFrame(
            from: start,
            delta: NSPoint(x: 400, y: 300),
            edges: [.right, .top],
            minSize: minSize,
            maxSize: maxSize
        )
        XCTAssertEqual(topRightClamped, NSRect(x: 100, y: 100, width: 700, height: 450))

        let minWinsWhenMaxSmaller = EdgeResizeControllerView.resizedFrame(
            from: start,
            delta: NSPoint(x: 400, y: 300),
            edges: [.right, .top],
            minSize: minSize,
            maxSize: NSSize(width: 200, height: 100)
        )
        XCTAssertEqual(minWinsWhenMaxSmaller, NSRect(x: 100, y: 100, width: 320, height: 180))
    }
}
