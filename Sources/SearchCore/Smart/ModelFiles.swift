import CryptoKit
import Foundation

/// A file described search reads, pinned to one download so TinyFind checks it before using it.
public struct ModelFile: Sendable {
    public let path: String  // inside the models folder
    public let url: String
    public let sha256: String
    public let size: Int64

    public init(path: String, url: String, sha256: String, size: Int64) {
        self.path = path
        self.url = url
        self.sha256 = sha256
        self.size = size
    }
}

public enum ModelFiles {
    private static let blink = "https://huggingface.co/minishlab/blink-8M/resolve/54c84674b9493639220a4762db2ce261a61daa4d/"
    private static let colbert = "https://huggingface.co/LiquidAI/LFM2.5-ColBERT-350M/resolve/9772bdf797255d8693b83e84aa98e9b2d36dd0be/"

    public static let all = [
        ModelFile(path: "blink-8M/tokenizer.json", url: blink + "tokenizer.json",
                  sha256: "37cd76732f3877bd1863b9dbc209984ebd70f8361e4e322f8d06426848e0ced1", size: 718_504),
        ModelFile(path: "blink-8M/model.safetensors", url: blink + "model.safetensors",
                  sha256: "e10d60e7e4b2cbaafaf3282f1eec108b597047f8013088f77178aa2ef0055866", size: 30_720_088),
        ModelFile(path: "lfm2.5-colbert/tokenizer.json", url: colbert + "tokenizer.json",
                  sha256: "00bd0a8992f8214162bee07de9ba23b8dd7e640986021cc7d3ba5f8da3717f9a", size: 4_733_638),
        ModelFile(path: "lfm2.5-colbert/1_Dense/model.safetensors", url: colbert + "1_Dense/model.safetensors",
                  sha256: "bec41df1bc1fa21cb87487d1c8299ac6c5124b61f71045a47c20bd8ff817cd6d", size: 262_232),
        ModelFile(path: "lfm2.5-colbert/model.safetensors", url: colbert + "model.safetensors",
                  sha256: "f492b2f8e8322672d50887a8912b45388bd6d0e7e8f03bdba14be94362daf28b", size: 706_661_112),
    ]

    public static let size = all.map(\.size).reduce(0, +)

    /// LiquidAI's d1-2B, which llama.cpp runs: downloaded after the others, and only when llama-server is installed.
    public static let d1 = [
        ModelFile(path: "d1-2b/d1-2B-Q8_0.gguf",
                  url: "https://huggingface.co/LiquidAI/d1-2B-GGUF/resolve/4a181094d1b6addfaa3a0956f78e7ab2aa406a0c/d1-2B-Q8_0.gguf",
                  sha256: "073313d92b53b0ac8193db6e906cb3c78a98183d244b15b7b8f5426115c6738c", size: 1_846_240_576),
    ]

    /// Files that are not in `folder` with the right size and hash.
    public static func missing(in folder: URL, _ files: [ModelFile] = all) -> [ModelFile] {
        files.filter { !matches(folder.appendingPathComponent($0.path), $0) }
    }

    /// Bytes of the model files that are in `folder`, whatever their contents.
    public static func bytesPresent(in folder: URL, _ files: [ModelFile] = all) -> Int64 {
        files.compactMap { size(of: folder.appendingPathComponent($0.path)) }.reduce(0, +)
    }

    /// Removes the model files, leaving anything else in `folder`.
    public static func remove(from folder: URL, _ files: [ModelFile] = all) {
        for file in files { try? FileManager.default.removeItem(at: folder.appendingPathComponent(file.path)) }
    }

    public static func partURL(for file: ModelFile, in folder: URL) -> URL {
        folder.appendingPathComponent(file.path + ".part")
    }

    /// Moves a downloaded .part file into place when its size and hash match, in one rename. Otherwise deletes it and throws.
    public static func install(_ file: ModelFile, in folder: URL) throws {
        let part = partURL(for: file, in: folder)
        guard matches(part, file) else {
            try? FileManager.default.removeItem(at: part)
            throw ModelError.unexpected("\((file.path as NSString).lastPathComponent) did not match its checksum")
        }
        guard rename(part.path, folder.appendingPathComponent(file.path).path) == 0 else {
            throw ModelError.unexpected("Could not save \(file.path): \(String(cString: strerror(errno)))")
        }
    }

    static func matches(_ url: URL, _ file: ModelFile) -> Bool {
        guard size(of: url) == file.size, let data = try? Data(contentsOf: url, options: .alwaysMapped) else { return false }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() == file.sha256
    }

    private static func size(of url: URL) -> Int64? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
    }
}

/// Downloads the missing model files one at a time with URLSession, the only network code in TinyFind.
/// Each lands as a .part file next to where it goes, and moves into place only once its size and hash match.
public final class ModelDownload: NSObject, URLSessionDownloadDelegate {
    /// Bytes done and bytes in all, on the download's own queue.
    public var onProgress: ((Int64, Int64) -> Void)?
    /// Nil when every file is in place. Not called after `cancel()`.
    public var onFinish: ((Error?) -> Void)?

    /// Bytes of the files that were missing, known once the download starts.
    public private(set) var total: Int64 = 0
    private let folder: URL
    private var files: [ModelFile]
    private var done: Int64 = 0
    private var session: URLSession!
    private var finished = false

    public init(folder: URL, files: [ModelFile] = ModelFiles.all) {
        self.folder = folder
        self.files = files
    }

    public func start() {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: queue)
        queue.addOperation {
            self.files = ModelFiles.missing(in: self.folder, self.files)  // hashing a big file takes a moment, so not on the caller's thread
            self.total = self.files.map(\.size).reduce(0, +)
            self.next()
        }
    }

    public func cancel() {
        session?.delegateQueue.addOperation {
            self.finished = true
            self.session.invalidateAndCancel()
            if let file = self.files.first { try? FileManager.default.removeItem(at: ModelFiles.partURL(for: file, in: self.folder)) }
        }
    }

    private func next() {
        guard let file = files.first else { return finish(nil) }
        session.downloadTask(with: URL(string: file.url)!).resume()
    }

    private func finish(_ error: Error?) {
        guard !finished else { return }
        finished = true
        session.finishTasksAndInvalidate()
        onFinish?(error)
    }

    public func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                           totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard !finished else { return }
        onProgress?(done + totalBytesWritten, total)
    }

    public func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard !finished, let file = files.first else { return }
        do {
            if let status = (downloadTask.response as? HTTPURLResponse)?.statusCode, status != 200 {
                throw ModelError.unexpected("The download of \((file.path as NSString).lastPathComponent) failed (HTTP \(status))")
            }
            let part = ModelFiles.partURL(for: file, in: folder)
            try FileManager.default.createDirectory(at: part.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: part)
            try FileManager.default.moveItem(at: location, to: part)
            try ModelFiles.install(file, in: folder)
            files.removeFirst()
            done += file.size
            next()
        } catch {
            finish(error)
        }
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { finish(error) }
    }
}
