import CoreML
import Foundation

/// LFM2.5-ColBERT-350M through Core ML: one unit 128-d vector per token, scored by MaxSim.
/// Reproduces sentence-transformers' MultiVectorEncoder for this model: "[Q] " and "[D] " prefixes,
/// queries padded to 32 tokens with unattended <|im_end|> tokens that still count, documents cut at 512 tokens,
/// and punctuation tokens dropped from documents.
public final class ColBERT {
    static let queryLength = 32
    static let documentLength = 512

    private let model: MLModel
    private let tokenizer: BytePairTokenizer
    private let start: Int, queryPrefix: Int, documentPrefix: Int, padding: Int
    private let skipped: Set<Int>
    private let lock = NSLock()  // one prediction at a time; Core ML already uses every core

    /// Loads ColBERT.mlpackage and tokenizer.json from the folder scripts/convert-colbert.py writes.
    /// The package is compiled once and the compiled model kept next to it.
    public init(folder: URL) throws {
        let compiled = folder.appendingPathComponent("ColBERT.mlmodelc")
        if !FileManager.default.fileExists(atPath: compiled.path) {
            let temporary = try MLModel.compileModel(at: folder.appendingPathComponent("ColBERT.mlpackage"))
            try FileManager.default.moveItem(at: temporary, to: compiled)
        }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuOnly  // measured fastest for this model's flexible lengths
        model = try MLModel(contentsOf: compiled, configuration: configuration)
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
        let shape = [1, NSNumber(value: ids.count)]
        let input = try MLMultiArray(shape: shape, dataType: .int32)
        let mask = try MLMultiArray(shape: shape, dataType: .int32)
        for i in ids.indices {
            input[i] = NSNumber(value: ids[i])
            mask[i] = NSNumber(value: attended[i])
        }
        let features = try MLDictionaryFeatureProvider(dictionary: ["input_ids": input, "attention_mask": mask])
        lock.lock()
        defer { lock.unlock() }
        guard let output = try model.prediction(from: features).featureValue(for: "vectors")?.multiArrayValue
        else { throw ModelError.unexpected("ColBERT gave no vectors") }
        guard output.dataType == .float32 else { throw ModelError.unexpected("ColBERT vectors are not float32") }
        let dimension = output.shape[2].intValue
        let rowStride = output.strides[1].intValue, columnStride = output.strides[2].intValue
        let floats = output.dataPointer.assumingMemoryBound(to: Float.self)
        return (0..<ids.count).map { row in (0..<dimension).map { floats[row * rowStride + $0 * columnStride] } }
    }
}
