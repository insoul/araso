import Testing
@testable import ArasoCore

/// Hangul back to the 2-set keys that typed it (`DubeolsikLayout.keys(for:)`): what the fixed
/// modes hand the engine to judge a word already on screen.
@Suite struct DubeolsikReverseTests {
    @Test func syllablesBackToKeys() {
        #expect(DubeolsikLayout.keys(for: "안녕") == "dkssud")
        #expect(DubeolsikLayout.keys(for: "값") == "rkqt")   // compound final ㅂㅅ
        #expect(DubeolsikLayout.keys(for: "의") == "dml")    // compound vowel ㅡㅣ
        #expect(DubeolsikLayout.keys(for: "뗘") == "Eu")     // shifted jamo
        #expect(DubeolsikLayout.keys(for: "ㅎ") == "g")      // a lone compatibility jamo
    }

    @Test func anythingElseIsNil() {
        #expect(DubeolsikLayout.keys(for: "github에") == nil)
        #expect(DubeolsikLayout.keys(for: "안녕!") == nil)
        #expect(DubeolsikLayout.keys(for: "") == nil)
    }

    @Test func roundTripsThroughTheComposer() {
        for word in ["촉매를", "뗘", "값", "의사", "뷁"] {
            let keys = DubeolsikLayout.keys(for: word)
            #expect(keys.flatMap { HangulComposer.compose(keys: $0)?.text } == word, "\(word) → \(keys ?? "nil")")
        }
    }

    @Test func colemakGivesThatLayoutsLetters() {
        LatinLayout.$override.withValue(.colemak) {
            // d k s s u d on QWERTY are s e r r l s on Colemak.
            #expect(DubeolsikLayout.keys(for: "안녕") == "serrls")
            #expect(DubeolsikLayout.keys(for: "안녕").flatMap { HangulComposer.compose(keys: $0)?.text } == "안녕")
        }
    }
}
