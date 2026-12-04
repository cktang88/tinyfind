import CoreServices
import Foundation

/// Tells you which folders under a path changed, using macOS file system events (FSEvents).
/// macOS keeps this history across restarts, so starting from a saved event id replays what was missed.
public final class FolderWatcher {
    public struct Changes {
        public let folders: [String]
        public let lastEventID: FSEventStreamEventId
        public let needsFullRescan: Bool  // macOS lost track of some changes
    }

    private var stream: FSEventStreamRef?
    private let onChange: (Changes) -> Void

    public init(path: String, since eventID: FSEventStreamEventId, queue: DispatchQueue, onChange: @escaping (Changes) -> Void) {
        self.onChange = onChange
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, ids in
            let watcher = Unmanaged<FolderWatcher>.fromOpaque(info!).takeUnretainedValue()
            let paths = unsafeBitCast(paths, to: NSArray.self) as! [String]
            let lost = FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged | kFSEventStreamEventFlagEventIdsWrapped)
            watcher.onChange(Changes(
                folders: paths.map { $0.hasSuffix("/") ? String($0.dropLast()) : $0 },
                lastEventID: (0..<count).map { ids[$0] }.max() ?? 0,
                needsFullRescan: (0..<count).contains { flags[$0] & lost != 0 }
            ))
        }
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer)
        stream = FSEventStreamCreate(nil, callback, &context, [path] as CFArray, eventID, 0.5, flags)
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
