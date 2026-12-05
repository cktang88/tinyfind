import CoreServices
import Foundation

/// Tells you which folders under some paths changed, using macOS file system events (FSEvents).
/// macOS keeps this history across restarts, so starting from a saved event id replays what was missed.
public final class FolderWatcher {
    public struct Changes {
        public let folders: [String]  // something directly inside these changed
        public let foldersToRescan: [String]  // too much changed inside these to list it, so look through all of it
        public let lastEventID: FSEventStreamEventId
        public let historyLost: Bool  // macOS lost track of changes, so every folder needs checking
        public let historyDone: Bool  // everything that happened before the watch started has now been replayed

        public init(folders: [String], foldersToRescan: [String] = [], lastEventID: FSEventStreamEventId, historyLost: Bool = false, historyDone: Bool = false) {
            (self.folders, self.foldersToRescan, self.lastEventID, self.historyLost, self.historyDone) = (folders, foldersToRescan, lastEventID, historyLost, historyDone)
        }
    }

    private var stream: FSEventStreamRef?
    private let onChange: (Changes) -> Void

    public init(paths: [String], since eventID: FSEventStreamEventId, queue: DispatchQueue, onChange: @escaping (Changes) -> Void) {
        self.onChange = onChange
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, ids in
            let watcher = Unmanaged<FolderWatcher>.fromOpaque(info!).takeUnretainedValue()
            let paths = unsafeBitCast(paths, to: NSArray.self) as! [String]
            let folders = paths.map { $0.hasSuffix("/") ? String($0.dropLast()) : $0 }
            let has = { (i: Int, flag: Int) in flags[i] & FSEventStreamEventFlags(flag) != 0 }
            let lost = kFSEventStreamEventFlagUserDropped | kFSEventStreamEventFlagKernelDropped
                | kFSEventStreamEventFlagEventIdsWrapped | kFSEventStreamEventFlagRootChanged
            watcher.onChange(Changes(
                folders: folders,
                foldersToRescan: (0..<count).filter { has($0, kFSEventStreamEventFlagMustScanSubDirs) }.map { folders[$0] },
                lastEventID: (0..<count).map { ids[$0] }.max() ?? 0,
                historyLost: (0..<count).contains { has($0, lost) },
                historyDone: (0..<count).contains { has($0, kFSEventStreamEventFlagHistoryDone) }
            ))
        }
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer)
        stream = FSEventStreamCreate(nil, callback, &context, paths as CFArray, eventID, 0.5, flags)
        FSEventStreamSetDispatchQueue(stream!, queue)
        FSEventStreamStart(stream!)
    }

    deinit {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }
}
