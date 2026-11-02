import Foundation

/// The word right before the caret, as a fixed mode's ⌥ sees it: on screen, and as the 2-set keys
/// that typed it.
public struct WordBeforeCaret: Equatable, Sendable {
    public enum Script: Sendable { case hangul, latin }
    public let text: String
    /// Where it is in the client (UTF-16).
    public let range: NSRange
    public let script: Script
    /// The keys: the letters themselves for `latin`, `DubeolsikLayout.keys(for:)` for `hangul`.
    public let keys: String
}

/// The word a fixed mode's ⌥ turns into the other script (`FixedWordSwitch`), and how it is typed
/// again where the app doesn't hold it. A word of one script (letters, or Hangul the 2-set reverse
/// map knows), with the caret right after it and no selection, in an app that gives the text back;
/// of a word of both, the run of the last one (`addㅁㅇㅇ`: a ⌥ turned ㅁㅇㅇ, and ㅁㅇㅇ was typed
/// again). 3-set has no reverse map, so nothing there.
public enum CaretWord {
    /// How far back the text is read for the word (UTF-16 units).
    static let lookBehind = 64

    public static func word(before client: TextClient) -> WordBeforeCaret? {
        let cursor = client.selectedRange()
        guard cursor.location != NSNotFound, cursor.length == 0 else { return nil }
        return word(endingAt: cursor.location, client: client)
    }

    /// The word before one Space right before the caret (`ㅣㄴ ` → ㅣㄴ), for a ⌥ just after the
    /// Space; its range leaves the Space out.
    public static func word(beforeSpace client: TextClient) -> WordBeforeCaret? {
        let cursor = client.selectedRange()
        guard cursor.location != NSNotFound, cursor.length == 0, cursor.location > 1,
              client.text(in: NSRange(location: cursor.location - 1, length: 1)) == " " else { return nil }
        return word(endingAt: cursor.location - 1, client: client)
    }

    private static func word(endingAt end: Int, client: TextClient) -> WordBeforeCaret? {
        guard end > 0, !KoreanLayout.current.isSebeolsik else { return nil }
        let start = max(0, end - lookBehind)
        guard let before = client.text(in: NSRange(location: start, length: end - start)) else { return nil }
        let whole = String(before.reversed().prefix { !isBoundary($0) }.reversed())
        guard !whole.isEmpty else { return nil }
        // No boundary in sight and text before it: the word's start is unknown, so it isn't one.
        guard (whole as NSString).length < end - start || start == 0 else { return nil }
        let word = lastScript(of: whole)
        let length = (word as NSString).length
        return classify(word, range: NSRange(location: end - length, length: length))
    }

    /// A word only the fixed session knows (`FixedSession.run`: a terminal), read the same way;
    /// its range is unknown.
    public static func word(typed text: String) -> WordBeforeCaret? {
        guard !text.isEmpty, !KoreanLayout.current.isSebeolsik, !text.contains(where: isBoundary) else { return nil }
        let word = lastScript(of: text)
        return classify(word, range: NSRange(location: NSNotFound, length: (word as NSString).length))
    }

    /// The run at the end of `word` in the script of its last character: Latin letters, or the rest.
    static func lastScript(of word: String) -> String {
        guard let last = word.last else { return word }
        return String(word.reversed().prefix { $0.isASCII == last.isASCII }.reversed())
    }

    private static func classify(_ word: String, range: NSRange) -> WordBeforeCaret? {
        if word.allSatisfy({ $0.isASCII && $0.isLetter }) {
            return WordBeforeCaret(text: word, range: range, script: .latin, keys: word)
        }
        guard let keys = DubeolsikLayout.keys(for: word) else { return nil }
        return WordBeforeCaret(text: word, range: range, script: .hangul, keys: keys)
    }

    /// Space, line breaks, punctuation and symbols end a word; digits too (they aren't keys the
    /// engine judges).
    static func isBoundary(_ ch: Character) -> Bool {
        ch.isWhitespace || ch.isNewline || ch.isPunctuation || ch.isSymbol || ch.isNumber
    }

    /// `old`, typed into an app that doesn't hold it as text (a terminal), turned into `new`: one
    /// DEL per character, which a shell's line editor takes as a backspace, then `new`. Outside a
    /// key press, as marked text committed at once: Chromium hands the page only a composition
    /// committed then, not text put in (Orca's terminal; ⌥ taps come as flagsChanged). Inside
    /// one, plain text: marked text there lost what came with it (Orca, a key Karabiner made F18).
    public static func retype(_ old: String, as new: String, client: TextClient) {
        let typed = String(repeating: "\u{7F}", count: old.count) + new
        if client.outsideKeyEvent { client.setMarkedText(typed) }
        client.insertText(typed, replacing: nil)
    }
}
