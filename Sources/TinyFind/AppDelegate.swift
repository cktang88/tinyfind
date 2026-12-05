import AppKit
import Carbon.HIToolbox

/// iCloud Drive is inside ~/Library, which the crawl skips, so it is searched on its own when it is turned on.
let iCloudDrive = NSHomeDirectory() + "/Library/Mobile Documents/com~apple~CloudDocs"

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = SearchModel(root: NSHomeDirectory(), otherRoots: ["/Applications", "/System/Applications"]
                                        + (FileManager.default.fileExists(atPath: iCloudDrive) ? [iCloudDrive] : []))
    private var panel: SearchPanel!

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = makeMainMenu()
        panel = SearchPanel(model: model)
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

    /// Opened by you, not started as a login item, which should stay out of sight until the shortcut. As Tinycast checks it.
    private var isUserLaunch: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventClass == kCoreEventClass, event.eventID == kAEOpenApplication else { return false }
        return event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue != keyAELaunchedAsLogInItem
    }

    /// ⌥Space shows or hides the panel from any app. A Carbon hot key needs no Accessibility permission.
    private func registerHotKey() {
        var events = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                      EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, delegate in
            let panel = Unmanaged<AppDelegate>.fromOpaque(delegate!).takeUnretainedValue().panel!
            GetEventKind(event) == UInt32(kEventHotKeyPressed) ? panel.shortcutPressed() : panel.shortcutReleased()
            return noErr
        }, 2, &events, Unmanaged.passUnretained(self).toOpaque(), nil)
        // ⌘Space instead, like Spotlight, after `defaults write local.tinyfind CommandSpace -bool true` and turning Spotlight's shortcut off.
        let useCommand = UserDefaults.standard.bool(forKey: "CommandSpace")
        var hotKey: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(kVK_Space), UInt32(useCommand ? cmdKey : optionKey), EventHotKeyID(signature: 0, id: 1),
                                         GetEventDispatcherTarget(), 0, &hotKey)
        if status != noErr { NSLog("TinyFind: %@Space is taken by another app or another copy of TinyFind (OSStatus %d)", useCommand ? "⌘" : "⌥", status) }
    }
}
