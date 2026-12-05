import Foundation

/// The index kept current while the app runs: loads the saved copy, follows file events, and saves.
/// The index is only touched on one queue, so searches simply wait for updates there.
public final class LiveIndex {
    public var onUpdate: ((_ fileCount: Int) -> Void)?  // called on the main thread

    private let savedFile: URL
    private let savedSummaries: URL
    private let queue = DispatchQueue(label: "index", qos: .userInitiated)
    private let events = DispatchQueue(label: "file events", qos: .utility)
    private var index: FileIndex
    private var watcher: FolderWatcher?
    private var pendingSearch: DispatchWorkItem?  // main thread only
    private let modelFolder: URL
    private let contents = DispatchQueue(label: "content search", qos: .userInitiated)  // reading files never holds up the index
    private var smart: SmartSearch?  // contents queue only, made when first needed
    private var contentSearch: CancelFlag?  // main thread only
    private var catchUp: DispatchWorkItem?  // index queue only, like the two below
    private var catchUpPaths: Set<String> = []
    private var firstDropTime: Date?

    public init(root: String, otherRoots: [String], savedFile: URL, modelFolder: URL) {
        self.savedFile = savedFile
        savedSummaries = savedFile.deletingLastPathComponent().appendingPathComponent("summaries.bin")
        self.modelFolder = modelFolder
        index = FileIndex(root: root, otherRoots: otherRoots)
    }

    public func start() {
        queue.async { [self] in
            if !index.load(from: savedFile) {
                index.rebuild()
                index.save(to: savedFile)
            }
            // Replays every change since the index was saved, then keeps watching.
            // Events land on their own queue, so a busy index never makes macOS drop them.
            watcher = FolderWatcher(paths: index.roots, since: index.eventID, queue: events) { [weak self] changes in
                self?.queue.async { self?.handle(changes) }
            }
            reportUpdate()
        }
    }

    /// Call on the main thread. A search still waiting in the queue is cancelled, so only the latest one runs.
    public func search(_ text: String, then deliver: @escaping ([String]) -> Void) {
        cancelSearches()
        let search = DispatchWorkItem { [self] in
            let results = index.search(text)
            DispatchQueue.main.async { deliver(results) }
        }
        pendingSearch = search
        queue.async(execute: search)
    }

    /// Finds files from a description, like "paper that mentions bitter lesson". Call on the main thread.
    /// Delivers nil when the model files are missing. A newer search of either kind cancels it.
    public func smartSearch(_ description: String, then deliver: @escaping ([String]?) -> Void) {
        cancelSearches()
        let cancelled = CancelFlag()
        contentSearch = cancelled
        let search = DispatchWorkItem { [self] in
            let files = index.files(home: index.root)
            contents.async { [self] in
                guard let smart = loadSmartSearch() else { return DispatchQueue.main.async { deliver(nil) } }
                let results = smart.search(description, among: files, isCancelled: { cancelled.isCancelled })
                if let results { DispatchQueue.main.async { if !cancelled.isCancelled { deliver(results) } } }
                smart.save(to: savedSummaries)
            }
        }
        pendingSearch = search
        queue.async(execute: search)
    }

    /// Reads new and changed files now, so the first described search does not wait for them.
    /// `reload` loads the models again, for model files that were just downloaded.
    public func prepareSmartSearch(reload: Bool = false) {
        queue.async { [self] in
            let files = index.files(home: index.root)
            contents.async { [self] in
                if reload { smart = nil }
                guard let smart = loadSmartSearch() else { return }
                smart.update(files)
                smart.save(to: savedSummaries)
            }
        }
    }

    /// Contents queue only. Nil when the model files are missing.
    private func loadSmartSearch() -> SmartSearch? {
        if smart == nil, let made = try? SmartSearch(modelFolder: modelFolder, home: index.root) {
            made.load(from: savedSummaries)
            smart = made
        }
        return smart
    }

    private func cancelSearches() {
        pendingSearch?.cancel()
        contentSearch?.cancel()
        contentSearch = nil
    }

    public func recordOpen(_ path: String) {
        queue.async { [self] in
            index.recordOpen(path)
            index.save(to: savedFile)  // about 80 ms; a crash or force quit would otherwise forget every open since launch
        }
    }

    public func save() {
        queue.sync { index.save(to: savedFile) }
    }

    private func handle(_ changes: FolderWatcher.Changes) {
        index.apply(changes)
        if changes.historyDone {
            index.save(to: savedFile)  // so the next start replays only what happens from now on, even if TinyFind is killed
        }
        let lost = changes.historyLost ? index.roots : changes.foldersToRescan
        guard !lost.isEmpty else { return }
        catchUpPaths.formUnion(lost)
        catchUpSoon()
    }

    /// macOS lost track of some changes: find them by folder modified times.
    /// A busy disk drops events in bursts, so this waits until 2 s pass without a drop, but never more than a minute.
    private func catchUpSoon() {
        catchUp?.cancel()
        let firstDrop = firstDropTime ?? Date()
        firstDropTime = firstDrop
        let wait = min(2, max(0, 60 - Date().timeIntervalSince(firstDrop)))
        let work = DispatchWorkItem(qos: .utility, flags: .enforceQoS) { [self] in
            index.refreshChangedFolders(under: Array(catchUpPaths))
            index.save(to: savedFile)
            catchUpPaths = []
            firstDropTime = nil
            reportUpdate()
        }
        catchUp = work
        queue.asyncAfter(deadline: .now() + wait, execute: work)
    }

    private func reportUpdate() {
        let count = index.count
        DispatchQueue.main.async { self.onUpdate?(count) }
    }
}
