import Foundation
import Testing
@testable import ArasoCore

/// A right ⌘ tap pauses Araso in the text field (`togglePause`).
@MainActor @Suite struct PauseTests {
    let field = FakeTextField()
    let session: InputSession

    init() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("araso-pause-\(UUID().uuidString).json")
        session = InputSession(engine: DictionaryEngine(base: sharedEngine, storeURL: url))
        session.activate(app: "test.app")
    }

    /// Types letters and spaces; keys the session passes on are typed by the field.
    func type(_ s: String) {
        for ch in s {
            let key: InputSession.Key = ch.isLetter ? .letter(ch) : .printable(ch)
            if !session.handle(key, client: field) { field.insertText(String(ch), replacing: nil) }
        }
    }

    @Test func pausedKeysGoThroughAsTyped() {
        session.togglePause(client: field)
        type("jjkkhl dkssud")
        #expect(field.text == "jjkkhl dkssud")
        #expect(field.marked.location == NSNotFound)
    }

    @Test func pausingCommitsTheWordInProgress() {
        type("dkssud")
        session.togglePause(client: field)
        #expect(field.text == "안녕")
        #expect(field.marked.location == NSNotFound)
    }

    @Test func secondTapResumes() {
        session.togglePause(client: field)
        type("jk ")
        session.togglePause(client: field)
        type("dkssud ")
        #expect(field.text == "jk 안녕 ")
    }

    @Test func anotherTextFieldResumes() {
        session.togglePause(client: field)
        session.activate(app: "test.other")
        #expect(!session.paused)
    }

    /// A pause comes when a word didn't come out as wanted: after Korean, keys go in as typed.
    @Test func afterKoreanPausedKeysAreEnglish() {
        type("dkssud ")
        session.togglePause(client: field)
        #expect(session.pausedLanguage == .english)
        type("rk")
        #expect(field.text == "안녕 rk")
    }

    /// After English, the paused field types Korean, one syllable composing at a time.
    @Test func afterEnglishPausedKeysAreKorean() {
        type("hello ")
        session.togglePause(client: field)
        #expect(session.pausedLanguage == .korean)
        type("dkssud")
        #expect(field.text == "hello 안녕")
        #expect(field.marked.length == 1) // 녕 still composing
        type(" gk")
        #expect(field.text == "hello 안녕 하")
    }

    /// The word being typed when the pause key comes counts as the word before the pause.
    @Test func theWordInProgressSetsTheLanguage() {
        type("hello")
        session.togglePause(client: field)
        #expect(field.text == "hello")
        #expect(session.pausedLanguage == .korean)
    }

    /// The app can put the word in before a pause key put off to the next turn (F18) comes: it is
    /// still the word before the pause.
    @Test func aWordTheAppPutInBeforeThePauseSetsTheLanguage() {
        type("hello")
        session.commit(client: field) // the app's commitComposition
        session.togglePause(client: field)
        #expect(field.text == "hello")
        #expect(session.pausedLanguage == .korean)
    }

    /// A switch key while paused switches the language and changes no word; the syllable being
    /// composed goes in as it is.
    @Test func switchKeyWhilePausedSwitchesTheLanguage() {
        session.togglePause(client: field)
        #expect(session.pausedLanguage == .english)
        #expect(session.handle(.cycle, client: field))
        type("dkssu")
        #expect(field.text == "안녀")
        #expect(session.handle(.cycle, client: field))
        #expect(session.pausedLanguage == .english)
        #expect(field.text == "안녀" && field.marked.location == NSNotFound)
        type("d")
        #expect(field.text == "안녀d")
        #expect(session.paused)
    }

    /// Resuming puts the syllable being composed in.
    @Test func resumingCommitsTheSyllable() {
        type("hello ")
        session.togglePause(client: field)
        type("dkssud")
        session.togglePause(client: field)
        #expect(field.text == "hello 안녕" && field.marked.location == NSNotFound)
        #expect(!session.paused)
    }

    /// ⌘ going down, a focus change and Delete work on the syllable as in a fixed mode.
    @Test func commandAndDeleteWorkOnThePausedSyllable() {
        type("hello ")
        session.togglePause(client: field)
        type("gks")
        #expect(session.handle(.delete, client: field))
        #expect(field.text == "hello 하")
        #expect(!session.commandPressed(client: field, heldWordOnly: false))
        #expect(field.text == "hello 하" && field.marked.location == NSNotFound)
        type("rk")
        session.commit(client: field)
        #expect(field.text == "hello 하가" && field.marked.location == NSNotFound)
    }

    /// Each pause starts from the word before it, not from the language the last one ended in.
    @Test func eachPauseStartsFromTheWordBeforeIt() {
        type("hello ")
        session.togglePause(client: field)
        session.handle(.cycle, client: field) // to English
        session.togglePause(client: field)
        type("dkssud ")
        session.togglePause(client: field)
        #expect(session.pausedLanguage == .english)
    }

    /// Vim's normal mode gets every key while paused, a switch key too.
    @Test func vimNormalModeWhilePausedPassesKeys() {
        type("hello ")
        session.togglePause(client: field)
        session.vimChanged(to: .normal, client: field)
        type("dd")
        #expect(field.text == "hello dd")
    }

    /// Past a Return or an arrow there is no word right before the pause: English, as when
    /// lazygit or htop starts on a line of its own.
    @Test func afterReturnOrAnArrowPausedKeysAreEnglish() {
        type("lazygit")
        #expect(session.handle(.enter, client: field)) // confirms the underlined word only
        #expect(!session.handle(.enter, client: field)) // the app's Return
        field.insertText("\n", replacing: nil)
        session.togglePause(client: field)
        #expect(session.pausedLanguage == .english)
        session.togglePause(client: field)
        type("ls ")
        _ = session.handle(.up, client: field)
        session.togglePause(client: field)
        #expect(session.pausedLanguage == .english)
    }

    /// The word just committed counts as it reads after a switch key changed it.
    @Test func theSwitchedWordSetsTheLanguage() {
        type("dkssud ")
        #expect(session.handle(.cycle, client: field)) // 안녕 → dkssud
        session.togglePause(client: field)
        #expect(session.pausedLanguage == .korean)
    }
}

/// An app set to Strict keeps short commands as typed but still splits mixed words.
@MainActor @Suite struct StrictSplitTests {
    @Test func strictStillSplitsMixedWords() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("araso-strict-\(UUID().uuidString).json")
        let policies = AppPolicies(overrides: ["test.terminal": .init(conversionThreshold: AppPolicy.strictThreshold)])
        let session = InputSession(engine: DictionaryEngine(base: splitting, storeURL: url), policies: policies)
        session.activate(app: "test.terminal")
        let field = FakeTextField()
        for ch in "ciw gst githubdp xdp hellodnjfem " {
            let key: InputSession.Key = ch.isLetter ? .letter(ch) : .printable(ch)
            if !session.handle(key, client: field) { field.insertText(String(ch), replacing: nil) }
        }
        #expect(field.text == "ciw gst github에 x에 hello월드 ")
    }
}
