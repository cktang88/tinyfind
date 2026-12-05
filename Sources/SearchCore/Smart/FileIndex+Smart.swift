import Foundation

extension FileIndex {
    /// Files that might be the one a SmartQuery describes, judged by name alone, best first.
    /// With name words, runs the usual name search once per mix of stand-ins ("resume", then "cv").
    /// Without any, falls back to the newest files of the wanted kinds, or of any kind with readable text.
    public func smartCandidates(for query: SmartQuery, limit: Int) -> [String] {
        let kinds = query.extensions.isEmpty ? FileTextReader.readableKinds : query.extensions
        if query.nameWords.isEmpty {
            return newestFiles(ofKinds: kinds, limit: limit)
        }
        // Take turns between the searches, so 200 "resume" hits cannot crowd out every "cv".
        let searches = combinations(of: query.nameWords, max: 16).map { search($0.joined(separator: " "), limit: limit) }
        var found = takingTurns(searches)
        // Name search wants a word in the file's own name, so files kept in a folder named "Resumes" come in through the folder.
        let folders = found.compactMap { folder(at: $0) }
        if !folders.isEmpty {
            found += newestFiles(ofKinds: kinds, limit: limit, inside: folders)
        }
        return Array(unique(found).prefix(limit))
    }

    /// Up to `limit` files with one of these extensions, newest first, anywhere or only inside `folders`.
    /// Walks every entry, so about as slow as one name search. Compares name bytes: a string per name is slow for 650,000 names.
    private func newestFiles(ofKinds kinds: Set<String>, limit: Int, inside folders: [Int32]? = nil) -> [String] {
        let endings = kinds.map { Array(".\($0)".utf8) }
        // A child always comes after its parent, so one pass forward marks everything inside the folders.
        var isInside = folders.map { _ in [Bool](repeating: false, count: entries.count) }
        for folder in folders ?? [] { isInside?[Int(folder)] = true }
        var matching: [Int] = []
        text.withUnsafeBufferPointer { text in
            for i in entries.indices {
                let entry = entries[i]
                if entry.parent >= 0, isInside?[Int(entry.parent)] == true { isInside?[i] = true }
                guard !entry.isGone, !entry.isFolder, entry.parent >= 0, isInside?[i] ?? true else { continue }
                let key = text[Int(entry.keyStart)..<Int(entry.keyStart) + Int(entry.keyLength)]  // lowercased name
                if endings.contains(where: { key.count > $0.count && key.suffix($0.count).elementsEqual($0) }) {
                    matching.append(i)
                }
            }
        }
        let newest = matching.sorted { entries[$0].modified > entries[$1].modified }.prefix(limit)
        return newest.map { path(of: Int32($0)) }
    }
}

/// The first of each list, then the second of each, and so on: [[a, b], [c]] → [a, c, b].
func takingTurns(_ lists: [[String]]) -> [String] {
    let longest = lists.map(\.count).max() ?? 0
    return (0..<longest).flatMap { i in lists.compactMap { i < $0.count ? $0[i] : nil } }
}

/// Every way to pick one word from each group, in order, stopping at `max`.
/// [[resume, cv], [nurse]] → [resume, nurse], [cv, nurse]. Each group's first word is its own, so the first pick is what was typed.
func combinations(of groups: [[String]], max: Int) -> [[String]] {
    var picks: [[String]] = [[]]
    for group in groups where !group.isEmpty {
        picks = picks.flatMap { pick in group.map { pick + [$0] } }
        if picks.count > max { picks = Array(picks.prefix(max)) }
    }
    return picks
}

extension FileTextReader {
    /// Every extension `FileTextReader` can read text from.
    static var readableKinds: Set<String> { plainTextKinds.union(richTextKinds).union(["pdf"]) }
}
