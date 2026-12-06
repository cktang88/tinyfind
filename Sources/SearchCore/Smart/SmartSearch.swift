import Foundation

/// Finds a file from a description ("paper that mentions bitter lesson") with the first pass over every indexed file.
/// Each file outside git repos is read and summarized once, then kept until it changes, in memory and on disk.
/// Files in repos count by their path, which is cheap to redo each time. Call from one queue at a time.
public final class SmartSearch {
    private static let exclusion = #/
        (?:
            \b(?i:
                without\s+(?:(?:any\s+)?mentions?\s+of\s+|(?:mentioning|containing|including)\s+|(?!any\b|mentions?\b|mentioning\b|containing\b|including\b))
                | except\s+(?:for\s+|(?!for\b))
                | (?:excluding|exclude|omit|leave\s+out|other\s+than|minus)\s+
                | no\s+(?:mentions?\s+of\s+|(?!mentions?\b))
                | (?:(?:do|does|did|must|should)\s+not|(?:don|doesn|didn|mustn|shouldn)['’]t)\s+(?:include|mention|contain|have)\s+
                | (?:but\s+)?not\s+(?:(?:mentioning|containing|including)\s+|(?!(?:only|just|mentioning|containing|including)\b))
            )
            | (?:^|\s)-(?=[a-zA-Z])
        )
        ([a-zA-Z0-9]+)\b(?![-'][a-zA-Z0-9])
        /#
    private let firstPass: FirstPass
    private let secondPass: SecondPass?  // nil without the converted LFM2.5-ColBERT model: the first pass's order stands
    private let thirdPass: ThirdPass?  // nil without the converted d1-2B model: the second pass's order stands
    private let home: String
    private let reader = FileTextReader()
    private var summaries: [String: FileSummary] = [:]
    private var unsaved = false

    /// Throws when the blink-8M files are not in `modelFolder`.
    public init(modelFolder: URL, home: String) throws {
        firstPass = FirstPass(embedding: try StaticEmbedding(folder: modelFolder.appendingPathComponent("blink-8M")))
        secondPass = (try? ColBERT(folder: modelFolder.appendingPathComponent("lfm2.5-colbert"))).map(SecondPass.init)
        thirdPass = (try? D1(folder: modelFolder.appendingPathComponent("d1-2b"))).map(ThirdPass.init)
        self.home = home
    }

    /// The best files for the description, best first. Nil if cancelled partway.
    public func search(_ description: String, among files: [(path: String, modified: Date, inRepo: Bool)],
                       isCancelled: () -> Bool = { false }) -> [String]? {
        guard let summaries = summarize(files, isCancelled: isCancelled) else { return nil }
        var positive = ""
        var cursor = description.startIndex
        var excluded: Set<String> = []
        for match in description.matches(of: Self.exclusion) {
            let word = match.1.lowercased()
            guard !stems(in: word).isEmpty else { continue }
            excluded.insert(word)
            positive.append(contentsOf: description[cursor..<match.range.lowerBound])
            positive.append(" ")
            cursor = match.range.upperBound
        }
        let ranked: [Int]
        if excluded.isEmpty {
            positive = description
            ranked = firstPass.top(description, in: summaries)
        } else {
            positive.append(contentsOf: description[cursor...])
            let excludedStems = excluded.flatMap(stems(in:))
            let eligible = summaries.indices.filter { i in
                guard !isCancelled(), excludedStems.contains(where: { summaries[i].words.containsSorted($0) }) else { return true }
                let file = files[i]
                if containsAny(excluded, in: label(file.path)) { return false }
                guard !file.inRepo else { return true }
                let text = autoreleasepool { reader.text(at: file.path, maxCharacters: FirstPass.indexedCharacters) ?? "" }
                return !containsAny(excluded, in: text)
            }
            guard !isCancelled() else { return nil }
            ranked = firstPass.top(positive, in: eligible.map { summaries[$0] }).map { eligible[$0] }
        }
        let top = ranked.map { files[$0] }
        guard let secondPass, !top.isEmpty, !isCancelled() else { return top.map(\.path) }
        let candidates = top.map { file in
            Candidate(path: file.path, label: label(file.path), modified: file.modified) { [reader] in
                autoreleasepool { reader.text(at: file.path, maxCharacters: FirstPass.textCharacters) ?? "" }
            }
        }
        guard let order = try? secondPass.order(positive, candidates) else { return top.map(\.path) }
        let decided = thirdPass.flatMap { ranker in
            isCancelled() ? nil : try? ranker.order(positive, candidates, after: order)
        } ?? order
        let byCoverage = FirstPass.prioritizingWordCoverage(decided, wanted: Set(stems(in: positive)), in: ranked.map { summaries[$0] })
        return byCoverage.map { top[$0].path }
    }

    private func label(_ path: String) -> String {
        path.hasPrefix(home + "/") ? String(path.dropFirst(home.count + 1)) : path
    }

    /// Stems narrow down which files to check. Exclude only when the original word is present.
    private func containsAny(_ excluded: Set<String>, in text: String) -> Bool {
        text.lowercased().split { character in
            guard let byte = character.asciiValue else { return true }
            return !(97...122).contains(byte) && !(48...57).contains(byte)
        }.contains { excluded.contains(String($0)) }
    }

    /// Reads files that are new or changed since the last search, so the first search does not wait for them.
    public func update(_ files: [(path: String, modified: Date, inRepo: Bool)]) {
        _ = summarize(files, isCancelled: { false })
    }

    /// Keeps saved copies only if they are from this format and model; otherwise files are read again.
    public func load(from url: URL) {
        summaries = SavedSummaries.load(from: url, dimension: firstPass.embedding.dimension) ?? [:]
        secondPass?.load(from: Self.documentsFile(next: url))
    }

    /// Writes only when something changed since the last save.
    public func save(to url: URL) {
        secondPass?.save(to: Self.documentsFile(next: url))
        guard unsaved else { return }
        SavedSummaries.save(summaries, dimension: firstPass.embedding.dimension, to: url)
        unsaved = false
    }

    /// LFM2.5-ColBERT's document vectors are saved next to the summaries.
    private static func documentsFile(next summaries: URL) -> URL {
        summaries.deletingLastPathComponent().appendingPathComponent("colbert.bin")
    }

    /// Reads and summarizes files not seen before, on every core. Files no longer listed are forgotten.
    private func summarize(_ files: [(path: String, modified: Date, inRepo: Bool)], isCancelled: () -> Bool) -> [FileSummary]? {
        let known = summaries
        var found = [FileSummary?](repeating: nil, count: files.count)
        found.withUnsafeMutableBufferPointer { found in
            DispatchQueue.concurrentPerform(iterations: files.count) { i in
                guard !isCancelled() else { return }
                let (path, modified, inRepo) = files[i]
                if !inRepo, let cached = known[path], cached.modified == modified {
                    found[i] = cached
                    return
                }
                let text = inRepo ? "" : autoreleasepool { reader.text(at: path, maxCharacters: FirstPass.indexedCharacters) ?? "" }
                found[i] = firstPass.summary(path: label(path), text: text, modified: modified, inRepo: inRepo)
            }
        }
        let finished = !isCancelled()
        var kept = finished ? [:] : known
        for i in files.indices where !files[i].inRepo {
            if let summary = found[i] { kept[files[i].path] = summary }
        }
        unsaved = unsaved || kept.count != known.count || kept.contains { known[$0.key]?.modified != $0.value.modified }
        summaries = kept
        return finished ? found.map { $0! } : nil
    }
}

/// A flag one thread sets to stop work running on others.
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
