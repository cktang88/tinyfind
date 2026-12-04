import Darwin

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
    func crawl(_ folder: Int32, at path: String, rules: [GitIgnore]) {
        let disk = diskID(path)
        var stack = [(folder, path, rules)]
        while let (folder, path, inherited) = stack.popLast() {
            guard diskID(path) == disk else { continue }  // stay off other disks and network mounts
            folders[path] = folder
            let rules = inherited + (GitIgnore(folder: path).map { [$0] } ?? [])
            for (name, isFolder) in list(path, rules: rules) {
                let child = add(name: name, isFolder: isFolder, parent: folder)
                if isFolder && opens(name) {
                    stack.append((child, path + "/" + name, rules))
                }
            }
        }
    }

    /// Re-lists a folder that changed: adds new names and marks missing ones gone.
    public func refresh(_ path: String) {
        guard let folder = folders[path] else { return }
        let rules = rules(for: path)
        var onDisk = Dictionary(list(path, rules: rules), uniquingKeysWith: { first, _ in first })
        for i in entries.indices where entries[i].parent == folder && !entries[i].isGone {
            if onDisk[entries[i].name] == entries[i].isFolder {
                onDisk[entries[i].name] = nil
            } else {
                markGone(Int32(i))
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
