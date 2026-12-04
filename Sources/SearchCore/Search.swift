import Foundation

private struct Match {
    let index: Int
    let score: Int
    let modified: UInt32
}

extension FileIndex {
    /// Paths that hold every word typed, best first. See `score` for the rules.
    public func search(_ text: String, limit: Int = 50) -> [String] {
        guard !words(in: text).isEmpty else { return [] }
        // Split the list into chunks, score them on every core, keep each chunk's best, then merge.
        // Each chunk makes its own words: cores that share an array slow each other down by counting references to it.
        let chunks = ProcessInfo.processInfo.activeProcessorCount * 4
        var bestPerChunk = [[Match]](repeating: [], count: chunks)
        bestPerChunk.withUnsafeMutableBufferPointer { bestPerChunk in
            DispatchQueue.concurrentPerform(iterations: chunks) { chunk in
                let range = (entries.count * chunk / chunks)..<(entries.count * (chunk + 1) / chunks)
                let words = words(in: text)
                let entries = self.entries
                let found = range.compactMap { i in
                    score(i, words, entries).map { Match(index: i, score: $0, modified: entries[i].modified) }
                }
                bestPerChunk[chunk] = Array(found.sorted(by: ranksHigher).prefix(limit))
            }
        }
        return bestPerChunk.joined().sorted(by: ranksHigher).prefix(limit).map { path(of: Int32($0.index)) }
    }

    private func words(in text: String) -> [[UInt8]] {
        text.split(whereSeparator: { $0 == " " || $0 == "/" }).map { searchKey(String($0)) }
    }

    /// Higher score first, then the most recently modified, then index order so results never shuffle.
    private func ranksHigher(_ a: Match, _ b: Match) -> Bool {
        if a.score != b.score { return a.score > b.score }
        if a.modified != b.modified { return a.modified > b.modified }
        return a.index < b.index
    }

    /// At least one word must be in the name; the others may be in the folders above it,
    /// so "readme collatz" finds collatz/README.md. A name holding every word ranks above that.
    private func score(_ index: Int, _ words: [[UInt8]], _ entries: [Entry]) -> Int? {
        let entry = entries[index]
        guard !entry.isGone, entry.parent >= 0 else { return nil }
        var positions: [Int] = []  // where each word found in the name starts
        var firstInName = -1
        for (w, word) in words.enumerated() {
            guard let position = find(word, in: entry.key) else { continue }
            positions.append(position)
            if firstInName < 0 { firstInName = w }
        }
        guard firstInName >= 0 else { return nil }

        var score = -entry.key.count - 10 * entry.depth
        if positions.count < words.count {
            for word in words where find(word, in: entry.key) == nil {
                guard folderAbove(entry, holds: word, entries) else { return nil }
            }
            score -= 1000
        }
        let word = words[firstInName]
        let first = positions[0]
        if entry.key == word || entry.key.starts(with: word + [46]) { score += 3000 }  // "report" or "report.pdf"
        if first == 0 { score += 2000 } else if !isLetter(entry.key[first - 1]) { score += 1000 }
        if positions == positions.sorted() { score += 500 }
        return score
    }

    private func folderAbove(_ entry: Entry, holds word: [UInt8], _ entries: [Entry]) -> Bool {
        var folder = entry.parent
        while folder > 0 {  // stops before entry 0, the root, whose name is the whole home path
            if find(word, in: entries[Int(folder)].key) != nil { return true }
            folder = entries[Int(folder)].parent
        }
        return false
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
