import Foundation
import Testing
@testable import ArasoCore

/// The readings list and the dictionary record, shared by the automatic mode's switch key and
/// the fixed modes' ⌥.
@Suite struct WordReadingsTests {
    func engine() -> DictionaryEngine {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("araso-readings-\(UUID().uuidString).json")
        return DictionaryEngine(base: sharedEngine, storeURL: url)
    }

    func field(_ text: String) -> FakeTextField {
        let f = FakeTextField()
        f.text = text
        f.cursor = (text as NSString).length
        return f
    }

    @Test func listsEnglishAndKoreanWithoutJapanese() throws {
        let r = try #require(WordReadings.readings(keys: "dkssud", shown: .english, decided: .korean,
                                                   japanese: true, engine: engine(), app: nil))
        #expect(r.languages == [.english, .korean] && r.texts == ["dkssud", "안녕"] && r.selected == 0)
        #expect(r.own == 1 && r.remembered == nil && r.once == nil)
    }

    @Test func optionSwitchesAndTheSecondChoiceIsRemembered() throws {
        let engine = engine()
        for _ in 0..<2 {
            let f = field("the")
            let sw = FixedWordSwitch(engine: engine, app: nil)
            let opened = try #require(sw.open(client: f))
            #expect(opened.texts == ["the", "솓"] && opened.selected == 0)
            let next = try #require(sw.next(client: f))
            #expect(next.selected == 1 && f.text == "솓")
            _ = sw.close()
        }
        #expect(engine.rememberedLanguage("the", app: nil) == .korean)
    }

    @Test func optionCyclesBackAndTeachesNothing() throws {
        let engine = engine()
        let f = field("dkssud")
        let sw = FixedWordSwitch(engine: engine, app: nil)
        _ = try #require(sw.open(client: f))
        _ = sw.next(client: f)
        #expect(f.text == "안녕")
        let back = try #require(sw.next(client: f))
        #expect(back.selected == 0 && f.text == "dkssud")
        #expect(sw.close() == nil && engine.correctedOnce("dkssud", app: nil) == nil)
    }

    @Test func aSwitchInsideAURLTeachesNothing() throws {
        let engine = engine()
        let f = field("https://the")
        let sw = FixedWordSwitch(engine: engine, app: nil)
        _ = try #require(sw.open(client: f))
        #expect(sw.next(client: f)?.selected == 1 && f.text == "https://솓")
        #expect(sw.close() == nil && engine.correctedOnce("the", app: nil) == nil)
    }

    @Test func aListWhoseWordChangedClosesAndOpensAgainFresh() throws {
        let f = field("dkssud")
        let sw = FixedWordSwitch(engine: engine(), app: nil)
        _ = try #require(sw.open(client: f))
        f.text = "dkssux!"   // the app changed the text under the list
        f.cursor = 7
        #expect(sw.next(client: f) == nil && !sw.isOpen)
        #expect(sw.close() == nil)
        f.text = "so"
        f.cursor = 2
        #expect(sw.open(client: f)?.texts == ["so", "내"])   // the caret's word now, not the old range
    }

    @Test func chooseTakesTheLanguageAndNothingOpensWithoutAWord() throws {
        let f = field("dkssud")
        let sw = FixedWordSwitch(engine: engine(), app: nil)
        _ = try #require(sw.open(client: f))
        #expect(sw.choose(.korean, client: f)?.selected == 1 && f.text == "안녕")
        #expect(FixedWordSwitch(engine: engine(), app: nil).open(client: field("hi  ")) == nil)   // one Space after a word, not two
    }
}
