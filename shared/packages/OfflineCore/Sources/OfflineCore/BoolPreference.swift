import Foundation

public extension UserDefaults {
    /// Preserve the configured default only when a preference is absent.
    /// Foundation understands native booleans and legacy/argument-domain strings.
    func boolPreference(_ key: String, fallback: Bool) -> Bool {
        object(forKey: key) == nil ? fallback : bool(forKey: key)
    }
}

/// The application default for online text only. An explicit saved ordinary
/// choice is never replaced, and this preference does not enable networking.
public enum PlanFastTextPreference {
    public static let key = "chatGPTFastText"
    public static let defaultValue = true
    public static func enabled(in defaults: UserDefaults) -> Bool {
        defaults.boolPreference(key, fallback: defaultValue)
    }
}
