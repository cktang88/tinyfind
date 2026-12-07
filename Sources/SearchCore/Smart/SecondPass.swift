import Foundation

/// One first-pass file, for the second pass. `text` is read only when the file is not cached yet.
public struct Candidate {
    public let path: String
    public let label: String  // the path as the models see it
    public let modified: Date
    public let text: () -> String

    public init(path: String, label: String, modified: Date, text: @escaping () -> String) {
        self.path = path
        self.label = label
        self.modified = modified
        self.text = text
    }
}

/// One file as LFM2.5-ColBERT encoded it: its token vectors one after another as 16-bit floats, and the text the date rules read.
public struct EncodedDocument: Equatable {
    public let modified: Date
    public var used: Date  // the least recently used documents are dropped first
    public let text: String
    public let vectors: [UInt16]

    public init(modified: Date, used: Date, text: String, vectors: [UInt16]) {
        self.modified = modified
        self.used = used
        self.text = text
        self.vectors = vectors
    }

    var bytes: Int { vectors.count * 2 + text.utf8.count }
}

/// Orders the first pass's files by LFM2.5-ColBERT MaxSim fused with the first pass's own order, then applies the date words.
/// MaxSim sees only the start of each file and weighs every query word alike, so it refines the first pass rather than
/// replacing it: a file the first pass found by a rare word deep in its text keeps that evidence.
/// Each file is encoded once and kept until it changes, in memory and on disk, up to a size cap. Call from one queue at a time.
public final class SecondPass {
    static let documentCharacters = 2000  // the model's 512-token limit still cuts most texts
    public static let maxDocuments = 50_000
    public static let maxBytes = 300_000_000

    private let colbert: ColBERT
    private var documents: [String: EncodedDocument] = [:]
    private var unsaved = false

    public init(colbert: ColBERT) {
        self.colbert = colbert
    }

    /// Indexes of the candidates, best first. `candidates` come in the first pass's order, best first; ties after fusion
    /// go to MaxSim's order. Without `today`, date words are ignored.
    public func order(_ description: String, _ candidates: [Candidate], today: Date? = Date()) throws -> [Int] {
        let query = try colbert.queryVectors(description)
        let documents = try encode(candidates)
        let combined = Self.combined(documents.map { ColBERT.maxSim(query, tokenVectors($0.vectors)) })
        guard let today, let rule = DateRule(description, today: today) else { return combined }
        return rule.reorder(combined, modified: { candidates[$0].modified }, text: { documents[$0].text })
    }

    /// The candidates' indexes, best first, from their MaxSim scores and their place in the first pass's order
    /// (the candidates' own order), by reciprocal rank fusion. A tie goes to MaxSim's order.
    public static func combined(_ scores: [Float]) -> [Int] {
        let byScore = scores.indices.sorted { scores[$0] != scores[$1] ? scores[$0] > scores[$1] : $0 < $1 }
        return fused([byScore, Array(scores.indices)])
    }

    /// Keeps a saved copy only if it is from this format; otherwise files are encoded again.
    public func load(from url: URL) {
        documents = SavedDocuments.load(from: url) ?? [:]
    }

    /// Writes only when something was encoded since the last save. Deleted files are dropped.
    public func save(to url: URL) {
        guard unsaved else { return }
        documents = documents.filter { FileManager.default.fileExists(atPath: $0.key) }
        SavedDocuments.save(documents, to: url)
        unsaved = false
    }

    /// Reads and encodes the candidates not cached yet, on every core.
    private func encode(_ candidates: [Candidate]) throws -> [EncodedDocument] {
        let known = documents, now = Date()
        var found = [EncodedDocument?](repeating: nil, count: candidates.count)
        found.withUnsafeMutableBufferPointer { found in
            DispatchQueue.concurrentPerform(iterations: candidates.count) { i in
                let candidate = candidates[i]
                if let cached = known[candidate.path], cached.modified == candidate.modified {
                    found[i] = cached
                    return
                }
                found[i] = try? encode(candidate)
            }
        }
        unsaved = unsaved || candidates.contains { known[$0.path]?.modified != $0.modified }
        guard found.allSatisfy({ $0 != nil }) else { throw ModelError.unexpected("ColBERT could not encode a file") }
        for i in candidates.indices {
            found[i]!.used = now
            documents[candidates[i].path] = found[i]!
        }
        documents = Self.withinCap(documents)
        return found.map { $0! }
    }

    private func encode(_ candidate: Candidate) throws -> EncodedDocument {
        let text = prefix(candidate.text(), FirstPass.textCharacters)
        let day = candidate.modified.formatted(.iso8601.year().month().day())
        let vectors = try colbert.documentVectors("\(candidate.label) (edited \(day))\n" + prefix(text, Self.documentCharacters))
        guard vectors.allSatisfy({ $0.count == ColBERT.vectorLength }) else { throw ModelError.unexpected("ColBERT vectors have the wrong size") }
        return EncodedDocument(modified: candidate.modified, used: Date(), text: text, vectors: halfFloats(vectors.flatMap { $0 }))
    }

    private func tokenVectors(_ halves: [UInt16]) -> [[Float]] {
        let floats = floats(fromHalves: halves)
        return stride(from: 0, to: floats.count, by: ColBERT.vectorLength).map { Array(floats[$0..<$0 + ColBERT.vectorLength]) }
    }

    /// Drops the least recently used documents until both caps hold.
    public static func withinCap(_ documents: [String: EncodedDocument], maxDocuments: Int = maxDocuments,
                                 maxBytes: Int = maxBytes) -> [String: EncodedDocument] {
        var bytes = 0
        let newestFirst = documents.sorted { $0.value.used > $1.value.used }
        let kept = newestFirst.prefix { entry in
            bytes += entry.value.bytes
            return bytes <= maxBytes
        }.prefix(maxDocuments)
        return Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
    }
}

/// The first characters of a text, counted as Unicode scalars like Python counts them.
func prefix(_ text: String, _ count: Int) -> String {
    String(String.UnicodeScalarView(text.unicodeScalars.prefix(count)))
}

/// Simple date words: "last week" wants files edited 4 to 14 days ago, "last year", "this year" or "2025" wants files
/// edited that year or naming it in their text, "latest" or "newest" sorts the top 5 newest first.
public enum DateRule {
    case newest
    case year(Int)
    case days(from: Date, to: Date)

    public init?(_ description: String, today: Date) {
        let text = description.lowercased()
        let year = utc.component(.year, from: today)
        func has(_ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }
        if has(#"\blast week'?s?\b"#) {
            let day = utc.startOfDay(for: today)
            self = .days(from: utc.date(byAdding: .day, value: -14, to: day)!, to: utc.date(byAdding: .day, value: -4, to: day)!)
        } else if text.contains("last year") {
            self = .year(year - 1)
        } else if text.contains("this year") {
            self = .year(year)
        } else if let match = text.range(of: #"\b20[12]\d\b"#, options: .regularExpression) {
            self = .year(Int(text[match])!)
        } else if has(#"\b(latest|newest|recent|most recent|current)\b"#) {
            self = .newest
        } else {
            return nil
        }
    }

    public func reorder(_ order: [Int], modified: (Int) -> Date, text: (Int) -> String) -> [Int] {
        func day(_ i: Int) -> Date { utc.startOfDay(for: modified(i)) }
        switch self {
        case .newest:
            let head = order.prefix(5).enumerated().sorted { a, b in
                day(a.element) != day(b.element) ? day(a.element) > day(b.element) : a.offset < b.offset
            }.map(\.element)
            return head + order.dropFirst(5)
        case .year(let year):
            return stablePartition(order) { utc.component(.year, from: modified($0)) == year || text($0).contains(String(year)) }
        case .days(let from, let to):
            return stablePartition(order) { (from...to).contains(day($0)) }
        }
    }

    private func stablePartition(_ order: [Int], fits: (Int) -> Bool) -> [Int] {
        order.filter(fits) + order.filter { !fits($0) }
    }
}

private let utc: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}()
