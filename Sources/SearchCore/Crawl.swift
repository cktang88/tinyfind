import Foundation

/// Always skipped, git repo or not: dependencies, caches, build output and system folders.
private let skippedNames: Set<String> = [
    "node_modules", "bower_components", "vendor", "Pods", "venv", "__pycache__",
    "build", "dist", "target", "DerivedData", "coverage", "tmp", "cache", "Cache", "Caches", "Library",
]
private let skippedExtensions: Set<String> = ["pyc", "o", "class", "cache"]
/// Folders macOS shows as one file. The folder is listed, its insides are not.
private let packageExtensions: Set<String> = ["app", "bundle", "framework", "photoslibrary", "musiclibrary"]

struct Item {
    let name: String
    let isFolder: Bool
    let modified: UInt32  // seconds since 1970
}

extension FileIndex {
    /// Adds everything inside a folder, and inside the folders below it.
    /// Every core takes folders from one shared pile and lists them at the same time; adding to the index takes turns.
    func crawl(_ folder: Int32, at path: String, rules: [GitIgnore]) {
        let disk = diskID(path)
        let turn = NSCondition()
        var pile = [(folder, path, rules)]
        var listing = 0  // folders being listed right now; more may land on the pile

        func next() -> (Int32, String, [GitIgnore])? {
            turn.lock()
            defer { turn.unlock() }
            while pile.isEmpty && listing > 0 { turn.wait() }
            guard let folder = pile.popLast() else { turn.broadcast(); return nil }
            listing += 1
            return folder
        }

        DispatchQueue.concurrentPerform(iterations: ProcessInfo.processInfo.activeProcessorCount) { _ in
            while let (folder, path, inherited) = next() {
                let onSameDisk = diskID(path) == disk  // stay off other disks and network mounts
                let rules = inherited + (GitIgnore(folder: path).map { [$0] } ?? [])
                let items = onSameDisk ? list(path, rules: rules) : []
                turn.lock()
                if onSameDisk { folders[path.hashValue] = folder }
                for item in items {
                    let child = add(item, parent: folder)
                    if item.isFolder && opens(item.name) {
                        pile.append((child, path + "/" + item.name, rules))
                    }
                }
                listing -= 1
                turn.broadcast()
                turn.unlock()
            }
        }
    }

    /// Re-lists folders that changed: adds new names and marks missing ones gone.
    /// Unknown paths are skipped: they are ignored, or new and found through their parent.
    public func refresh(_ paths: [String]) {
        let changed = Set(paths.compactMap { folder(at: $0) })
        guard !changed.isEmpty else { return }
        var isChanged = [Bool](repeating: false, count: entries.count)  // an array, not the set: hashing every entry is slow
        for folder in changed { isChanged[Int(folder)] = true }
        var children: [Int32: [Int32]] = [:]  // one pass over everything, however many folders changed
        for i in entries.indices where !entries[i].isGone && entries[i].parent >= 0 && isChanged[Int(entries[i].parent)] {
            children[entries[i].parent, default: []].append(Int32(i))
        }
        for folder in changed where !entries[Int(folder)].isGone {
            refresh(folder, at: path(of: folder), children: children[folder] ?? [])
        }
    }

    private func refresh(_ folder: Int32, at path: String, children: [Int32]) {
        entries[Int(folder)].modified = modifiedTime(path)  // so refreshChangedFolders sees it as current
        let rules = rules(for: path)
        var onDisk = Dictionary(list(path, rules: rules).map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        var gone: [Int32] = []
        for i in children.map(Int.init) where !entries[i].isGone {
            if let item = onDisk.removeValue(forKey: name(i)), item.isFolder == entries[i].isFolder {
                entries[i].modified = item.modified
            } else {
                gone.append(Int32(i))
            }
        }
        markGone(gone)
        for item in onDisk.values {
            let child = add(item, parent: folder)
            if item.isFolder && opens(item.name) {
                crawl(child, at: path + "/" + item.name, rules: rules)
            }
        }
    }

    /// For when macOS lost track of changes under these folders: re-lists only the folders below them whose modified time moved.
    /// Adding, removing or renaming anything in a folder changes the folder's own modified time,
    /// so one quick check per folder replaces listing everything again.
    public func refreshChangedFolders(under paths: [String]) {
        let all = folders.values
            .map { (path: path(of: $0), modified: entries[Int($0)].modified) }
            .filter { folder in paths.contains { folder.path == $0 || folder.path.hasPrefix($0 + "/") } }
        let chunks = ProcessInfo.processInfo.activeProcessorCount * 4  // one stat per folder, so spread them over every core
        var changedPerChunk = [[String]](repeating: [], count: chunks)
        changedPerChunk.withUnsafeMutableBufferPointer { changedPerChunk in
            DispatchQueue.concurrentPerform(iterations: chunks) { chunk in
                let range = (all.count * chunk / chunks)..<(all.count * (chunk + 1) / chunks)
                changedPerChunk[chunk] = all[range].filter { modifiedTime($0.path) != $0.modified }.map(\.path)
            }
        }
        refresh(Array(changedPerChunk.joined()))
        missesChanges = false
        eventID = max(eventID, appliedEventID)
    }

    /// The .gitignore rules for a folder's contents: its own plus every parent's up to the root.
    private func rules(for path: String) -> [GitIgnore] {
        let above = roots.contains(path) ? [] : rules(for: String(path[..<path.lastIndex(of: "/")!]))
        return above + (GitIgnore(folder: path).map { [$0] } ?? [])
    }

    private func markGone(_ gone: [Int32]) {
        guard let first = gone.min() else { return }
        for i in gone { entries[Int(i)].isGone = true }
        // A child always comes after its parent, so one pass forward reaches everything inside them.
        for i in Int(first)..<entries.count where !entries[i].isGone && entries[i].parent >= 0 && entries[Int(entries[i].parent)].isGone {
            entries[i].isGone = true
        }
        folders = folders.filter { !entries[Int($0.value)].isGone }
    }

    private func opens(_ name: String) -> Bool {
        !packageExtensions.contains(fileExtension(name))
    }

    private func fileExtension(_ name: String) -> String {
        guard let dot = name.lastIndex(of: ".") else { return "" }
        return name[name.index(after: dot)...].lowercased()
    }

    private func modifiedTime(_ path: String) -> UInt32 {
        var info = stat()
        return lstat(path, &info) == 0 ? UInt32(clamping: info.st_mtimespec.tv_sec) : 0
    }

    private func diskID(_ path: String) -> dev_t {
        var info = stat()
        return lstat(path, &info) == 0 ? info.st_dev : 0
    }

    /// Names, types and modified times in one folder. fstatat reads relative to the open folder, so no path is built.
    private func list(_ path: String, rules: [GitIgnore]) -> [Item] {
        // Lists iCloud files that are only in the cloud as they are, instead of downloading them.
        setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
        guard let dir = opendir(path) else { return [] }
        defer { closedir(dir) }
        var items: [Item] = []
        while let item = readdir(dir) {
            let name = withUnsafeBytes(of: &item.pointee.d_name) {
                String(decoding: $0.prefix(Int(item.pointee.d_namlen)), as: UTF8.self)
            }
            let isFolder = Int32(item.pointee.d_type) == DT_DIR
            if name == ".git" && !isFolder { return [] }  // a git worktree: a copy of a repo
            if name.hasPrefix(".") || skippedNames.contains(name) || skippedExtensions.contains(fileExtension(name)) { continue }
            if rules.contains(where: { $0.ignores(name, in: path, isFolder: isFolder) }) { continue }
            var info = stat()
            let modified = fstatat(dirfd(dir), name, &info, AT_SYMLINK_NOFOLLOW) == 0 ? UInt32(clamping: info.st_mtimespec.tv_sec) : 0
            items.append(Item(name: name, isFolder: isFolder, modified: modified))
        }
        return items
    }
}
