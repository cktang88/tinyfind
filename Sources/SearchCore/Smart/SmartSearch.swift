import Foundation

/// One file found by a described search.
public struct SmartResult: Equatable {
    public let path: String
    /// The line in the file that best matches the description, if its contents were searched.
    public let snippet: String?

    public init(path: String, snippet: String?) {
        self.path = path
        self.snippet = snippet
    }
}

/// Finds a file from a description of it, in two steps:
/// 1. Candidates: files whose names fit the remembered name words, found by the name index (`FileIndex.smartCandidates`).
/// 2. Ranking: read the start of each candidate's text and score it against the described contents.
///
/// Each part sits behind a small type so it can be swapped alone: the parser for a local language model,
/// the scorer for MLX embeddings. Safe to call from any thread; the name index step must run on the index's queue.
public final class SmartSearch {
    public let parser: SmartQueryParser
    public let reader: TextReading
    public let scorer: ContentScoring
    /// How many files the name step may hand over. Reading is the slow part, so this bounds a search's time.
    public let maxCandidates: Int
    /// How much of each file is read. About two pages: enough to tell what a file is about.
    public let maxCharacters: Int
    private let cache = TextCache()

    public init(parser: SmartQueryParser = SmartQueryParser(), reader: TextReading = FileTextReader(),
                scorer: ContentScoring = KeywordScorer(), maxCandidates: Int = 200, maxCharacters: Int = 8_000) {
        self.parser = parser
        self.reader = reader
        self.scorer = scorer
        self.maxCandidates = maxCandidates
        self.maxCharacters = maxCharacters
    }

    public func parse(_ description: String) -> SmartQuery {
        parser.parse(description)
    }

    /// Orders candidate paths (best name matches first) by how well their contents fit the query.
    /// Returns nil if cancelled partway, so a stale search never shows.
    public func rank(_ paths: [String], for query: SmartQuery, limit: Int = 50,
                     isCancelled: @escaping () -> Bool = { false }) -> [SmartResult]? {
        let files = existingFiles(paths, kinds: query.extensions)
        guard !query.contentWords.isEmpty else {
            let ordered = query.newestFirst ? files.sorted(by: newerFirst) : files
            return ordered.prefix(limit).map { SmartResult(path: $0.path, snippet: nil) }
        }

        guard let texts = readTexts(of: files, isCancelled: isCancelled) else { return nil }
        let matches = scorer.score(texts, against: query.contentWords)
        guard !isCancelled() else { return nil }

        let ranked = zip(files, matches).enumerated().sorted { a, b in
            let (aFile, aMatch) = a.element, (bFile, bMatch) = b.element
            // Files whose contents match come first. Unmatched ones stay, below, since a file's text may be unreadable.
            if (aMatch.score > 0) != (bMatch.score > 0) { return aMatch.score > 0 }
            if aMatch.wordsFound != bMatch.wordsFound { return aMatch.wordsFound > bMatch.wordsFound }
            // "Latest": among files holding as many of the words, the newest wins, not the one saying them most.
            if query.newestFirst && aFile.modified != bFile.modified { return aFile.modified > bFile.modified }
            if aMatch.score != bMatch.score { return aMatch.score > bMatch.score }
            return a.offset < b.offset  // the name step's order breaks ties
        }
        return ranked.prefix(limit).map { SmartResult(path: $0.element.0.path, snippet: $0.element.1.snippet) }
    }

    private struct File {
        let path: String
        let modified: Date
    }

    private func newerFirst(_ a: File, _ b: File) -> Bool { a.modified > b.modified }

    /// The paths that are still regular files of a wanted kind, with their modified dates. Folders and apps drop out.
    private func existingFiles(_ paths: [String], kinds: Set<String>) -> [File] {
        unique(paths).prefix(maxCandidates).compactMap { path in
            guard kinds.isEmpty || kinds.contains((path as NSString).pathExtension.lowercased()),
                  let attributes = try? FileManager.default.attributesOfItem(atPath: path),
                  attributes[.type] as? FileAttributeType == .typeRegular,
                  let modified = attributes[.modificationDate] as? Date
            else { return nil }
            return File(path: path, modified: modified)
        }
    }

    /// Reads every file on all cores, from the cache when the file has not changed. Nil if cancelled.
    private func readTexts(of files: [File], isCancelled: @escaping () -> Bool) -> [String?]? {
        var texts = [String?](repeating: nil, count: files.count)
        texts.withUnsafeMutableBufferPointer { texts in
            DispatchQueue.concurrentPerform(iterations: files.count) { i in
                guard !isCancelled() else { return }
                let file = files[i]
                if let cached = cache.text(for: file.path, modified: file.modified) {
                    texts[i] = cached
                } else {
                    let text = reader.text(at: file.path, maxCharacters: maxCharacters)
                    cache.store(text, for: file.path, modified: file.modified)
                    texts[i] = text
                }
            }
        }
        return isCancelled() ? nil : texts
    }
}

/// A flag one thread sets to stop work running on others. Checked often, so it stays cheap.
public final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    public init() {}

    public var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    public func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }
}
