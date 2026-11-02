import Foundation
import Testing
@testable import ArasoCore

extension FakeTextField {
    /// The marked text as the field shows it, nil when nothing is marked.
    var markedText: String? {
        marked.location != NSNotFound ? (text as NSString).substring(with: marked) : nil
    }
}

/// The fixed modes' typing: `한` composes one syllable under the underline, like the system's
/// 2-set; `A` hands every key to the app.
@Suite struct FixedSessionTests {
    func korean() -> (FixedSession, FakeTextField) { (FixedSession(language: .korean), FakeTextField()) }

    @Test func composesOneSyllableUnderline() {
        let (s, f) = korean()
        for k in "rkq" { _ = s.handle(.letter(k), client: f) }
        #expect(f.markedText == "갑" && f.insertions.isEmpty && s.isComposing)
    }

    @Test func nextSyllableCommitsThePrevious() {
        let (s, f) = korean()
        for k in "rkqtk" { _ = s.handle(.letter(k), client: f) }
        #expect(f.insertions == ["갑"] && f.markedText == "사" && f.text == "갑사")
    }

    @Test func compoundFinalMovesToTheNextSyllable() {
        let (s, f) = korean()
        for k in "rkqtk" { _ = s.handle(.letter(k), client: f) }   // 값 + ㅏ → 갑사
        #expect(f.text == "갑사")
        let (s2, f2) = korean()
        for k in "dksgk" { _ = s2.handle(.letter(k), client: f2) }   // 않 + ㅏ → 안하
        #expect(f2.text == "안하" && f2.markedText == "하")
        let (s3, f3) = korean()
        for k in "dksgdk" { _ = s3.handle(.letter(k), client: f3) }   // 않 + ㅇ + ㅏ → 않아
        #expect(f3.text == "않아" && f3.markedText == "아")
    }

    @Test func spaceCommitsAndGoesToTheApp() {
        let (s, f) = korean()
        for k in "dks" { _ = s.handle(.letter(k), client: f) }
        #expect(s.handle(.printable(" "), client: f) == false)
        #expect(f.text == "안" && f.markedText == nil && !s.isComposing)
    }

    @Test func deleteTakesBackOneJamo() {
        let (s, f) = korean()
        for k in "dks" { _ = s.handle(.letter(k), client: f) }
        #expect(s.handle(.delete, client: f) == true && f.markedText == "아")
        #expect(s.handle(.delete, client: f) == true && f.markedText == "ㅇ")
        #expect(s.handle(.delete, client: f) == true && f.markedText == nil && f.text == "")
        #expect(s.handle(.delete, client: f) == false)   // nothing composing: the app deletes
    }

    @Test func commitPutsTheSyllableIn() {
        let (s, f) = korean()
        for k in "dks" { _ = s.handle(.letter(k), client: f) }
        s.commit(client: f)
        #expect(f.text == "안" && f.markedText == nil && !s.isComposing)
    }

    @Test func sebeolsikJamoOnDigitAndSymbolKeysCompose() {
        KoreanLayout.$override.withValue(.sebeolsikFinal) {
            let (s, f) = korean()
            _ = s.handle(.letter("k"), client: f)
            _ = s.handle(.letter("f"), client: f)
            #expect(s.handle(.printable("2"), client: f) == true)   // 2 is the final ㅆ on 3-set final
            #expect(f.markedText == "갔" && f.text == "갔")
            #expect(s.handle(.printable(" "), client: f) == false && f.text == "갔")   // Space is still the app's
        }
    }

    @Test func englishPassesEverything() {
        let s = FixedSession(language: .english), f = FakeTextField()
        #expect(s.handle(.letter("d"), client: f) == false && s.handle(.delete, client: f) == false)
        #expect(f.text == "" && f.markedText == nil && !s.isComposing)
    }
}
