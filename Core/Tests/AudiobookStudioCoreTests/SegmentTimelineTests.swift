import AudiobookStudioCore
import XCTest

final class SegmentTimelineTests: XCTestCase {
    func testLookupUsesStartInclusiveEndExclusiveAndKeepsGapsOnThePreviousSegment() {
        let segments = [
            segment("a", start: 0, end: 5),
            segment("b", start: 6, end: 10),
            segment("c", start: 10, end: 12),
        ]
        let timeline = SegmentTimeline(segments: segments)

        XCTAssertNil(timeline.segment(at: -0.01))
        XCTAssertEqual(timeline.segment(at: 0)?.id, "a")
        XCTAssertEqual(timeline.segment(at: 4.999)?.id, "a")
        XCTAssertEqual(timeline.segment(at: 5)?.id, "a")
        XCTAssertEqual(timeline.segment(at: 5.5)?.id, "a")
        XCTAssertEqual(timeline.segment(at: 6)?.id, "b")
        XCTAssertEqual(timeline.segment(at: 10)?.id, "c")
        XCTAssertEqual(timeline.segment(at: 12)?.id, "c")
        XCTAssertEqual(timeline.segment(at: 80)?.id, "c")
        XCTAssertNil(SegmentTimeline(segments: []).segment(at: 0))
    }

    func testWordLookupUsesTimingsWhenPresentAndFallsBackWhenAbsent() {
        let words = [
            WordTiming(text: "Hello", start: 0.0, end: 0.4),
            WordTiming(text: "there", start: 0.6, end: 1.0),
        ]
        let spoken = segment("s", start: 0, end: 2, words: words)
        let plain = segment("p", start: 0, end: 2, words: nil)
        let timeline = SegmentTimeline(segments: [spoken])

        XCTAssertEqual(timeline.word(at: 0, in: spoken)?.text, "Hello")
        XCTAssertEqual(timeline.word(at: 0.39, in: spoken)?.text, "Hello")
        XCTAssertNil(timeline.word(at: 0.5, in: spoken))
        XCTAssertEqual(timeline.word(at: 0.6, in: spoken)?.text, "there")
        XCTAssertEqual(timeline.word(at: 1.0, in: spoken)?.text, "there")
        XCTAssertNil(timeline.word(at: 1.4, in: spoken))
        XCTAssertNil(timeline.word(at: -0.1, in: spoken))
        XCTAssertNil(timeline.word(at: 0.2, in: plain))
    }

    func testConsecutiveParagraphNumbersGroupAndNilStartsANewParagraph() {
        let segments = [
            segment("a", start: 0, end: 1, paragraph: 1, kind: .dialogue, text: "Hello"),
            segment("b", start: 1, end: 2, paragraph: 1, kind: .narration, text: "said Ada."),
            segment("c", start: 2, end: 3, paragraph: nil, kind: .narration, text: "Next."),
            segment("d", start: 3, end: 4, paragraph: nil, kind: .narration, text: "After."),
        ]
        let paragraphs = ReadingText.paragraphs(from: segments)
        XCTAssertEqual(paragraphs.map(\.sourceParagraph), [1, nil, nil])
        XCTAssertEqual(paragraphs[0].segments.map(\.id), ["a", "b"])
        XCTAssertEqual(ReadingText.joined(paragraphs[0]), "\u{201C}Hello\u{201D} said Ada.")
    }

    private func segment(
        _ id: String,
        start: Double,
        end: Double,
        paragraph: Int? = nil,
        kind: SegmentKind = .narration,
        text: String = "text",
        words: [WordTiming]? = nil
    ) -> TimingSegment {
        TimingSegment(
            id: id,
            start: start,
            end: end,
            kind: kind,
            speaker: nil,
            voice: nil,
            spokenText: text,
            paragraph: paragraph,
            words: words
        )
    }
}
