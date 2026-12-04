import Foundation

extension FileIndex {
    /// Paths whose name holds every word typed, best first.
    public func search(_ text: String, limit: Int = 50) -> [String] {
        let words = text.split(separator: " ").map { searchKey(String($0)) }
        guard !words.isEmpty else { return [] }
        let best = entries.indices
            .compactMap { i in score(entries[i], words).map { (i, $0) } }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }  // ties keep index order
            .prefix(limit)
        return best.map { path(of: Int32($0.0)) }
    }

    private func score(_ entry: Entry, _ words: [[UInt8]]) -> Int? {
        guard !entry.isGone, entry.parent >= 0 else { return nil }
        var positions: [Int] = []
        for word in words {
            guard let position = find(word, in: entry.key) else { return nil }
            positions.append(position)
        }
        let first = positions[0]
        var score = -entry.key.count - 10 * entry.depth
        if entry.key == words[0] || entry.key.starts(with: words[0] + [46]) { score += 3000 }  // "report" or "report.pdf"
        if first == 0 { score += 2000 } else if !isLetter(entry.key[first - 1]) { score += 1000 }
        if positions == positions.sorted() { score += 500 }
        return score
    }

    private func find(_ word: [UInt8], in key: [UInt8]) -> Int? {
        key.withUnsafeBytes { k in
            word.withUnsafeBytes { w in
                memmem(k.baseAddress, k.count, w.baseAddress, w.count).map { k.baseAddress!.distance(to: $0) }
            }
        }
    }

    private func isLetter(_ byte: UInt8) -> Bool {
        (97...122).contains(byte) || (48...57).contains(byte)
    }
}
