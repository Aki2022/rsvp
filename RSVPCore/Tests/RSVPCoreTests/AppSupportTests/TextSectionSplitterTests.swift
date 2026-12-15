import Testing
@testable import RSVPCore

@Suite("TextSectionSplitter: section size, no dropped text, no empty sections")
struct TextSectionSplitterTests {
    private static let mixedText = """
    最初の段落です。二文目もあります。三文目はここにあります。

    次の段落は少し長めで、句読点の位置で分けられるように書かれています。それでも上限を超える場合は文字単位で分けます。

    Short English line. Another sentence follows here without any Japanese punctuation at all, so it must be chunked by characters if needed.



    最後の段落。
    """

    private static func nonWhitespace(_ text: String) -> String {
        String(text.filter { !$0.isWhitespace })
    }

    @Test func blankInputProducesNoSections() {
        #expect(TextSectionSplitter.split("", maxCharactersPerSection: 10).isEmpty)
        #expect(TextSectionSplitter.split(" \n\t ", maxCharactersPerSection: 10).isEmpty)
    }

    @Test func textWithinLimitIsOneTrimmedSection() {
        #expect(TextSectionSplitter.split("  短い本文です。\n", maxCharactersPerSection: 100) == ["短い本文です。"])
    }

    @Test func paragraphsStayTogetherWhenTheyFit() {
        let sections = TextSectionSplitter.split("AAAA\n\nBBBB", maxCharactersPerSection: 100)

        #expect(sections == ["AAAA\n\nBBBB"])
    }

    @Test func paragraphsAreSplitWhenTheyDoNotFit() {
        let sections = TextSectionSplitter.split("AAAA\n\nBBBB", maxCharactersPerSection: 5)

        #expect(sections == ["AAAA", "BBBB"])
    }

    @Test func sentencesAreUsedBeforeCharacters() {
        let sections = TextSectionSplitter.split("一つ目です。二つ目です。三つ目です。", maxCharactersPerSection: 8)

        #expect(sections == ["一つ目です。", "二つ目です。", "三つ目です。"])
    }

    @Test func overlongSentenceFallsBackToCharacterChunks() {
        let sections = TextSectionSplitter.split(String(repeating: "あ", count: 25), maxCharactersPerSection: 10)

        #expect(sections.map(\.count) == [10, 10, 5])
    }

    @Test func englishSentenceBoundaryNeedsWhitespaceAfterPeriod() {
        let sections = TextSectionSplitter.split("Version 3.14 is out. Next.", maxCharactersPerSection: 16)

        #expect(sections.first == "Version 3.14 is")
        #expect(sections.joined().filter { !$0.isWhitespace } == "Version3.14isout.Next.")
    }

    @Test(arguments: 1...40)
    func everySectionFitsLimitIsNonEmptyAndKeepsAllText(limit: Int) {
        let sections = TextSectionSplitter.split(Self.mixedText, maxCharactersPerSection: limit)

        #expect(!sections.isEmpty)
        for section in sections {
            #expect(section.count <= limit, "section \(section.count) > \(limit): \(section)")
            #expect(!section.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            #expect(section == section.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        #expect(Self.nonWhitespace(sections.joined()) == Self.nonWhitespace(Self.mixedText))
    }

    @Test func nonPositiveLimitIsTreatedAsOneCharacter() {
        let sections = TextSectionSplitter.split("abc", maxCharactersPerSection: 0)

        #expect(sections == ["a", "b", "c"])
    }
}
