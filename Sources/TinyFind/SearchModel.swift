import AppKit
import SearchCore

/// What the window shows. The index does the work on its own queue; this stays on the main thread.
final class SearchModel: ObservableObject {
    @Published var query = "" { didSet { search() } }
    @Published private(set) var results: [String] = []
    private(set) var dates: [String: FileDates] = [:]  // read once per search, since rows redraw often
    @Published var selected = 0
    private(set) var pickedByMouse = false  // that row is under the mouse, so the list must not scroll to it
    @Published private(set) var status = "Indexing…"

    private let index: LiveIndex
    var iconFrames: [Int: CGRect] = [:]  // each row's icon, in window coordinates from the top left
    private var stillMouse = NSPoint.zero  // where the mouse was when rows last moved under it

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
        index.search(text) { [weak self] results in
            guard let self, text == self.query else { return }  // a newer search is on its way
            self.pickedByMouse = false
            self.dates = Dictionary(results.map { ($0, FileDates(of: $0)) }, uniquingKeysWith: { first, _ in first })
            self.results = results
            self.selected = 0
            self.stillMouse = NSEvent.mouseLocation
        }
    }

    func move(_ step: Int) {
        pickedByMouse = false
        selected = max(0, min(selected + step, results.count - 1))
        stillMouse = NSEvent.mouseLocation
    }

    /// Only a moving mouse picks a row, not rows that appear or scroll under a resting one.
    func hover(_ row: Int) {
        guard NSEvent.mouseLocation != stillMouse, row != selected else { return }  // each change redraws the list
        pickedByMouse = true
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

struct FileDates {
    let created: Date?
    let edited: Date?

    init(of path: String) {
        let values = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
        created = values?.creationDate
        edited = values?.contentModificationDate
    }
}
