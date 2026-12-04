import AppKit
import Carbon.HIToolbox
import SwiftUI

/// A floating window that takes typing without pulling you out of the app you were in.
final class SearchPanel: NSPanel {
    private let model: SearchModel

    init(model: SearchModel) {
        self.model = model
        super.init(contentRect: NSRect(x: 0, y: 0, width: 640, height: 420),
                   styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: false)
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isMovableByWindowBackground = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            standardWindowButton(button)?.isHidden = true
        }
        contentView = NSHostingView(rootView: SearchView(model: model))
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in self?.handle(event) ?? event }
    }

    override var canBecomeKey: Bool { true }

    override func resignKey() {
        super.resignKey()
        orderOut(nil)  // clicking anywhere else hides it
    }

    func toggle() {
        isVisible ? orderOut(nil) : show()
    }

    func show() {
        model.query = ""
        center()
        makeKeyAndOrderFront(nil)
    }

    /// ↑ ↓ move the selection, ⏎ opens, ⌘⏎ shows in Finder, Esc hides.
    private func handle(_ event: NSEvent) -> NSEvent? {
        guard event.window === self else { return event }
        switch Int(event.keyCode) {
        case kVK_DownArrow: model.move(1)
        case kVK_UpArrow: model.move(-1)
        case kVK_Return: model.open(inFinder: event.modifierFlags.contains(.command)); orderOut(nil)
        case kVK_Escape: orderOut(nil)
        default: return event
        }
        return nil
    }
}
