import Foundation

/// A described search, split into what the file name probably holds and what its contents should say.
/// "latest resume that mentions pharmacy" → name words [[resume, cv, résumé]], content words [pharmacy], newest first.
public struct SmartQuery: Equatable {
    /// One group per remembered name word, holding the word and its stand-ins, like [resume, cv, résumé].
    /// A file needs one word from every group in its name or the folders above it.
    public var nameWords: [[String]]
    /// What the contents should say: lowercased, without filler words like "the" or "that".
    public var contentWords: [String]
    /// File extensions to keep, lowercased and without the dot. Empty keeps every kind.
    public var extensions: Set<String>
    /// Set by words like "latest" or "newest": among files whose contents match, the newest comes first.
    public var newestFirst: Bool

    public init(nameWords: [[String]] = [], contentWords: [String] = [], extensions: Set<String> = [], newestFirst: Bool = false) {
        self.nameWords = nameWords
        self.contentWords = contentWords
        self.extensions = extensions
        self.newestFirst = newestFirst
    }

    public var isEmpty: Bool { nameWords.isEmpty && contentWords.isEmpty && extensions.isEmpty }
}

/// Turns a typed description into a SmartQuery with plain word rules, so it needs no model.
/// A local language model can replace it later behind the same `parse` call.
///
/// The rules:
/// - A linking word ("with", "about", "mentions", "that"…) splits the text: before it is the name, after it the contents.
/// - Without one, the first word is the name and every word is searched for in the contents.
/// - Kind words ("pdf", "slides", "spreadsheet") before the linking word become extension filters instead of words.
/// - "latest", "newest", "recent" sort matching files newest first.
public struct SmartQueryParser {
    public init() {}

    public func parse(_ text: String) -> SmartQuery {
        let words = Self.words(in: text)
        var query = SmartQuery()
        var nameWords: [String] = []
        var contentWords: [String] = []
        var inContents = false

        for word in words {
            if Self.newestWords.contains(word) {
                query.newestFirst = true
            } else if !inContents, let kinds = Self.kindWords[word] {  // "notes about excel" wants notes that say "excel"
                query.extensions.formUnion(kinds)
            } else if Self.linkingWords.contains(word) {
                inContents = true
            } else if Self.fillerWords.contains(word) {
                continue
            } else if inContents {
                contentWords.append(word)
            } else {
                nameWords.append(word)
            }
        }

        // "resume pharmacy": no linking word, so guess the first word names the file and search the rest inside it.
        // The first word is searched in the contents too, since a resume usually says "resume" somewhere.
        if contentWords.isEmpty && nameWords.count > 1 {
            contentWords = nameWords
            nameWords = [nameWords[0]]
        }

        query.nameWords = nameWords.map { [$0] + (Self.standIns[$0] ?? []) }
        query.contentWords = unique(contentWords)
        return query
    }

    /// Lowercased words without accents or punctuation. Keeps letters and digits from any language.
    static func words(in text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
    }

    // MARK: Word lists. Extend these to teach the parser; each is checked after accents and case are removed.

    static let newestWords: Set<String> = ["latest", "newest", "recent", "recently", "last", "current"]

    static let linkingWords: Set<String> = [
        "with", "about", "regarding", "on", "containing", "contains", "contain", "mentioning", "mentions", "mention",
        "mentioned", "including", "includes", "include", "that", "which", "where", "saying", "says", "talks", "discussing",
    ]

    static let fillerWords: Set<String> = [
        "a", "an", "the", "my", "our", "his", "her", "their", "of", "for", "to", "in", "and", "or", "it", "is", "was",
        "one", "file", "files", "document", "documents", "find", "me", "i", "some", "has", "have", "had", "this", "from", "most", "version",
    ]

    static let kindWords: [String: Set<String>] = [
        "pdf": ["pdf"], "pdfs": ["pdf"],
        "word": ["doc", "docx"], "docx": ["docx"],
        "text": ["txt", "md", "rtf"], "markdown": ["md", "markdown"],
        "slides": ["key", "pptx", "ppt", "pdf"], "deck": ["key", "pptx", "ppt", "pdf"], "presentation": ["key", "pptx", "ppt", "pdf"],
        "spreadsheet": ["xlsx", "xls", "numbers", "csv"], "excel": ["xlsx", "xls"], "csv": ["csv"],
    ]

    /// Other names people give the same kind of file. Each maps one way, so "cv" finds "cv" only.
    static let standIns: [String: [String]] = [
        "resume": ["cv", "curriculum"],
        "invoice": ["bill"],
        "contract": ["agreement"],
        "taxes": ["tax"],
        "notes": ["note"],
        "photo": ["img", "image", "pic"],
    ]
}

/// The words in order, each kept only the first time it appears.
func unique(_ words: [String]) -> [String] {
    var seen: Set<String> = []
    return words.filter { seen.insert($0).inserted }
}
