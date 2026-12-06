import Foundation
import SearchCore

// Checks the smart search against the Python eval. Usage:
//   fseval firstpass <model folder> <dump.json> <queries.json>   share of queries whose answer the first pass keeps
//   fseval parity <model folder> <dump.json> <queries.json> <python vectors.f32>   cosine between Swift and Python blink vectors
//   fseval rerank <model folder> <dump.json> <queries.json> [no-dates]   first right and top 5 after LFM2.5-ColBERT and the date rules
//   fseval colbertparity <model folder> <pairs.json>   token ids and MaxSim scores against sentence-transformers
//   fseval d1 <model folder> <dump.json> <queries.json> <second pass.jsonl> [out.jsonl]   first right after d1 reorders each top 5
//   fseval readtime <model folder> <summaries file>   first described search over the home folder, with or without saved summaries
//   fseval profile <model folder>   where the first described search spends its time

let arguments = CommandLine.arguments
let mode = arguments[1]
let modelFolder = URL(fileURLWithPath: arguments[2])
let embedding = try StaticEmbedding(folder: modelFolder.appendingPathComponent("blink-8M"))
let firstPass = FirstPass(embedding: embedding)
let home = FileManager.default.homeDirectoryForCurrentUser.path

struct Doc: Decodable {
    let path: String
    let text: String
    let modified: Date
}
struct Query: Decodable {
    let id: String
    let split: String
    let query: String
    let expected: [String]
}

func load<T: Decodable>(_ type: T.Type, _ path: String) -> T {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return try! decoder.decode(T.self, from: Data(contentsOf: URL(fileURLWithPath: path)))
}

func footprint() -> UInt64 {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
    return info.phys_footprint / 1_000_000
}

/// Whether a decoy path, a real path below home, sits in a git repository: the same rule FileIndex.files(home:) uses.
var knownRepos: [String: Bool] = [:]
func inRepo(folder: String) -> Bool {
    guard folder.hasPrefix(home + "/") else { return false }
    if let known = knownRepos[folder] { return known }
    let answer = FileManager.default.fileExists(atPath: folder + "/.git") || inRepo(folder: (folder as NSString).deletingLastPathComponent)
    knownRepos[folder] = answer
    return answer
}

func seconds(since start: Date) -> String { String(format: "%.1f s", Date().timeIntervalSince(start)) }

let onHome = ["readtime", "profile", "colbertparity"].contains(mode)
let docs = onHome ? [] : load([Doc].self, arguments[3])
let queries = onHome ? [] : load([Query].self, arguments[4])

func summarizeDocs() -> [FileSummary] {
    let start = Date()
    let repoFlags = docs.map { $0.path.hasPrefix("decoy") && inRepo(folder: (String($0.path.dropFirst(5)) as NSString).deletingLastPathComponent) }
    var summaries = [FileSummary?](repeating: nil, count: docs.count)
    summaries.withUnsafeMutableBufferPointer { summaries in
        DispatchQueue.concurrentPerform(iterations: docs.count) { i in
            let doc = docs[i]
            summaries[i] = firstPass.summary(path: doc.path, text: doc.text, modified: doc.modified, inRepo: repoFlags[i])
        }
    }
    print("summarized \(docs.count) texts in \(seconds(since: start)), \(summaries.filter { $0!.inRepo }.count) in repos")
    return summaries.map { $0! }
}

func median(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }

switch mode {
case "rerank":
    let files = summarizeDocs()
    let secondPass = SecondPass(colbert: try ColBERT(folder: modelFolder.appendingPathComponent("lfm2.5-colbert")))
    let today = arguments.last == "no-dates" ? nil : ISO8601DateFormatter().date(from: "2026-12-04T00:00:00Z")
    for round in ["cold", "warm"] {
        for split in ["dev", "test"] {
            let selected = queries.filter { $0.split == split }
            var first = 0, top5 = 0, millis: [Double] = []
            for query in selected {
                let start = Date()
                let top = firstPass.top(query.query, in: files)
                let candidates = top.map { i in Candidate(path: docs[i].path, label: docs[i].path, modified: docs[i].modified) { docs[i].text } }
                let order = try secondPass.order(query.query, candidates, today: today).map { docs[top[$0]].path }
                millis.append(Date().timeIntervalSince(start) * 1000)
                if query.expected.contains(order[0]) { first += 1 }
                if order.prefix(5).contains(where: query.expected.contains) { top5 += 1 }
            }
            print(String(format: "%@ %@: first right %d/%d = %.1f%%, top 5 %d/%d = %.1f%%, median %.0f ms, max %.0f ms per query", round, split,
                         first, selected.count, 100 * Double(first) / Double(selected.count), top5, selected.count,
                         100 * Double(top5) / Double(selected.count), median(millis), millis.max()!))
        }
    }
case "d1":
    print("footprint before d1 \(footprint()) MB")
    var start = Date()
    let thirdPass = ThirdPass(d1: try D1(folder: modelFolder.appendingPathComponent("d1-2b")))
    print("loaded d1 in \(seconds(since: start)), footprint \(footprint()) MB")
    struct Ranked: Decodable { let id: String; let results: [String] }
    let ranked = Dictionary(uniqueKeysWithValues: try String(contentsOfFile: arguments[5], encoding: .utf8).split(separator: "\n")
        .map { try JSONDecoder().decode(Ranked.self, from: Data($0.utf8)) }.map { ($0.id, $0.results) })
    let byPath = Dictionary(docs.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
    let today = ISO8601DateFormatter().date(from: "2026-12-04T00:00:00Z")!
    var lines: [String] = []
    for split in ["dev", "test"] {
        let selected = queries.filter { $0.split == split }
        var first = 0, millis: [Double] = []
        for query in selected {
            let files = ranked[query.id]!.prefix(ThirdPass.count).compactMap { byPath[$0] }
            let candidates = files.map { doc in Candidate(path: doc.path, label: doc.path, modified: doc.modified) { doc.text } }
            start = Date()
            let probabilities = try thirdPass.probabilities(query.query, candidates, today: today)
            millis.append(Date().timeIntervalSince(start) * 1000)
            let order = files.indices.sorted { probabilities[$0] > probabilities[$1] }.map { files[$0].path }
            if query.expected.contains(order[0]) { first += 1 }
            let probs = Dictionary(uniqueKeysWithValues: probabilities.enumerated().map { (String($0.offset + 1), $0.element) }) as [String: Double]
            let line: [String: Any] = ["id": query.id, "mode": "swift-d1", "results": order, "probs": probs, "ms": Int(millis.last!)]
            lines.append(String(data: try JSONSerialization.data(withJSONObject: line), encoding: .utf8)!)
        }
        print(String(format: "%@: first right %d/%d = %.1f%%, median %.0f ms, max %.0f ms per query", split, first, selected.count,
                     100 * Double(first) / Double(selected.count), median(millis), millis.max()!))
    }
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    print("peak memory \(usage.ru_maxrss / 1_000_000) MB, footprint now \(footprint()) MB")
    if arguments.count > 6 { try lines.joined(separator: "\n").write(toFile: arguments[6], atomically: true, encoding: .utf8) }
case "colbertparity":
    struct Pair: Decodable { let query: String; let doc: String; let score: Float; let query_ids: [Int]; let doc_ids: [Int] }
    let colbert = try ColBERT(folder: modelFolder.appendingPathComponent("lfm2.5-colbert"))
    for pair in load([Pair].self, arguments[3]) {
        let queryIDs = Array(([1, 64400] + colbert.tokenIDs(for: pair.query)).prefix(32))
        let idsMatch = pair.query_ids == queryIDs + Array(repeating: 7, count: 32 - queryIDs.count)
            && pair.doc_ids == Array(([1, 64401] + colbert.tokenIDs(for: pair.doc)).prefix(512))
        let score = ColBERT.maxSim(try colbert.queryVectors(pair.query), try colbert.documentVectors(pair.doc))
        print(String(format: "python %.4f swift %.4f diff %.4f ids %@", pair.score, score, score - pair.score, idsMatch ? "same" : "DIFFER"))
        let swiftIDs = Array(([1, 64401] + colbert.tokenIDs(for: pair.doc)).prefix(512))
        if let at = zip(pair.doc_ids, swiftIDs).enumerated().first(where: { $0.element.0 != $0.element.1 })?.offset {
            print("  first doc id difference at \(at): python \(pair.doc_ids[at...].prefix(4)) swift \(swiftIDs[at...].prefix(4))")
        }
    }
case "firstpass":
    let fresh = summarizeDocs()
    let savedFile = FileManager.default.temporaryDirectory.appendingPathComponent("fseval-summaries.bin")
    SavedSummaries.save(Dictionary(zip(docs.map(\.path), fresh), uniquingKeysWith: { first, _ in first }), dimension: embedding.dimension, to: savedFile)
    let loaded = SavedSummaries.load(from: savedFile, dimension: embedding.dimension)!
    var tops: [String: [String]] = [:]
    for (files, how) in [(fresh, ""), (docs.indices.map { loaded[docs[$0].path] ?? fresh[$0] }, " after save and load")] {
        print("ranking summaries\(how):")
        for split in ["dev", "test"] {
            let selected = queries.filter { $0.split == split }
            var kept = 0, millis: [Double] = []
            for query in selected {
                let start = Date()
                let top = firstPass.top(query.query, in: files).map { docs[$0].path }
                millis.append(Date().timeIntervalSince(start) * 1000)
                if how.isEmpty { tops[query.id] = top }
                if top.contains(where: query.expected.contains) { kept += 1 }
            }
            print(String(format: "%@: kept in top %d: %d/%d = %.1f%%, median %.0f ms per query", split, FirstPass.keep, kept, selected.count,
                         100 * Double(kept) / Double(selected.count), millis.sorted()[millis.count / 2]))
        }
    }
    if arguments.count > 5 { try! JSONSerialization.data(withJSONObject: tops).write(to: URL(fileURLWithPath: arguments[5])) }
case "parity":
    let python = try! Data(contentsOf: URL(fileURLWithPath: arguments[5])).withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    let texts = docs.map { $0.path + "\n" + String(String.UnicodeScalarView($0.text.unicodeScalars.prefix(FirstPass.textCharacters))) } + queries.map(\.query)
    var cosines = [Float](repeating: 0, count: texts.count)
    cosines.withUnsafeMutableBufferPointer { cosines in
        DispatchQueue.concurrentPerform(iterations: texts.count) { i in
            let swift = embedding.vector(for: texts[i])
            let reference = python[(i * embedding.dimension)..<((i + 1) * embedding.dimension)]
            let dot = zip(swift, reference).reduce(0) { $0 + $1.0 * $1.1 }
            let norms = (swift.reduce(0) { $0 + $1 * $1 } * reference.reduce(0) { $0 + $1 * $1 }).squareRoot()
            cosines[i] = norms == 0 ? (swift.allSatisfy { $0 == 0 } && reference.allSatisfy { $0 == 0 } ? 1 : 0) : dot / norms
        }
    }
    let sorted = cosines.sorted()
    print(String(format: "%d texts: min cosine %.6f, median %.6f, below 0.999: %d", texts.count, sorted[0], sorted[sorted.count / 2],
                 cosines.filter { $0 < 0.999 }.count))
    for i in cosines.indices where cosines[i] < 0.999 { print(String(format: "%.4f", cosines[i]), i, texts[i].prefix(80).debugDescription) }
case "readtime":
    let saved = URL(fileURLWithPath: arguments[3])
    let appIndex = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("TinyFind/index.bin")
    let index = FileIndex(root: home, otherRoots: ["/Applications", "/System/Applications"])  // as TinyFind opens it
    print(index.load(from: appIndex) ? "loaded TinyFind's index.bin" : "built the index, as TinyFind's index.bin did not load")
    if index.count == 0 { index.rebuild() }
    print("index has \(index.count) entries, footprint \(footprint()) MB")
    let hadSaved = FileManager.default.fileExists(atPath: saved.path)
    var start = Date()
    let smart = try SmartSearch(modelFolder: modelFolder, home: home)
    print("models loaded in \(seconds(since: start))")
    smart.load(from: saved)
    let files = index.files(home: home)
    _ = smart.search("paper that mentions bitter lesson", among: files)
    print("first described search \(hadSaved ? "with" : "without") saved summaries: \(seconds(since: start)) for \(files.count) files, \(files.filter { !$0.inRepo }.count) outside repos")
    start = Date()
    smart.save(to: saved)
    for file in [saved, saved.deletingLastPathComponent().appendingPathComponent("colbert.bin")] {
        let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
        print("saved \(file.lastPathComponent): \(size / 1000) KB")
    }
    print("saving took \(seconds(since: start))")
    start = Date()
    _ = smart.search("tax return from last year", among: index.files(home: home))
    print("next search, files listed again: \(seconds(since: start))")
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    print("peak memory \(usage.ru_maxrss / 1_000_000) MB, footprint now \(footprint()) MB")
case "profile":
    var start = Date()
    let index = FileIndex(root: home)
    index.rebuild()
    print("built index in \(seconds(since: start))")
    start = Date()
    let files = index.files(home: home)
    print("listed \(files.count) files and found \(files.filter(\.inRepo).count) in repos in \(seconds(since: start))")
    let reader = FileTextReader()
    let lock = NSLock()
    var spent: [String: (count: Int, nanos: UInt64)] = [:]
    func add(_ phase: String, _ since: UInt64) -> UInt64 {
        let now = DispatchTime.now().uptimeNanoseconds
        lock.lock()
        spent[phase, default: (0, 0)].count += 1
        spent[phase, default: (0, 0)].nanos += now - since
        lock.unlock()
        return now
    }
    func kind(_ path: String, _ text: String?) -> String {
        let ext = (path as NSString).pathExtension.lowercased()
        if ext == "pdf" { return "read pdf" }
        if ["rtf", "doc", "docx", "odt"].contains(ext) { return "read rich text" }
        return text == nil ? "read other, no text" : "read plain text"
    }
    start = Date()
    DispatchQueue.concurrentPerform(iterations: files.count) { i in
        let path = files[i].path
        var t = DispatchTime.now().uptimeNanoseconds
        let label = String(path.dropFirst(home.count + 1))
        guard !files[i].inRepo else {
            _ = stems(in: label)
            _ = add("words, repo file", t)
            return
        }
        let text = autoreleasepool { reader.text(at: path, maxCharacters: FirstPass.indexedCharacters) }
        t = add(kind(path, text), t)
        let cut = String(String.UnicodeScalarView((text ?? "").unicodeScalars.prefix(FirstPass.textCharacters)))
        _ = stems(in: label + " " + (text ?? ""))
        t = add("words", t)
        _ = embedding.tokenIDs(for: label + "\n" + cut)
        t = add("tokenize", t)
        _ = embedding.vector(for: label + "\n" + cut)
        _ = add("tokenize + pool", t)
    }
    let wall = Date().timeIntervalSince(start)
    print(String(format: "summarize wall %.1f s on %d cores; thread-seconds per phase:", wall, ProcessInfo.processInfo.activeProcessorCount))
    for (phase, value) in spent.sorted(by: { $0.value.nanos > $1.value.nanos }) {
        print(String(format: "  %-22@ %8d files %8.1f s", phase as NSString, value.count, Double(value.nanos) / 1e9))
    }
default:
    print("unknown mode")
}
