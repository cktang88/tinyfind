import Foundation

/// The index kept current while the app runs: loads the saved copy, follows file events, and saves.
/// The index is only touched on one queue, so searches simply wait for updates there.
public final class LiveIndex {
    public var onUpdate: ((_ fileCount: Int) -> Void)?  // called on the main thread

    private let root: String
    private let savedFile: URL
    private let queue = DispatchQueue(label: "index", qos: .userInitiated)
    private let events = DispatchQueue(label: "file events", qos: .utility)
    private var index: FileIndex
    private var watcher: FolderWatcher?
    private var pendingSearch: DispatchWorkItem?  // main thread only

    public init(root: String, savedFile: URL) {
        self.root = root
        self.savedFile = savedFile
        index = FileIndex(root: root)
    }

    public func start() {
        queue.async { [self] in
            if !index.load(from: savedFile) {
                index.rebuild()
                index.save(to: savedFile)
            }
            // Replays every change since the index was saved, then keeps watching.
            // Events land on their own queue, so a busy index never makes macOS drop them.
            watcher = FolderWatcher(path: root, since: index.eventID, queue: events) { [weak self] changes in
                self?.queue.async { self?.handle(changes) }
            }
            reportUpdate()
        }
    }

    /// Call on the main thread. A search still waiting in the queue is cancelled, so only the latest one runs.
    public func search(_ text: String, then deliver: @escaping ([String]) -> Void) {
        pendingSearch?.cancel()
        let search = DispatchWorkItem { [self] in
            let results = index.search(text)
            DispatchQueue.main.async { deliver(results) }
        }
        pendingSearch = search
        queue.async(execute: search)
    }

    public func save() {
        queue.sync { index.save(to: savedFile) }
    }

    private func handle(_ changes: FolderWatcher.Changes) {
        index.apply(changes)
        if changes.historyLost || changes.foldersToRescan.contains(root) {
            index.refreshChangedFolders()  // macOS lost track of some changes: find them by folder modified times
            reportUpdate()
        }
    }

    private func reportUpdate() {
        let count = index.count
        DispatchQueue.main.async { self.onUpdate?(count) }
    }
}
