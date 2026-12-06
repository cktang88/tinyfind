import AppKit
import Carbon.HIToolbox
import Combine
import Quartz
import SwiftUI

/// A floating panel that takes typing while the app you were in stays in front, like Spotlight.
/// Opens, hides and hands focus back the way Tinycast's palette does (PalettePanel and PaletteWindowController).
final class SearchPanel: NSPanel {
    private let model: SearchModel
    private var previousApp: NSRunningApplication?  // gets focus back when Esc hides the panel
    private var hidOnPress = false
    private var selectionWatch: AnyCancellable?

    init(model: SearchModel, openSettings: @escaping () -> Void) {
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
        hasShadow = false  // SearchView draws it, so it follows the panel as it grows
        let host = NSHostingView(rootView: SearchView(model: model, models: model.models, openSettings: openSettings))
        host.sizingOptions = []  // a fixed size: the panel grows inside it, see SearchView
        contentView = host
        setContentSize(SearchView.biggest)
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in self?.handle(event) ?? event }
        model.dismiss = { [weak self] in self?.hide(restoreFocus: false) }
        // A click in another app hides the panel even if it never got focus, so resignKey never runs (seen on macOS 26).
        NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            if let self, isVisible { hide(restoreFocus: false) }
        }
        // On the next turn of the main loop, since this fires before `selected` changes.
        selectionWatch = model.$selected.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.reloadPreview() }
    }

    override var canBecomeKey: Bool { true }  // so the search field can take typing
    override var canBecomeMain: Bool { true }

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
        hidOnPress = isVisible
        if hidOnPress { hide(restoreFocus: true) }
    }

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
        clearSearch()  // hide() already did, unless something else hid the panel, like ⌘H
        let screen = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        setFrameTopLeftPoint(NSPoint(x: screen.midX - frame.width / 2, y: screen.maxY - screen.height * 0.12))
        alphaValue = 0
        contentView?.layoutSubtreeIfNeeded()  // draw the cleared search now: a hidden window can keep its last picture
        contentView?.display()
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
        if isPreviewing { QLPreviewPanel.shared().orderOut(nil) }
        orderOut(nil)
        clearSearch()
        if restoreFocus { previousApp?.activate() }
    }

    private func clearSearch() {
        var noAnimation = Transaction()
        noAnimation.disablesAnimations = true  // or the last results shrink away
        withTransaction(noAnimation) { model.clear() }
    }

    /// ↑ ↓ move the selection, ⏎ opens, ⌘⏎ shows in Finder, ⌘Y previews, Tab switches name and described search, Esc hides. Other modifiers, and keys that
    /// finish a word in an input method (Japanese, Chinese…), go to the search field as usual.
    private func handle(_ event: NSEvent) -> NSEvent? {
        guard event.window === self, (firstResponder as? NSTextView)?.hasMarkedText() != true else { return event }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        switch (Int(event.keyCode), modifiers) {
        case (kVK_DownArrow, []): model.move(1)
        case (kVK_UpArrow, []): model.move(-1)
        case (kVK_Return, []), (kVK_Return, [.command]): model.open(inFinder: modifiers == [.command])
        case (kVK_ANSI_Y, [.command]): togglePreview()
        case (kVK_Tab, []) where model.mode.canDescribe: model.selectMode(describing: !model.describing)
        case (kVK_Escape, []) where isPreviewing: QLPreviewPanel.shared().orderOut(nil)
        case (kVK_Escape, []): hide(restoreFocus: true)
        default: return event
        }
        return nil
    }

    // Quick Look, like Finder's ⌘Y. The preview is only brought to the front, not made key, so typing and ↑ ↓ stay here
    // and the preview follows the selection. Quick Look finds this panel through these methods.

    private var isPreviewing: Bool { QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared().isVisible }

    /// Plain `orderFront` makes the preview key, and this panel hides as soon as it is not key.
    private func togglePreview() {
        if isPreviewing { return QLPreviewPanel.shared().orderOut(nil) }
        guard model.selectedURL != nil else { return }
        let preview = QLPreviewPanel.shared()!
        preview.becomesKeyOnlyIfNeeded = true  // so a click on the preview leaves the keyboard here too
        preview.dataSource = self
        preview.delegate = self
        preview.orderFrontRegardless()
        preview.reloadData()
    }

    private func reloadPreview() {
        if isPreviewing { QLPreviewPanel.shared().reloadData() }
    }

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = self
        panel.delegate = self
        panel.level = NSWindow.Level(rawValue: level.rawValue + 1)  // in front of this panel where they overlap
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = nil
        panel.delegate = nil
    }
}

extension SearchPanel: QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { model.selectedURL == nil ? 0 : 1 }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! { model.selectedURL as NSURL? }

    /// The selected file's icon on screen, so the preview grows out of it, like in Finder.
    func previewPanel(_ panel: QLPreviewPanel!, sourceFrameOnScreenFor item: QLPreviewItem!) -> NSRect {
        guard let icon = model.iconFrames[model.selected], let height = contentView?.bounds.height else { return .zero }
        return convertToScreen(NSRect(x: icon.minX, y: height - icon.maxY, width: icon.width, height: icon.height))
    }

    func previewPanel(_ panel: QLPreviewPanel!, transitionImageFor item: QLPreviewItem!,
                      contentRect: UnsafeMutablePointer<NSRect>!) -> Any! {
        model.selectedURL.map { NSWorkspace.shared.icon(forFile: $0.path) }
    }
}
