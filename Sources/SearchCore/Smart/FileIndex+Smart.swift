import Foundation

extension FileIndex {
    /// Every indexed file, not folder, with its modified time.
    public func files() -> [(path: String, modified: Date)] {
        entries.indices.compactMap { i in
            let entry = entries[i]
            guard !entry.isGone, !entry.isFolder, entry.parent >= 0 else { return nil }
            return (path(of: Int32(i)), Date(timeIntervalSince1970: TimeInterval(entry.modified)))
        }
    }
}
