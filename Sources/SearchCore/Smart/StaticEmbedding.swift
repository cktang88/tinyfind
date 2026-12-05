import Foundation

/// A model2vec static embedding model, like minishlab/blink-8M: one vector per token, averaged over a text's tokens.
/// Loads the model's own files from a local folder: tokenizer.json, and model.safetensors holding one float32 table.
public final class StaticEmbedding {
    public let dimension: Int
    private let tokenizer: WordPiece
    private let table: [Float]

    public init(folder: URL) throws {
        tokenizer = try WordPiece(tokenizerJSON: Data(contentsOf: folder.appendingPathComponent("tokenizer.json")))
        let tensors = try Data(contentsOf: folder.appendingPathComponent("model.safetensors"), options: .alwaysMapped)
        let (shape, floats) = try Self.float32Tensor(named: "embeddings", in: tensors)
        guard shape.count == 2 else { throw ModelError.unexpected("embeddings should be a table") }
        dimension = shape[1]
        table = floats
    }

    /// The mean of the text's token vectors, scaled to length 1. All zeros when no token is known.
    public func vector(for text: String) -> [Float] {
        var sum = [Float](repeating: 0, count: dimension)
        let ids = tokenIDs(for: text)
        guard !ids.isEmpty else { return sum }
        table.withUnsafeBufferPointer { table in
            for id in ids {
                for d in 0..<dimension { sum[d] += table[id * dimension + d] }
            }
        }
        let count = Float(ids.count)
        let mean = sum.map { $0 / count }
        let length = mean.reduce(0) { $0 + $1 * $1 }.squareRoot() + 1e-32
        return mean.map { $0 / length }
    }

    public func tokenIDs(for text: String) -> [Int] {
        tokenizer.ids(for: text)
    }

    static func float32Tensor(named name: String, in data: Data) throws -> (shape: [Int], floats: [Float]) {
        guard let tensor = try Safetensors.tensors(in: data)[name], tensor.dtype == "F32",
              tensor.range.count == tensor.shape.reduce(4, *)
        else { throw ModelError.unexpected("model.safetensors has no float32 \(name)") }
        return (tensor.shape, data.subdata(in: tensor.range).withUnsafeBytes { Array($0.bindMemory(to: Float.self)) })
    }
}
