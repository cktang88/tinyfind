import Foundation

private struct Match {
    let index: Int
    let score: Score
    let frecency: UInt32
    let modified: UInt32
}

private struct Score {
    var relevance = 0
    var detail: Int
}

extension FileIndex {
    /// Paths that match every word typed, best first. See `score` for the rules.
    public func search(_ text: String, limit: Int = 50) -> [String] {
        guard !words(in: text).isEmpty else { return [] }
        let now = OpenHistory.now
        // Split the list into chunks, score them on every core, keep each chunk's best, then merge.
        // Each chunk makes its own words: cores that share an array slow each other down by counting references to it.
        let chunks = ProcessInfo.processInfo.activeProcessorCount * 4
        var bestPerChunk = [[Match]](repeating: [], count: chunks)
        bestPerChunk.withUnsafeMutableBufferPointer { bestPerChunk in
            DispatchQueue.concurrentPerform(iterations: chunks) { chunk in
                let range = (entries.count * chunk / chunks)..<(entries.count * (chunk + 1) / chunks)
                let words = words(in: text).map(TypedWord.init)
                let entries = self.entries
                let openHistory = self.openHistory
                let found = self.text.withUnsafeBufferPointer { text in
                    range.compactMap { i -> Match? in
                        guard let score = score(i, words, entries, text) else { return nil }
                        let frecency = openHistory[Int32(i)]?.frecency(at: now) ?? 0
                        return Match(index: i, score: score, frecency: frecency, modified: entries[i].modified)
                    }
                }
                bestPerChunk[chunk] = Array(found.sorted(by: ranksHigher).prefix(limit))
            }
        }
        return bestPerChunk.joined().sorted(by: ranksHigher).prefix(limit).map { path(of: Int32($0.index)) }
    }

    private func words(in text: String) -> [[UInt8]] {
        text.split(whereSeparator: { $0 == " " || $0 == "/" }).map { searchKey(String($0)) }
    }

    /// Open history can outweigh name and path details when matches have the same relevance.
    private func ranksHigher(_ a: Match, _ b: Match) -> Bool {
        if a.score.relevance != b.score.relevance { return a.score.relevance > b.score.relevance }
        if a.frecency != b.frecency { return a.frecency > b.frecency }
        if a.score.detail != b.score.detail { return a.score.detail > b.score.detail }
        if a.modified != b.modified { return a.modified > b.modified }
        return a.index < b.index
    }

    /// Each word must match one of these ways, best first:
    /// 1. inside the name ("report" in "my-report.txt")
    /// 2. inside a folder above it ("readme collatz" finds collatz/README.md)
    /// 3. loosely in the name: its letters in order with jumps, fzf-style ("rdme" finds README.md, words of 3+ letters),
    ///    or with typos ("tsiga" finds taiga, 1 typo for words of 4+ letters, 2 for 8+). Fewest jumps and typos first.
    /// At least one word must match the name. Each way down costs rank, so plain matches always come first.
    /// Among plain matches, apps come first.
    private func score(_ index: Int, _ words: [TypedWord], _ entries: [Entry], _ text: Key) -> Score? {
        let entry = entries[index]
        guard !entry.isGone, entry.parent >= 0,
              words.contains(where: { $0.mightBeIn(entry.letters, typos: $0.maxTypos) }) else { return nil }
        let key = key(of: entry, in: text)
        let nameCosts = words.map { nameCost($0, entry.letters, key) }
        guard nameCosts.contains(where: { $0 != nil }) else { return nil }  // checked before any slower folder walk

        var score = Score(detail: -key.count - 10 * Int(entry.depth))
        var anyInName = false
        for (w, nameCost) in nameCosts.enumerated() {
            if nameCost == 0 {
                anyInName = true
            } else if folderAbove(entry, holds: words[w].bytes, entries, text) {
                score.relevance -= 1000
            } else if let nameCost {
                score.relevance -= nameCost
                anyInName = true
            } else {
                return nil
            }
        }
        guard anyInName else { return nil }

        let plain = words.indices.filter { nameCosts[$0] == 0 }
        guard let firstPlain = plain.first else { return score }
        let positions = plain.map { find(words[$0].bytes, in: key)! }  // where each plain word starts
        let word = words[firstPlain].bytes
        let first = positions[0]
        if key.elementsEqual(word) || key.starts(with: word + [46]) { score.relevance += 3000 }  // "report" or "report.pdf"
        let isApp = entry.isFolder && key.reversed().starts(with: ".app".utf8.reversed())
        let startsNameWord = (first == 0 || !isLetter(key[first - 1])) && (!isApp || first < key.count - 4)
        if startsNameWord { score.relevance += 1000 }
        if isApp && startsNameWord { score.relevance += 4000 }  // the bundle extension does not count as an app name
        if first == 0 { score.detail += 1000 }
        if positions == positions.sorted() { score.detail += 500 }
        return score
    }

    /// 0 if the word is in the name as typed, more the looser the match, nil if it is not in the name at all.
    private func nameCost(_ word: TypedWord, _ letters: UInt64, _ key: Key) -> Int? {
        let hasAllLetters = word.mightBeIn(letters, typos: 0)
        if hasAllLetters, find(word.bytes, in: key) != nil { return 0 }
        var loosest: Int?
        if hasAllLetters, word.bytes.count >= 3 {
            loosest = fuzzyCost(word.bytes, in: key)
        }
        if word.mightBeIn(letters, typos: word.maxTypos), let count = typos(word, in: key) {
            loosest = min(loosest ?? .max, typoCost * count)
        }
        return loosest.map { 3000 + $0 }
    }

    private func folderAbove(_ entry: Entry, holds word: [UInt8], _ entries: [Entry], _ text: Key) -> Bool {
        var folder = entry.parent
        while entries[Int(folder)].parent >= 0 {  // stops before the root, whose name is a whole path like /Users/me
            if find(word, in: key(of: entries[Int(folder)], in: text)) != nil { return true }
            folder = entries[Int(folder)].parent
        }
        return false
    }

    private func key(of entry: Entry, in text: Key) -> Key {
        Key(rebasing: text[Int(entry.keyStart)..<Int(entry.keyStart) + Int(entry.keyLength)])
    }
}
