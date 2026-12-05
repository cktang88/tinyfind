import AppKit

/// Drags a file out to Finder or another app. SwiftUI's own `onDrag` only lets Finder copy, never move.
final class FileDrag: NSObject, NSDraggingSource {
    private static let shared = FileDrag()
    private static var isDragging = false

    static func start(_ path: String) {
        guard !isDragging, let event = NSApp.currentEvent, let view = event.window?.contentView else { return }
        isDragging = true
        let item = NSDraggingItem(pasteboardWriter: URL(fileURLWithPath: path) as NSURL)
        let point = view.convert(event.locationInWindow, from: nil)
        item.setDraggingFrame(NSRect(x: point.x - 16, y: point.y - 16, width: 32, height: 32), contents: NSWorkspace.shared.icon(forFile: path))
        view.beginDraggingSession(with: [item], event: event, source: shared)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy, .move, .link, .generic] : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        Self.isDragging = false
    }
}
