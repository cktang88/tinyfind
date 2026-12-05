import Foundation

/// Described search ("paper that mentions bitter lesson") is opt-in, so TinyFind stays a plain name search by default.
/// Turning it on in Settings downloads its model; it applies from the next search, no restart needed.
enum SmartSearchSetting {
    static let key = "SmartSearch"

    static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }
}
