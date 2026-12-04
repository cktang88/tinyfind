import Foundation

/// The index on disk, so it is built from scratch only once.
/// Layout: event id (8 bytes), count (8), each parent (4 each), each kind (1 each), then names separated by a 0 byte.
/// Kind is 0 for a file, 1 for a folder, 2 for a folder whose contents are indexed.
extension FileIndex {
    public func save(to url: URL) {
        var newIndex = [Int32](repeating: -1, count: entries.count)  // gone entries are dropped, so numbers shift
        var parents: [Int32] = []
        var kinds: [UInt8] = []
        var names: [UInt8] = []
        let indexedFolders = Set(folders.values)
        for (i, entry) in entries.enumerated() where !entry.isGone {
            newIndex[i] = Int32(parents.count)
            parents.append(entry.parent < 0 ? -1 : newIndex[Int(entry.parent)])
            kinds.append(indexedFolders.contains(Int32(i)) ? 2 : entry.isFolder ? 1 : 0)
            names += Array(entry.name.utf8) + [0]
        }
        var data = Data()
        withUnsafeBytes(of: eventID) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt64(parents.count)) { data.append(contentsOf: $0) }
        parents.withUnsafeBytes { data.append(contentsOf: $0) }
        data.append(contentsOf: kinds)
        data.append(contentsOf: names)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    /// Replaces the index with the saved one. Returns false, changing nothing, if there is no usable file for this root.
    public func load(from url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url), data.count >= 16 else { return false }
        return data.withUnsafeBytes { raw in
            let savedEventID = raw.loadUnaligned(fromByteOffset: 0, as: UInt64.self)
            let count = Int(min(raw.loadUnaligned(fromByteOffset: 8, as: UInt64.self), 100_000_000))
            let kindsStart = 16 + count * 4
            let namesStart = kindsStart + count
            guard count > 0, namesStart <= raw.count else { return false }
            let names = raw[namesStart...].split(separator: 0, omittingEmptySubsequences: false)
            guard names.count > count else { return false }

            let loaded = FileIndex(root: root)
            for i in 0..<count {
                let parent = raw.loadUnaligned(fromByteOffset: 16 + i * 4, as: Int32.self)
                guard (i == 0) == (parent == -1), parent >= -1, Int(parent) < i else { return false }
                let name = String(decoding: names[i], as: UTF8.self)
                let kind = raw[kindsStart + i]
                let child = loaded.add(name: name, isFolder: kind > 0, parent: parent)
                if kind == 2 {
                    loaded.folders[loaded.path(of: child)] = child
                }
            }
            guard loaded.entries[0].name == root else { return false }
            entries = loaded.entries
            folders = loaded.folders
            eventID = savedEventID
            return true
        }
    }
}
