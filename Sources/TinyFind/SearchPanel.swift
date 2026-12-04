import AppKit
import Carbon.HIToolbox
import SwiftUI

/// A floating panel that takes typing while the app you were in stays in front, like Spotlight.
/// Built the way Maccy builds its panel: non-activating, brought up with orderFrontRegardless + makeKey,
/// and closed at once when it loses focus. It never activates TinyFind; doing that sends your keys astray.
final class SearchPanel: NSPanel {
    private let model: SearchModel
    private var top: CGFloat = 0  // the window grows and shrinks downward from here
    private var isOpen = false

    init(model: SearchModel) {
        self.model = model
        // A see-through window the size of SearchView, which draws the rounded panel inside it.
        super.init(contentRect: .zero, styleMask: [.nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .statusBar
        collectionBehavior = [.auxiliary, .stationary, .moveToActiveSpace, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        animationBehavior = .none
        backgroundColor = .clear
        isOpaque = false
        if #available(macOS 26.0, *) {
            hasShadow = false  // Liquid Glass draws its own
        } else {
            hasShadow = true
        }
        contentView = NSHostingView(rootView: SearchView(model: model))
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in self?.handle(event) ?? event }
    }

    override var canBecomeKey: Bool { true }  // so the search field can take typing

    override func setFrame(_ frame: NSRect, display: Bool) {
        super.setFrame(frame.offsetBy(dx: 0, dy: top - frame.maxY), display: display)
        invalidateShadow()
    }

    override func resignKey() {
        super.resignKey()
        hide()  // clicking anywhere else hides it
    }

    override func performClose(_ sender: Any?) {
        hide()  // ⌘W; a window without a close button would only beep
    }

    func toggle() {
        isOpen ? hide() : show()
    }

    func show() {
        isOpen = true
        model.query = ""
        let screen = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        top = screen.maxY - screen.height * 0.12
        setFrameTopLeftPoint(NSPoint(x: screen.midX - frame.width / 2, y: top))
        alphaValue = 0
        orderFrontRegardless()
        makeKey()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.12; animator().alphaValue = 1 }
    }

    func hide() {
        isOpen = false
        orderOut(nil)
    }

    /// ↑ ↓ move the selection, ⏎ opens, ⌘⏎ shows in Finder, Esc hides.
    private func handle(_ event: NSEvent) -> NSEvent? {
        guard event.window === self else { return event }
        switch Int(event.keyCode) {
        case kVK_DownArrow: model.move(1)
        case kVK_UpArrow: model.move(-1)
        case kVK_Return: model.open(inFinder: event.modifierFlags.contains(.command)); hide()
        case kVK_Escape: hide()
        default: return event
        }
        return nil
    }
}
