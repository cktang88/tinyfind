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

    /// Shows d1 the start of each file's text, less of it when all of it would not fit.
    public func probabilities(_ description: String, _ files: [Candidate], today: Date = Date()) throws -> [Double] {
        let texts = files.map { $0.text() }
        let instructions = "Today is \(day(today)). Which file is the one wanted by this file search: \"\(description)\"?"
        for characters in [Self.cardCharacters, 1000, 500, 200] {
            let state = files.indices.map { i in
                "[\(i + 1)] \(files[i].label) (edited \(day(files[i].modified)))\n\(trimmed(prefix(texts[i], characters)))\n"
            }.joined(separator: "\n")
            if let probabilities = try d1.choose(instructions, options: files.map(\.label), state: state) { return probabilities }
        }
        throw ModelError.unexpected("the file names alone are too long for d1")
    }

    private func day(_ date: Date) -> String {
        date.formatted(.iso8601.year().month().day())
    }
}

/// The text without leading and trailing whitespace, as Python's str.strip() sees whitespace.
func trimmed(_ text: String) -> String {
    let isSpace = { (scalar: Unicode.Scalar) in scalar.properties.isWhitespace || (0x1C...0x1F).contains(scalar.value) }
    let scalars = text.unicodeScalars
    guard let first = scalars.firstIndex(where: { !isSpace($0) }), let last = scalars.lastIndex(where: { !isSpace($0) }) else { return "" }
    return String(scalars[first...last])
}
