import Foundation
import SearchCore

func time(_ work: () -> Void) -> Double {
    let start = Date()
    work()
    return Date().timeIntervalSince(start) * 1000
}

let index = FileIndex(root: NSHomeDirectory())
print("crawl: \(Int(time { index.rebuild() })) ms, \(index.count) entries")

let queries = CommandLine.arguments.count > 1 ? Array(CommandLine.arguments.dropFirst()) : ["a", "readme", "package json", "zzqx"]
for query in queries {
    var hits: [String] = []
    let runs = (0..<10).map { _ in time { hits = index.search(query) } }.sorted()
    print("\(query): \(String(format: "%.1f", runs[5])) ms, top: \(hits.first ?? "-")")
}
