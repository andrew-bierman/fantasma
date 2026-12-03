import AppKit

enum MenuBarGhost {
    static func makeImage() -> NSImage {
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { _ in
            let ghost = NSBezierPath()
            ghost.windingRule = .evenOdd
            ghost.move(to: NSPoint(x: 2, y: 2))
            ghost.line(to: NSPoint(x: 2, y: 9))
            ghost.curve(to: NSPoint(x: 8, y: 15), controlPoint1: NSPoint(x: 2, y: 12.5), controlPoint2: NSPoint(x: 4.5, y: 15))
            ghost.curve(to: NSPoint(x: 14, y: 9), controlPoint1: NSPoint(x: 11.5, y: 15), controlPoint2: NSPoint(x: 14, y: 12.5))
            ghost.line(to: NSPoint(x: 14, y: 2))
            ghost.line(to: NSPoint(x: 11, y: 4))
            ghost.line(to: NSPoint(x: 8, y: 2))
            ghost.line(to: NSPoint(x: 5, y: 4))
            ghost.close()
            for x in [5.0, 9.0] {
                ghost.appendOval(in: NSRect(x: x, y: 8, width: 2, height: 2.5))
            }
            NSColor.black.setFill()
            ghost.fill()
            return true
        }
        image.isTemplate = true
        return image
    }
}
