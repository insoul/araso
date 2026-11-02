import Foundation
import Testing
@testable import ArasoCore

/// A fixed mode's ⌘ and ⌥ as the input method drives them, without IMK.
@Suite struct FixedModeCoordinatorTests {
    func engine() -> DictionaryEngine {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("araso-coordinator-\(UUID().uuidString).json")
        return DictionaryEngine(base: sharedEngine, storeURL: url)
    }

    /// A coordinator for a field holding `text`, the caret after it.
    func make(_ text: String, _ language: FixedLanguage) -> (FixedModeCoordinator, FakeTextField) {
        let field = FakeTextField()
        field.text = text
        field.cursor = (text as NSString).length
        let session = FixedSession(language: language)
        return (FixedModeCoordinator(language: language, session: session, engine: engine(), app: nil), field)
    }

    // ⌘ switches the mode and changes no word.

    func coordinator(_ language: FixedLanguage) -> FixedModeCoordinator {
        FixedModeCoordinator(language: language, session: FixedSession(language: language), engine: engine(), app: nil)
    }

    /// Types `keys` as the fixed session hands them on; the app types what the session passes.
    func type(_ keys: String, _ c: FixedModeCoordinator, _ f: FakeTextField) {
        for k in keys where !c.session.handle(.letter(k), client: f) { f.insertText(String(k), replacing: nil) }
    }

    @Test func commandOnlySwitches() {
        let (c, f) = make("dkssud", .english)
        #expect(c.toggle(client: f) == .korean)
        #expect(f.text == "dkssud" && f.insertions.isEmpty)
        let (k, kf) = make("ㅗ디ㅣㅐ ", .korean)
        #expect(k.toggle(client: kf) == .english && kf.text == "ㅗ디ㅣㅐ ")
    }

    @Test func composingSyllableIsCommittedFirst() {
        let (c, f) = make("", .korean)
        type("dkssud", c, f)
        #expect(f.markedText == "녕")
        #expect(c.toggle(client: f) == .english)
        #expect(f.text == "안녕" && f.markedText == nil && !c.session.isComposing)
    }

    @Test func terminalCommandTypesNothing() {
        let (c, f) = make("", .english)
        f.readable = false
        type("zjalt", c, f)
        let typed = f.insertions
        #expect(c.toggle(client: f) == .korean)
        #expect(f.insertions == typed && c.session.run.isEmpty)
        #expect(c.left?.text == "zjalt" && c.left?.beforeSpace == false)
        let (k, kf) = make("", .korean)
        kf.readable = false
        k.session.heldBefore = false
        type("f", k, kf)                          // ㄹ composing: it goes in as it is
        #expect(k.toggle(client: kf) == .english && kf.insertions == ["ㄹ"] && kf.markedText == nil)
    }

    @Test func koreanShowsNothingOfATerminal() {
        let (c, f) = make("", .korean)
        type("gks", c, f)                       // 한 composing
        type("r", c, f)                         // 한 in, ㄱ composing
        // Claude's app (Chromium) reports the syllable away from the caret, as Orca's terminal does.
        f.selection = NSRange(location: 0, length: 1)
        c.session.observe(f)
        #expect(c.session.held == nil && !c.session.runIsOnlyHere)
        #expect(c.toggle(client: f) == .english && !f.insertions.contains { $0.contains("\u{7F}") })
    }

    // ⌥ turns the word before the caret into the other script, the mode kept.

    @Test func optionTurnsTheWordAndTheNextKeyLearns() {
        let (c, f) = make("the", .english)      // a word: ⌥ turns it all the same
        let opened = c.switchKey(client: f)
        #expect(opened?.texts == ["the", "솓"] && opened?.selected == 1 && f.text == "솓" && c.readings != nil)
        #expect(c.otherKey() == .once && c.readings == nil)
    }

    @Test func optionOnAWordOfTwoKeysLearnsNothing() {
        let (c, f) = make("so", .english)
        #expect(c.switchKey(client: f)?.selected == 1 && f.text == "내")
        #expect(c.otherKey() == nil)
        let (k, kf) = make("호", .korean)        // gh: two keys, one syllable
        #expect(k.switchKey(client: kf) != nil && kf.text == "gh")
        #expect(k.otherKey() == nil)
    }

    @Test func optionGoesToTheOtherScriptBeforeTheMixedReading() {
        let (c, f) = make("cmdp", .english)    // cm에
        let opened = c.switchKey(client: f)
        #expect(opened?.languages == [.english, .korean, .mixed] && f.text == "츠에")
        _ = c.switchKey(client: f)
        #expect(f.text == "cm에")
        _ = c.switchKey(client: f)
        #expect(f.text == "cmdp")
    }

    @Test func optionAfterTypingOnAWordItTurnedTurnsWhatWasTyped() {
        let (c, f) = make("", .korean)
        type("add", c, f)                      // ㅁㅇㅇ
        _ = c.switchKey(client: f)
        #expect(f.text == "add")
        _ = c.otherKey()
        type("add", c, f)                      // ㅁㅇㅇ again, right after it
        let opened = c.switchKey(client: f)
        #expect(f.text == "addadd" && opened.map { $0.texts[$0.selected] } == "add" && opened?.texts.contains("ㅁㅇㅇ") == true)
        _ = c.switchKey(client: f)
        #expect(f.text == "addㅁㅇㅇ")          // back to the run as typed
    }

    @Test func optionWithNoWordShowsNothing() {
        let (c, f) = make("hi  ", .english)
        #expect(c.switchKey(client: f) == nil && c.readings == nil)
        #expect(c.otherKey() == nil)
    }

    @Test func commandSwitchesTheModeAndKeepsTheReadingsListOpen() {
        let (c, f) = make("the", .english)
        _ = c.switchKey(client: f)   // 솓 on screen
        #expect(f.text == "솓")
        #expect(c.toggle(client: f) == .korean && f.text == "솓")
        // The input method hands the list to the next mode's coordinator.
        let list = c.handOverList()
        #expect(list != nil && c.readings == nil && c.otherKey() == nil)
        let k = coordinator(.korean)
        k.takeOverList(list!)
        #expect(k.readings?.selected == 1)
        #expect(k.toggle(client: f) == .english && f.text == "솓")
        let e = coordinator(.english)
        e.takeOverList(k.handOverList()!)
        _ = e.switchKey(client: f)   // ⌥ goes on down the same list
        #expect(f.text == "the")
        _ = e.switchKey(client: f)
        #expect(f.text == "솓" && e.otherKey() == .once && e.readings == nil)
    }

    @Test func optionOpensAgainAfterTheWordChangedUnderTheList() {
        let (c, f) = make("dkssud", .english)
        _ = c.switchKey(client: f)
        f.text = "dkssux!"   // the app changed the text under the list
        f.cursor = 7
        #expect(c.switchKey(client: f) == nil && c.readings == nil)
        f.text = "dkssud"
        f.cursor = 6
        #expect(c.switchKey(client: f)?.selected == 1 && f.text == "안녕")   // a fresh list for the caret's word
    }

    @Test func optionListsTheWordBeforeASpace() {
        let (c, f) = make("", .korean)
        type("gh", c, f)
        if !c.session.handle(.printable(" "), client: f) { f.insertText(" ", replacing: nil) }
        #expect(c.toggle(client: f) == .english && f.text == "호 ")
        let e = coordinator(.english)
        #expect(e.switchKey(client: f)?.texts.contains("gh") == true && f.text == "gh ")
    }

    @Test func optionAfterTheSyllableWentInFirst() {
        let (c, f) = make("", .korean)
        type("dkssud", c, f)
        #expect(c.commitBeforeToggle(client: f) && f.text == "안녕" && f.markedText == nil)
        _ = c.switchKey(client: f)                // on the next turn
        #expect(f.text == "dkssud")
        let (t, tf) = make("", .korean)
        tf.readable = false
        t.session.heldBefore = false
        type("f", t, tf)                          // a terminal: the reading takes the marked text's place
        #expect(!t.commitBeforeToggle(client: tf) && t.session.isComposing)
    }

    // A terminal: the app gives no text back (Orca's) or not the typed word; the word is the one
    // typed since the last boundary, and DEL takes it out.

    @Test func terminalOptionListsTheTypedWordAndRetypesIt() {
        let (c, f) = make("", .english)
        f.readable = false
        type("zjalt", c, f)
        let first = c.switchKey(client: f)
        let shown = first.map { $0.texts[$0.selected] }
        #expect(shown == "커밋" && f.insertions.last == String(repeating: "\u{7F}", count: 5) + "커밋")
        #expect(c.session.run == "커밋")
        _ = c.switchKey(client: f)      // back to the word as typed: two characters out
        #expect(f.insertions.last == "\u{7F}\u{7F}zjalt")
    }

    @Test func terminalDeleteAndBoundaryShapeTheWord() {
        let (c, f) = make("", .english)
        f.readable = false
        type("zjaltx", c, f)
        _ = c.session.handle(.delete, client: f)
        #expect(c.session.run == "zjalt")
        _ = c.session.handle(.printable("."), client: f)
        #expect(c.session.run.isEmpty)
        let before = f.insertions
        #expect(c.switchKey(client: f) == nil && f.insertions == before)   // nothing typed since the period
    }

    @Test func terminalOptionAfterACommandTurnsTheWordTypedBefore() {
        let (e, f) = make("", .english)
        f.readable = false
        e.session.heldBefore = false
        type("gh", e, f)
        #expect(e.toggle(client: f) == .korean)
        let k = coordinator(.korean)
        k.session.heldBefore = false
        k.takeOver(left: e.left)
        _ = k.switchKey(client: f)
        #expect(f.insertions.last == "\u{7F}\u{7F}호")      // the gh still before the caret
        #expect(k.toggle(client: f) == .english)
        let e2 = coordinator(.english)
        e2.takeOver(left: k.left)
        #expect(e2.session.run == "호")
    }

    @Test func terminalOptionListsTheWordBeforeASpace() {
        let (c, f) = make("", .korean)
        f.readable = false
        c.session.heldBefore = false
        type("gh", c, f)
        if !c.session.handle(.printable(" "), client: f) { f.insertText(" ", replacing: nil) }
        let before = f.insertions
        #expect(c.toggle(client: f) == .english && f.insertions == before)
        let e = coordinator(.english)
        e.session.heldBefore = false
        e.takeOver(left: c.left)
        #expect(e.switchKey(client: f)?.texts.contains("gh") == true)
        #expect(f.insertions.last == "\u{7F}\u{7F}gh ")
    }

    @Test func anyKeyAfterTheSpaceForgetsTheWord() {
        let (c, f) = make("", .korean)
        f.readable = false
        type("ls", c, f)
        _ = c.session.handle(.printable(" "), client: f)
        #expect(c.session.wordBeforeSpace?.text == "ㅣㄴ")
        _ = c.session.handle(.printable(" "), client: f)
        #expect(c.session.wordBeforeSpace == nil)
    }

    @Test func terminalOptionTypesOverTheSyllableBeingComposed() {
        let (c, f) = make("", .korean)
        f.readable = false
        c.session.heldBefore = false
        type("dkssud", c, f)                      // 안 in, 녕 composing: the terminal has only 안
        #expect(f.markedText == "녕")
        _ = c.switchKey(client: f)
        // One DEL for 안; the reading takes the marked 녕's place. Not 녕 put in first: Chromium
        // dropped it, and a DEL more took the letter before the word.
        #expect(f.insertions.last == "\u{7F}dkssud" && !f.insertions.contains("녕"))
        #expect(!c.session.isComposing && c.session.run == "dkssud")
        _ = c.switchKey(client: f)
        #expect(f.insertions.last == String(repeating: "\u{7F}", count: 6) + "안녕")
    }

    @Test func terminalOptionAfterTypingOnAWordItTurnedTurnsWhatWasTyped() {
        let (c, f) = make("", .korean)
        f.readable = false
        c.session.heldBefore = false
        type("add", c, f)                         // ㅁㅇ in, ㅇ composing
        _ = c.switchKey(client: f)
        #expect(f.insertions.last == "\u{7F}\u{7F}add" && c.session.run == "add")
        _ = c.otherKey()
        type("add", c, f)                         // ㅁㅇㅇ again: the run is addㅁㅇ, ㅇ composing
        _ = c.switchKey(client: f)
        #expect(f.insertions.last == "\u{7F}\u{7F}add" && c.session.run == "addadd")   // the first add stays
        _ = c.switchKey(client: f)
        #expect(f.insertions.last == "\u{7F}\u{7F}\u{7F}ㅁㅇㅇ" && c.session.run == "addㅁㅇㅇ")
    }

    @Test func terminalLoneSyllableIsTheWord() {
        let (c, f) = make("", .korean)
        f.readable = false
        c.session.heldBefore = false
        type("f", c, f)                           // ㄹ composing, nothing typed before it
        _ = c.switchKey(client: f)
        #expect(f.insertions == ["f"] && f.markedText == nil)   // in place of the composing ㄹ
    }

    @Test func terminalsGroupAppIsATerminalWhateverItGivesBack() {
        let (c, f) = make("", .english)
        c.session.isTerminal = true
        c.session.heldBefore = true               // taken for one that holds the text before
        type("ls", c, f)                          // and the field gives the letters back
        c.session.observe(f)
        #expect(c.session.appHoldsNoText && c.session.runIsOnlyHere && c.session.held == nil)
        f.text = "xls"                            // what Orca's text area kept: a letter the shell deleted
        f.cursor = 3
        _ = c.switchKey(client: f)
        #expect(f.insertions.last == "\u{7F}\u{7F}ㅣㄴ")
    }

    @Test func terminalWordDeletedLeavesNothingToTurn() {
        let (c, f) = make("", .english)
        f.readable = false                        // Orca's terminal: not what was typed
        type("rhwjd", c, f)
        f.readable = true
        f.text = "d"                              // its hidden text area keeps the last letter
        f.cursor = 1
        for _ in 0..<5 { _ = c.session.handle(.delete, client: f) }   // the shell took them
        #expect(c.switchKey(client: f) == nil)    // no readings list from that letter
        #expect(f.text == "d" && f.insertions == ["r", "h", "w", "j", "d"])
    }

    @Test func terminalWordGoesInAsOneCompositionOutsideAKeyPress() {
        let (c, f) = make("", .english)
        f.readable = false
        f.outsideKeyEvent = true                  // a modifier tap
        type("gksrmf", c, f)
        _ = c.switchKey(client: f)
        #expect(f.insertions.last == String(repeating: "\u{7F}", count: 6) + "한글" && f.markedText == nil)
    }

    @Test func koreanTextGivenBackIsNoSignTheAppHoldsIt() {
        let (c, f) = make("", .korean)
        type("gksrmf", c, f)                      // 한글: Orca's terminal gives back what Korean put in, too
        _ = c.session.handle(.printable(" "), client: f)
        #expect(c.session.held == nil && c.session.heldBefore == nil)
        let (e, ef) = make("", .english)
        type("hello", e, ef)
        _ = e.session.handle(.printable(" "), client: ef)
        #expect(e.session.heldBefore == true)
    }

    // The Korean mode's next jamo composes with the last syllable of the reading ⌥ left, as if
    // typed there (관ㄹ + ㅣ → 관리).

    /// A field as macOS text views are: an insert goes at the caret unless its range ends there,
    /// and an empty one never arrives.
    func macField(_ text: String) -> FakeTextField {
        let f = FakeTextField()
        f.text = text
        f.cursor = (text as NSString).length
        f.marksFromCaret = true
        f.insertsFromCaret = true
        f.dropsEmptyInserts = true
        return f
    }

    @Test func jamoAfterACommandComposesWithTheReadingsLastSyllable() {
        for f in [macField("rhksf"), make("rhksf", .english).1] {
            let e = coordinator(.english)
            _ = e.switchKey(client: f)
            #expect(f.text == "관ㄹ")
            #expect(e.toggle(client: f) == .korean)
            let k = coordinator(.korean)
            k.takeOverList(e.handOverList()!)
            k.otherKey()
            #expect(k.session.handle(.letter("l"), client: f))
            #expect(f.text == "관리" && f.markedText == "리" && k.session.isComposing)
            type("s", k, f)
            k.session.commit(client: f)
            #expect(f.text == "관린" && f.markedText == nil)
        }
    }

    @Test func koreanModesOptionLeavesTheSyllableToComposeWith() {
        let f = macField("rhks")                 // 관: ㅣ takes its ㄴ, as typed it would
        let k = coordinator(.korean)
        _ = k.switchKey(client: f)
        #expect(f.text == "관")
        k.otherKey()
        type("l", k, f)
        #expect(f.text == "과니" && f.markedText == "니")
        let (k2, f2) = make("rhks", .korean)     // 관 + ㄱ is two syllables either way
        _ = k2.switchKey(client: f2)
        k2.otherKey()
        type("r", k2, f2)
        #expect(f2.text == "관ㄱ" && f2.markedText == "ㄱ")
    }

    @Test func onlyTheNextJamoComposesWithTheReading() {
        let (e, f) = make("rhksf", .english)     // the English mode types the l as it is
        _ = e.switchKey(client: f)
        e.otherKey()
        type("l", e, f)
        #expect(f.text == "관ㄹl")
        let (k, kf) = make("rhksf", .korean)     // a Space first: the reading is done
        _ = k.switchKey(client: kf)
        k.otherKey()
        if !k.session.handle(.printable(" "), client: kf) { kf.insertText(" ", replacing: nil) }
        type("l", k, kf)
        #expect(kf.text == "관ㄹ ㅣ")
        let (k2, f2) = make("안녕", .korean)     // an English reading: nothing to compose with
        _ = k2.switchKey(client: f2)
        k2.otherKey()
        type("k", k2, f2)
        #expect(f2.text == "dkssudㅏ")
    }

    @Test func readingNoLongerBeforeTheCaretIsLeftAlone() {
        let f = macField("rhksf")
        let k = coordinator(.korean)
        _ = k.switchKey(client: f)
        f.text += "x"                            // a click elsewhere, a paste
        f.cursor += 1
        k.otherKey()
        type("l", k, f)
        #expect(f.text == "관ㄹxㅣ")
    }

    @Test func loneSyllableAtTheFieldsStartStaysInAMacTextView() {
        let f = macField("f")                    // nothing before ㄹ to put in over it
        let k = coordinator(.korean)
        _ = k.switchKey(client: f)
        #expect(f.text == "ㄹ")
        k.otherKey()
        type("l", k, f)
        #expect(f.text == "ㄹㅣ")
        let (k2, f2) = make("f", .korean)        // an empty insert arrives elsewhere
        _ = k2.switchKey(client: f2)
        k2.otherKey()
        type("l", k2, f2)
        #expect(f2.text == "리")
    }

    @Test func terminalJamoAfterACommandComposesWithTheReadingsLastSyllable() {
        let (e, f) = make("", .english)
        f.readable = false
        e.session.heldBefore = false
        type("rhksf", e, f)
        _ = e.switchKey(client: f)
        #expect(f.insertions.last == String(repeating: "\u{7F}", count: 5) + "관ㄹ")
        #expect(e.toggle(client: f) == .korean)
        let k = coordinator(.korean)
        k.session.heldBefore = false
        k.takeOver(left: e.left)
        k.takeOverList(e.handOverList()!)
        k.otherKey()
        type("l", k, f)
        #expect(f.insertions.last == "\u{7F}" && f.markedText == "리" && k.session.run == "관")
        k.session.commit(client: f)
        #expect(k.session.run == "관리")
        _ = k.switchKey(client: f)               // ⌥ turns the whole word
        #expect(f.insertions.last == "\u{7F}\u{7F}rhksfl")
    }
}
