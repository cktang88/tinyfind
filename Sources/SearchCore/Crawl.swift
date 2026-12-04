import Foundation

/// Always skipped, git repo or not: dependencies, caches, build output and system folders.
private let skippedNames: Set<String> = [
    "node_modules", "bower_components", "vendor", "Pods", "venv", "__pycache__",
    "build", "dist", "target", "DerivedData", "coverage", "tmp", "cache", "Cache", "Caches", "Library",
]
private let skippedExtensions: Set<String> = ["pyc", "o", "class", "cache"]
/// Folders macOS shows as one file. The folder is listed, its insides are not.
private let packageExtensions: Set<String> = ["app", "bundle", "framework", "photoslibrary", "musiclibrary"]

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
                if onSameDisk { folders[path] = folder }
                for (name, isFolder) in items {
                    let child = add(name: name, isFolder: isFolder, parent: folder)
                    if isFolder && opens(name) {
                        pile.append((child, path + "/" + name, rules))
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
        let changed = Set(paths.compactMap { folders[$0] })
        guard !changed.isEmpty else { return }
        var children: [Int32: [Int32]] = [:]  // one pass over everything, however many folders changed
        for i in entries.indices where !entries[i].isGone && changed.contains(entries[i].parent) {
            children[entries[i].parent, default: []].append(Int32(i))
        }
        for folder in changed where !entries[Int(folder)].isGone {
            refresh(folder, at: path(of: folder), children: children[folder] ?? [])
        }
    }

    private func refresh(_ folder: Int32, at path: String, children: [Int32]) {
        let rules = rules(for: path)
        var onDisk = Dictionary(list(path, rules: rules), uniquingKeysWith: { first, _ in first })
        for i in children where !entries[Int(i)].isGone {
            if onDisk[entries[Int(i)].name] == entries[Int(i)].isFolder {
                onDisk[entries[Int(i)].name] = nil
            } else {
                markGone(i)
            }
        }
        for (name, isFolder) in onDisk {
            let child = add(name: name, isFolder: isFolder, parent: folder)
            if isFolder && opens(name) {
                crawl(child, at: path + "/" + name, rules: rules)
            }
        }
    }

    /// The .gitignore rules for a folder's contents: its own plus every parent's up to the root.
    private func rules(for path: String) -> [GitIgnore] {
        let above = path == root ? [] : rules(for: String(path[..<path.lastIndex(of: "/")!]))
        return above + (GitIgnore(folder: path).map { [$0] } ?? [])
    }

    private func markGone(_ index: Int32) {
        entries[Int(index)].isGone = true
        guard entries[Int(index)].isFolder else { return }
        folders[path(of: index)] = nil
        // A child always comes after its parent, so one pass forward reaches the whole subtree.
        for i in Int(index)..<entries.count where !entries[i].isGone && entries[i].parent >= 0 && entries[Int(entries[i].parent)].isGone {
            entries[i].isGone = true
            if entries[i].isFolder { folders[path(of: Int32(i))] = nil }
        }
    }

    private func opens(_ name: String) -> Bool {
        !packageExtensions.contains(fileExtension(name))
    }

    private func fileExtension(_ name: String) -> String {
        guard let dot = name.lastIndex(of: ".") else { return "" }
        return name[name.index(after: dot)...].lowercased()
    }

    private func diskID(_ path: String) -> dev_t {
        var info = stat()
        return lstat(path, &info) == 0 ? info.st_dev : 0
    }

    /// Names and types in one folder. readdir gives both without a stat call per file.
    private func list(_ path: String, rules: [GitIgnore]) -> [(String, Bool)] {
        guard let dir = opendir(path) else { return [] }
        defer { closedir(dir) }
        var items: [(String, Bool)] = []
        while let item = readdir(dir) {
            let name = withUnsafeBytes(of: &item.pointee.d_name) {
                String(decoding: $0.prefix(Int(item.pointee.d_namlen)), as: UTF8.self)
            }
            let isFolder = Int32(item.pointee.d_type) == DT_DIR
            if name == ".git" && !isFolder { return [] }  // a git worktree: a copy of a repo
            if name.hasPrefix(".") || skippedNames.contains(name) || skippedExtensions.contains(fileExtension(name)) { continue }
            if rules.contains(where: { $0.ignores(name, in: path, isFolder: isFolder) }) { continue }
            items.append((name, isFolder))
        }
        return items
    }
}
