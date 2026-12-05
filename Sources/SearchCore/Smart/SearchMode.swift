/// A plain name search, or a described search once that is turned on in Settings.
/// A query typed with a leading "?" is a description in either mode.
public struct SearchMode: Equatable {
    public static let prefix: Character = "?"
    public let smartSearchOn: Bool
    public var describing: Bool

    public init(smartSearchOn: Bool, describing: Bool) {
        self.smartSearchOn = smartSearchOn
        self.describing = describing
    }

    /// The Name/Describe switch in the search bar shows only when described search is on.
    public var showsSwitch: Bool { smartSearchOn }

    public var placeholder: String {
        guard smartSearchOn else { return "Search files" }
        return describing ? "Describe a file" : "Search files by name"
    }

    /// The description to search for, or nil for a name search.
    public func description(in query: String) -> String? {
        guard smartSearchOn else { return nil }
        if query.first == Self.prefix { return String(query.dropFirst()) }
        return describing ? query : nil
    }
}
