import Foundation

/// Looks up a text that isn't written in the code, such as a theme name from `tokens.json`, in
/// `Localizable.xcstrings`. Unknown keys come back unchanged, so German stays as it is.
func localizedDynamic(_ key: String) -> String {
    Bundle.main.localizedString(forKey: key, value: key, table: nil)
}
