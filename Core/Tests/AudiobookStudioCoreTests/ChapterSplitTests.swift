import AudiobookStudioCore
import XCTest

final class ChapterSplitTests: XCTestCase {
    func testPlainTextFixtureSplitsPrideAndPrejudiceChapters() throws {
        let text = try String(contentsOf: Fixtures.url(name: "pp-excerpt", ext: "txt"), encoding: .utf8)
        let chapters = ChapterSplitter.chapters(fromPlainText: text, fallbackTitle: "Book")
        XCTAssertEqual(chapters.map(\.title), ["Chapter I", "Chapter II"])
        XCTAssertEqual(chapters[0].paragraphs.count, 3)
        XCTAssertTrue(chapters[0].paragraphs[0].hasPrefix("It is a truth universally acknowledged"))
        XCTAssertEqual(chapters[1].paragraphs.count, 2)
        XCTAssertTrue(chapters[1].paragraphs[1].hasPrefix("Mr. Bennet was so odd"))
    }

    func testPlainTextWithoutHeadingsIsOneChapter() {
        let chapters = ChapterSplitter.chapters(fromPlainText: "Just a paragraph.\n\nAnd another.", fallbackTitle: "Notes")
        XCTAssertEqual(chapters.count, 1)
        XCTAssertEqual(chapters[0].title, "Notes")
        XCTAssertEqual(chapters[0].paragraphs, ["Just a paragraph.", "And another."])
    }

    func testEPUBFixtureReadsSpineAndStripsMarkup() throws {
        let book = try EPUBChapterParser.parse(epubURL: Fixtures.url(name: "pp-excerpt", ext: "epub"))
        XCTAssertEqual(book.title, "Pride and Prejudice")
        XCTAssertEqual(book.author, "Jane Austen")
        XCTAssertEqual(book.chapters.map(\.title), ["Chapter I", "Chapter II"])
        XCTAssertEqual(
            book.chapters[0].paragraphs[0],
            "It is a truth universally acknowledged, that a single man in possession of a good fortune must be in want of a wife."
        )
        XCTAssertTrue(book.chapters[0].paragraphs[1].contains("My dear Mr. Bennet"))
        XCTAssertFalse(book.chapters[0].paragraphs[1].contains("<"))
        XCTAssertTrue(book.chapters[1].paragraphs[0].contains("how can you abuse"))
        XCTAssertFalse(book.chapters.contains { $0.title == "Contents" })
    }
}
