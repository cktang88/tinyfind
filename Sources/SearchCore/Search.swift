import Foundation

extension FileIndex {
    /// Paths whose name holds every word typed, best first.
    public func search(_ text: String, limit: Int = 50) -> [String] {
        guard !words(in: text).isEmpty else { return [] }
        // Split the list into chunks, score them on every core, keep each chunk's best, then merge.
        // Each chunk makes its own words: cores that share an array slow each other down by counting references to it.
        let chunks = ProcessInfo.processInfo.activeProcessorCount * 4
        var bestPerChunk = [[(Int, Int)]](repeating: [], count: chunks)
        bestPerChunk.withUnsafeMutableBufferPointer { bestPerChunk in
            DispatchQueue.concurrentPerform(iterations: chunks) { chunk in
                let range = (entries.count * chunk / chunks)..<(entries.count * (chunk + 1) / chunks)
                let words = words(in: text)
                let found = range.compactMap { i in score(entries[i], words).map { (i, $0) } }
                bestPerChunk[chunk] = Array(found.sorted(by: ranksHigher).prefix(limit))
            }
        }
        return bestPerChunk.joined().sorted(by: ranksHigher).prefix(limit).map { path(of: Int32($0.0)) }
    }

    private func words(in text: String) -> [[UInt8]] {
        text.split(separator: " ").map { searchKey(String($0)) }
    }

    /// Higher score first; ties keep index order, so results never shuffle.
    private func ranksHigher(_ a: (index: Int, score: Int), _ b: (index: Int, score: Int)) -> Bool {
        a.score != b.score ? a.score > b.score : a.index < b.index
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
