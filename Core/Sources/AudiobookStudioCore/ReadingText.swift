import Foundation

public enum ReadingText {
    public static func paragraphs(from segments: [TimingSegment]) -> [ReadingParagraph] {
        var paragraphs: [ReadingParagraph] = []
        var current: [TimingSegment] = []
        var currentKey: Int?
        var open = false

        func close() {
            guard open, !current.isEmpty else { return }
            paragraphs.append(
                ReadingParagraph(
                    id: paragraphs.count,
                    sourceParagraph: currentKey,
                    segments: current
                )
            )
            current = []
            open = false
        }

        for segment in segments {
            let canMerge = open && segment.paragraph != nil && segment.paragraph == currentKey
            if canMerge {
                current.append(segment)
            } else {
                close()
                current = [segment]
                currentKey = segment.paragraph
                open = true
            }
        }
        close()
        return paragraphs
    }

    /// Narration is shown as spoken. Dialogue is wrapped in curly quotes when
    /// the package didn't already include them, so a paragraph reads like the book.
    public static func displayParts(for segment: TimingSegment) -> (prefix: String, spoken: String, suffix: String) {
        let spoken = segment.spokenText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard segment.kind == .dialogue, !spoken.isEmpty else {
            return ("", spoken, "")
        }
        if spoken.hasPrefix("\"" ) || spoken.hasPrefix("“") || spoken.hasPrefix("'") || spoken.hasPrefix("‘") {
            return ("", spoken, "")
        }
        return ("“", spoken, "”")
    }

    public static func joined(_ paragraph: ReadingParagraph) -> String {
        paragraph.segments.compactMap { segment -> String? in
            let parts = displayParts(for: segment)
            let text = parts.prefix + parts.spoken + parts.suffix
            return text.isEmpty ? nil : text
        }
        .joined(separator: " ")
    }

    public static func chapterText(from paragraphs: [ReadingParagraph]) -> ChapterText {
        var string = ""
        var slices: [TextSlice] = []
        for (paragraphIndex, paragraph) in paragraphs.enumerated() {
            if paragraphIndex > 0 {
                string += "\n\n"
            }
            var wroteSegment = false
            for segment in paragraph.segments {
                let parts = displayParts(for: segment)
                let visible = parts.prefix + parts.spoken + parts.suffix
                if visible.isEmpty { continue }
                if wroteSegment {
                    string += " "
                }
                wroteSegment = true
                let rangeStart = string.endIndex
                string += parts.prefix
                let spokenStart = string.endIndex
                string += parts.spoken
                let spokenEnd = string.endIndex
                string += parts.suffix
                let rangeEnd = string.endIndex
                slices.append(
                    TextSlice(
                        segmentID: segment.id,
                        range: rangeStart..<rangeEnd,
                        spokenRange: spokenStart..<spokenEnd
                    )
                )
            }
        }
        return ChapterText(string: string, slices: slices)
    }

    /// Locates `word` inside the spoken span by walking the segment's words in order.
    /// Returns nil when the token can't be aligned; the reader then highlights the segment.
    public static func wordRange(
        in chapter: ChapterText,
        slice: TextSlice,
        words: [WordTiming],
        word: WordTiming
    ) -> Range<String.Index>? {
        let string = chapter.string
        var cursor = slice.spokenRange.lowerBound
        let limit = slice.spokenRange.upperBound
        for candidate in words {
            guard cursor < limit else { return nil }
            guard let found = locate(candidate.text, in: string, within: cursor..<limit) else {
                return nil
            }
            if candidate == word {
                return found
            }
            cursor = found.upperBound
        }
        return nil
    }

    private static func locate(_ token: String, in string: String, within range: Range<String.Index>) -> Range<String.Index>? {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let found = string.range(of: trimmed, options: [], range: range) {
            return found
        }
        let stripped = trimmed.trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.symbols))
        guard !stripped.isEmpty, stripped != trimmed else { return nil }
        return string.range(of: stripped, options: [], range: range)
    }
}
