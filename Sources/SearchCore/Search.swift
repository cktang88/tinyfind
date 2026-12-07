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
    /// A word in at least this many times as many names as the query's rarest word may be missing.
    static let optionalRatio = 4

    /// Paths that match the words typed, best first. See `score` for the rules.
    public func search(_ text: String, limit: Int = 50) -> [String] {
        let typed = words(in: text)
        guard !typed.isEmpty else { return [] }
        let counts = typed.count > 1 ? namesHolding(typed) : [0]
        let missingCosts = Self.missingCosts(counts, names: entries.count)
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
                        guard let score = score(i, words, counts, missingCosts, entries, text) else { return nil }
                        let frecency = openHistory[Int32(i)]?.frecency(at: now) ?? 0
                        return Match(index: i, score: score, frecency: frecency, modified: entries[i].modified)
                    }
                }
                bestPerChunk[chunk] = Array(found.sorted(by: ranksHigher).prefix(limit))
            }
        }
        return bestPerChunk.joined().sorted(by: ranksHigher).prefix(limit).map { path(of: Int32($0.index)) }
    }

    /// How many names hold each word as typed, counted on every core.
    private func namesHolding(_ typed: [[UInt8]]) -> [Int] {
        let chunks = ProcessInfo.processInfo.activeProcessorCount * 4
        var perChunk = [[Int]](repeating: [], count: chunks)
        perChunk.withUnsafeMutableBufferPointer { perChunk in
            DispatchQueue.concurrentPerform(iterations: chunks) { chunk in
                let range = (entries.count * chunk / chunks)..<(entries.count * (chunk + 1) / chunks)
                let words = typed.map(TypedWord.init)
                let entries = self.entries
                perChunk[chunk] = self.text.withUnsafeBufferPointer { text in
                    words.map { word in
                        range.reduce(0) { count, i in
                            let entry = entries[i]
                            guard !entry.isGone, entry.parent >= 0, word.mightBeIn(entry.letters, typos: 0),
                                  find(word.bytes, in: key(of: entry, in: text)) != nil else { return count }
                            return count + 1
                        }
                    }
                }
            }
        }
        return typed.indices.map { w in perChunk.reduce(0) { $0 + $1[w] } }
    }

    /// What leaving out each word costs, or nil when it must match. Words as rare as the rarest, give or take
    /// `optionalRatio`, must match. A far more common word ("the", "and" next to "klara") says little about which
    /// file is wanted, so a name may lack it: the cost is 1000 times its rarity (log of names over names holding it)
    /// relative to the rarest word's, below what a folder match of a word that must match costs.
    public static func missingCosts(_ counts: [Int], names: Int) -> [Int?] {
        let rarest = counts.min() ?? 0
        let rarity = { (count: Int) in log(Double(names + 1) / Double(count + 1)) }
        guard rarity(rarest) > 0 else { return counts.map { _ in nil } }
        return counts.map { count in
            count + 1 >= optionalRatio * (rarest + 1) ? Int(1000 * rarity(count) / rarity(rarest)) : nil
        }
    }

    private func words(in text: String) -> [[UInt8]] {
        text.split(whereSeparator: { $0 == " " || $0 == "/" }).map { searchKey(String($0)) }
    }

    /// Among matches of the same relevance: the one you open more first, then the one edited last, then name and path details.
    private func ranksHigher(_ a: Match, _ b: Match) -> Bool {
        if a.score.relevance != b.score.relevance { return a.score.relevance > b.score.relevance }
        if a.frecency != b.frecency { return a.frecency > b.frecency }
        if a.modified != b.modified { return a.modified > b.modified }
        if a.score.detail != b.score.detail { return a.score.detail > b.score.detail }
        return a.index < b.index
    }

    /// Each word must match one of these ways, best first, unless it is far more common than the rarest word typed:
    /// then it may also be missing (see `missingCosts`), and it never matches loosely, which a short common word
    /// does in almost any name.
    /// 1. inside the name ("report" in "my-report.txt")
    /// 2. inside a folder above it ("readme collatz" finds collatz/README.md)
    /// 3. loosely in the name: its letters in order with jumps, fzf-style ("rdme" finds README.md, words of 3+ letters),
    ///    or with typos ("tsiga" finds taiga, 1 typo for words of 4+ letters, 2 for 8+). Fewest jumps and typos first.
    /// At least one word must match the name. Each way down costs rank, so plain matches always come first.
    /// Among plain matches, apps come first. The rarest plain word decides the bonuses for where it sits in the name.
    private func score(_ index: Int, _ words: [TypedWord], _ counts: [Int], _ missingCosts: [Int?],
                       _ entries: [Entry], _ text: Key) -> Score? {
        let entry = entries[index]
        guard !entry.isGone, entry.parent >= 0,
              words.contains(where: { $0.mightBeIn(entry.letters, typos: $0.maxTypos) }) else { return nil }
        let key = key(of: entry, in: text)
        let nameCosts = words.indices.map { nameCost(words[$0], entry.letters, key, loose: missingCosts[$0] == nil) }
        guard nameCosts.contains(where: { $0 != nil }) else { return nil }  // checked before any slower folder walk

        var score = Score(detail: -key.count - 10 * Int(entry.depth))
        for (w, nameCost) in nameCosts.enumerated() where nameCost != 0 {
            if folderAbove(entry, holds: words[w].bytes, entries, text) {
                score.relevance -= min(1000, missingCosts[w] ?? 1000)
            } else if let nameCost {
                score.relevance -= nameCost
            } else if let missing = missingCosts[w] {
                score.relevance -= missing
            } else {
                return nil
            }
        }

        let plain = words.indices.filter { nameCosts[$0] == 0 }
        guard !plain.isEmpty else { return score }
        let positions = plain.map { find(words[$0].bytes, in: key)! }  // where each plain word starts
        let lead = plain.indices.min { counts[plain[$0]] < counts[plain[$1]] }!
        let word = words[plain[lead]].bytes
        let first = positions[lead]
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
    private func nameCost(_ word: TypedWord, _ letters: UInt64, _ key: Key, loose: Bool) -> Int? {
        let hasAllLetters = word.mightBeIn(letters, typos: 0)
        if hasAllLetters, find(word.bytes, in: key) != nil { return 0 }
        guard loose else { return nil }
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
