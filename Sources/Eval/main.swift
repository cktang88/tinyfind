import Foundation
import SearchCore

// Checks the smart search against the Python eval. Usage:
//   fseval firstpass <model folder> <dump.json> <queries.json>   share of queries whose answer the first pass keeps
//   fseval parity <model folder> <dump.json> <queries.json> <python vectors.f32>   cosine between Swift and Python blink vectors
//   fseval readtime <model folder>   time to read and summarize every file TinyFind indexes in the home folder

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

func seconds(since start: Date) -> String { String(format: "%.1f s", Date().timeIntervalSince(start)) }

let docs = mode == "readtime" ? [] : load([Doc].self, arguments[3])
let queries = mode == "readtime" ? [] : load([Query].self, arguments[4])

switch mode {
case "firstpass":
    let start = Date()
    let repos = RepoCheck(home: home)
    var summaries = [FileSummary?](repeating: nil, count: docs.count)
    summaries.withUnsafeMutableBufferPointer { summaries in
        DispatchQueue.concurrentPerform(iterations: docs.count) { i in
            let doc = docs[i]
            let inRepo = doc.path.hasPrefix("decoy") && repos.contains(String(doc.path.dropFirst(5)))
            summaries[i] = firstPass.summary(path: doc.path, text: doc.text, modified: doc.modified, inRepo: inRepo)
        }
    }
    let files = summaries.map { $0! }
    print("summarized \(docs.count) texts in \(seconds(since: start)), \(files.filter(\.inRepo).count) in repos")
    var tops: [String: [String]] = [:]
    for split in ["dev", "test"] {
        let selected = queries.filter { $0.split == split }
        var kept = 0, millis: [Double] = []
        for query in selected {
            let start = Date()
            let top = firstPass.top(query.query, in: files).map { docs[$0].path }
            millis.append(Date().timeIntervalSince(start) * 1000)
            tops[query.id] = top
            if top.contains(where: query.expected.contains) { kept += 1 }
        }
        print(String(format: "%@: kept in top %d: %d/%d = %.1f%%, median %.0f ms per query", split, FirstPass.keep, kept, selected.count,
                     100 * Double(kept) / Double(selected.count), millis.sorted()[millis.count / 2]))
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
    var start = Date()
    let index = FileIndex(root: home)
    index.rebuild()
    let listStart = Date()
    let files = index.files()
    print("listed files in \(seconds(since: listStart))")
    print("footprint with index and file list: \(footprint()) MB")
    print("indexed \(index.count) entries, \(files.count) files in \(seconds(since: start))")
    let smart = try SmartSearch(modelFolder: modelFolder, home: home)
    start = Date()
    _ = smart.search("warm up", among: files)
    print("cold: read and summarized \(files.count) files in \(seconds(since: start))")
    start = Date()
    _ = smart.search("paper that mentions bitter lesson", among: files)
    print("warm search over \(files.count) files: \(seconds(since: start))")
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    print("peak memory \(usage.ru_maxrss / 1_000_000) MB")
    print("memory footprint now \(footprint()) MB")
default:
    print("unknown mode")
}
