import Testing

@testable import SmartTubeTV

@Suite("Description tab blocks")
struct DescriptionBlocksTests {

    @Test("blank lines split the text into paragraphs")
    func blankLinesSplitParagraphs() {
        let blocks = DescriptionBlocks.split("First line.\n\nSecond, line one\nSecond, line two")
        #expect(blocks == ["First line.", "Second, line one\nSecond, line two"])
    }

    @Test("runs of blank lines and whitespace-only lines leave no empty blocks")
    func noEmptyBlocks() {
        let blocks = DescriptionBlocks.split("\n\nOne\n \n\n\t\nTwo\n\n")
        #expect(blocks == ["One", "Two"])
    }

    @Test("a long paragraph is cut so each piece fits the panel")
    func longParagraphIsChunked() {
        let lines = (1...13).map { "line \($0)" }
        let blocks = DescriptionBlocks.split(lines.joined(separator: "\n"))
        #expect(blocks.count == 3)
        #expect(blocks[0] == lines[0..<DescriptionBlocks.maxLines].joined(separator: "\n"))
        #expect(blocks.joined(separator: "\n") == lines.joined(separator: "\n"))
    }

    @Test("empty text has no blocks")
    func emptyText() {
        #expect(DescriptionBlocks.split("").isEmpty)
    }
}
