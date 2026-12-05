import Foundation

/// The byte-level BPE tokenizer from a Hugging Face tokenizer.json (GPT-2 style), matching the `tokenizers` library
/// for plain text: split out added tokens (leftmost, longest first), split the rest with the pre-tokenizer's regex,
/// map each UTF-8 byte to a printable character, then apply merges.
struct BytePairTokenizer {
    private let vocab: [String: Int]
    private let addedTokens: [Unicode.Scalar: [(scalars: [Unicode.Scalar], id: Int)]]  // by first scalar, longest first
    private let mergeRanks: [String: Int]  // "left right" -> rank, lower merges first
    private let splitter: NSRegularExpression
    private let ignoreMerges: Bool  // a piece already in the vocabulary is one token, merges or not

    init(tokenizerJSON: Data) throws {
        guard let root = try JSONSerialization.jsonObject(with: tokenizerJSON) as? [String: Any],
              let model = root["model"] as? [String: Any], model["type"] as? String == "BPE",
              let vocab = model["vocab"] as? [String: Int], let merges = model["merges"] as? [Any],
              let preTokenizer = root["pre_tokenizer"] as? [String: Any],
              let steps = preTokenizer["pretokenizers"] as? [[String: Any]],
              let pattern = (steps.first?["pattern"] as? [String: Any])?["Regex"] as? String
        else { throw ModelError.unexpected("tokenizer.json is not a byte-level BPE tokenizer") }
        var addedTokens: [String: Int] = [:]
        for token in root["added_tokens"] as? [[String: Any]] ?? [] {
            if let content = token["content"] as? String, let id = token["id"] as? Int { addedTokens[content] = id }
        }
        self.vocab = vocab.merging(addedTokens) { first, _ in first }
        self.addedTokens = Dictionary(grouping: addedTokens.map { (Array($0.key.unicodeScalars), $0.value) }) { $0.0[0] }
            .mapValues { $0.sorted { $0.0.count > $1.0.count } }
        var ranks: [String: Int] = [:]
        for (rank, merge) in merges.enumerated() {
            let pair = (merge as? [String])?.joined(separator: " ") ?? merge as? String ?? ""
            ranks[pair] = ranks[pair] ?? rank
        }
        mergeRanks = ranks
        splitter = try NSRegularExpression(pattern: pattern)
        ignoreMerges = model["ignore_merges"] as? Bool ?? false
    }

    func id(of token: String) -> Int? {
        vocab[token]
    }

    func ids(for text: String) -> [Int] {
        let scalars = Array(text.unicodeScalars)
        var ids: [Int] = []
        var segmentStart = 0, i = 0
        while i < scalars.count {
            guard let added = addedTokens[scalars[i]]?.first(where: { scalars[i...].starts(with: $0.scalars) }) else {
                i += 1
                continue
            }
            ids += bytePairIDs(scalars[segmentStart..<i])
            ids.append(added.id)
            i += added.scalars.count
            segmentStart = i
        }
        return ids + bytePairIDs(scalars[segmentStart...])
    }

    private func bytePairIDs(_ scalars: ArraySlice<Unicode.Scalar>) -> [Int] {
        var text = String.UnicodeScalarView()
        text.append(contentsOf: scalars)
        return pieces(of: String(text)).flatMap { piece in
            let symbols = Array(piece.utf8).map { String(byteCharacters[Int($0)]) }
            if ignoreMerges, let id = vocab[symbols.joined()] { return [id] }
            return merged(symbols).compactMap { vocab[$0] }
        }
    }

    /// The regex matches, and any text between them, in order.
    private func pieces(of text: String) -> [String] {
        let utf16 = text as NSString
        var pieces: [String] = []
        var end = 0
        for match in splitter.matches(in: text, range: NSRange(location: 0, length: utf16.length)) {
            if match.range.location > end { pieces.append(utf16.substring(with: NSRange(location: end, length: match.range.location - end))) }
            pieces.append(utf16.substring(with: match.range))
            end = match.range.location + match.range.length
        }
        if end < utf16.length { pieces.append(utf16.substring(from: end)) }
        return pieces
    }

    private func merged(_ symbols: [String]) -> [String] {
        var symbols = symbols
        while symbols.count > 1 {
            var best: (rank: Int, at: Int)?
            for i in 0..<(symbols.count - 1) {
                if let rank = mergeRanks[symbols[i] + " " + symbols[i + 1]], rank < (best?.rank ?? .max) { best = (rank, i) }
            }
            guard let best else { break }
            let pair = (symbols[best.at], symbols[best.at + 1])
            var next: [String] = []
            var i = 0
            while i < symbols.count {
                if i < symbols.count - 1 && symbols[i] == pair.0 && symbols[i + 1] == pair.1 {
                    next.append(pair.0 + pair.1)
                    i += 2
                } else {
                    next.append(symbols[i])
                    i += 1
                }
            }
            symbols = next
        }
        return symbols
    }
}

/// GPT-2's map from bytes to printable characters: printable Latin-1 bytes stand for themselves, the rest move to 256 and up.
private let byteCharacters: [Character] = {
    let printable = Array(33...126) + Array(161...172) + Array(174...255)
    var characters = [Character](repeating: " ", count: 256)
    var next = 256
    for byte in 0..<256 {
        let code = printable.contains(byte) ? byte : { defer { next += 1 }; return next }()
        characters[byte] = Character(Unicode.Scalar(UInt32(code))!)
    }
    return characters
}()
