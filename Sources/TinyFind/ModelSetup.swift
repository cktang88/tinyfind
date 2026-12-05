import Foundation
import SearchCore

/// Downloads described search's model files when it is turned on, and tells Settings how it is going.
final class ModelSetup: ObservableObject {
    enum State: Equatable {
        case idle
        case downloading(done: Int64, total: Int64)
        case failed(String)
    }

    @Published private(set) var state = State.idle
    @Published private(set) var ready = false
    @Published private(set) var bytesOnDisk: Int64 = 0
    var onReady: (() -> Void)?
    private let folder: URL
    private var download: ModelDownload?

    init(folder: URL) {
        self.folder = folder
    }

    static let downloadSize = ModelFiles.downloadable().map(\.size).reduce(0, +)

    func refresh() {
        ready = ModelFiles.missing(in: folder).isEmpty
        bytesOnDisk = ModelFiles.bytesPresent(in: folder)
    }

    func start() {
        guard download == nil else { return }
        let download = ModelDownload(folder: folder)
        download.onProgress = { done, total in
            DispatchQueue.main.async { if self.download === download { self.state = .downloading(done: done, total: total) } }
        }
        download.onFinish = { error in
            DispatchQueue.main.async { if self.download === download { self.finished(error) } }
        }
        self.download = download
        state = .downloading(done: 0, total: Self.downloadSize)
        download.start()
    }

    func cancel() {
        download?.cancel()
        download = nil
        state = .idle
        refresh()
    }

    func remove() {
        ModelFiles.remove(from: folder)
        refresh()
    }

    private func finished(_ error: Error?) {
        download = nil
        state = error.map { .failed($0.localizedDescription) } ?? .idle
        refresh()
        if error == nil { onReady?() }
    }
}
