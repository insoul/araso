import Foundation
import Testing
@testable import ArasoCore

/// The fixed modes' ⌥: the word right before the caret, read back as keys.
@Suite struct CaretWordTests {
    func field(_ text: String) -> FakeTextField {
        let f = FakeTextField()
        f.text = text
        f.cursor = (text as NSString).length
        return f
    }

    @Test func englishWordIsReadAsItsKeys() throws {
        let w = try #require(CaretWord.word(before: field("hi dkssud")))
        #expect(w.text == "dkssud" && w.script == .latin && w.keys == "dkssud")
        #expect(w.range == NSRange(location: 3, length: 6))
    }

    @Test func koreanWordIsReadAsItsKeys() throws {
        let w = try #require(CaretWord.word(before: field("ㅗ디ㅣㅐ")))   // hello typed in 한
        #expect(w.script == .hangul && w.keys == "hello")
    }

    @Test func punctuationIsNotPartOfTheWord() throws {
        let w = try #require(CaretWord.word(before: field("(dkssud")))
        #expect(w.range == NSRange(location: 1, length: 6))
    }

    @Test func aWordOfBothScriptsIsTheLastOnesRun() throws {
        // A ⌥ turned ㅁㅇㅇ into add, then ㅁㅇㅇ was typed again: the next ⌥ turns that.
        let typedAgain = try #require(CaretWord.word(before: field("addㅁㅇㅇ")))
        #expect(typedAgain.text == "ㅁㅇㅇ" && typedAgain.keys == "add" && typedAgain.range == NSRange(location: 3, length: 3))
        let particle = try #require(CaretWord.word(before: field("github에")))
        #expect(particle.text == "에" && particle.keys == "dp" && particle.range == NSRange(location: 6, length: 1))
        let english = try #require(CaretWord.word(typed: "안녕hello"))
        #expect(english.text == "hello" && english.script == .latin)
    }

    @Test func selectionUnreadableAndSebeolsikGiveNoWord() {
        #expect(CaretWord.word(before: field("hi ")) == nil)
        let selected = field("dkssud")
        selected.selection = NSRange(location: 0, length: 6)
        #expect(CaretWord.word(before: selected) == nil)
        let unreadable = field("dkssud")
        unreadable.readable = false
        #expect(CaretWord.word(before: unreadable) == nil)
        KoreanLayout.$override.withValue(.sebeolsikFinal) {
            #expect(CaretWord.word(before: field("안녕")) == nil)
        }
    }

    @Test func aWordWhoseStartIsOutOfSightIsNoWord() {
        // Longer than the text read back from the caret, with no boundary in sight: its start is
        // unknown, so nothing is turned (a tail alone would be).
        #expect(CaretWord.word(before: field(String(repeating: "가", count: 70))) == nil)
        #expect(CaretWord.word(before: field("hi " + String(repeating: "가", count: 70))) == nil)
        // At the start of the text the whole word is in sight, however long.
        #expect(CaretWord.word(before: field(String(repeating: "가", count: 60)))?.text.count == 60)
    }
}
