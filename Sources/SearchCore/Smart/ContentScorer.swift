import Foundation

/// How well one file's text matches the described contents.
public struct ContentMatch: Equatable {
    /// Higher is better. Zero means none of the words were found. Only compare scores from the same call.
    public var score: Double
    /// How many of the described words the text holds. "Latest" sorts by date only among files finding the most.
    public var wordsFound: Int
    /// The line that best shows why the file matched, for showing under its name.
    public var snippet: String?

    public init(score: Double, wordsFound: Int, snippet: String?) {
        self.score = score
        self.wordsFound = wordsFound
        self.snippet = snippet
    }

    public static let none = ContentMatch(score: 0, wordsFound: 0, snippet: nil)
}

/// Scores candidate files against the described contents. Files are scored together, so a scorer can weigh
/// words by how rare they are among the candidates, or run a model over the whole batch at once.
/// A future MLX scorer (dense or late-interaction embeddings) fits behind this same call.
public protocol ContentScoring {
    /// One match per text, in the same order. A nil text (unreadable file) gets `.none`.
    func score(_ texts: [String?], against words: [String]) -> [ContentMatch]
}

/// Classic keyword scoring (BM25) with light word-ending folding, so "pharmacist" matches "pharmacy".
/// Fast and needs no model. Files holding more of the described words always rank above files holding fewer.
public struct KeywordScorer: ContentScoring {
    /// BM25's usual settings: how quickly repeats of a word stop adding score, and how much long texts are discounted.
    var termSaturation = 1.2
    var lengthDiscount = 0.75

    public init() {}

    public func score(_ texts: [String?], against words: [String]) -> [ContentMatch] {
        let wanted = unique(words.map(stem))
        guard !wanted.isEmpty else { return texts.map { _ in .none } }
        let documents = texts.map { $0.map(Document.init) }

        let lengths = documents.compactMap { $0?.stems.count }
        let averageLength = max(1, Double(lengths.reduce(0, +)) / Double(max(1, lengths.count)))
        let rarity = Dictionary(uniqueKeysWithValues: wanted.map { word in
            let holding = documents.filter { $0?.counts[word] != nil }.count
            return (word, inverseDocumentFrequency(holding: holding, of: documents.count))
        })

        return documents.map { document in
            guard let document else { return .none }
            let found = wanted.filter { document.counts[$0] != nil }
            guard !found.isEmpty else { return .none }
            let lengthFactor = 1 - lengthDiscount + lengthDiscount * Double(document.stems.count) / averageLength
            let relevance = found.reduce(0.0) { total, word in
                let count = Double(document.counts[word]!)
                return total + rarity[word]! * count * (termSaturation + 1) / (count + termSaturation * lengthFactor)
            }
            // Each word found is worth a whole step, so coverage always beats repetition.
            // BM25 alone could rank a file saying "pharmacy" 40 times above one holding every described word.
            let coverage = Double(found.count)
            return ContentMatch(score: coverage * 1000 + relevance, wordsFound: found.count, snippet: document.bestLine(for: Set(found)))
        }
    }

    /// The BM25 weight for a word in `holding` of `total` files: rare words count more, and it never goes below zero.
    private func inverseDocumentFrequency(holding: Int, of total: Int) -> Double {
        log(1 + (Double(total - holding) + 0.5) / (Double(holding) + 0.5))
    }
}

/// A text split into lines and folded words, ready to score.
private struct Document {
    let lines: [Substring]
    let stems: [String]
    let counts: [String: Int]

    init(_ text: String) {
        lines = text.split(whereSeparator: \.isNewline)
        stems = SmartQueryParser.words(in: text).map(stem)
        counts = stems.reduce(into: [:]) { $0[$1, default: 0] += 1 }
    }

    /// The line holding the most of the found words, shortened around the first one so it fits on a row.
    func bestLine(for found: Set<String>) -> String? {
        var best: (line: Substring, hits: Int)?
        for line in lines {
            let hits = Set(SmartQueryParser.words(in: String(line)).map(stem)).intersection(found).count
            if hits > (best?.hits ?? 0) { best = (line, hits) }
        }
        guard let best else { return nil }
        return shorten(String(best.line), around: found)
    }

    /// Up to `maxLength` characters, starting a little before the first found word, with spaces tidied.
    private func shorten(_ line: String, around found: Set<String>, maxLength: Int = 140) -> String {
        let tidy = line.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard tidy.count > maxLength else { return tidy }
        let lineWords = tidy.split(separator: " ")
        let firstHit = lineWords.firstIndex { word in
            SmartQueryParser.words(in: String(word)).contains { found.contains(stem($0)) }
        } ?? 0
        let start = max(0, firstHit - 4)  // a few words of lead-in reads better than starting on the match
        let shortened = lineWords[start...].joined(separator: " ")
        return (start > 0 ? "…" : "") + String(shortened.prefix(maxLength)) + (shortened.count > maxLength ? "…" : "")
    }
}

/// Folds common English word endings, so "pharmacy", "pharmacies" and "pharmacist" share one stem,
/// and "nurse", "nurses" and "nursing" another: a final "e" goes too, or "nurse" would never meet "nurs".
/// Deliberately small: it only needs to line up words between a description and a file, not be correct English.
func stem(_ word: String) -> String {
    for ending in stemEndings where word.count - ending.count >= 4 && word.hasSuffix(ending) {
        return String(word.dropLast(ending.count))
    }
    return word
}

/// Longest first, so "ations" is tried before "s".
private let stemEndings = ["ations", "ation", "ings", "ists", "ing", "ist", "ies", "ied", "es", "ed", "er", "s", "y", "e"]
