import Foundation

/// Safetensors: an 8-byte little-endian header size, a JSON header naming each tensor's type, shape and byte range, then the bytes.
enum Safetensors {
    struct Tensor {
        let dtype: String
        let shape: [Int]
        let range: Range<Int>
    }

    static func tensors(in data: Data) throws -> [String: Tensor] {
        guard data.count >= 8 else { throw ModelError.unexpected("model.safetensors is too short") }
        let headerSize = data.prefix(8).enumerated().reduce(0) { $0 | Int($1.element) << ($1.offset * 8) }
        guard 8 + headerSize <= data.count,
              let header = try JSONSerialization.jsonObject(with: data.subdata(in: 8..<8 + headerSize)) as? [String: Any]
        else { throw ModelError.unexpected("model.safetensors has no header") }
        var tensors: [String: Tensor] = [:]
        for (name, value) in header where name != "__metadata__" {
            guard let tensor = value as? [String: Any], let dtype = tensor["dtype"] as? String, let shape = tensor["shape"] as? [Int],
                  let offsets = tensor["data_offsets"] as? [Int], offsets.count == 2, 8 + headerSize + offsets[1] <= data.count
            else { throw ModelError.unexpected("model.safetensors has a broken entry for \(name)") }
            tensors[name] = Tensor(dtype: dtype, shape: shape, range: 8 + headerSize + offsets[0]..<8 + headerSize + offsets[1])
        }
        return tensors
    }
}
