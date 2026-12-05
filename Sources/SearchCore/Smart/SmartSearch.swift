import Foundation

/// Finds a file from a description ("paper that mentions bitter lesson") with the first pass over every indexed file.
/// Each file is read and summarized once, then kept in memory until it changes. Files without text count by their path.
/// Safe to call from any thread.
public final class SmartSearch {
    private let firstPass: FirstPass
    private let secondPass: SecondPass?  // nil without the converted LFM2.5-ColBERT model: the first pass's order stands
    private let home: String
    private let reader = FileTextReader()
    private let repos: RepoCheck
    private let lock = NSLock()
    private var summaries: [String: FileSummary] = [:]

    /// Throws when the blink-8M files are not in `modelFolder`.
    public init(modelFolder: URL, home: String) throws {
        firstPass = FirstPass(embedding: try StaticEmbedding(folder: modelFolder.appendingPathComponent("blink-8M")))
        secondPass = (try? ColBERT(folder: modelFolder.appendingPathComponent("lfm2.5-colbert"))).map(SecondPass.init)
        self.home = home
        repos = RepoCheck(home: home)
    }

    /// The best files for the description, best first. Nil if cancelled partway.
    public func search(_ description: String, among files: [(path: String, modified: Date)],
                       isCancelled: () -> Bool = { false }) -> [String]? {
        guard let summaries = summarize(files, isCancelled: isCancelled) else { return nil }
        let top = firstPass.top(description, in: summaries).map { files[$0] }
        guard let secondPass, !isCancelled() else { return top.map(\.path) }
        let candidates = top.map { file in
            Candidate(path: file.path, label: label(file.path), modified: file.modified) { [reader] in
                autoreleasepool { reader.text(at: file.path, maxCharacters: FirstPass.textCharacters) ?? "" }
            }
        }
        guard let order = try? secondPass.order(description, candidates) else { return top.map(\.path) }
        return order.map { top[$0].path }
    }

    private func label(_ path: String) -> String {
        path.hasPrefix(home + "/") ? String(path.dropFirst(home.count + 1)) : path
    }

    /// Reads and summarizes files not seen before, on every core.
    private func summarize(_ files: [(path: String, modified: Date)], isCancelled: () -> Bool) -> [FileSummary]? {
        var found = [FileSummary?](repeating: nil, count: files.count)
        found.withUnsafeMutableBufferPointer { found in
            DispatchQueue.concurrentPerform(iterations: files.count) { i in
                guard !isCancelled() else { return }
                let (path, modified) = files[i]
                lock.lock()
                let cached = summaries[path]
                lock.unlock()
                if let cached, cached.modified == modified {
                    found[i] = cached
                    return
                }
                let inRepo = repos.contains(path)
                let text = inRepo ? "" : autoreleasepool { reader.text(at: path, maxCharacters: FirstPass.textCharacters) ?? "" }
                let summary = firstPass.summary(path: label(path), text: text, modified: modified, inRepo: inRepo)
                lock.lock()
                summaries[path] = summary
                lock.unlock()
                found[i] = summary
            }
        }
        return isCancelled() ? nil : found.map { $0! }
    }
}

/// Whether a file is inside a git repository below the home folder. Remembers each folder's answer.
public final class RepoCheck {
    private let home: String
    private let lock = NSLock()
    private var known: [String: Bool] = [:]

    public init(home: String) {
        self.home = home
    }

    public func contains(_ path: String) -> Bool {
        var folder = (path as NSString).deletingLastPathComponent
        var walked: [String] = []
        var answer = false
        while folder.hasPrefix(home + "/") {
            lock.lock()
            let cached = known[folder]
            lock.unlock()
            if let cached {
                answer = cached
                break
            }
            walked.append(folder)
            var isFolder: ObjCBool = false
            if FileManager.default.fileExists(atPath: folder + "/.git", isDirectory: &isFolder), isFolder.boolValue {
                answer = true
                break
            }
            folder = (folder as NSString).deletingLastPathComponent
        }
        lock.lock()
        for folder in walked { known[folder] = answer }
        lock.unlock()
        return answer
    }
}

/// A flag one thread sets to stop work running on others.
public final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    public init() {}

    public var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    public func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }
}
