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

    @Test func listsEnglishAndKoreanWithoutJapanese() throws {
        let r = try #require(WordReadings.readings(keys: "dkssud", shown: .english, decided: .korean,
                                                   japanese: true, engine: engine(), app: nil))
        #expect(r.languages == [.english, .korean] && r.texts == ["dkssud", "안녕"] && r.selected == 0)
        #expect(r.own == 1 && r.remembered == nil && r.once == nil)
    }
}
