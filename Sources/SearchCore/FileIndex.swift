import CoreServices
import Foundation

struct Entry {
    let name: String
    let key: [UInt8]  // lowercased name, what search compares against
    let parent: Int32
    let depth: Int
    let isFolder: Bool
    var modified: UInt32
    var isGone = false
}

/// Every file and folder name under one root folder, kept in memory.
public final class FileIndex {
    public let root: String
    var entries: [Entry] = []
    var folders: [String: Int32] = [:]  // indexed folders by path, for applying changes
    public internal(set) var eventID: FSEventStreamEventId = 0  // every file change up to this one is in the index

    public init(root: String) {
        self.root = root
    }

    public var count: Int { entries.count }

    public func rebuild() {
        eventID = FSEventsGetCurrentEventId()
        entries = []
        folders = [:]
        let top = add(Item(name: root, isFolder: true, modified: 0), parent: -1)
        crawl(top, at: root, rules: [])
    }

    /// Brings the index up to date with a batch of file system events. Lost history is LiveIndex's to handle.
    public func apply(_ changes: FolderWatcher.Changes) {
        refresh(changes.folders)
        changes.foldersToRescan.forEach(rescan)
        eventID = max(eventID, changes.lastEventID)
    }

    func add(_ item: Item, parent: Int32) -> Int32 {
        let depth = parent < 0 ? 0 : entries[Int(parent)].depth + 1
        entries.append(Entry(name: item.name, key: searchKey(item.name), parent: parent, depth: depth, isFolder: item.isFolder, modified: item.modified))
        return Int32(entries.count - 1)
    }

    func path(of index: Int32) -> String {
        var parts: [String] = []
        var current = index
        while current >= 0 {
            parts.append(entries[Int(current)].name)
            current = entries[Int(current)].parent
        }
        return parts.reversed().joined(separator: "/")
    }
}

/// Lowercase with accents removed, so "Café" and "cafe" compare equal. Plain ASCII skips the slow path.
func searchKey(_ text: String) -> [UInt8] {
    let bytes = Array(text.utf8)
    if bytes.allSatisfy({ $0 < 128 }) {
        return bytes.map { (65...90).contains($0) ? $0 + 32 : $0 }
    }
    return Array(text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).utf8)
}
