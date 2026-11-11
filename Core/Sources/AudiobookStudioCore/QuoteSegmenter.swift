import Foundation

public struct SpokenSegmentDraft: Equatable, Sendable, Identifiable {
    public var id: String
    public var chapterIndex: Int
    public var paragraphIndex: Int
    public var kind: SegmentKind
    public var text: String

    public init(id: String, chapterIndex: Int = 0, paragraphIndex: Int, kind: SegmentKind, text: String) {
        self.id = id
        self.chapterIndex = chapterIndex
        self.paragraphIndex = paragraphIndex
        self.kind = kind
        self.text = text
    }
}

public enum QuoteSegmenter {
    /// Splits each paragraph on double quotation marks. Narration stays narration.
    /// Dialogue text does not include the quotation marks.
    public static func segment(paragraphs: [String]) -> [SpokenSegmentDraft] {
        paragraphs.enumerated().flatMap { index, paragraph in
            segment(paragraph: paragraph, paragraphIndex: index)
        }
    }

    public static func segment(chapters: [SourceChapter]) -> [SpokenSegmentDraft] {
        var results: [SpokenSegmentDraft] = []
        for chapter in chapters {
            for (local, paragraph) in chapter.paragraphs.enumerated() {
                var drafts = segment(paragraph: paragraph, paragraphIndex: local)
                for index in drafts.indices {
                    drafts[index].chapterIndex = chapter.index
                    drafts[index].id = "c\(chapter.index)-" + drafts[index].id
                }
                results.append(contentsOf: drafts)
            }
        }
        return results
    }

    private static func segment(paragraph: String, paragraphIndex: Int) -> [SpokenSegmentDraft] {
        var pieces: [(SegmentKind, String)] = []
        var buffer = ""
        var dialogue = false
        var index = paragraph.startIndex

        func flush() {
            let text = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
            buffer = ""
            guard !text.isEmpty else { return }
            pieces.append((dialogue ? .dialogue : .narration, text))
        }

        while index < paragraph.endIndex {
            let character = paragraph[index]
            if character == "“" || character == "«" {
                flush()
                dialogue = true
            } else if character == "”" || character == "»" {
                flush()
                dialogue = false
            } else if character == "\"" {
                flush()
                dialogue.toggle()
            } else {
                buffer.append(character)
            }
            index = paragraph.index(after: index)
        }
        flush()

        var narrationCount = 0
        var quoteCount = 0
        return pieces.map { kind, text in
            let id: String
            if kind == .dialogue {
                id = "p\(paragraphIndex)-q\(quoteCount)"
                quoteCount += 1
            } else {
                id = "p\(paragraphIndex)-n\(narrationCount)"
                narrationCount += 1
            }
            return SpokenSegmentDraft(id: id, paragraphIndex: paragraphIndex, kind: kind, text: text)
        }
    }
}
