import Foundation

/// The index on disk, so it is built from scratch only once.
/// Layout: format (8 bytes), event id (8), count (8), each parent (4 each), each modified time (4 each), each open count (2 each),
/// each kind (1 each), then names separated by a 0 byte.
/// Kind is 0 for a file, 1 for a folder, 2 for a folder whose contents are indexed.
private let format: UInt64 = 3
extension FileIndex {
    public func save(to url: URL) {
        var newIndex = [Int32](repeating: -1, count: entries.count)  // gone entries are dropped, so numbers shift
        var parents: [Int32] = []
        var modified: [UInt32] = []
        var openCounts: [UInt16] = []
        var kinds: [UInt8] = []
        var names: [UInt8] = []
        let indexedFolders = Set(folders.values)
        for (i, entry) in entries.enumerated() where !entry.isGone {
            newIndex[i] = Int32(parents.count)
            parents.append(entry.parent < 0 ? -1 : newIndex[Int(entry.parent)])
            modified.append(entry.modified)
            openCounts.append(opens[Int32(i)] ?? 0)
            kinds.append(indexedFolders.contains(Int32(i)) ? 2 : entry.isFolder ? 1 : 0)
            names += text[Int(entry.nameStart)..<Int(entry.nameStart) + Int(entry.nameLength)] + [0]
        }
        var data = Data()
        withUnsafeBytes(of: format) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: eventID) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt64(parents.count)) { data.append(contentsOf: $0) }
        parents.withUnsafeBytes { data.append(contentsOf: $0) }
        modified.withUnsafeBytes { data.append(contentsOf: $0) }
        openCounts.withUnsafeBytes { data.append(contentsOf: $0) }
        data.append(contentsOf: kinds)
        data.append(contentsOf: names)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    /// Replaces the index with the saved one. Returns false, changing nothing, if there is no usable file for these roots.
    public func load(from url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url), data.count >= 24 else { return false }
        return data.withUnsafeBytes { raw in
            guard raw.loadUnaligned(fromByteOffset: 0, as: UInt64.self) == format else { return false }
            let savedEventID = raw.loadUnaligned(fromByteOffset: 8, as: UInt64.self)
            let count = Int(min(raw.loadUnaligned(fromByteOffset: 16, as: UInt64.self), 100_000_000))
            let modifiedStart = 24 + count * 4
            let opensStart = modifiedStart + count * 4
            let kindsStart = opensStart + count * 2
            let namesStart = kindsStart + count
            guard count > 0, namesStart <= raw.count else { return false }
            let names = raw[namesStart...].split(separator: 0, omittingEmptySubsequences: false)
            guard names.count > count else { return false }

            let loaded = FileIndex(root: root)
            for i in 0..<count {
                let parent = raw.loadUnaligned(fromByteOffset: 24 + i * 4, as: Int32.self)
                guard i > 0 || parent == -1, parent >= -1, Int(parent) < i else { return false }
                let name = String(decoding: names[i], as: UTF8.self)
                let kind = raw[kindsStart + i]
                let modified = raw.loadUnaligned(fromByteOffset: modifiedStart + i * 4, as: UInt32.self)
                let openCount = raw.loadUnaligned(fromByteOffset: opensStart + i * 2, as: UInt16.self)
                if openCount > 0 { loaded.opens[Int32(i)] = openCount }
                let child = loaded.add(Item(name: name, isFolder: kind > 0, modified: modified), parent: parent)
                if kind == 2 {
                    loaded.folders[loaded.path(of: child).hashValue] = child
                }
            }
            guard loaded.entries.indices.filter({ loaded.entries[$0].parent < 0 }).map(loaded.name) == roots else { return false }
            entries = loaded.entries
            text = loaded.text
            folders = loaded.folders
            opens = loaded.opens
            eventID = savedEventID
            return true
        }
    }
}
