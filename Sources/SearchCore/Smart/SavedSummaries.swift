import Accelerate
import Foundation

/// File summaries on disk, so files are read again only when they change. Same pattern as the saved index.
/// Name words are not saved: they come from the path again.
/// Layout: format (8 bytes), vector length (8), count (8), each modified time (8 each), each word count (4 each),
/// each path length (4 each), then every word (8 each), every vector as 16-bit floats, then the paths.
private let format: UInt64 = 2  // wider keyword window and full word stems
public enum SavedSummaries {
    public static func save(_ summaries: [String: FileSummary], dimension: Int, to url: URL) {
        let entries = summaries.filter { $0.value.vector.count == dimension }
        var data = Data()
        withUnsafeBytes(of: format) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt64(dimension)) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt64(entries.count)) { data.append(contentsOf: $0) }
        entries.values.map(\.modified.timeIntervalSince1970).withUnsafeBytes { data.append(contentsOf: $0) }
        entries.values.map { UInt32($0.words.count) }.withUnsafeBytes { data.append(contentsOf: $0) }
        entries.keys.map { UInt32($0.utf8.count) }.withUnsafeBytes { data.append(contentsOf: $0) }
        entries.values.flatMap(\.words).withUnsafeBytes { data.append(contentsOf: $0) }
        halfFloats(entries.values.flatMap(\.vector)).withUnsafeBytes { data.append(contentsOf: $0) }
        for path in entries.keys { data.append(contentsOf: Array(path.utf8)) }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    /// Nil when there is no usable file: missing, cut short, an older format, or saved for another model.
    public static func load(from url: URL, dimension: Int) -> [String: FileSummary]? {
        guard let data = try? Data(contentsOf: url), data.count >= 24 else { return nil }
        return data.withUnsafeBytes { raw -> [String: FileSummary]? in
            guard raw.loadUnaligned(fromByteOffset: 0, as: UInt64.self) == format,
                  raw.loadUnaligned(fromByteOffset: 8, as: UInt64.self) == UInt64(dimension)
            else { return nil }
            let count = Int(min(raw.loadUnaligned(fromByteOffset: 16, as: UInt64.self), 100_000_000))
            let wordCountsStart = 24 + count * 8
            let pathLengthsStart = wordCountsStart + count * 4
            let wordsStart = pathLengthsStart + count * 4
            guard wordsStart <= raw.count else { return nil }
            let wordCounts = (0..<count).map { Int(raw.loadUnaligned(fromByteOffset: wordCountsStart + $0 * 4, as: UInt32.self)) }
            let pathLengths = (0..<count).map { Int(raw.loadUnaligned(fromByteOffset: pathLengthsStart + $0 * 4, as: UInt32.self)) }
            let vectorsStart = wordsStart + wordCounts.reduce(0, +) * 8
            let pathsStart = vectorsStart + count * dimension * 2
            guard pathsStart + pathLengths.reduce(0, +) == raw.count else { return nil }
            let vectors = floats(fromHalves: (0..<count * dimension).map { raw.loadUnaligned(fromByteOffset: vectorsStart + $0 * 2, as: UInt16.self) })

            var summaries: [String: FileSummary] = [:]
            var wordAt = wordsStart, pathAt = pathsStart
            for i in 0..<count {
                let modified = raw.loadUnaligned(fromByteOffset: 24 + i * 8, as: Double.self)
                let words = (0..<wordCounts[i]).map { raw.loadUnaligned(fromByteOffset: wordAt + $0 * 8, as: UInt64.self) }
                let path = String(decoding: raw[pathAt..<pathAt + pathLengths[i]], as: UTF8.self)
                summaries[path] = FileSummary(modified: Date(timeIntervalSince1970: modified), inRepo: false, words: words,
                                              nameWords: stems(in: (path as NSString).lastPathComponent),
                                              vector: Array(vectors[i * dimension..<(i + 1) * dimension]))
                wordAt += wordCounts[i] * 8
                pathAt += pathLengths[i]
            }
            return summaries
        }
    }
}

/// 16-bit floats, so saved vectors take half the space. Fine for unit vectors compared by dot product.
func halfFloats(_ floats: [Float]) -> [UInt16] {
    var halves = [UInt16](repeating: 0, count: floats.count)
    convert(floats, into: &halves, with: vImageConvert_PlanarFtoPlanar16F)
    return halves
}

func floats(fromHalves halves: [UInt16]) -> [Float] {
    var floats = [Float](repeating: 0, count: halves.count)
    convert(halves, into: &floats, with: vImageConvert_Planar16FtoPlanarF)
    return floats
}

/// Runs a vImage conversion over all values as one row.
private func convert<A, B>(_ values: [A], into result: inout [B],
                              with conversion: (UnsafePointer<vImage_Buffer>, UnsafePointer<vImage_Buffer>, vImage_Flags) -> vImage_Error) {
    guard !values.isEmpty else { return }
    let count = vImagePixelCount(values.count)
    var values = values
    values.withUnsafeMutableBytes { source in
        result.withUnsafeMutableBytes { target in
            var from = vImage_Buffer(data: source.baseAddress, height: 1, width: count, rowBytes: source.count)
            var to = vImage_Buffer(data: target.baseAddress, height: 1, width: count, rowBytes: target.count)
            _ = conversion(&from, &to, 0)
        }
    }
}
