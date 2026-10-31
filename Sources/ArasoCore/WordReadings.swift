import Foundation

/// The readings a switch key offers for a word, with what the dictionary says about them: the
/// automatic mode's `InputSession` and the fixed modes' ⌥ both list them from here.
public enum WordReadings {
    /// `shown` is the reading on screen, `decided` the one the keys got before any switch
    /// (Araso's own unless the dictionary has them, then asked again without it, as the
    /// dictionary does when a switch goes back). `japanese` false leaves the kana reading out.
    /// nil when there is nothing to choose between. `otherFirst`: the other of Korean and English
    /// comes right after `shown`, the rest after it (a fixed mode's ⌥ goes to it first).
    public static func readings(keys: String, shown: Language, decided: Language, japanese: Bool,
                                engine: DictionaryEngine, app: String?, otherFirst: Bool = false,
                                rendered: (String, Language) -> String = { _, _ in "" }) -> InputSession.Readings? {
        var cycle = shown.cycle(for: keys, japanese: japanese, splits: engine.render(keys, as: .mixed) != keys)
        let other: Language = shown == .korean ? .english : .korean
        if otherFirst, let at = cycle.firstIndex(of: other) {
            cycle.remove(at: at)
            cycle.removeAll { $0 == shown }
            cycle = [shown, other] + cycle
        }
        guard cycle.count > 1, let selected = cycle.firstIndex(of: shown) else { return nil }
        let remembered = engine.rememberedLanguage(keys, app: app)
        let once = engine.correctedOnce(keys, app: app)
        let own = remembered == nil && once == nil ? decided
            : engine.ownDecision(keys, context: DecisionContext(app: app, japanese: japanese)).language
        let texts = cycle.map { language -> String in
            let text = rendered(keys, language)
            return text.isEmpty ? engine.render(keys, as: language) : text
        }
        return InputSession.Readings(texts: texts, languages: cycle, selected: selected,
                                     own: cycle.firstIndex(of: own), remembered: remembered.flatMap { cycle.firstIndex(of: $0) },
                                     once: once.flatMap { cycle.firstIndex(of: $0) })
    }
}
