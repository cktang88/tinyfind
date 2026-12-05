import Foundation

/// Keeps text already read from files, so searching the same files again skips the disk.
/// An entry counts only while the file keeps the modified date it had when read; an edited file is read again.
/// Safe to use from many threads at once. macOS drops entries on its own when memory runs low.
final class TextCache {
    private final class Entry {
        let modified: Date
        let text: String?  // nil: the file has no readable text, which is worth remembering too

        init(modified: Date, text: String?) {
            self.modified = modified
            self.text = text
        }
    }

    private let entries = NSCache<NSString, Entry>()

    init(maxFiles: Int = 2_000) {
        entries.countLimit = maxFiles
    }

    /// The cached result for a file as it was at `modified`, or nil when nothing current is cached.
    /// The outer optional says whether the cache knows; the inner one whether the file has text.
    func text(for path: String, modified: Date) -> String?? {
        guard let entry = entries.object(forKey: path as NSString), entry.modified == modified else { return nil }
        return .some(entry.text)
    }

    func store(_ text: String?, for path: String, modified: Date) {
        entries.setObject(Entry(modified: modified, text: text), forKey: path as NSString)
    }
}
