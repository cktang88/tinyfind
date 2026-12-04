import AppKit
import SearchCore

/// What the window shows. The index does the work on its own queue; this stays on the main thread.
final class SearchModel: ObservableObject {
    @Published var query = "" { didSet { search() } }
    @Published private(set) var results: [String] = []
    @Published var selected = 0
    @Published private(set) var status = "Indexing…"

    private let index: LiveIndex

    init(root: String) {
        let savedFile = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TinyFind/index.bin")
        index = LiveIndex(root: root, savedFile: savedFile)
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
            self.results = results
            self.selected = 0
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
