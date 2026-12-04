import AppKit
import SearchCore

/// Connects the index, which lives on its own queue, to the window on the main thread.
final class SearchModel: ObservableObject {
    @Published var query = "" { didSet { search() } }
    @Published private(set) var results: [String] = []
    @Published var selected = 0
    @Published private(set) var status = "Indexing your home folder…"

    private let index: FileIndex
    private let queue = DispatchQueue(label: "index", qos: .userInitiated)
    private var watcher: FolderWatcher?

    private let savedIndex = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("TinyFind/index.bin")

    init(root: String) {
        index = FileIndex(root: root)
        queue.async { [self] in
            if !index.load(from: savedIndex) {
                index.rebuild()
                index.save(to: savedIndex)
            }
            // Replays every change since the index was saved, then keeps watching.
            watcher = FolderWatcher(path: root, since: index.eventID, queue: queue) { [index] in index.apply($0) }
            let count = index.count
            DispatchQueue.main.async {
                self.status = "\(count.formatted()) files"
                self.search()
            }
        }
    }

    func save() {
        queue.sync { index.save(to: savedIndex) }
    }

    func search() {
        let text = query
        queue.async { [self] in
            let results = index.search(text)
            DispatchQueue.main.async {
                guard text == self.query else { return }  // a newer search is on its way
                self.results = results
                self.selected = 0
            }
        }
    }

    func move(_ step: Int) {
        selected = max(0, min(selected + step, results.count - 1))
    }

    func open(inFinder: Bool) {
        guard results.indices.contains(selected) else { return }
        let url = URL(fileURLWithPath: results[selected])
        if inFinder {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            NSWorkspace.shared.open(url)
        }
    }
}
