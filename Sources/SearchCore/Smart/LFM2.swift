import Foundation
import MetalPerformanceShadersGraph

/// LFM2.5-ColBERT-350M's forward pass on the GPU with MPSGraph, read straight from LiquidAI's own bfloat16 safetensors.
/// LFM2 with bidirectional attention and a centered short conv (as in the repo's modeling_lfm2_bidirectional.py),
/// then the 1024 -> 128 projection and L2 normalization. Weights stay bfloat16 and the math runs in float32.
/// Texts are padded to 64 or 512 tokens so two compiled graphs serve every text; padded positions are left out.
final class LFM2 {
    private static let heads = 16, keyHeads = 8, headSize = 64, width = 1024
    private static let lengths = [64, 512]  // each length compiles a graph that keeps its own working memory, a few hundred MB

    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let files: [(mapped: Data, tensor: MPSGraphTensorData)]  // each file as one flat bfloat16 tensor, read in place
    private let locations: [String: (file: Int, start: Int, shape: [Int])]  // start counts bfloat16 values
    private let attentionLayers: [Bool]
    private var graphs: [Int: Graph] = [:]
    private let lock = NSLock()  // one forward pass at a time: the GPU is busy anyway

    private struct Graph {
        let graph: MPSGraph
        let ids, attended, valid, cos, sin, output: MPSGraphTensor
        let files: [MPSGraphTensor]
    }

    init(model: URL, dense: URL) throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue()
        else { throw ModelError.unexpected("This Mac has no GPU for LFM2.5-ColBERT") }
        (self.device, self.queue) = (device, queue)
        var files: [(Data, MPSGraphTensorData)] = [], locations: [String: (Int, Int, [Int])] = [:]
        for (index, (file, prefix)) in [(model, ""), (dense, "dense.")].enumerated() {
            let data = try Data(contentsOf: file, options: .alwaysMapped)
            for (name, tensor) in try Safetensors.tensors(in: data) {
                guard tensor.dtype == "BF16", tensor.range.count == tensor.shape.reduce(2, *), tensor.range.lowerBound % 2 == 0
                else { throw ModelError.unexpected("\(name) is not a bfloat16 tensor") }
                locations[prefix + name] = (index, tensor.range.lowerBound / 2, tensor.shape)
            }
            files.append((data, MPSGraphTensorData(try Self.buffer(over: data, device: device), shape: [NSNumber(value: data.count / 2)], dataType: .bFloat16)))
        }
        (self.files, self.locations) = (files, locations)
        let shapes = locations.mapValues(\.2)
        attentionLayers = (0..<16).map { shapes["layers.\($0).self_attn.q_proj.weight"] != nil }
        guard shapes["embed_tokens.weight"]?.last == Self.width, shapes["dense.linear.weight"] == [128, Self.width],
              (0..<16).allSatisfy({ shapes["layers.\($0).ffn_norm.weight"] != nil })
        else { throw ModelError.unexpected("model.safetensors is not LFM2.5-ColBERT-350M") }
    }

    /// One unit vector per token. `attended` marks the tokens other tokens may look at; every token still gets a vector.
    func vectors(_ ids: [Int], _ attended: [Int32]) throws -> [[Float]] {
        let count = ids.count
        let length = Self.lengths.first { $0 >= count } ?? count
        lock.lock()
        defer { lock.unlock() }
        let graph = graphs[length] ?? makeGraph(length: length)
        graphs[length] = graph
        let padded = ids.map(Int32.init) + Array(repeating: 0, count: length - count)
        let keyMask = (0..<length).map { $0 < count && attended[$0] != 0 ? Float(0) : -1e9 }
        let valid = (0..<length).map { $0 < count ? Float(1) : 0 }
        let (cos, sin) = Self.rotations(length: length)
        var feeds = [graph.ids: data(padded, [1, length], .int32), graph.attended: data(keyMask, [1, 1, 1, length], .float32),
                     graph.valid: data(valid, [length, 1], .float32), graph.cos: data(cos, [1, length, Self.headSize], .float32),
                     graph.sin: data(sin, [1, length, Self.headSize], .float32)]
        for (tensor, file) in zip(graph.files, files) { feeds[tensor] = file.tensor }
        guard let output = graph.graph.run(with: queue, feeds: feeds, targetTensors: [graph.output], targetOperations: nil)[graph.output]
        else { throw ModelError.unexpected("LFM2.5-ColBERT gave no vectors") }
        var floats = [Float](repeating: 0, count: length * 128)
        floats.withUnsafeMutableBytes { output.mpsndarray().readBytes($0.baseAddress!, strideBytes: nil) }
        return (0..<count).map { Array(floats[$0 * 128..<($0 + 1) * 128]) }
    }

    /// The mapped file itself when it starts on a page, as mapped files do, so the weights are not copied into memory.
    private static func buffer(over data: Data, device: MTLDevice) throws -> MTLBuffer {
        let page = Int(getpagesize())
        let buffer = data.withUnsafeBytes { bytes -> MTLBuffer? in
            guard Int(bitPattern: bytes.baseAddress) % page == 0 else { return device.makeBuffer(bytes: bytes.baseAddress!, length: bytes.count) }
            return device.makeBuffer(bytesNoCopy: UnsafeMutableRawPointer(mutating: bytes.baseAddress!),
                                     length: (bytes.count + page - 1) / page * page, options: .storageModeShared, deallocator: nil)
        }
        guard let buffer else { throw ModelError.unexpected("No GPU memory for LFM2.5-ColBERT") }
        return buffer
    }

    private func data<T>(_ values: [T], _ shape: [Int], _ type: MPSDataType) -> MPSGraphTensorData {
        let buffer = values.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count) }!
        return MPSGraphTensorData(buffer, shape: shape.map { NSNumber(value: $0) }, dataType: type)
    }

    /// Rotary angles for positions 0..<length, as the model's default rope with theta 1,000,000.
    private static func rotations(length: Int) -> ([Float], [Float]) {
        let half = headSize / 2
        let frequencies = (0..<half).map { 1 / pow(1_000_000, Double(2 * $0) / Double(headSize)) }
        let angles = (0..<length).flatMap { position in (0..<headSize).map { Double(position) * frequencies[$0 % half] } }
        return (angles.map { Float(cos($0)) }, angles.map { Float(sin($0)) })
    }

    private func makeGraph(length: Int) -> Graph {
        let g = MPSGraph()
        let fileTensors = files.map { g.placeholder(shape: $0.tensor.shape, dataType: .bFloat16, name: nil) }
        func bfloat16(_ name: String) -> MPSGraphTensor {
            let (file, start, shape) = locations[name]!
            let values = g.sliceTensor(fileTensors[file], dimension: 0, start: start, length: shape.reduce(1, *), name: nil)
            return g.reshape(values, shape: shape.map { NSNumber(value: $0) }, name: nil)
        }
        func weight(_ name: String) -> MPSGraphTensor { g.cast(bfloat16(name), to: .float32, name: nil) }
        func number(_ value: Double) -> MPSGraphTensor { g.constant(value, dataType: .float32) }
        func linear(_ x: MPSGraphTensor, _ name: String) -> MPSGraphTensor {
            g.matrixMultiplication(primary: x, secondary: g.transposeTensor(weight(name), dimension: 0, withDimension: 1, name: nil), name: nil)
        }
        func rmsNorm(_ x: MPSGraphTensor, _ name: String) -> MPSGraphTensor {
            let meanSquare = g.mean(of: g.square(with: x, name: nil), axes: [-1], name: nil)
            let scale = g.reverseSquareRoot(with: g.addition(meanSquare, number(1e-5), name: nil), name: nil)
            return g.multiplication(weight(name), g.multiplication(x, scale, name: nil), name: nil)
        }
        func slice(_ x: MPSGraphTensor, _ dimension: Int, _ start: Int, _ count: Int) -> MPSGraphTensor {
            g.sliceTensor(x, dimension: dimension, start: start, length: count, name: nil)
        }

        let ids = g.placeholder(shape: [1, NSNumber(value: length)], dataType: .int32, name: nil)
        let attended = g.placeholder(shape: [1, 1, 1, NSNumber(value: length)], dataType: .float32, name: nil)
        let valid = g.placeholder(shape: [NSNumber(value: length), 1], dataType: .float32, name: nil)
        let cos = g.placeholder(shape: [1, NSNumber(value: length), NSNumber(value: Self.headSize)], dataType: .float32, name: nil)
        let sin = g.placeholder(shape: [1, NSNumber(value: length), NSNumber(value: Self.headSize)], dataType: .float32, name: nil)

        func rotated(_ x: MPSGraphTensor) -> MPSGraphTensor {  // x: heads × length × 64
            let half = g.concatTensor(g.negative(with: slice(x, 2, 32, 32), name: nil), with: slice(x, 2, 0, 32), dimension: 2, name: nil)
            return g.addition(g.multiplication(x, cos, name: nil), g.multiplication(half, sin, name: nil), name: nil)
        }
        func heads(_ x: MPSGraphTensor, _ count: Int, norm: String?) -> MPSGraphTensor {
            var h = g.reshape(x, shape: [NSNumber(value: length), NSNumber(value: count), NSNumber(value: Self.headSize)], name: nil)
            if let norm { h = rmsNorm(h, norm) }
            return g.transposeTensor(h, dimension: 0, withDimension: 1, name: nil)
        }
        func attention(_ h: MPSGraphTensor, _ p: String) -> MPSGraphTensor {
            let q = rotated(heads(linear(h, p + "q_proj.weight"), Self.heads, norm: p + "q_layernorm.weight"))
            let k = rotated(heads(linear(h, p + "k_proj.weight"), Self.keyHeads, norm: p + "k_layernorm.weight"))
            let v = heads(linear(h, p + "v_proj.weight"), Self.keyHeads, norm: nil)
            let n = NSNumber(value: length), d = NSNumber(value: Self.headSize)
            let groupedQ = g.reshape(q, shape: [8, 2, n, d], name: nil)  // each pair of query heads shares one key/value head
            let groupedK = g.reshape(k, shape: [8, 1, n, d], name: nil), groupedV = g.reshape(v, shape: [8, 1, n, d], name: nil)
            var scores = g.matrixMultiplication(primary: groupedQ, secondary: g.transposeTensor(groupedK, dimension: 2, withDimension: 3, name: nil), name: nil)
            scores = g.addition(g.multiplication(scores, number(1 / 8), name: nil), attended, name: nil)
            let mixed = g.matrixMultiplication(primary: g.softMax(with: scores, axis: 3, name: nil), secondary: groupedV, name: nil)
            let merged = g.reshape(g.transposeTensor(g.reshape(mixed, shape: [16, n, d], name: nil), dimension: 0, withDimension: 1, name: nil),
                                   shape: [n, NSNumber(value: Self.width)], name: nil)
            return linear(merged, p + "out_proj.weight")
        }
        func shortConv(_ h: MPSGraphTensor, _ p: String) -> MPSGraphTensor {
            let bcx = linear(h, p + "in_proj.weight")
            let b = slice(bcx, 1, 0, Self.width), c = slice(bcx, 1, Self.width, Self.width), x = slice(bcx, 1, 2 * Self.width, Self.width)
            let bx = g.multiplication(g.multiplication(b, x, name: nil), valid, name: nil)  // zero past the text, as the conv's own padding
            let kernel = g.reshape(weight(p + "conv.weight"), shape: [NSNumber(value: Self.width), 3], name: nil)
            let previous = g.padTensor(slice(bx, 0, 0, length - 1), with: .constant, leftPadding: [1, 0], rightPadding: [0, 0], constantValue: 0, name: nil)
            let next = g.padTensor(slice(bx, 0, 1, length - 1), with: .constant, leftPadding: [0, 0], rightPadding: [1, 0], constantValue: 0, name: nil)
            var y = g.multiplication(previous, g.reshape(slice(kernel, 1, 0, 1), shape: [1, NSNumber(value: Self.width)], name: nil), name: nil)
            y = g.addition(y, g.multiplication(bx, g.reshape(slice(kernel, 1, 1, 1), shape: [1, NSNumber(value: Self.width)], name: nil), name: nil), name: nil)
            y = g.addition(y, g.multiplication(next, g.reshape(slice(kernel, 1, 2, 1), shape: [1, NSNumber(value: Self.width)], name: nil), name: nil), name: nil)
            return linear(g.multiplication(c, y, name: nil), p + "out_proj.weight")
        }

        var x = g.cast(g.gather(withUpdatesTensor: bfloat16("embed_tokens.weight"), indicesTensor: g.reshape(ids, shape: [NSNumber(value: length)], name: nil),
                                axis: 0, batchDimensions: 0, name: nil), to: .float32, name: nil)
        for layer in 0..<16 {
            let p = "layers.\(layer)."
            let h = rmsNorm(x, p + "operator_norm.weight")
            x = g.addition(x, attentionLayers[layer] ? attention(h, p + "self_attn.") : shortConv(h, p + "conv."), name: nil)
            let f = rmsNorm(x, p + "ffn_norm.weight")
            let gate = linear(f, p + "feed_forward.w1.weight")
            let silu = g.multiplication(gate, g.sigmoid(with: gate, name: nil), name: nil)
            x = g.addition(x, linear(g.multiplication(silu, linear(f, p + "feed_forward.w3.weight"), name: nil), p + "feed_forward.w2.weight"), name: nil)
        }
        let projected = linear(rmsNorm(x, "embedding_norm.weight"), "dense.linear.weight")
        let norm = g.squareRoot(with: g.reductionSum(with: g.square(with: projected, name: nil), axes: [-1], name: nil), name: nil)
        let output = g.division(projected, g.maximum(norm, number(1e-12), name: nil), name: nil)
        return Graph(graph: g, ids: ids, attended: attended, valid: valid, cos: cos, sin: sin, output: output, files: fileTensors)
    }
}
