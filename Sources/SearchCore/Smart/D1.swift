import CoreML
import Foundation

/// LiquidAI d1-2B through Core ML, answering one "choice" question the way its system_one does: the prompt
/// `D1Prompt` writes, one forward pass, and the option codes' logits at the last token through a softmax at
/// calibration.json's temperature.
public final class D1 {
    static let temperature = 1.337398453966105
    static let lengths = [512, 1024, 1536, 2048, 2560, 3072, 4096]  // scripts/convert-d1.py's BUCKETS: prompts are padded to one

    let prompt: D1Prompt
    private let compiled: URL
    private let configuration = MLModelConfiguration()
    private var models: [Int: MLModel]  // one per padded length: a model whose input length changes is slow to switch
    private let lock = NSLock()  // one prediction at a time; Core ML already uses every core

    /// Loads D1.mlpackage and tokenizer.json from the folder scripts/convert-d1.py writes.
    /// The package is compiled once and the compiled model kept next to it.
    public init(folder: URL) throws {
        compiled = folder.appendingPathComponent("D1.mlmodelc")
        if !FileManager.default.fileExists(atPath: compiled.path) {
            let temporary = try MLModel.compileModel(at: folder.appendingPathComponent("D1.mlpackage"))
            try FileManager.default.moveItem(at: temporary, to: compiled)
        }
        configuration.computeUnits = .cpuAndGPU  // on the CPU alone its answers are wrong; the GPU matches Python
        models = [1536: try MLModel(contentsOf: compiled, configuration: configuration)]  // the most common length
        prompt = try D1Prompt(tokenizerJSON: Data(contentsOf: folder.appendingPathComponent("tokenizer.json")))
    }

    /// Each option's probability of being the answer to `instructions` about `state`. Nil when the prompt is longer
    /// than the model takes.
    public func choose(_ instructions: String, options: [String], state: String) throws -> [Double]? {
        let ids = prompt.ids(instructions, options: options, state: state)
        guard let length = Self.lengths.first(where: { $0 >= ids.count }) else { return nil }
        let logits = try lastLogits(ids + Array(repeating: prompt.padding, count: length - ids.count), count: ids.count)
        let scores = prompt.codes.prefix(options.count).map { ids in Double(ids.map { logits[$0] }.max()!) / Self.temperature }
        let exps = scores.map { exp($0 - scores.max()!) }
        return exps.map { $0 / exps.reduce(0, +) }
    }

    private func lastLogits(_ ids: [Int], count: Int) throws -> [Float] {
        let input = try MLMultiArray(shape: [1, NSNumber(value: ids.count)], dataType: .int32)
        let pointer = input.dataPointer.assumingMemoryBound(to: Int32.self)
        for (i, id) in ids.enumerated() { pointer[i] = Int32(id) }
        let counted = try MLMultiArray(shape: [1], dataType: .int32)
        counted[0] = NSNumber(value: count)
        let features = try MLDictionaryFeatureProvider(dictionary: ["input_ids": input, "count": counted])
        lock.lock()
        defer { lock.unlock() }
        let model = try models[ids.count] ?? MLModel(contentsOf: compiled, configuration: configuration)
        models[ids.count] = model
        guard let output = try model.prediction(from: features).featureValue(for: "logits")?.multiArrayValue,
              output.dataType == .float32, output.strides.last == 1
        else { throw ModelError.unexpected("d1 gave no float32 logits") }
        return Array(UnsafeBufferPointer(start: output.dataPointer.assumingMemoryBound(to: Float.self), count: output.count))
    }
}

/// d1's prompt for one "choice" question over a text state, as its prompt.py renders it, and its token ids.
public struct D1Prompt {
    let codes: [[Int]]  // each option code's tokens: "A" and " A", "B" and " B"...
    let padding: Int
    private let tokenizer: BytePairTokenizer
    private let specialTokens: NSRegularExpression

    public init(tokenizerJSON: Data) throws {
        tokenizer = try BytePairTokenizer(tokenizerJSON: tokenizerJSON)
        let added = (try JSONSerialization.jsonObject(with: tokenizerJSON) as? [String: Any])?["added_tokens"] as? [[String: Any]] ?? []
        let names = added.filter { $0["special"] as? Bool == true }.compactMap { $0["content"] as? String }.filter { $0.count > 1 }
        specialTokens = try NSRegularExpression(pattern: names.sorted { $0.count > $1.count }
            .map(NSRegularExpression.escapedPattern).joined(separator: "|"))
        let tokenizer = self.tokenizer
        codes = Self.letters.map { code in [code, " " + code].map { tokenizer.ids(for: $0) }.filter { $0.count == 1 }.map { $0[0] } }
        guard codes.allSatisfy({ $0.count == 2 }), let padding = tokenizer.id(of: "<|pad|>")
        else { throw ModelError.unexpected("tokenizer.json lacks d1's option codes") }
        self.padding = padding
    }

    private static let letters = (65...90).map { String(UnicodeScalar(UInt8($0))) }

    public func text(_ instructions: String, options: [String], state: String) -> String {
        let lines = zip(Self.letters, options).map { "\($0) \($1)" }.joined(separator: "\n")
        let question = "\(instructions)\n\nOptions:\n\(lines)\n\nReply with the option code only."
        return "<|startoftext|><|im_start|>user\n\(plain(state + "\n\n"))\nQUESTION:\n\(plain(question))"
            + "<|im_end|>\n<|im_start|>assistant\n<think></think>"
    }

    public func ids(_ instructions: String, options: [String], state: String) -> [Int] {
        tokenizer.ids(for: text(instructions, options: options, state: state))
    }

    public func tokenIDs(for text: String) -> [Int] {
        tokenizer.ids(for: text)
    }

    /// The text with a zero-width space after the first character of every special token in it, so the caller's
    /// text cannot close a turn.
    private func plain(_ text: String) -> String {
        var text = text
        while case let matches = specialTokens.matches(in: text, range: NSRange(text.startIndex..., in: text)), !matches.isEmpty {
            for match in matches.reversed() {
                text.insert("\u{200B}", at: text.index(after: Range(match.range, in: text)!.lowerBound))
            }
        }
        return text
    }
}
