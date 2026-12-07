import Foundation

/// One typed word, prepared once per search for the ways it can match a name.
struct TypedWord {
    let bytes: [UInt8]
    let letters: UInt64  // see letterMask
    let maxTypos: Int  // like Algolia's defaults: 1 typo from 4 letters, 2 from 8
    let spots: [UInt64]  // for each byte value, one bit per place it sits in the word (the bitap table)

    init(_ bytes: [UInt8]) {
        self.bytes = bytes
        letters = letterMask(bytes)
        maxTypos = bytes.count > 64 ? 0 : bytes.count >= 8 ? 2 : bytes.count >= 4 ? 1 : 0
        var spots = [UInt64](repeating: 0, count: 256)
        for (i, byte) in bytes.prefix(64).enumerated() { spots[Int(byte)] |= 1 << UInt64(i) }
        self.spots = spots
    }

    /// False when the name lacks more of the word's letters than `typos` typos could explain.
    func mightBeIn(_ nameLetters: UInt64, typos: Int) -> Bool {
        (letters & ~nameLetters).nonzeroBitCount <= typos
    }
}

/// A name's search key: bytes inside FileIndex.text, read without copying them.
typealias Key = UnsafeBufferPointer<UInt8>

/// Where the word starts inside the name, if it is there as typed.
func find(_ word: [UInt8], in key: Key) -> Int? {
    word.withUnsafeBytes { w in
        memmem(key.baseAddress, key.count, w.baseAddress, w.count).map { UnsafeRawPointer(key.baseAddress!).distance(to: $0) }
    }
}

/// What a loose match costs: each jump over other letters costs as much as a typo, and letters that start
/// a word earn a little back, like fzf. Nil if the word's letters are not all in the name in order within
/// `looseSpan` times the word's length: letters scattered across a long name ("k…l…a…r…a" over a whole sentence)
/// are not the word abbreviated, and a short word would otherwise match nearly every long name.
/// Tries every place the first letter appears, so "rdme" in "random readme" uses "readme".
func fuzzyCost(_ word: [UInt8], in key: Key) -> Int? {
    var best: Int?
    for start in key.indices where key[start] == word[0] {
        guard let (cost, span) = fuzzyCost(word, in: key, from: start) else { break }  // a later start has fewer letters left
        if span <= looseSpan * word.count { best = min(best ?? cost, cost) }
    }
    return best
}

let looseSpan = 2

/// The cost and how many name letters the match spans, from the first letter to the last.
private func fuzzyCost(_ word: [UInt8], in key: Key, from start: Int) -> (cost: Int, span: Int)? {
    var cost = 0
    var matched = 0
    var last = start - 1
    for k in start..<key.count where matched < word.count && key[k] == word[matched] {
        if matched > 0 && k > last + 1 { cost += typoCost }
        if k == 0 || !isLetter(key[k - 1]) { cost -= 10 }
        last = k
        matched += 1
    }
    return matched == word.count ? (cost, last - start + 1) : nil
}

let typoCost = 300

/// The fewest typos (a letter wrong, missing or extra, or two neighbors swapped) that put the word
/// somewhere in the name, or nil if that takes more than the word allows.
/// Bitap, as in agrep (Wu and Manber, 1992): after each letter of the name, bit i of `exact`, `one` and `two`
/// says the word's first i+1 letters end right here with 0, at most 1, or at most 2 typos.
func typos(_ word: TypedWord, in key: Key) -> Int? {
    guard word.maxTypos > 0 else { return nil }
    let whole: UInt64 = 1 << UInt64(word.bytes.count - 1)
    var exact: UInt64 = 0
    var one: UInt64 = 1  // a typo can be a missing first letter
    var two: UInt64 = 3
    var exactBefore = exact  // `exact` and `one` one letter earlier, and that letter's spots, for swaps
    var oneBefore = one
    var hereBefore: UInt64 = 0
    var fewest = Int.max
    for byte in key {
        let here = word.spots[Int(byte)]
        // Next letter matches, or a typo: an extra letter (stay), a wrong letter (step), a missing letter (skip),
        // or this letter and the one before are the word's next two, swapped.
        let newExact = (exact << 1 | 1) & here
        let newOne = (one << 1 | 1) & here | exact | (exact | newExact) << 1 | 1
            | swapped(exactBefore, here, hereBefore)
        let newTwo = (two << 1 | 1) & here | one | (one | newOne) << 1 | 1
            | swapped(oneBefore, here, hereBefore)
        exactBefore = exact
        oneBefore = one
        hereBefore = here
        exact = newExact
        one = newOne
        two = newTwo
        if one & whole != 0 { return 1 }
        if two & whole != 0 { fewest = 2 }
    }
    return fewest <= word.maxTypos ? fewest : nil
}

/// Bits for "the word's letters i and i+1 sit here swapped": letter i matches this letter,
/// letter i+1 matched the one before, and the letters before i ended two letters back.
private func swapped(_ twoBack: UInt64, _ here: UInt64, _ before: UInt64) -> UInt64 {
    ((twoBack << 1 | 1) & here) << 1 & before
}

func isLetter(_ byte: UInt8) -> Bool {
    (97...122).contains(byte) || (48...57).contains(byte)
}
