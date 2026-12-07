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
    /// Called when every file is in place; true when some were just downloaded, so loaded models should load again.
    var onReady: ((Bool) -> Void)?
    private let folder: URL
    private var download: ModelDownload?
    private var refreshGeneration = 0

    init(folder: URL) {
        self.folder = folder
    }

    var canDescribe: Bool { ready && SmartSearchSetting.isOn }

    /// Checks the files off the main thread: hashing the big model takes a moment.
    func refresh() {
        refreshGeneration += 1
        let generation = refreshGeneration
        DispatchQueue.global(qos: .userInitiated).async { [folder] in
            let ready = ModelFiles.missing(in: folder).isEmpty
            let bytes = ModelFiles.bytesPresent(in: folder, ModelFiles.all + ModelFiles.d1)
            DispatchQueue.main.async {
                guard self.refreshGeneration == generation else { return }
                self.ready = ready
                self.bytesOnDisk = bytes
            }
        }
    }

    /// Downloads the missing files described search needs, then d1-2B if llama-server is installed to run it.
    func start() {
        start(ModelFiles.all, then: D1.serverExecutable == nil ? [] : ModelFiles.d1)
    }

    private func start(_ files: [ModelFile], then later: [ModelFile]) {
        guard download == nil else { return }
        let download = ModelDownload(folder: folder, files: files)
        download.onProgress = { done, total in
            DispatchQueue.main.async { if self.download === download { self.state = .downloading(done: done, total: total) } }
        }
        download.onFinish = { error in
            DispatchQueue.main.async { if self.download === download { self.finished(error, downloaded: download.total > 0, then: later) } }
        }
        self.download = download
        state = .downloading(done: 0, total: 0)
        download.start()
    }

    func cancel() {
        download?.cancel()
        download = nil
        state = .idle
        refresh()
    }

    func remove() {
        ModelFiles.remove(from: folder, ModelFiles.all + ModelFiles.d1)
        ready = false
        refresh()
    }

    private func finished(_ error: Error?, downloaded: Bool, then later: [ModelFile]) {
        download = nil
        state = error.map { .failed($0.localizedDescription) } ?? .idle
        refresh()
        guard error == nil else { return }
        onReady?(downloaded)  // described search works now; d1 joins it once its download is done
        if !later.isEmpty { start(later, then: []) }
    }
}
