import AppKit
import SearchCore

/// What the window shows. The index does the work on its own queue; this stays on the main thread.
final class SearchModel: ObservableObject {
    enum Notice: Equatable {
        case reading
        case modelUnavailable
    }

    @Published var query = "" { didSet { search() } }
    @Published private(set) var results: [String] = []
    @Published private(set) var resultsQuery = ""  // what `results` were found for; "" until the first search after `clear`
    private(set) var dates: [String: FileDates] = [:]  // read once per search, since rows redraw often
    @Published var selected = 0
    private(set) var pickedByMouse = false  // that row is under the mouse, so the list must not scroll to it
    @Published private(set) var status = "Indexing…"
    @Published private(set) var notice: Notice?
    @Published private(set) var describing = UserDefaults.standard.bool(forKey: "Describing") {
        didSet {
            UserDefaults.standard.set(describing, forKey: "Describing")
            search()
        }
    }
    static let supportFolder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("TinyFind")
    static let modelFolder = supportFolder.appendingPathComponent("models")

    private let index: LiveIndex
    let models: ModelSetup
    var dismiss: () -> Void = {}  // hides the panel, which owns showing and hiding
    var iconFrames: [Int: CGRect] = [:]  // each row's icon, in window coordinates from the top left
    private var stillMouse = NSPoint.zero  // where the mouse was when rows last moved under it
    private var searchGeneration = 0

    init(root: String, otherRoots: [String], models: ModelSetup) {
        self.models = models
        index = LiveIndex(root: root, otherRoots: otherRoots, savedFile: Self.supportFolder.appendingPathComponent("index.bin"),
                          modelFolder: Self.modelFolder)
        index.onUpdate = { [weak self] count in
            self?.status = "\(count.formatted()) files"
            self?.search()
        }
        index.start()
    }

    var mode: SearchMode { SearchMode(canDescribe: models.canDescribe, describing: describing) }

    @discardableResult
    func selectMode(describing: Bool) -> Bool {
        guard !describing || models.canDescribe else { return false }
        if self.describing != describing { self.describing = describing }
        return true
    }

    func prepareSmartSearch(reload: Bool) {
        index.prepareSmartSearch(reload: reload)
    }

    func save() {
        index.save()
    }

    func search() {
        searchGeneration += 1
        let generation = searchGeneration
        let text = query
        if let description = mode.description(in: text), !description.isEmpty {
            notice = .reading
            if !resultsQuery.isEmpty { show([], for: "") }
            index.smartSearch(description) { [weak self] results in
                guard let self, generation == self.searchGeneration else { return }
                self.notice = results == nil ? .modelUnavailable : nil
                self.show(results ?? [], for: text)
            }
            return
        }
        if notice != nil { notice = nil }
        index.search(text) { [weak self] results in
            guard let self, generation == self.searchGeneration else { return }
            self.show(results, for: text)
        }
    }

    /// Forgets the last search, so the next open never shows its results.
    func clear() {
        query = ""
        results = []
        resultsQuery = ""
    }

    private func show(_ results: [String], for text: String) {
        resultsQuery = text
        pickedByMouse = false
        dates = Dictionary(results.map { ($0, FileDates(of: $0)) }, uniquingKeysWith: { first, _ in first })
        self.results = results
        selected = 0
        stillMouse = NSEvent.mouseLocation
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
        dismiss()  // a click too, not only Return: the app that opens it may already be in front, so focus never leaves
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
