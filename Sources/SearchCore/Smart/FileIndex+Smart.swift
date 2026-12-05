import Foundation

extension FileIndex {
    /// Files that might be the one a SmartQuery describes, judged by name alone, best first.
    /// With name words, runs the usual name search once per mix of stand-ins ("resume", then "cv").
    /// Without any, falls back to the newest files of the wanted kinds, or of any kind with readable text.
    public func smartCandidates(for query: SmartQuery, limit: Int) -> [String] {
        if query.nameWords.isEmpty {
            return newestFiles(ofKinds: query.extensions.isEmpty ? FileTextReader.readableKinds : query.extensions, limit: limit)
        }
        var found: [String] = []
        for words in combinations(of: query.nameWords, max: 16) {
            found += search(words.joined(separator: " "), limit: limit)
        }
        return Array(unique(found).prefix(limit))
    }

    /// Up to `limit` files with one of these extensions, newest first. Walks every entry, so about as slow as one name search.
    private func newestFiles(ofKinds kinds: Set<String>, limit: Int) -> [String] {
        let matching = entries.indices.filter { i in
            let entry = entries[i]
            guard !entry.isGone, !entry.isFolder, entry.parent >= 0 else { return false }
            return kinds.contains((name(i) as NSString).pathExtension.lowercased())
        }
        let newest = matching.sorted { entries[$0].modified > entries[$1].modified }.prefix(limit)
        return newest.map { path(of: Int32($0)) }
    }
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
