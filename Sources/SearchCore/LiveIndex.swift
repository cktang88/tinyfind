import Foundation

/// The index kept current while the app runs: loads the saved copy, follows file events, and saves.
/// The index is only touched on one queue. Searches wait for small updates there, never for a rebuild.
public final class LiveIndex {
    public var onUpdate: ((_ fileCount: Int) -> Void)?  // called on the main thread

    private let root: String
    private let savedFile: URL
    private let queue = DispatchQueue(label: "index", qos: .userInitiated)
    private let events = DispatchQueue(label: "file events", qos: .utility)
    private var index: FileIndex
    private var watcher: FolderWatcher?
    private var pendingSearch: DispatchWorkItem?  // main thread only

    private var rebuildWanted = false
    private var rebuilding = false
    private var lastRebuild = Date.distantPast
    private var changedWhileRebuilding: [String] = []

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
        if changes.historyLost || changes.foldersToRescan.contains(root) {
            rebuildWanted = true
        }
        if rebuilding {
            changedWhileRebuilding += changes.folders + changes.foldersToRescan
        }
        index.apply(changes)
        if rebuildWanted {
            rebuildInBackground()
        }
    }

    /// For when macOS lost track of changes. Builds a fresh index at low priority (the efficiency cores)
    /// while the current one keeps answering, then swaps it in. At most once every 10 minutes.
    private func rebuildInBackground() {
        guard !rebuilding, Date().timeIntervalSince(lastRebuild) > 600 else { return }
        rebuildWanted = false
        rebuilding = true
        changedWhileRebuilding = []
        DispatchQueue.global(qos: .utility).async { [self] in
            let fresh = FileIndex(root: root)
            fresh.rebuild()
            queue.async { [self] in
                fresh.refresh(changedWhileRebuilding)
                index = fresh
                rebuilding = false
                lastRebuild = Date()
                index.save(to: savedFile)
                reportUpdate()
            }
        }
    }

    private func reportUpdate() {
        let count = index.count
        DispatchQueue.main.async { self.onUpdate?(count) }
    }
}
