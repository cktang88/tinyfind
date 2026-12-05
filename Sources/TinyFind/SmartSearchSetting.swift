import Foundation

/// Described search ("?latest resume that mentions pharmacy") is opt-in, so TinyFind stays a plain name search by default.
/// Turn it on with `defaults write local.tinyfind SmartSearch -bool true`; it applies from the next search, no restart needed.
enum SmartSearchSetting {
    static let key = "SmartSearch"
    /// Typed first, this marks a query as a description rather than a name.
    static let prefix: Character = "?"

    static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }

    /// The description after the prefix when described search is on and the query starts with it, otherwise nil.
    static func description(in query: String) -> String? {
        guard isOn, query.first == prefix else { return nil }
        return String(query.dropFirst())
    }
}
