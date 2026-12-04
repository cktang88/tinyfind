import AppKit
import Carbon.HIToolbox
import SwiftUI

/// A floating window that takes typing without pulling you out of the app you were in.
final class SearchPanel: NSPanel {
    private let model: SearchModel
    private var top: CGFloat = 0  // the window grows and shrinks downward from here

    init(model: SearchModel) {
        self.model = model
        // A see-through window the size of SearchView, which draws the rounded panel inside it.
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        backgroundColor = .clear
        isOpaque = false
        if #available(macOS 26.0, *) {
            hasShadow = false  // Liquid Glass draws its own
        } else {
            hasShadow = true
        }
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        contentView = NSHostingView(rootView: SearchView(model: model))
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in self?.handle(event) ?? event }
    }

    override var canBecomeKey: Bool { true }

    override func setFrame(_ frame: NSRect, display: Bool) {
        super.setFrame(frame.offsetBy(dx: 0, dy: top - frame.maxY), display: display)
        invalidateShadow()
    }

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
        top = screen.maxY - screen.height * 0.12
        setFrameTopLeftPoint(NSPoint(x: screen.midX - frame.width / 2, y: top))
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
