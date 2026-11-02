import Foundation

/// A fixed mode's two keys, as the input method drives them (it knows IMK and the menu bar; this
/// knows the text): ⌘ says which fixed mode to switch to and changes no word, ⌥ turns the word
/// before the caret into the other script with its readings listed, and records the one left when
/// the next key comes.
public final class FixedModeCoordinator {
    public let language: FixedLanguage
    public let session: FixedSession
    private let engine: DictionaryEngine
    private let app: String?
    private var wordSwitch: FixedWordSwitch

    public init(language: FixedLanguage, session: FixedSession, engine: DictionaryEngine, app: String?) {
        self.language = language
        self.session = session
        self.engine = engine
        self.app = app
        wordSwitch = FixedWordSwitch(engine: engine, app: app)
    }

    /// The other fixed mode.
    public var other: FixedLanguage { language == .korean ? .english : .korean }

    /// Whether the syllable being composed went in on its own, for ⌥ to come after it, on the
    /// input method's next turn: in an app that holds the text. Within the key it went in on, the
    /// text read back isn't there yet, and while there is marked text TextEdit replaces only that,
    /// whatever the range (`/ㄷ턋` came out `/ㄷexit`). In a terminal the reading goes in its place,
    /// the marked text with it.
    public func commitBeforeToggle(client: TextClient) -> Bool {
        session.observe(client)
        guard session.isComposing, !session.runIsOnlyHere else { return false }
        session.commit(client: client)
        return true
    }

    /// ⌘: the syllable being composed goes in, and the input method switches to the other fixed
    /// mode; nothing else changes (⌥ turns a word). An open readings list stays open for the next
    /// mode (`handOverList`). In a terminal what the session knew is before the caret, the word
    /// being typed or the one a Space ended, goes with it (`left`), for the next mode's ⌥.
    public func toggle(client: TextClient) -> FixedLanguage {
        session.observe(client)
        left = nil
        session.commit(client: client)
        if session.appHoldsNoText {
            if !session.run.isEmpty {
                left = (session.run, false)
            } else if let ended = session.wordBeforeSpace, ended.onlyHere {
                left = (ended.text, true)
            }
        }
        session.forgetRun()
        return other
    }

    /// What a terminal has before the caret after a ⌘, as the session knew it, and whether a Space
    /// comes after it: the next mode's session goes on from it (`takeOver`), as a text view's ⌥
    /// reads it there.
    public private(set) var left: (text: String, beforeSpace: Bool)?

    /// The mode a ⌘ switched to: its session goes on with the word a terminal has before the caret.
    public func takeOver(left: (text: String, beforeSpace: Bool)?) {
        guard let left, !left.text.isEmpty else { return }
        if left.beforeSpace {
            session.resume(beforeSpace: left.text)
        } else {
            session.resume(after: left.text)
        }
    }

    /// The readings list a ⌘ switched away from, still open, for the next mode's coordinator
    /// (`takeOverList`); this one starts a fresh one. nil when none is open.
    public func handOverList() -> FixedWordSwitch? {
        guard wordSwitch.isOpen else { return nil }
        let list = wordSwitch
        wordSwitch = FixedWordSwitch(engine: engine, app: app)
        readings = nil
        return list
    }

    /// The list the mode before had open: ⌥ goes on down it, the next key records it.
    public func takeOverList(_ list: FixedWordSwitch) {
        wordSwitch = list
        readings = list.current
    }

    /// The readings list on screen, for the strip under the word; nil when none is open.
    public private(set) var readings: InputSession.Readings?

    /// ⌥: the word before the caret (the word typed, in an app that doesn't hold it as text) in
    /// the other of Korean and English, whatever the engine says, with the readings list; with the
    /// list open, the next reading. Where the app holds the text, a syllable being composed has
    /// to go in on its own first (`commitBeforeToggle`); in a terminal the reading goes in its
    /// place: put in first, it was dropped there and the DELs took a letter more.
    public func switchKey(client: TextClient) -> InputSession.Readings? {
        session.observe(client)
        let onlyHere = session.runIsOnlyHere
        let pending = onlyHere ? session.composingText.count : 0
        if pending == 0 { session.commit(client: client) }
        if !wordSwitch.isOpen {
            let opened: InputSession.Readings?
            if !session.appHoldsNoText {
                opened = wordSwitch.open(client: client)
            } else if session.word.isEmpty, let ended = session.wordBeforeSpace, ended.onlyHere {
                opened = wordSwitch.open(client: client, typed: ended.text, trailing: " ")
            } else {
                opened = wordSwitch.open(client: client, typed: session.word, pending: pending)
            }
            guard opened != nil else {
                readings = nil
                return nil
            }
        }
        readings = wordSwitch.next(client: client)
        if pending > 0 { session.dropComposition() }   // the reading went in its place
        followReading(onlyHere: onlyHere)
        return readings
    }

    /// A reading clicked in the strip.
    public func chooseReading(_ language: Language, client: TextClient) -> InputSession.Readings? {
        readings = wordSwitch.choose(language, client: client)
        followReading(onlyHere: session.runIsOnlyHere)
        return readings
    }

    /// The run is what is on screen now, so a ⌥ after it, or after a ⌘, takes out the right number of characters.
    /// `onlyHere`: `runIsOnlyHere` before the key, while the syllable it turned was still the word's.
    private func followReading(onlyHere: Bool) {
        guard let text = wordSwitch.typedWord else { return }
        if onlyHere {
            session.replaceRun(with: text)
        } else if session.wordBeforeSpace?.onlyHere == true {
            session.replaceWordBeforeSpace(with: text)
        }
    }

    /// Any other key: the readings list closes and the reading left on screen is recorded. In the
    /// Korean mode its last syllable may compose with the key, as if typed here (`FixedSession.resume(syllable:)`).
    @discardableResult
    public func otherKey() -> DictionaryEngine.Learning? {
        readings = nil
        if language == .korean, let reading = wordSwitch.readingAtCaret, let last = reading.last {
            session.resume(syllable: String(last))
        }
        return wordSwitch.close()
    }
}
