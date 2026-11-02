import Foundation

/// The language a fixed mode types.
public enum FixedLanguage: String, Sendable {
    case korean, english
}

/// Typing in a fixed mode: no deciding, no word underline. `korean` composes one syllable at a
/// time under the underline, as the system's 2-set does (a compound final's second consonant
/// starts the next syllable: 갑 + ㅏ → 가바), through `HangulComposer` so the Korean layout
/// setting applies; `english` hands every key to the app. Keys that aren't jamo (Space,
/// punctuation, digits, Return, arrows, Tab…) commit the syllable and go to the app.
public final class FixedSession {
    public let language: FixedLanguage
    /// The keys of the syllable being composed.
    private var keys = ""
    /// What this session typed since the last boundary, as it went in (the syllable being composed
    /// not yet): the word before the caret when the app doesn't give its text back (a terminal).
    /// Cleared by a key that ends a word or moves the caret, and by `forgetRun`.
    public private(set) var run = ""
    /// What the app showed of `run` while it was typed in English (`observe`): its text before the
    /// caret was the run, from two characters on (Orca's terminal gives the first one back), or it
    /// wasn't.
    private var echoed = false, missed = false
    /// The word a Space just ended, and whether the app didn't hold it (`runIsOnlyHere`), until the
    /// next key: a ⌥ right after the Space turns it (`ㅣㄴ ` → `ls `).
    public private(set) var wordBeforeSpace: (text: String, onlyHere: Bool)?
    /// The last syllable of a reading ⌥ left before the caret, with its keys, until the next key:
    /// a jamo then composes with it as if it had been typed here (관ㄹ + ㅣ → 관리).
    private var resumable: (text: String, keys: String, onlyHere: Bool)?

    public init(language: FixedLanguage) {
        self.language = language
    }

    public var isComposing: Bool { !keys.isEmpty }

    /// The word typed since the last boundary, the syllable being composed included.
    public var word: String { run + composingText }

    /// The syllable being composed, as marked text; "" when none.
    public var composingText: String { HangulComposer.compose(keys: keys)?.text ?? "" }

    /// The syllable being composed went into a word put in its place (a fixed mode's ⌥, in a terminal).
    public func dropComposition() {
        keys = ""
    }

    /// The caret may have moved or the text changed without a key (a click, a paste, a new field).
    public func forgetRun() {
        if let held { heldBefore = held }
        run = ""
        wordBeforeSpace = nil
        resumable = nil
        echoed = false
        missed = false
    }

    /// A reading of the run put in its place (a fixed mode's ⌥, in a terminal).
    public func replaceRun(with text: String) { run = text }

    /// A reading of the word before the Space put in its place (a fixed mode's ⌥, in a terminal).
    public func replaceWordBeforeSpace(with text: String) {
        wordBeforeSpace = wordBeforeSpace.map { (text, $0.onlyHere) }
    }

    /// Whether the app holds `run` as text, as far as the run showed (`observe`); nil when it
    /// didn't show (one letter, which Orca's terminal gives back too).
    public var held: Bool? { missed && !echoed ? false : echoed ? true : nil }
    /// Whether the app held an earlier run as text in this text field, for a run that doesn't show
    /// (the input method carries it over to the next mode's session).
    public var heldBefore: Bool?

    /// What `observe` saw, for the log: lengths and flags, no text.
    public var evidence: String {
        "run=\(run.count) echoed=\(echoed) missed=\(missed) before=\(heldBefore.map(String.init(describing:)) ?? "nil")"
    }

    /// The app is in the user's Terminals group (`AppPolicies.terminalApps`): it holds none of
    /// what the session types, whatever its text shows. Orca's hidden text area gave two letters
    /// typed back now and then, which took it for an app that holds them for good, and ⌥ turned
    /// what was left there (letters the shell had deleted) or found no word.
    public var isTerminal = false

    /// The app doesn't hold what the session types (a terminal), as far as it showed: its text
    /// before the caret isn't the word there (Orca's text area keeps the last letter after the
    /// shell deleted it), so a word is only what the session typed.
    public var appHoldsNoText: Bool { isTerminal || (held ?? heldBefore) == false }

    /// The app doesn't hold `run` as text (a terminal): the word before the caret is the run, and
    /// only DEL takes it out.
    public var runIsOnlyHere: Bool { !word.isEmpty && appHoldsNoText }

    /// Compares the app's text before the caret with `run`, before each key and the ⌘: in English
    /// only. Korean shows nothing either way: what it put in, Orca's terminal keeps in its hidden
    /// text area, and Chromium reports the syllable being composed away from the caret (Claude's
    /// app: caret 3, marked text at 1), in a terminal and a text field alike.
    public func observe(_ client: TextClient) {
        guard !run.isEmpty, language == .english, !isTerminal else { return }
        let end = client.selectedRange().location
        let length = (run as NSString).length
        guard end != NSNotFound, end >= length,
              client.text(in: NSRange(location: end - length, length: length)) == run else {
            missed = true
            return
        }
        if run.count >= 2 { echoed = true }
    }

    /// Returns true when the key was consumed.
    public func handle(_ key: InputSession.Key, client: TextClient) -> Bool {
        observe(client)
        let ended = (text: word, onlyHere: runIsOnlyHere)
        let handled = type(key, client: client)
        resumable = nil
        wordBeforeSpace = key == .printable(" ") && !ended.text.isEmpty ? ended : nil
        return handled
    }

    private func type(_ key: InputSession.Key, client: TextClient) -> Bool {
        guard language == .korean else {
            switch key {
            case .letter(let ch): run.append(ch)
            case .delete: if !run.isEmpty { run.removeLast() }
            default: forgetRun()
            }
            return false
        }
        switch key {
        case .letter(let ch):
            return compose(ch, client: client)
        case .printable(let ch) where KoreanLayout.current.isSebeolsik && Sebeolsik.jamo(for: ch) != nil:
            // 3-set puts jamo on digit and symbol keys too (2 is ㅆ on 3-set final, ; is ㅂ).
            return compose(ch, client: client)
        case .delete:
            guard !keys.isEmpty else {
                if !run.isEmpty { run.removeLast() }
                return false
            }
            keys.removeLast()
            client.setMarkedText(HangulComposer.compose(keys: keys)?.text ?? "")
            return true
        default:
            commit(client: client)
            forgetRun()
            return false
        }
    }

    /// A jamo key: into the syllable, or the next one.
    private func compose(_ ch: Character, client: TextClient) -> Bool {
            if keys.isEmpty, takeBack(ch, client: client) { return true }
            guard let composed = HangulComposer.compose(keys: keys + String(ch)) else {
                commit(client: client)
                forgetRun() // the app types this key itself
                return false
            }
            // The state is settled before the client is written to: an app may commit the
            // composition from inside `insertText` (back here through `commit`).
            if composed.units.count > 1 {
                // Everything but the last unit is done; the last one keeps composing.
                let done = String(composed.units.dropLast().map(\.character))
                keys = Self.keysOfLastUnit(keys + String(ch), composed)
                run += done
                client.insertText(done, replacing: nil)
            } else {
                keys.append(ch)
            }
            client.setMarkedText(HangulComposer.compose(keys: keys)?.text ?? "")
            return true
    }

    /// Puts the syllable being composed in as it is (a focus change, a mode switch, a key for the app).
    public func commit(client: TextClient) {
        resumable = nil
        guard !keys.isEmpty else { return }
        let text = HangulComposer.compose(keys: keys)?.text ?? ""
        keys = ""
        run += text
        client.insertText(text, replacing: nil)
    }

    /// A ⌘ switched the mode with `typed` before the caret, in an app that doesn't hold it (a
    /// terminal): this session's ⌥ goes on with it, as if it had typed it.
    public func resume(after typed: String) {
        forgetRun()
        run = typed
        missed = true
    }

    /// The same, right after a Space: this session's ⌥ goes on with the word before the Space.
    public func resume(beforeSpace word: String) {
        forgetRun()
        missed = true
        wordBeforeSpace = (word, true)
    }

    /// `syllable`, the last of a reading ⌥ put before the caret, composes with the next key when
    /// it is a jamo that makes it another syllable (`takeBack`): typed here, it would still be
    /// composing. Only what 2-set's keys type again (3-set's keys aren't known).
    public func resume(syllable: String) {
        guard language == .korean, keys.isEmpty, let typed = DubeolsikLayout.keys(for: syllable),
              HangulComposer.compose(keys: typed)?.text == syllable else { return }
        resumable = (syllable, typed, appHoldsNoText)
    }

    /// `ch` with the syllable `resume` left: when they make another syllable (ㄹ + ㅣ → 리, 관 + ㅣ →
    /// 과니, not 관 + ㄱ), that one comes out of the text and its last unit composes. In a terminal it
    /// goes out with a DEL. In an app that holds the text it is replaced only if it is still before
    /// the caret, by an insert whose range ends there (a macOS text view puts any other at the
    /// caret); an empty one never reaches a macOS text view, so the character before goes in again
    /// over itself and the syllable.
    private func takeBack(_ ch: Character, client: TextClient) -> Bool {
        guard let resumable else { return false }
        self.resumable = nil
        let typed = resumable.keys + String(ch)
        guard let composed = HangulComposer.compose(keys: typed),
              composed.units.count <= 2, composed.units.first.map({ String($0.character) }) != resumable.text else { return false }
        let done = String(composed.units.dropLast().map(\.character))
        if resumable.onlyHere {
            CaretWord.retype(resumable.text, as: done, client: client)
        } else if !Self.replace(resumable.text, beforeCaretWith: done, client: client) {
            return false
        }
        if run.hasSuffix(resumable.text) { run.removeLast() }
        run += done
        keys = Self.keysOfLastUnit(typed, composed)
        client.setMarkedText(HangulComposer.compose(keys: keys)?.text ?? "")
        return true
    }

    /// `old`, right before the caret, replaced with `new`; false when it isn't there.
    private static func replace(_ old: String, beforeCaretWith new: String, client: TextClient) -> Bool {
        let caret = client.selectedRange()
        let length = (old as NSString).length
        guard caret.location != NSNotFound, caret.length == 0, caret.location >= length,
              client.text(in: NSRange(location: caret.location - length, length: length)) == old else { return false }
        let start = caret.location - length
        guard new.isEmpty, client.dropsEmptyInserts else {
            client.insertText(new, replacing: NSRange(location: start, length: length))
            return true
        }
        let back = min(start, 2)
        guard back > 0, let chunk = client.text(in: NSRange(location: start - back, length: back)),
              let before = chunk.last else { return false }
        let beforeLength = (String(before) as NSString).length
        client.insertText(String(before), replacing: NSRange(location: start - beforeLength, length: beforeLength + length))
        return true
    }

    /// The shortest suffix of `keys` that composes to the last unit alone.
    static func keysOfLastUnit(_ keys: String, _ composed: HangulComposer.Result) -> String {
        let last = composed.units.last!
        for length in 1...keys.count {
            let suffix = String(keys.suffix(length))
            if HangulComposer.compose(keys: suffix)?.units == [last] { return suffix }
        }
        return keys
    }
}
