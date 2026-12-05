import AppKit
import SearchCore

/// What the window shows. The index does the work on its own queue; this stays on the main thread.
final class SearchModel: ObservableObject {
    @Published var query = "" { didSet { search() } }
    @Published private(set) var results: [String] = []
    @Published private(set) var snippets: [String: String] = [:]  // for described searches: the matching line in each file
    @Published private(set) var isReadingFiles = false
    @Published var selected = 0
    @Published private(set) var status = "Indexing…"

    private let index: LiveIndex
    var iconFrames: [Int: CGRect] = [:]  // each row's icon, in window coordinates from the top left
    private var stillMouse = NSPoint.zero  // where the mouse was when rows last moved under it
    private var isDescribing = false  // whether the latest search is a described one; the same text can be either if the setting changes

    init(root: String, otherRoots: [String]) {
        let savedFile = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TinyFind/index.bin")
        index = LiveIndex(root: root, otherRoots: otherRoots, savedFile: savedFile)
        index.onUpdate = { [weak self] count in
            self?.status = "\(count.formatted()) files"
            self?.search()
        }
        index.start()
    }

    func save() {
        index.save()
    }

    func search() {
        let text = query
        let description = SmartSearchSetting.description(in: text)
        isDescribing = description != nil
        if let description {
            isReadingFiles = true
            index.smartSearch(description) { [weak self] found in
                guard let self, text == self.query else { return }  // a newer search is on its way
                self.isReadingFiles = false
                self.show(found.map(\.path), snippets: found.reduce(into: [:]) { $0[$1.path] = $1.snippet })
            }
        } else {
            if isReadingFiles { isReadingFiles = false }  // set only on change, so a plain search publishes as it did before
            index.search(text) { [weak self] results in
                guard let self, text == self.query, !self.isDescribing else { return }
                self.show(results, snippets: [:])
            }
        }
    }

    private func show(_ results: [String], snippets: [String: String]) {
        self.results = results
        self.snippets = snippets
        selected = 0
        stillMouse = NSEvent.mouseLocation
    }

    func move(_ step: Int) {
        selected = max(0, min(selected + step, results.count - 1))
        stillMouse = NSEvent.mouseLocation
    }

    /// Only a moving mouse picks a row, not rows that appear or scroll under a resting one.
    func hover(_ row: Int) {
        guard NSEvent.mouseLocation != stillMouse, row != selected else { return }  // each change redraws the list
        selected = row
    }

    var selectedURL: URL? {
        results.indices.contains(selected) ? URL(fileURLWithPath: results[selected]) : nil
    }

    func open(inFinder: Bool) {
        guard let url = selectedURL else { return }
        index.recordOpen(url.path)
        if inFinder {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            NSWorkspace.shared.open(url)
        }
    }
}
