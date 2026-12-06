import AppKit
import Carbon.HIToolbox

/// `TinyFind --self-test`: drives the real panel the way a person would, from another app, and prints what happened.
/// The hot key calls panel.toggle(), so the test calls it too, and keys are posted straight to TinyFind.
/// So it checks TinyFind's own side; which app macOS sends real key presses to needs real keys to check.
@MainActor
final class SelfTest {
    private let panel: SearchPanel
    private let model: SearchModel
    private var failures = 0
    private var timings: [String: [Int]] = [:]
    private let launchTime = Date()

    init(panel: SearchPanel, model: SearchModel) {
        self.panel = panel
        self.model = model
    }

    func run() {
        // Model setup publishes its readiness on the main queue after launch.
        let initialMode = model.mode
        let initialQuery = model.query
        check(!model.selectMode(describing: true) && model.mode == initialMode && model.query == initialQuery,
              "Describe selection leaves mode and query alone before setup is ready")
        Task {
            await steps()
            for (name, values) in timings.sorted(by: { $0.key < $1.key }) {
                print("time  \(name): median \(values.sorted()[values.count / 2]) ms, worst \(values.max()!) ms")
            }
            print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
            exit(failures == 0 ? 0 : 1)
        }
    }

    private func steps() async {
        let launch = Date()
        guard await waitUntil(seconds: 10, { self.model.status != "Indexing…" }) != nil else { return check(false, "index loads") }
        timings["index ready after launch"] = [Int(Date().timeIntervalSince(launch) * 1000)]
        check(NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier!).count == 1,
              "only one TinyFind is running")
        guard let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first else {
            return check(false, "Finder is running")
        }
        guard let other = NSWorkspace.shared.runningApplications.first(where: {
            $0.activationPolicy == .regular && $0 != finder && $0 != NSRunningApplication.current
        }) else { return check(false, "another app is running") }

        for round in 1...20 {
            finder.activate()
            check(await waitUntil { self.frontmostIs(finder) } != nil, "round \(round): Finder is in front before the test")

            await open("from Finder", round: round)
            await type("readme", round: round)

            press(kVK_Escape)
            check(await waitUntil { !self.panel.isVisible } != nil, "round \(round): Esc hides the panel")

            await open("right after Esc", round: round)

            panel.toggle()
            check(!panel.isVisible, "round \(round): the shortcut hides an open panel")

            await open("after hiding", round: round)
            other.activate()  // like clicking a window of another app
            check(await waitUntil { !self.panel.isVisible } != nil, "round \(round): switching to another app hides the panel")
        }

        finder.activate()
        _ = await waitUntil { self.frontmostIs(finder) }
        await open("before showing a result in Finder", round: 21)
        await type("readme", round: 21)
        model.open(inFinder: true)  // Finder is already in front, so the panel never loses focus
        check(!panel.isVisible, "opening a result hides the panel even when its app is already in front")

        panel.orderFrontRegardless()  // up, but without focus
        panel.toggle()
        check(!panel.isVisible, "the shortcut hides an open panel even when it lost focus")
        check(model.query.isEmpty && model.results.isEmpty, "hiding the panel forgets the last search, so reopening never shows it")
        await checkDescribeLoading()
    }

    private func checkDescribeLoading() async {
        guard SmartSearchSetting.isOn, await waitUntil(seconds: 5, { self.model.mode.canDescribe }) != nil else {
            print("SKIP  Describe loading check requires enabled, installed models")
            return
        }

        let previousMode = model.describing
        let previousQuery = model.query
        defer {
            model.query = previousQuery
            model.selectMode(describing: previousMode)
        }

        model.selectMode(describing: false)
        model.query = "readme"
        guard await waitUntil({ self.model.selectedURL != nil }) != nil else {
            return check(false, "Name search has a selected result before switching to Describe")
        }

        check(model.selectMode(describing: true) && model.describing && model.query == "readme",
              "switching to Describe keeps the search text")
        check(model.notice == .reading, "Describe shows the loading notice immediately")
        check(model.results.isEmpty && model.selectedURL == nil,
              "Describe clears Name results and selection while loading")
    }

    /// One press of the shortcut must show the panel with the search field taking typing.
    private func open(_ when: String, round: Int) async {
        panel.toggle()
        let ms = await waitUntil { self.panel.isKeyWindow && self.panel.isVisible && self.typingGoesToSearchField() }
        check(ms != nil, "round \(round): one press opens the panel ready for typing (\(when))")
        check(model.query.isEmpty, "round \(round): it opens with an empty search (\(when))")
        if let ms { timings["shortcut to ready for typing", default: []].append(ms) }
    }

    private func type(_ text: String, round: Int) async {
        let start = Date()
        for character in text { press(Self.keyCodes[character]!, String(character)) }
        let ms = await waitUntil { self.model.query == text && !self.model.results.isEmpty }
        let editor = panel.firstResponder as? NSTextView
        check(ms != nil, "round \(round): typing \"\(text)\" fills the field and shows results "
              + "(query \"\(model.query)\", field \"\(editor?.string ?? "no field")\", \(model.results.count) results, key \(panel.isKeyWindow))")
        if ms != nil { timings["typing to results", default: []].append(Int(Date().timeIntervalSince(start) * 1000)) }
        if Date().timeIntervalSince(start) > 0.2 { print("SLOW  round \(round): typing took \(Int(Date().timeIntervalSince(start) * 1000)) ms, \(Int(Date().timeIntervalSince(launchTime) * 1000)) ms after launch") }
    }

    private func typingGoesToSearchField() -> Bool {
        (panel.firstResponder as? NSTextView)?.isEditable == true  // SwiftUI's text field edits through this
    }

    private func frontmostIs(_ app: NSRunningApplication) -> Bool {
        NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier
    }

    private func press(_ keyCode: Int, _ characters: String = "") {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                         windowNumber: panel.windowNumber, context: nil, characters: characters,
                                         charactersIgnoringModifiers: characters, isARepeat: false, keyCode: UInt16(keyCode))!
            NSApp.postEvent(event, atStart: false)
        }
    }

    private static let keyCodes: [Character: Int] = [
        "r": kVK_ANSI_R, "e": kVK_ANSI_E, "a": kVK_ANSI_A, "d": kVK_ANSI_D, "m": kVK_ANSI_M,
    ]

    /// Milliseconds until `condition` holds, or nil if it never does in time.
    private func waitUntil(seconds: Double = 1, _ condition: () -> Bool) async -> Int? {
        let start = Date()
        while Date().timeIntervalSince(start) < seconds {
            if condition() { return Int(Date().timeIntervalSince(start) * 1000) }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return condition() ? Int(seconds * 1000) : nil
    }

    private func check(_ ok: Bool, _ what: String) {
        if !ok {
            failures += 1
            print("FAIL  \(what) [front: \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "none"), panel visible \(panel.isVisible), key \(panel.isKeyWindow)]")
        }
    }
}
