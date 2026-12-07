import Foundation

/// Asks d1 which of the second pass's top 5 files the description wants, and orders those 5 by its answer.
public final class ThirdPass {
    public static let count = 5
    static let cardCharacters = 2000

    private let d1: D1

    public init(d1: D1) {
        self.d1 = d1
    }

    /// The candidates' indexes, best first: the first 5 of `order` by d1's probability, then the rest of `order`.
    public func order(_ description: String, _ candidates: [Candidate], after order: [Int], today: Date = Date()) throws -> [Int] {
        let top = Array(order.prefix(Self.count))
        let probabilities = try self.probabilities(description, top.map { candidates[$0] }, today: today)
        let byProbability = top.indices.sorted { probabilities[$0] != probabilities[$1] ? probabilities[$0] > probabilities[$1] : $0 < $1 }
        return byProbability.map { top[$0] } + order.dropFirst(Self.count)
    }

    /// Shows d1 each file's text, less of it when all of it would not fit: its start, then the passages with the
    /// description's words, so d1 sees why the file matched even when the match is past the start.
    public func probabilities(_ description: String, _ files: [Candidate], today: Date = Date()) throws -> [Double] {
        let texts = files.map { $0.text() }
        let wanted = Set(stems(in: description))
        let instructions = "Today is \(day(today)). Which file is the one wanted by this file search: \"\(description)\"?"
        for characters in [Self.cardCharacters, 1000, 500, 200] {
            let state = files.indices.map { i in
                "[\(i + 1)] \(files[i].label) (edited \(day(files[i].modified)))\n\(trimmed(excerpt(texts[i], around: wanted, characters: characters)))\n"
            }.joined(separator: "\n")
            if let probabilities = try d1.choose(instructions, options: files.map(\.label), state: state) { return probabilities }
        }
        throw ModelError.unexpected("the file names alone are too long for d1")
    }

    private func day(_ date: Date) -> String {
        date.formatted(.iso8601.year().month().day())
    }
}

/// At most `characters` of a text, counted as Unicode scalars: the whole text when it fits, else its first half-budget and
/// then the passages around words with the `wanted` stems further in, the first passage of each word not yet shown first.
public func excerpt(_ text: String, around wanted: Set<UInt64>, characters: Int) -> String {
    let scalars = Array(text.unicodeScalars)
    guard scalars.count > characters, !wanted.isEmpty else { return prefix(text, characters) }
    func string(_ range: Range<Int>) -> String { String(String.UnicodeScalarView(scalars[range])) }
    func isLetterOrDigit(_ scalar: Unicode.Scalar) -> Bool {
        ("a"..."z").contains(scalar) || ("A"..."Z").contains(scalar) || ("0"..."9").contains(scalar)
    }
    let opening = characters / 2, radius = max(20, characters / 10), separator = "\n…\n"
    var hits: [(range: Range<Int>, stem: UInt64)] = []
    var start: Int?
    for i in 0...scalars.count {
        if i < scalars.count, isLetterOrDigit(scalars[i]) {
            if start == nil { start = i }
        } else if let first = start {
            if first >= opening, let stem = stems(in: string(first..<i)).first, wanted.contains(stem) { hits.append((first..<i, stem)) }
            start = nil
        }
    }
    var shown = Set(stems(in: string(0..<opening)))
    var order: [Int] = []
    for (i, hit) in hits.enumerated() where !shown.contains(hit.stem) {
        shown.insert(hit.stem)
        order.append(i)
    }
    let firsts = Set(order)
    order += hits.indices.filter { !firsts.contains($0) }
    var budget = characters - opening
    var windows: [Range<Int>] = []
    for i in order {
        let word = hits[i].range
        guard !windows.contains(where: { $0.contains(word.lowerBound) && $0.contains(word.upperBound - 1) }) else { continue }
        let window = max(opening, word.lowerBound - radius)..<min(scalars.count, word.upperBound + radius)
        guard window.count + separator.unicodeScalars.count <= budget else { continue }
        windows.append(window)
        budget -= window.count + separator.unicodeScalars.count
    }
    guard !windows.isEmpty else { return prefix(text, characters) }
    var merged: [Range<Int>] = []
    for window in windows.sorted(by: { $0.lowerBound < $1.lowerBound }) {
        if let last = merged.last, window.lowerBound <= last.upperBound {
            merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, window.upperBound)
        } else {
            merged.append(window)
        }
    }
    return ([string(0..<opening)] + merged.map(string)).joined(separator: separator)
}

/// The text without leading and trailing whitespace, as Python's str.strip() sees whitespace.
func trimmed(_ text: String) -> String {
    let isSpace = { (scalar: Unicode.Scalar) in scalar.properties.isWhitespace || (0x1C...0x1F).contains(scalar.value) }
    let scalars = text.unicodeScalars
    guard let first = scalars.firstIndex(where: { !isSpace($0) }), let last = scalars.lastIndex(where: { !isSpace($0) }) else { return "" }
    return String(scalars[first...last])
}
