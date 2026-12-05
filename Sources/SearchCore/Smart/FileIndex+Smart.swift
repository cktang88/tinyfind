import Foundation

extension FileIndex {
    /// Every indexed file, not folder, with its modified time and whether it is inside a git repository below `home`.
    /// A parent always comes before its children, so one pass in order builds each folder's path from its parent's.
    public func files(home: String) -> [(path: String, modified: Date, inRepo: Bool)] {
        var folderPaths = [String](repeating: "", count: entries.count)
        var folders: [Int] = []
        for i in entries.indices where entries[i].isFolder && !entries[i].isGone {
            let parent = Int(entries[i].parent)
            folderPaths[i] = parent < 0 ? name(i) : folderPaths[parent] + "/" + name(i)
            folders.append(i)
        }
        let inRepo = foldersInRepos(folders, paths: folderPaths, home: home)
        return entries.indices.compactMap { i in
            let entry = entries[i]
            guard !entry.isGone, !entry.isFolder, entry.parent >= 0 else { return nil }
            let parent = Int(entry.parent)
            return (folderPaths[parent] + "/" + name(i), Date(timeIntervalSince1970: TimeInterval(entry.modified)), inRepo[parent])
        }
    }

    /// The crawl skips .git folders, so each folder below home is checked on disk, on every core.
    private func foldersInRepos(_ folders: [Int], paths: [String], home: String) -> [Bool] {
        var inRepo = [Bool](repeating: false, count: entries.count)
        inRepo.withUnsafeMutableBufferPointer { inRepo in
            DispatchQueue.concurrentPerform(iterations: folders.count) { j in
                let path = paths[folders[j]]
                var isFolder: ObjCBool = false
                inRepo[folders[j]] = path.hasPrefix(home + "/")
                    && FileManager.default.fileExists(atPath: path + "/.git", isDirectory: &isFolder) && isFolder.boolValue
            }
        }
        for i in folders where entries[i].parent >= 0 && inRepo[Int(entries[i].parent)] {
            inRepo[i] = true
        }
        return inRepo
    }
}
