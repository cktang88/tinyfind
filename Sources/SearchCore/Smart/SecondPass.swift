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

/// Orders the first pass's files by LFM2.5-ColBERT MaxSim, then applies the date words in the description.
/// Each file is encoded once and kept in memory until it changes. Safe to call from any thread.
public final class SecondPass {
    static let documentCharacters = 1200

    private struct Document {
        let modified: Date
        let text: String
        let vectors: [[Float]]
    }

    private let colbert: ColBERT
    private let lock = NSLock()
    private var documents: [String: Document] = [:]

    public init(colbert: ColBERT) {
        self.colbert = colbert
    }

    /// Indexes of the candidates, best first. Without `today`, date words are ignored.
    public func order(_ description: String, _ candidates: [Candidate], today: Date? = Date()) throws -> [Int] {
        let query = try colbert.queryVectors(description)
        let documents = try candidates.map(document)
        let scores = documents.map { ColBERT.maxSim(query, $0.vectors) }
        let byScore = candidates.indices.sorted { scores[$0] != scores[$1] ? scores[$0] > scores[$1] : $0 < $1 }
        guard let today, let rule = DateRule(description, today: today) else { return byScore }
        return rule.reorder(byScore, modified: { candidates[$0].modified }, text: { documents[$0].text })
    }

    private func document(for candidate: Candidate) throws -> Document {
        lock.lock()
        let cached = documents[candidate.path]
        lock.unlock()
        if let cached, cached.modified == candidate.modified { return cached }
        let text = prefix(candidate.text(), FirstPass.textCharacters)
        let day = candidate.modified.formatted(.iso8601.year().month().day())
        let vectors = try colbert.documentVectors("\(candidate.label) (edited \(day))\n" + prefix(text, Self.documentCharacters))
        let document = Document(modified: candidate.modified, text: text, vectors: vectors)
        lock.lock()
        documents[candidate.path] = document
        lock.unlock()
        return document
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
