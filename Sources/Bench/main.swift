import Foundation
import SearchCore

func time(_ work: () -> Void) -> Double {
    let start = Date()
    work()
    return Date().timeIntervalSince(start) * 1000
}

let index = FileIndex(root: NSHomeDirectory())
let savedFile = URL(fileURLWithPath: NSTemporaryDirectory() + "fsbench-index.bin")
print("crawl: \(Int(time { index.rebuild() })) ms, \(index.count) entries")
print("save:  \(Int(time { index.save(to: savedFile) })) ms")
print("load:  \(Int(time { _ = FileIndex(root: NSHomeDirectory()).load(from: savedFile) })) ms")
print("check folders for missed changes: \(Int(time { index.refreshChangedFolders(under: [NSHomeDirectory()]) })) ms")
print("refresh one folder: \(String(format: "%.1f", time { index.refresh([NSHomeDirectory() + "/Documents"]) })) ms")

let queries = CommandLine.arguments.count > 1 ? Array(CommandLine.arguments.dropFirst()) : ["a", "readme", "package json", "zzqx"]
for query in queries {
    var results: [String] = []
    let runs = (0..<10).map { _ in time { results = index.search(query) } }.sorted()
    print("search \(query): \(String(format: "%.1f", runs[5])) ms, top: \(results.first ?? "-")")
}
