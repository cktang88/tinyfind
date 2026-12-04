import AppKit
import Carbon.HIToolbox
import SwiftUI

/// A floating panel that takes typing while the app you were in stays in front, like Spotlight.
/// Opens, hides and hands focus back the way Tinycast's palette does (PalettePanel and PaletteWindowController).
final class SearchPanel: NSPanel {
    private let model: SearchModel
    private var top: CGFloat = 0  // the window grows and shrinks downward from here
    private var previousApp: NSRunningApplication?  // gets focus back when Esc hides the panel
    private var hidOnPress = false

    init(model: SearchModel) {
        self.model = model
        // A see-through window the size of SearchView, which draws the rounded panel inside it.
        super.init(contentRect: .zero, styleMask: [.borderless, .fullSizeContentView, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: NSWindow.Level.modalPanel.rawValue + 1)  // above other apps' open panels, like Tinycast
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isReleasedWhenClosed = false
        animationBehavior = .none  // not Tinycast's .documentWindow: it delayed typing by up to 0.5 s in the self-test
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
    override var canBecomeMain: Bool { true }

    override func setFrame(_ frame: NSRect, display: Bool) {
        super.setFrame(frame.offsetBy(dx: 0, dy: top - frame.maxY), display: display)
        invalidateShadow()
    }

    override func resignKey() {
        super.resignKey()
        if isVisible { hide(restoreFocus: false) }  // clicking anywhere else hides it; that click picked the new focus
    }

    override func performClose(_ sender: Any?) {
        hide(restoreFocus: true)  // ⌘W; a window without a close button would only beep
    }

    /// The shortcut hides the panel when pressed and opens it when released. Opened on the press, the panel
    /// loses focus a moment later to the app that was in front when the key went down, which gets the release.
    func shortcutPressed() {
        hidOnPress = isVisible && isKeyWindow
        if hidOnPress { hide(restoreFocus: true) }
    }

    /// A panel that is up without your typing (focus was lost) gets it back.
    func shortcutReleased() {
        if !hidOnPress { show() }
        hidOnPress = false
    }

    func toggle() {
        shortcutPressed()
        shortcutReleased()
    }

    func show() {
        previousApp = Self.appInFront()
        model.query = ""
        let screen = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        top = screen.maxY - screen.height * 0.12
        setFrameTopLeftPoint(NSPoint(x: screen.midX - frame.width / 2, y: top))
        alphaValue = 0
        makeKeyAndOrderFront(nil)
        orderFrontRegardless()
        // An app that was never activated can drop the first request for focus, so ask again.
        DispatchQueue.main.async { [weak self] in
            guard let self, isVisible, !isKeyWindow else { return }
            makeKeyAndOrderFront(nil)
        }
        NSAnimationContext.runAnimationGroup { $0.duration = 0.12; animator().alphaValue = 1 }
    }

    /// Right after you open TinyFind it is in front itself, but the menu bar still belongs to the app you came from.
    private static func appInFront() -> NSRunningApplication? {
        let workspace = NSWorkspace.shared
        guard workspace.frontmostApplication == NSRunningApplication.current else { return workspace.frontmostApplication }
        return workspace.menuBarOwningApplication == NSRunningApplication.current ? nil : workspace.menuBarOwningApplication
    }

    func hide(restoreFocus: Bool) {
        orderOut(nil)
        if restoreFocus { previousApp?.activate() }
    }

    /// ↑ ↓ move the selection, ⏎ opens, ⌘⏎ shows in Finder, Esc hides. Other modifiers, and keys that
    /// finish a word in an input method (Japanese, Chinese…), go to the search field as usual.
    private func handle(_ event: NSEvent) -> NSEvent? {
        guard event.window === self, (firstResponder as? NSTextView)?.hasMarkedText() != true else { return event }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        switch (Int(event.keyCode), modifiers) {
        case (kVK_DownArrow, []): model.move(1)
        case (kVK_UpArrow, []): model.move(-1)
        case (kVK_Return, []), (kVK_Return, [.command]): model.open(inFinder: modifiers == [.command]); hide(restoreFocus: false)
        case (kVK_Escape, []): hide(restoreFocus: true)
        default: return event
        }
        return nil
    }
}
