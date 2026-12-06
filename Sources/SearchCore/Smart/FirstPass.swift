import Foundation

/// What the first pass keeps about one file: its words and one blink vector, both from its path and the start of its text,
/// and the words of its name alone.
public struct FileSummary: Equatable {
    public let modified: Date
    public let inRepo: Bool
    let words: [UInt64]  // sorted fingerprints of full word stems
    let nameWords: [UInt64]
    let vector: [Float]

    public init(modified: Date, inRepo: Bool, words: [UInt64], nameWords: [UInt64] = [], vector: [Float]) {
        self.modified = modified
        self.inRepo = inRepo
        self.words = Array(Set(words)).sorted()
        self.nameWords = Array(Set(nameWords)).sorted()
        self.vector = vector
    }
}

/// The cheap filter over every file: rank by shared words, rank by blink similarity, fuse the two lists, keep the top few.
public struct FirstPass {
    public static let keep = 50
    public static let indexedCharacters = 16_000
    public static let textCharacters = 3_000  // text sent to the similarity models
    static let listLength = 200
    static let fusionOffset = 60.0
    static let nameBoost = 1.0
    static let minimumSimilarity: Float = 0.18  // normalized blink cosine, before fusion with word matches

    let embedding: StaticEmbedding

    public init(embedding: StaticEmbedding) {
        self.embedding = embedding
    }

    /// Files in git repos keep only their path words. The Python design ranked them below every other file in both lists,
    /// so with 200 files outside repos they never made the similarity list, and their text costs the most memory.
    public func summary(path: String, text: String, modified: Date, inRepo: Bool) -> FileSummary {
        let nameWords = stems(in: (path as NSString).lastPathComponent)
        if inRepo {
            return FileSummary(modified: modified, inRepo: true, words: stems(in: path), nameWords: nameWords, vector: [])
        }
        let indexed = String(text.prefix(Self.indexedCharacters))
        let modelText = prefix(indexed, Self.textCharacters)
        return FileSummary(modified: modified, inRepo: false, words: stems(in: path + " " + indexed), nameWords: nameWords,
                           vector: embedding.vector(for: path + "\n" + modelText))
    }

    /// Indexes of the files that best fit the description, best first.
    public func top(_ description: String, in files: [FileSummary], keep: Int = keep) -> [Int] {
        let wanted = Set(stems(in: description))
        let byWords = Self.rankByWords(wanted, files)
        let bySimilarity = Self.rankBySimilarity(embedding.vector(for: description), files)
        let byCoverage = Self.prioritizingWordCoverage(fused([byWords, bySimilarity]), wanted: wanted, in: files)
        return Array(byCoverage.prefix(keep))
    }

    /// Files sharing any word. Outside git repos, complete matches come first, then score and date decide.
    /// Each shared word scores log(files / files with that word), so rare words count more, and twice that in the file's name.
    public static func rankByWords(_ wanted: Set<UInt64>, _ files: [FileSummary]) -> [Int] {
        guard !wanted.isEmpty else { return [] }
        let wantedWords = Array(wanted)
        let shared = files.map { file in wantedWords.filter { file.words.containsSorted($0) } }
        var filesWith: [UInt64: Int] = [:]
        for words in shared {
            for word in words { filesWith[word, default: 0] += 1 }
        }
        let rarity = filesWith.mapValues { log(Double(files.count) / Double($0)) }
        let score = files.indices.map { i in
            shared[i].reduce(0.0) { $0 + rarity[$1]! * (files[i].nameWords.containsSorted($1) ? 1 + nameBoost : 1) }
        }
        let byScore = files.indices.filter { !shared[$0].isEmpty }.sorted { a, b in
            if files[a].inRepo != files[b].inRepo { return !files[a].inRepo }
            if score[a] != score[b] { return score[a] > score[b] }
            if files[a].modified != files[b].modified { return files[a].modified > files[b].modified }
            return a > b
        }
        return Array(prioritizingWordCoverage(byScore, wanted: wanted, in: files).prefix(listLength))
    }

    /// Keep the ranked order within each group. Git repo entries are based on paths alone.
    private static func prioritizingWordCoverage(_ order: [Int], wanted: Set<UInt64>, in files: [FileSummary]) -> [Int] {
        guard wanted.count > 1 else { return order }
        var complete: [Int] = [], other: [Int] = []
        for i in order {
            if !files[i].inRepo && wanted.allSatisfy(files[i].words.containsSorted) {
                complete.append(i)
            } else {
                other.append(i)
            }
        }
        return complete + other
    }

    /// Files outside git repos by cosine similarity to the description.
    public static func rankBySimilarity(_ query: [Float], _ files: [FileSummary]) -> [Int] {
        let scores = files.map { file in zip(file.vector, query).reduce(0) { $0 + $1.0 * $1.1 } }
        return files.indices.filter { !files[$0].inRepo && scores[$0] >= minimumSimilarity }
            .sorted { scores[$0] != scores[$1] ? scores[$0] > scores[$1] : $0 < $1 }.prefix(listLength).map { $0 }
    }
}

/// Reciprocal rank fusion: each list adds 1 / (60 + rank) to a file's score. Ties keep the order files were first seen.
public func fused(_ lists: [[Int]]) -> [Int] {
    var score: [Int: Double] = [:]
    var firstSeen: [Int] = []
    for list in lists {
        for (rank, file) in list.enumerated() {
            if score[file] == nil { firstSeen.append(file) }
            score[file, default: 0] += 1 / (FirstPass.fusionOffset + Double(rank))
        }
    }
    let order = Dictionary(uniqueKeysWithValues: firstSeen.enumerated().map { ($1, $0) })
    return firstSeen.sorted { score[$0]! != score[$1]! ? score[$0]! > score[$1]! : order[$0]! < order[$1]! }
}

/// Lowercase words of 3+ letters or digits, minus filler words, with common suffixes removed.
public func stems(in text: String) -> [UInt64] {
    var stems: [UInt64] = []
    var word: [UInt8] = []
    func finish() {
        if word.count >= 3, !fillerWords.contains(word) { stems.append(fingerprint(stem(word))) }
        word = []
    }
    for scalar in text.lowercased().unicodeScalars {
        if ("a"..."z").contains(scalar) || ("0"..."9").contains(scalar) {
            word.append(UInt8(scalar.value))
        } else {
            finish()
        }
    }
    finish()
    return stems
}

/// "tires" and "tire" meet at "tire"; "studies" at "study".
private func stem(_ word: [UInt8]) -> ArraySlice<UInt8> {
    var word = word
    if word.count > 4 && word.ends(with: "ies") {
        word = word.dropLast(3) + Array("y".utf8)
    } else if word.count > 3 && word.ends(with: "s") && !word.ends(with: "ss") {
        word.removeLast()
    } else if word.count > 5 && word.ends(with: "ing") {
        word.removeLast(3)
    } else if word.count > 4 && word.ends(with: "ed") {
        word.removeLast(2)
    }
    return word[...]
}

/// FNV-1a has the same value across launches, so the saved index can reuse the fingerprints.
private func fingerprint(_ stem: ArraySlice<UInt8>) -> UInt64 {
    stem.reduce(14_695_981_039_346_656_037) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
}

private let fillerWords: Set<[UInt8]> = Set("""
    a an the my our of for to in and or it is was one file files doc document documents find me i some has have had \
    this from that with about which where who what when latest newest recent last
    """.split(separator: " ").map { Array($0.utf8) })

extension Array where Element == UInt8 {
    func ends(with suffix: String) -> Bool {
        count >= suffix.utf8.count && self[(count - suffix.utf8.count)...].elementsEqual(suffix.utf8)
    }
}

extension Array where Element == UInt64 {
    func containsSorted(_ value: UInt64) -> Bool {
        var low = 0, high = count
        while low < high {
            let mid = (low + high) / 2
            if self[mid] < value { low = mid + 1 } else { high = mid }
        }
        return low < count && self[low] == value
    }
}
