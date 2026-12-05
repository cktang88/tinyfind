import Foundation

/// LFM2.5-ColBERT-350M: one unit 128-d vector per token, scored by MaxSim.
/// Reproduces sentence-transformers' MultiVectorEncoder for this model: "[Q] " and "[D] " prefixes,
/// queries padded to 32 tokens with unattended <|im_end|> tokens that still count, documents cut at 512 tokens,
/// and punctuation tokens dropped from documents. Calls may come from several threads at once.
public final class ColBERT {
    static let queryLength = 32
    static let documentLength = 512
    static let vectorLength = 128

    private let model: LFM2
    private let tokenizer: BytePairTokenizer
    private let start: Int, queryPrefix: Int, documentPrefix: Int, padding: Int
    private let skipped: Set<Int>

    /// Loads LiquidAI's own files, as Settings downloads them: model.safetensors, 1_Dense/model.safetensors and tokenizer.json.
    public init(folder: URL) throws {
        model = try LFM2(model: folder.appendingPathComponent("model.safetensors"),
                         dense: folder.appendingPathComponent("1_Dense/model.safetensors"))
        tokenizer = try BytePairTokenizer(tokenizerJSON: Data(contentsOf: folder.appendingPathComponent("tokenizer.json")))
        guard let start = tokenizer.id(of: "<|startoftext|>"), let queryPrefix = tokenizer.id(of: "[Q] "),
              let documentPrefix = tokenizer.id(of: "[D] "), let padding = tokenizer.id(of: "<|im_end|>")
        else { throw ModelError.unexpected("tokenizer.json lacks ColBERT's special tokens") }
        (self.start, self.queryPrefix, self.documentPrefix, self.padding) = (start, queryPrefix, documentPrefix, padding)
        let tokenizer = self.tokenizer
        skipped = Set("!\"#$%&'()*+,-./:;<=>?@[\\]^_`{|}~".compactMap { tokenizer.id(of: String($0)) })
    }

    public func tokenIDs(for text: String) -> [Int] {
        tokenizer.ids(for: text)
    }

    public func queryVectors(_ text: String) throws -> [[Float]] {
        let ids = Array(([start, queryPrefix] + tokenizer.ids(for: text)).prefix(Self.queryLength))
        let padded = ids + Array(repeating: padding, count: Self.queryLength - ids.count)
        let attended = ids.map { _ in Int32(1) } + Array(repeating: 0, count: Self.queryLength - ids.count)
        return try vectors(padded, attended)
    }

    public func documentVectors(_ text: String) throws -> [[Float]] {
        let ids = Array(([start, documentPrefix] + tokenizer.ids(for: text)).prefix(Self.documentLength))
        let vectors = try vectors(ids, ids.map { _ in 1 })
        return zip(ids, vectors).filter { !skipped.contains($0.0) }.map(\.1)
    }

    /// For each query vector, its best dot product with any document vector, summed.
    public static func maxSim(_ query: [[Float]], _ document: [[Float]]) -> Float {
        query.reduce(0) { total, q in
            total + (document.map { d in zip(q, d).reduce(0) { $0 + $1.0 * $1.1 } }.max() ?? 0)
        }
    }

    private func vectors(_ ids: [Int], _ attended: [Int32]) throws -> [[Float]] {
        try model.vectors(ids, attended)
    }
}
