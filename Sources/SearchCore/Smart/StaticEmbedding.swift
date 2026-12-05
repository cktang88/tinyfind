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

    /// Safetensors: an 8-byte little-endian header size, a JSON header naming each tensor's type, shape and byte range, then the bytes.
    static func float32Tensor(named name: String, in data: Data) throws -> (shape: [Int], floats: [Float]) {
        guard data.count >= 8 else { throw ModelError.unexpected("model.safetensors is too short") }
        let headerSize = data.prefix(8).enumerated().reduce(0) { $0 | Int($1.element) << ($1.offset * 8) }
        guard let header = try JSONSerialization.jsonObject(with: data.subdata(in: 8..<8 + headerSize)) as? [String: Any],
              let tensor = header[name] as? [String: Any], tensor["dtype"] as? String == "F32",
              let shape = tensor["shape"] as? [Int], let offsets = tensor["data_offsets"] as? [Int], offsets.count == 2
        else { throw ModelError.unexpected("model.safetensors has no float32 \(name)") }
        let start = 8 + headerSize + offsets[0], end = 8 + headerSize + offsets[1]
        guard end <= data.count, end - start == shape.reduce(4, *) else { throw ModelError.unexpected("\(name) has the wrong size") }
        let floats = data.subdata(in: start..<end).withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        return (shape, floats)
    }
}
