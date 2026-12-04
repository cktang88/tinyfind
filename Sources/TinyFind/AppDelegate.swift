import AppKit
import Carbon.HIToolbox

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = SearchModel(root: NSHomeDirectory())
    private var panel: SearchPanel!

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = makeMainMenu()
        panel = SearchPanel(model: model)
        registerHotKey()
        panel.show()
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.save()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        panel.show()
        return true
    }

    /// ⌥Space shows or hides the panel from any app. A Carbon hot key needs no Accessibility permission.
    private func registerHotKey() {
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, delegate in
            Unmanaged<AppDelegate>.fromOpaque(delegate!).takeUnretainedValue().panel.toggle()
            return noErr
        }, 1, &pressed, Unmanaged.passUnretained(self).toOpaque(), nil)
        var hotKey: EventHotKeyRef?
        RegisterEventHotKey(UInt32(kVK_Space), UInt32(optionKey), EventHotKeyID(signature: 0, id: 1), GetApplicationEventTarget(), 0, &hotKey)
    }
}
