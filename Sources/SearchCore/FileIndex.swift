import CoreServices
import Foundation

/// One file or folder. Its name and search key are bytes in FileIndex.text, not strings of their own:
/// a separate string per name took about 300 bytes each, for 650,000 names.
/// Largest fields first, so there is no padding between them: 32 bytes each.
struct Entry {
    let letters: UInt64  // which letters the key holds, see letterMask
    let nameStart: UInt32
    let keyStart: UInt32  // the key is the lowercased name, what search compares against; often the name's own bytes
    let parent: Int32
    var modified: UInt32
    let nameLength: UInt16
    let keyLength: UInt16
    let depth: UInt16
    let isFolder: Bool
    var isGone = false
}

struct OpenHistory {
    let count: UInt16
    let lastOpened: UInt32  // Unix seconds, or zero when an older index did not store the date

    static var now: UInt32 { UInt32(clamping: Int(Date().timeIntervalSince1970)) }

    func frecency(at now: UInt32) -> UInt32 {
        let count = UInt32(count)
        guard lastOpened > 0 else { return count }
        let age = now - min(now, lastOpened)
        // Zoxide's weights scaled by four to preserve fractions with integer comparisons.
        if age < 60 * 60 { return count * 16 }
        if age < 24 * 60 * 60 { return count * 8 }
        if age < 7 * 24 * 60 * 60 { return count * 2 }
        return count
    }
}

/// Every file and folder name under the root folder and the other roots, kept in memory.
/// Each root is a top-level entry: its name is its whole path, and it has no parent.
public final class FileIndex {
    public let root: String
    public let otherRoots: [String]  // like /Applications
    var entries: [Entry] = []
    var text: [UInt8] = []  // every name and search key, back to back
    var folders: [Int: Int32] = [:]  // indexed folders by their path's hash, for applying changes; storing paths took 23 MB
    var openHistory: [Int32: OpenHistory] = [:]
    public internal(set) var eventID: FSEventStreamEventId = 0  // every file change up to this one is in the index
    var appliedEventID: FSEventStreamEventId = 0  // ahead of eventID while lost changes wait for refreshChangedFolders
    var missesChanges = false

    public init(root: String, otherRoots: [String] = []) {
        self.root = root
        self.otherRoots = otherRoots
    }

    var roots: [String] { [root] + otherRoots }

    public var count: Int { entries.count }

    public func rebuild() {
        eventID = FSEventsGetCurrentEventId()
        entries = []
        text = []
        folders = [:]
        openHistory = [:]
        for root in roots {
            crawl(add(Item(name: root, isFolder: true, modified: 0), parent: -1), at: root, rules: [])
        }
    }

    /// Brings the index up to date with a batch of file system events. Lost history is LiveIndex's to handle.
    public func apply(_ changes: FolderWatcher.Changes) {
        refresh(changes.folders)
        appliedEventID = max(appliedEventID, changes.lastEventID)
        missesChanges = missesChanges || changes.historyLost || !changes.foldersToRescan.isEmpty
        if !missesChanges { eventID = max(eventID, appliedEventID) }
    }

    func add(_ item: Item, parent: Int32) -> Int32 {
        let depth = parent < 0 ? 0 : entries[Int(parent)].depth + 1
        let name = Array(item.name.utf8)
        let key = searchKey(item.name)
        let nameStart = UInt32(text.count)
        text += name
        let keyStart = key == name ? nameStart : UInt32(text.count)
        if key != name { text += key }
        entries.append(Entry(letters: letterMask(key), nameStart: nameStart, keyStart: keyStart, parent: parent, modified: item.modified,
                             nameLength: UInt16(name.count), keyLength: UInt16(key.count), depth: depth, isFolder: item.isFolder))
        return Int32(entries.count - 1)
    }

    /// Counts one more open of the file or folder at this path, if it is indexed.
    public func recordOpen(_ path: String) {
        let name = (path as NSString).lastPathComponent
        guard let folder = folder(at: (path as NSString).deletingLastPathComponent),
              let entry = entries.indices.first(where: { entries[$0].parent == folder && !entries[$0].isGone && self.name($0) == name })
        else { return }
        let id = Int32(entry)
        let count = min(openHistory[id]?.count ?? 0, UInt16.max - 1) + 1
        openHistory[id] = OpenHistory(count: count, lastOpened: OpenHistory.now)
    }

    /// The indexed folder at this path, checked against its real path in case two paths share a hash.
    func folder(at path: String) -> Int32? {
        guard let folder = folders[path.hashValue], self.path(of: folder) == path else { return nil }
        return folder
    }

    func name(_ index: Int) -> String {
        let entry = entries[index]
        return String(decoding: text[Int(entry.nameStart)..<Int(entry.nameStart) + Int(entry.nameLength)], as: UTF8.self)
    }

    func path(of index: Int32) -> String {
        var parts: [String] = []
        var current = index
        while current >= 0 {
            parts.append(name(Int(current)))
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

/// One bit per byte value (mod 64). Text can only hold a word if it has every bit the word has,
/// so one AND rules out most names before any letter-by-letter check.
func letterMask(_ bytes: [UInt8]) -> UInt64 {
    bytes.reduce(0) { $0 | (1 << UInt64($1 & 63)) }
}
