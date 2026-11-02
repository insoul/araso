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

/// A fixed mode's ⌥ on the word before the caret: the other of Korean and English put in its
/// place whatever the engine says, with the readings list (the next ⌥ goes on down it, a chosen
/// one goes in), and, on the next key, the dictionary record with the automatic
/// mode's rules (`DictionaryEngine.learn`: once leans, twice remembers, back to the engine's own
/// forgets, keys too long teach nothing), for a word of `learnedKeys` keys or more. Korean and
/// English only.
public final class FixedWordSwitch {
    /// The fewest keys a word turned here teaches the dictionary: `gh` as 호, `ci` as 챠 turned in a
    /// fixed mode said nothing about the automatic mode's typing, and only bent its short words.
    static let learnedKeys = 3
    private let engine: DictionaryEngine
    private let app: String?
    private var word: WordBeforeCaret?
    private var readings: InputSession.Readings?
    /// The reading the word had when the list opened, and the engine's own for its keys.
    private var shown: Language = .english
    private var decided: Language = .english
    /// Whether the reading chosen is recorded: not inside a URL or path, as in the automatic mode.
    private var learns = true
    /// The word is one the app doesn't hold as text (a terminal): readings go in by `CaretWord.retype`.
    private var typedOnly = false
    /// Between the word and the caret (a Space), kept after each reading.
    private var trailing = ""
    /// What the typed word had before the run turned (`add` of `addㅁㅇㅇ`), kept as it is.
    private var typedFront = ""
    /// How many characters at the typed word's end are still marked text (the syllable being
    /// composed), which a terminal hasn't been sent: no DEL for them the first time.
    private var pending = 0

    public init(engine: DictionaryEngine, app: String?) {
        self.engine = engine
        self.app = app
    }

    public var isOpen: Bool { word != nil }

    /// The typed word (`open(typed:)`) with the reading on screen in the turned run's place: what
    /// is before the caret now, for the session's run.
    public var typedWord: String? { word.map { typedFront + $0.text } }

    /// The reading on screen when nothing comes between it and the caret (no Space after it): a
    /// jamo typed next in the Korean mode may compose with its last syllable.
    public var readingAtCaret: String? { trailing.isEmpty ? word?.text : nil }

    /// The list on screen; nil when none is open.
    public var current: InputSession.Readings? { readings }

    /// Opens the list for the word before the caret, or before one Space right before it, or for
    /// `typed` (`FixedSession.run`, or the word a Space ended, with `trailing`) in an app that doesn't
    /// hold it as text; nil when there is no such word or only one reading. `pending`: how many characters at its end are still marked text.
    public func open(client: TextClient, typed: String? = nil, trailing typedTrailing: String = "",
                     pending: Int = 0) -> InputSession.Readings? {
        let found: (word: WordBeforeCaret, trailing: String)?
        if let typed {
            found = CaretWord.word(typed: typed).map { ($0, typedTrailing) }
        } else {
            found = CaretWord.word(before: client).map { ($0, "") } ?? CaretWord.word(beforeSpace: client).map { ($0, " ") }
        }
        guard let (word, trailing) = found else { return nil }
        shown = word.script == .hangul ? .korean : .english
        // Araso's own reading, whatever the dictionary says: what a switch is measured against,
        // so a second correction learns the word for good and a switch back to it forgets.
        decided = engine.ownDecision(word.keys, context: DecisionContext(app: app)).language
        guard let readings = WordReadings.readings(keys: word.keys, shown: shown, decided: decided, japanese: false,
                                                   engine: engine, app: app, otherFirst: true) else { return nil }
        self.word = word
        self.readings = readings
        self.trailing = trailing
        typedFront = typed.map { String($0.dropLast(word.text.count)) } ?? ""
        typedOnly = typed != nil
        self.pending = typedOnly ? pending : 0
        // The run ends at a boundary, so it holds no URL marker: nothing to look at.
        learns = typedOnly || !Self.inURL(before: word.range.location, client: client)
        return readings
    }

    /// Whether the run of text without spaces that ends at `end` is a URL or path (`InputSession.hasURLMarker`).
    private static func inURL(before end: Int, client: TextClient) -> Bool {
        let start = max(0, end - 256)
        guard let before = client.text(in: NSRange(location: start, length: end - start)) else { return false }
        let run = String(before.reversed().prefix { !$0.isWhitespace }.reversed())
        return InputSession.hasURLMarker(run)
    }

    /// The reading after the one on screen (⌥ pressed again).
    public func next(client: TextClient) -> InputSession.Readings? {
        guard let readings else { return nil }
        return choose(readings.languages[(readings.selected + 1) % readings.languages.count], client: client)
    }

    /// `language`'s reading in the word's place; nil when the list isn't open or the text there
    /// changed (then the list closes without recording: it was for a word that is gone).
    public func choose(_ language: Language, client: TextClient) -> InputSession.Readings? {
        guard let word, let readings, let index = readings.languages.firstIndex(of: language) else { return nil }
        let text = readings.texts[index]
        if typedOnly {
            CaretWord.retype(String(word.text.dropLast(pending)) + trailing, as: text + trailing, client: client)
            pending = 0
        } else {
            // The Space goes with it: an app leaves the caret after what it put in.
            let shown = NSRange(location: word.range.location, length: word.range.length + (trailing as NSString).length)
            guard client.text(in: shown) == word.text + trailing else {
                self.word = nil
                self.readings = nil
                return nil
            }
            client.insertText(text + trailing, replacing: shown)
        }
        self.word = WordBeforeCaret(text: text, range: NSRange(location: word.range.location, length: (text as NSString).length),
                                    script: word.script, keys: word.keys)
        var updated = readings
        updated = InputSession.Readings(texts: readings.texts, languages: readings.languages, selected: index,
                                        own: readings.own, remembered: readings.remembered, once: readings.once)
        self.readings = updated
        return updated
    }

    /// The next key came: the reading left on screen is recorded when it isn't the one the word
    /// had and the word isn't short, as the automatic mode records a switch. What the dictionary learned, if anything.
    @discardableResult
    public func close() -> DictionaryEngine.Learning? {
        defer { word = nil; readings = nil }
        guard let word, let readings else { return nil }
        let chosen = readings.languages[readings.selected]
        guard learns, chosen != shown, word.keys.count >= Self.learnedKeys else { return nil }
        return engine.learn(word.keys, as: chosen, engineChoice: decided)
    }
}
