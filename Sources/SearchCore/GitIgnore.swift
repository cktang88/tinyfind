import Foundation

/// The rules in one .gitignore file. Plain names are a set lookup; only globs and paths use fnmatch.
/// Lines starting with `!` are skipped, so nothing is ever un-ignored.
struct GitIgnore {
    let folder: String
    var names: Set<String> = []        // node_modules
    var folderNames: Set<String> = []  // build/
    var globs: [String] = []           // *.log
    var paths: [String] = []           // /out, docs/*.md (relative to the .gitignore's folder)

    init?(folder: String) {
        guard let text = try? String(contentsOfFile: folder + "/.gitignore", encoding: .utf8) else { return nil }
        self.folder = folder
        for line in text.split(whereSeparator: \.isNewline) {
            var pattern = line.trimmingCharacters(in: .whitespaces)
            if pattern.isEmpty || pattern.hasPrefix("#") || pattern.hasPrefix("!") { continue }
            let foldersOnly = pattern.hasSuffix("/")
            if foldersOnly { pattern.removeLast() }
            if pattern.hasPrefix("**/") { pattern.removeFirst(3) }
            if pattern.contains("/") {
                paths.append(pattern.hasPrefix("/") ? String(pattern.dropFirst()) : pattern)
            } else if pattern.contains(where: { "*?[".contains($0) }) {
                globs.append(pattern)
            } else if foldersOnly {
                folderNames.insert(pattern)
            } else {
                names.insert(pattern)
            }
        }
    }

    func ignores(_ name: String, in path: String, isFolder: Bool) -> Bool {
        if names.contains(name) || (isFolder && folderNames.contains(name)) { return true }
        if globs.contains(where: { fnmatch($0, name, 0) == 0 }) { return true }
        if paths.isEmpty { return false }
        let relative = String((path + "/" + name).dropFirst(folder.count + 1))
        return paths.contains { fnmatch($0, relative, FNM_PATHNAME) == 0 }
    }
}
