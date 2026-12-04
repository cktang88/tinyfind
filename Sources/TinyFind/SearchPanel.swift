import AppKit
import Carbon.HIToolbox
import SwiftUI

/// A floating window that takes typing without pulling you out of the app you were in.
final class SearchPanel: NSPanel {
    private let model: SearchModel

    init(model: SearchModel) {
        self.model = model
        // A see-through window sized for the most results; SearchView draws the card at its top.
        super.init(contentRect: NSRect(x: 0, y: 0, width: 744, height: 640),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false  // SearchView draws the card's shadow
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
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
        let screen = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        setFrameOrigin(NSPoint(x: screen.midX - frame.width / 2, y: screen.maxY - frame.height - screen.height * 0.12))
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
