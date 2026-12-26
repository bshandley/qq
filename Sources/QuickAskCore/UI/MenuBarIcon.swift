import AppKit

public enum MenuBarIcon {
    /// Renders a crisp, Retina-ready geometric lowercase `qq` template glyph for the macOS menu bar.
    public static func makeQQTemplateImage() -> NSImage {
        let size = NSSize(width: 21, height: 18)
        let image = NSImage(size: size, flipped: false) { _ in
            NSColor.labelColor.setStroke()

            let lineWidth: CGFloat = 1.75
            let radius: CGFloat = 3.25
            let bowlCenterY: CGFloat = 10.35
            let stemTopY: CGFloat = bowlCenterY + radius - 0.1
            let stemBottomY: CGFloat = 3.55

            let centersX: [CGFloat] = [5.5, 14.8]

            for cx in centersX {
                let circleRect = NSRect(
                    x: cx - radius,
                    y: bowlCenterY - radius,
                    width: radius * 2,
                    height: radius * 2
                )
                let bowl = NSBezierPath(ovalIn: circleRect)
                bowl.lineWidth = lineWidth
                bowl.stroke()

                let stem = NSBezierPath()
                let stemX = cx + radius
                stem.move(to: NSPoint(x: stemX, y: stemTopY))
                stem.line(to: NSPoint(x: stemX, y: stemBottomY))
                stem.lineWidth = lineWidth
                stem.lineCapStyle = .round
                stem.stroke()
            }

            return true
        }
        image.isTemplate = true
        return image
    }
}
