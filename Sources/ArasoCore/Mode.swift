/// What Araso does with the keys: decide each word's language (`auto`), or type one language
/// without deciding (`korean`, `english`: the fixed modes, `FixedSession`). One value for the
/// whole input method, not an input source: macOS's input source UI doesn't take modes from a
/// third-party input method bundle, so Araso shows the mode itself.
public enum Mode: String, CaseIterable, Sendable {
    case auto, korean, english

    public init(_ language: FixedLanguage) {
        self = language == .korean ? .korean : .english
    }

    /// The language a fixed mode types; nil for the automatic mode.
    public var fixedLanguage: FixedLanguage? {
        switch self {
        case .auto: return nil
        case .korean: return .korean
        case .english: return .english
        }
    }
}
