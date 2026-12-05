import Foundation

/// The BERT WordPiece tokenizer from a Hugging Face tokenizer.json, matching the `tokenizers` library:
/// BertNormalizer (clean, split CJK, strip accents, lowercase), BertPreTokenizer, then greedy longest-match WordPiece.
/// Unknown words are dropped, as model2vec drops them before pooling.
struct WordPiece {
    private let vocab: [String: Int]
    private let longestToken: Int
    private let maxWordLength: Int

    init(tokenizerJSON: Data) throws {
        guard let root = try JSONSerialization.jsonObject(with: tokenizerJSON) as? [String: Any],
              let model = root["model"] as? [String: Any], model["type"] as? String == "WordPiece",
              let vocab = model["vocab"] as? [String: Int]
        else { throw ModelError.unexpected("tokenizer.json is not a WordPiece tokenizer") }
        self.vocab = vocab
        longestToken = vocab.keys.map(\.unicodeScalars.count).max() ?? 0
        maxWordLength = model["max_input_chars_per_word"] as? Int ?? 100
    }

    func ids(for text: String) -> [Int] {
        words(in: normalized(text)).flatMap(pieces)
    }

    private func normalized(_ text: String) -> [Unicode.Scalar] {
        var spaced: [Unicode.Scalar] = []
        for scalar in text.replacingOccurrences(of: "[UNK]", with: " ").unicodeScalars {
            if scalar.value == 0 || scalar.value == 0xFFFD || isControl(scalar) { continue }
            if isWhitespace(scalar) {
                spaced.append(" ")
            } else if isChinese(scalar) {
                spaced += [" ", scalar, " "]
            } else {
                spaced.append(scalar)
            }
        }
        var string = String.UnicodeScalarView()
        string.append(contentsOf: spaced)
        return String(string).decomposedStringWithCanonicalMapping.unicodeScalars
            .filter { $0.properties.generalCategory != .nonspacingMark }
            .flatMap { $0.properties.lowercaseMapping.unicodeScalars }
    }

    private func words(in scalars: [Unicode.Scalar]) -> [[Unicode.Scalar]] {
        var words: [[Unicode.Scalar]] = []
        var word: [Unicode.Scalar] = []
        for scalar in scalars {
            if scalar.properties.isWhitespace || isPunctuation(scalar) {
                if !word.isEmpty { words.append(word) }
                word = []
                if isPunctuation(scalar) { words.append([scalar]) }
            } else {
                word.append(scalar)
            }
        }
        if !word.isEmpty { words.append(word) }
        return words
    }

    private func pieces(of word: [Unicode.Scalar]) -> [Int] {
        guard word.count <= maxWordLength else { return [] }
        var ids: [Int] = []
        var start = 0
        while start < word.count {
            var end = min(word.count, start + longestToken)
            var found: Int?
            while start < end {
                var piece = String.UnicodeScalarView()
                piece.append(contentsOf: word[start..<end])
                if let id = vocab[(start > 0 ? "##" : "") + String(piece)] {
                    found = id
                    break
                }
                end -= 1
            }
            guard let found else { return [] }
            ids.append(found)
            start = end
        }
        return ids
    }

    private func isWhitespace(_ scalar: Unicode.Scalar) -> Bool {
        scalar == "\t" || scalar == "\n" || scalar == "\r" || scalar.properties.isWhitespace
    }

    private func isControl(_ scalar: Unicode.Scalar) -> Bool {
        if scalar == "\t" || scalar == "\n" || scalar == "\r" { return false }
        switch scalar.properties.generalCategory {
        case .control, .format, .unassigned, .privateUse, .surrogate: return true
        default: return false
        }
    }

    private func isPunctuation(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.isASCII { return (33...47).contains(scalar.value) || (58...64).contains(scalar.value) || (91...96).contains(scalar.value) || (123...126).contains(scalar.value) }
        switch scalar.properties.generalCategory {
        case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation,
             .initialPunctuation, .finalPunctuation, .otherPunctuation: return true
        default: return false
        }
    }

    private func isChinese(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x4E00...0x9FFF, 0x3400...0x4DBF, 0x20000...0x2A6DF, 0x2A700...0x2B73F,
             0x2B740...0x2B81F, 0x2B920...0x2CEAF, 0xF900...0xFAFF, 0x2F800...0x2FA1F: return true
        default: return false
        }
    }
}

enum ModelError: LocalizedError {
    case unexpected(String)

    var errorDescription: String? {
        switch self { case .unexpected(let message): message }
    }
}
