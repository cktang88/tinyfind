/// A plain name search, or a described search when its models are ready and it is turned on.
/// A query typed with a leading "?" is a description in either mode.
public struct SearchMode: Equatable {
    public static let prefix: Character = "?"
    public let canDescribe: Bool
    public var describing: Bool

    public init(canDescribe: Bool, describing: Bool) {
        self.canDescribe = canDescribe
        self.describing = describing
    }

    public var placeholder: String {
        guard canDescribe else { return "Search files" }
        return describing ? "Describe a file" : "Search files by name"
    }

    /// The description to search for, or nil for a name search.
    public func description(in query: String) -> String? {
        guard canDescribe else { return nil }
        if query.first == Self.prefix { return String(query.dropFirst()) }
        return describing ? query : nil
    }
}
