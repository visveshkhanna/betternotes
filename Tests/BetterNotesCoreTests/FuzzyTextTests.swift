import Foundation
import Testing
@testable import BetterNotesCore

@Suite struct FuzzyTextTests {
    private func best(_ typed: String, _ titles: [String]) -> [String] {
        let query = FuzzyText.Query(typed)
        return titles.compactMap { title in FuzzyText(title).score(query).map { (title, $0) } }
            .sorted { $0.1 > $1.1 }.map(\.0)
    }

    @Test func ranksTheStartThenWordsThenAnywhereThenScatteredLetters() {
        #expect(best("plan", ["Airplane", "Pool lane", "The plan", "Plans for May", "Other"])
            == ["Plans for May", "The plan", "Airplane", "Pool lane"])
    }

    @Test func scatteredLettersNeedAWordStartAndThreeLetters() {
        #expect(best("tr", ["Kyoto: April"]).isEmpty)
        #expect(best("oap", ["Kyoto: April"]).isEmpty)
        #expect(best("kap", ["Kyoto: April"]) == ["Kyoto: April"])
    }

    @Test func wordsMatchInAnyOrderAndAllMustMatch() {
        #expect(best("april kyo", ["Kyoto: April", "Kyoto: May"]) == ["Kyoto: April"])
    }

    @Test func ignoresCaseAndAccents() {
        #expect(best("cafe", ["Café list"]) == ["Café list"])
        #expect(best("CAFÉ", ["cafe list"]) == ["cafe list"])
        #expect(best("東京", ["旅行 東京"]) == ["旅行 東京"])
    }

    @Test func saysWhichCharactersMatched() {
        #expect(FuzzyText("🎉 Café plan").matches(.init("plan caf")) == IndexSet([2, 3, 4, 7, 8, 9, 10]))
        #expect(FuzzyText("Milestones").matches(.init("mlst")) == IndexSet([0, 2, 4, 5]))
        #expect(FuzzyText("abc").matches(.init("abd")).isEmpty)
    }

    @Test func emptyTextAndQueries() {
        #expect(FuzzyText("").score(.init("a")) == nil)
        #expect(FuzzyText("a").score(.init("  ")) != nil)
        #expect(FuzzyText.Query("  ").isEmpty)
    }
}
