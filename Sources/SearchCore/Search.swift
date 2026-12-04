import Foundation

private struct Match {
    let index: Int
    let score: Int
    let modified: UInt32
}

extension FileIndex {
    /// Paths that match every word typed, best first. See `score` for the rules.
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
                let masks = words.map(letterMask)
                let entries = self.entries
                let found = range.compactMap { i in
                    score(i, words, masks, entries).map { Match(index: i, score: $0, modified: entries[i].modified) }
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

    /// Each word must match one of three ways, best first:
    /// 1. inside the name ("report" in "my-report.txt")
    /// 2. inside a folder above it ("readme collatz" finds collatz/README.md)
    /// 3. fuzzily in the name, fzf-style: its letters in order with gaps ("rdme" finds README.md). Words of 3+ letters only.
    /// At least one word must match the name, and any use of 2 or 3 ranks the result below every plain match.
    private func score(_ index: Int, _ words: [[UInt8]], _ masks: [UInt64], _ entries: [Entry]) -> Int? {
        let entry = entries[index]
        guard !entry.isGone, entry.parent >= 0, masks.contains(where: { entry.letters & $0 == $0 }) else { return nil }
        let fits = words.indices.map { entry.letters & masks[$0] == masks[$0] }  // the name has all of word w's letters
        var positions: [Int] = []  // where each word found in the name starts
        var firstInName = -1
        for (w, word) in words.enumerated() {
            guard fits[w], let position = find(word, in: entry.key) else { continue }
            positions.append(position)
            if firstInName < 0 { firstInName = w }
        }

        var score = -entry.key.count - 10 * entry.depth
        var fuzzyMatched = false
        if positions.count < words.count {
            let fuzzyInName = words.indices.contains { words[$0].count >= 3 && fits[$0] && fuzzyPoints(words[$0], in: entry.key) != nil }
            guard firstInName >= 0 || fuzzyInName else { return nil }  // checked before any slower folder walk
            var inFolders = false
            for (w, word) in words.enumerated() where !fits[w] || find(word, in: entry.key) == nil {
                if folderAbove(entry, holds: word, entries) {
                    inFolders = true
                } else if word.count >= 3, fits[w], let points = fuzzyPoints(word, in: entry.key) {
                    score += points
                    fuzzyMatched = true
                } else {
                    return nil
                }
            }
            if inFolders { score -= 1000 }
            if fuzzyMatched { score -= 3000 }
        }
        guard firstInName >= 0 || fuzzyMatched else { return nil }
        guard firstInName >= 0 else { return score }

        let word = words[firstInName]
        let first = positions[0]
        if entry.key == word || entry.key.starts(with: word + [46]) { score += 3000 }  // "report" or "report.pdf"
        if first == 0 { score += 2000 } else if !isLetter(entry.key[first - 1]) { score += 1000 }
        if positions == positions.sorted() { score += 500 }
        return score
    }

    /// Points for a fuzzy match, or nil if the word's letters are not all in the name in order.
    /// Like fzf: letters side by side and letters that start a word earn points; gaps between letters cost.
    private func fuzzyPoints(_ word: [UInt8], in key: [UInt8]) -> Int? {
        var points = 0
        var matched = 0
        var last = -1
        for (k, byte) in key.enumerated() where matched < word.count && byte == word[matched] {
            if last >= 0 { points += k == last + 1 ? 8 : -(k - last - 1) }
            if k == 0 || !isLetter(key[k - 1]) { points += 6 }
            last = k
            matched += 1
        }
        return matched == word.count ? points : nil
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
