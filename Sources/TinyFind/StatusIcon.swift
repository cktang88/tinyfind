import AppKit

/// The menu bar icon: the app icon's stack of files in one color, so macOS tints it to match the menu bar.
enum StatusIcon {
    static func make() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            outlineSheet(NSRect(x: 2.3, y: 5.5, width: 9.5, height: 11.5))
            outlineSheet(NSRect(x: 4.3, y: 3.5, width: 9.5, height: 11.5))
            filledSheet(NSRect(x: 6.3, y: 1.5, width: 9.5, height: 11.5))
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "TinyFind"
        return image
    }

    private static let fold: CGFloat = 3
    private static let line: CGFloat = 1.3

    private static func outlineSheet(_ rect: NSRect) {
        clearAround(rect)
        let path = sheetPath(rect.insetBy(dx: line / 2, dy: line / 2), fold: fold - line / 2)
        path.lineWidth = line
        NSColor.black.setStroke()
        path.stroke()
    }

    /// The found file: solid, with a thin gap marking its folded corner.
    private static func filledSheet(_ rect: NSRect) {
        clearAround(rect)
        NSColor.black.setFill()
        sheetPath(rect, fold: fold).fill()
        let crease = NSBezierPath()
        crease.move(to: NSPoint(x: rect.maxX - fold, y: rect.maxY))
        crease.line(to: NSPoint(x: rect.maxX - fold, y: rect.maxY - fold))
        crease.line(to: NSPoint(x: rect.maxX, y: rect.maxY - fold))
        crease.lineWidth = 1
        NSGraphicsContext.current!.compositingOperation = .clear
        crease.stroke()
        NSGraphicsContext.current!.compositingOperation = .sourceOver
    }

    /// Clears a thin gap around a sheet so it stands apart from the sheets behind it.
    private static func clearAround(_ rect: NSRect) {
        let path = sheetPath(rect, fold: fold)
        path.lineWidth = 2.4
        NSGraphicsContext.current!.compositingOperation = .clear
        path.stroke()
        path.fill()
        NSGraphicsContext.current!.compositingOperation = .sourceOver
    }

    /// A rounded rectangle with its top right corner cut off, like a page with a folded corner.
    private static func sheetPath(_ rect: NSRect, fold: CGFloat) -> NSBezierPath {
        let radius: CGFloat = 1.2
        let path = NSBezierPath()
        path.move(to: NSPoint(x: rect.minX + radius, y: rect.maxY))
        path.line(to: NSPoint(x: rect.maxX - fold, y: rect.maxY))
        path.line(to: NSPoint(x: rect.maxX, y: rect.maxY - fold))
        path.appendArc(from: NSPoint(x: rect.maxX, y: rect.minY), to: NSPoint(x: rect.minX, y: rect.minY), radius: radius)
        path.appendArc(from: NSPoint(x: rect.minX, y: rect.minY), to: NSPoint(x: rect.minX, y: rect.maxY), radius: radius)
        path.appendArc(from: NSPoint(x: rect.minX, y: rect.maxY), to: NSPoint(x: rect.maxX, y: rect.maxY), radius: radius)
        path.close()
        return path
    }
}
