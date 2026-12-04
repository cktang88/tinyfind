import Foundation
import SearchCore

func time(_ work: () -> Void) -> Double {
    let start = Date()
    work()
    return Date().timeIntervalSince(start) * 1000
}

/// What Activity Monitor shows as Memory. Run with MallocLargeCache=0, as the app is, so freed arrays do not count.
func memoryInUse() -> Int {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    _ = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
    }
    return Int(info.phys_footprint) / 1_000_000
}

let index = FileIndex(root: NSHomeDirectory())
let savedFile = URL(fileURLWithPath: NSTemporaryDirectory() + "fsbench-index.bin")
print("crawl: \(Int(time { index.rebuild() })) ms, \(index.count) entries")
print("save:  \(Int(time { index.save(to: savedFile) })) ms")
let loaded = FileIndex(root: NSHomeDirectory())
let before = memoryInUse()
print("load:  \(Int(time { _ = loaded.load(from: savedFile) })) ms, the loaded index takes \(memoryInUse() - before) MB")
print("check folders for missed changes: \(Int(time { index.refreshChangedFolders(under: [NSHomeDirectory()]) })) ms")
print("refresh one folder: \(String(format: "%.1f", time { index.refresh([NSHomeDirectory() + "/Documents"]) })) ms")

let queries = CommandLine.arguments.count > 1 ? Array(CommandLine.arguments.dropFirst()) : ["a", "readme", "package json", "zzqx"]
for query in queries {
    var results: [String] = []
    let runs = (0..<10).map { _ in time { results = index.search(query) } }.sorted()
    print("search \(query): \(String(format: "%.1f", runs[5])) ms, top: \(results.first ?? "-")")
}
