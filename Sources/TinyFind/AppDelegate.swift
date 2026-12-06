import AppKit
import Carbon.HIToolbox

/// iCloud Drive is inside ~/Library, which the crawl skips, so it is searched on its own when it is turned on.
let iCloudDrive = NSHomeDirectory() + "/Library/Mobile Documents/com~apple~CloudDocs"

final class AppDelegate: NSObject, NSApplicationDelegate {
    private lazy var model = SearchModel(root: NSHomeDirectory(), otherRoots: ["/Applications", "/System/Applications"]
                                            + (FileManager.default.fileExists(atPath: iCloudDrive) ? [iCloudDrive] : []), models: models)
    private var panel: SearchPanel!
    private let models = ModelSetup(folder: SearchModel.modelFolder)
    private lazy var settingsWindow = makeSettingsWindow(models: models)
    private var statusItem: NSStatusItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = makeMainMenu()
        panel = SearchPanel(model: model) { [weak self] in self?.openSettings() }
        models.onReady = { [weak model] reload in model?.prepareSmartSearch(reload: reload) }
        addStatusItem()
        if SmartSearchSetting.isOn { models.start() }  // fetches files a newer TinyFind needs, or a download that was cut short
        registerHotKey()
        if CommandLine.arguments.contains("--self-test") {
            SelfTest(panel: panel, model: model).run()
        } else if isUserLaunch {
            panel.show()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.save()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        panel.show()
        return true
    }

    @objc func openPanel() {
        panel.show()
    }

    @objc func openSettings() {
        models.refresh()
        NSApp.activate()
        settingsWindow.center()
        settingsWindow.makeKeyAndOrderFront(nil)
    }

    private func addStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "TinyFind")
        let menu = NSMenu()
        menu.addItem(withTitle: "Open TinyFind", action: #selector(openPanel), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit TinyFind", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
    }

    /// Opened by you, not started as a login item, which should stay out of sight until the shortcut. As Tinycast checks it.
    private var isUserLaunch: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventClass == kCoreEventClass, event.eventID == kAEOpenApplication else { return false }
        return event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue != keyAELaunchedAsLogInItem
    }

    /// The shortcut shows or hides the panel from any app. A Carbon hot key needs no Accessibility permission.
    private func registerHotKey() {
        var events = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                      EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, delegate in
            let panel = Unmanaged<AppDelegate>.fromOpaque(delegate!).takeUnretainedValue().panel!
            GetEventKind(event) == UInt32(kEventHotKeyPressed) ? panel.shortcutPressed() : panel.shortcutReleased()
            return noErr
        }, 2, &events, Unmanaged.passUnretained(self).toOpaque(), nil)
        UserDefaults.standard.register(defaults: ["CommandSpace": true])
        let useCommand = UserDefaults.standard.bool(forKey: "CommandSpace")
        var hotKey: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(kVK_Space), UInt32(useCommand ? cmdKey : optionKey), EventHotKeyID(signature: 0, id: 1),
                                         GetEventDispatcherTarget(), 0, &hotKey)
        if status != noErr { NSLog("TinyFind: %@Space is taken by another app or another copy of TinyFind (OSStatus %d)", useCommand ? "⌘" : "⌥", status) }
    }
}
