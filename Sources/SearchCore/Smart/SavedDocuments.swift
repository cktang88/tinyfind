import Foundation

/// LFM2.5-ColBERT document vectors on disk, so files are encoded again only when they change. Same pattern as the saved summaries.
/// Layout: format (8 bytes), characters of text each was encoded from (8), count (8), each modified time (8 each), each last-used time (8 each), each vector count (4 each),
/// each text length (4 each), each path length (4 each), then every vector as 16-bit floats, then the texts, then the paths.
private let format: UInt64 = 1
public enum SavedDocuments {
    public static func save(_ documents: [String: EncodedDocument], to url: URL) {
        var data = Data()
        withUnsafeBytes(of: format) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt64(SecondPass.documentCharacters)) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt64(documents.count)) { data.append(contentsOf: $0) }
        documents.values.map(\.modified.timeIntervalSince1970).withUnsafeBytes { data.append(contentsOf: $0) }
        documents.values.map(\.used.timeIntervalSince1970).withUnsafeBytes { data.append(contentsOf: $0) }
        documents.values.map { UInt32($0.vectors.count / ColBERT.vectorLength) }.withUnsafeBytes { data.append(contentsOf: $0) }
        documents.values.map { UInt32($0.text.utf8.count) }.withUnsafeBytes { data.append(contentsOf: $0) }
        documents.keys.map { UInt32($0.utf8.count) }.withUnsafeBytes { data.append(contentsOf: $0) }
        for document in documents.values { document.vectors.withUnsafeBytes { data.append(contentsOf: $0) } }
        for document in documents.values { data.append(contentsOf: Array(document.text.utf8)) }
        for path in documents.keys { data.append(contentsOf: Array(path.utf8)) }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    /// Nil when there is no usable file: missing, cut short, an older format, or encoded from a different length of text.
    public static func load(from url: URL) -> [String: EncodedDocument]? {
        guard let data = try? Data(contentsOf: url), data.count >= 24 else { return nil }
        return data.withUnsafeBytes { raw -> [String: EncodedDocument]? in
            guard raw.loadUnaligned(fromByteOffset: 0, as: UInt64.self) == format,
                  raw.loadUnaligned(fromByteOffset: 8, as: UInt64.self) == UInt64(SecondPass.documentCharacters)
            else { return nil }
            let count = Int(min(raw.loadUnaligned(fromByteOffset: 16, as: UInt64.self), 10_000_000))
            let usedStart = 24 + count * 8
            let vectorCountsStart = usedStart + count * 8
            let textLengthsStart = vectorCountsStart + count * 4
            let pathLengthsStart = textLengthsStart + count * 4
            let vectorsStart = pathLengthsStart + count * 4
            guard vectorsStart <= raw.count else { return nil }
            func lengths(at start: Int) -> [Int] { (0..<count).map { Int(raw.loadUnaligned(fromByteOffset: start + $0 * 4, as: UInt32.self)) } }
            let vectorCounts = lengths(at: vectorCountsStart), textLengths = lengths(at: textLengthsStart), pathLengths = lengths(at: pathLengthsStart)
            let textsStart = vectorsStart + vectorCounts.reduce(0, +) * ColBERT.vectorLength * 2
            let pathsStart = textsStart + textLengths.reduce(0, +)
            guard pathsStart + pathLengths.reduce(0, +) == raw.count else { return nil }

            var documents: [String: EncodedDocument] = [:]
            var vectorAt = vectorsStart, textAt = textsStart, pathAt = pathsStart
            for i in 0..<count {
                let halves = vectorCounts[i] * ColBERT.vectorLength
                let vectors = (0..<halves).map { raw.loadUnaligned(fromByteOffset: vectorAt + $0 * 2, as: UInt16.self) }
                let text = String(decoding: raw[textAt..<textAt + textLengths[i]], as: UTF8.self)
                let path = String(decoding: raw[pathAt..<pathAt + pathLengths[i]], as: UTF8.self)
                documents[path] = EncodedDocument(modified: Date(timeIntervalSince1970: raw.loadUnaligned(fromByteOffset: 24 + i * 8, as: Double.self)),
                                                  used: Date(timeIntervalSince1970: raw.loadUnaligned(fromByteOffset: usedStart + i * 8, as: Double.self)),
                                                  text: text, vectors: vectors)
                vectorAt += halves * 2
                textAt += textLengths[i]
                pathAt += pathLengths[i]
            }
            return documents
        }
    }
}
