import AudiobookStudioCore
import SwiftUI
import UIKit

struct ReaderTextView: UIViewRepresentable {
    var chapterID: Int
    var chapterText: ChapterText
    var activeSegmentID: String?
    var activeWord: WordTiming?
    var segmentWords: [WordTiming]?
    var fontSize: CGFloat
    var isDark: Bool
    var followPlayback: Bool
    var scrollRequest: Int
    var onTapSegment: (String) -> Void
    var onUserScroll: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> UITextView {
        let textView = UITextView()
        textView.delegate = context.coordinator
        textView.isEditable = false
        textView.isSelectable = false
        textView.backgroundColor = .clear
        textView.textContainerInset = UIEdgeInsets(top: 8, left: 22, bottom: 32, right: 22)
        textView.textContainer.lineFragmentPadding = 0
        textView.alwaysBounceVertical = true
        textView.showsVerticalScrollIndicator = true
        textView.contentInsetAdjustmentBehavior = .never
        textView.adjustsFontForContentSizeCategory = false
        // Opt into TextKit 1 so a tap can be mapped back to a segment.
        _ = textView.layoutManager
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.cancelsTouchesInView = false
        textView.addGestureRecognizer(tap)
        context.coordinator.textView = textView
        return textView
    }

    func updateUIView(_ textView: UITextView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.textView = textView
        let signature = "\(chapterID)|\(fontSize)|\(isDark ? 1 : 0)"
        if context.coordinator.signature != signature {
            context.coordinator.signature = signature
            context.coordinator.highlightedRange = nil
            textView.attributedText = attributedChapter(
                chapterText,
                fontSize: fontSize
            )
            context.coordinator.slices = chapterText.slices.map { slice in
                Slice(id: slice.segmentID, range: nsRange(slice.range, in: chapterText.string))
            }
            textView.accessibilityValue = chapterText.string
        }
        applyHighlight(in: textView, context: context)
        guard followPlayback, let activeSegmentID else { return }
        let token = "\(scrollRequest)|\(activeSegmentID)"
        if context.coordinator.scrollToken != token {
            context.coordinator.scrollToken = token
            scroll(textView, to: activeSegmentID, context: context)
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: ReaderTextView
        weak var textView: UITextView?
        var signature = ""
        var scrollToken = ""
        fileprivate var slices: [Slice] = []
        var highlightedRange: NSRange?

        init(parent: ReaderTextView) {
            self.parent = parent
        }

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            parent.onUserScroll()
        }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard let textView else { return }
            var point = gesture.location(in: textView)
            point.x -= textView.textContainerInset.left
            point.y -= textView.textContainerInset.top
            let index = textView.layoutManager.characterIndex(
                for: point,
                in: textView.textContainer,
                fractionOfDistanceBetweenInsertionPoints: nil
            )
            guard index < textView.textStorage.length else { return }
            let glyph = textView.layoutManager.glyphIndexForCharacter(at: index)
            var rect = textView.layoutManager.boundingRect(
                forGlyphRange: NSRange(location: glyph, length: 1),
                in: textView.textContainer
            )
            rect = rect.insetBy(dx: -10, dy: -8)
            guard rect.contains(point) else { return }
            if let slice = slices.first(where: { NSLocationInRange(index, $0.range) || index == $0.range.location }) {
                parent.onTapSegment(slice.id)
            }
        }
    }

    private func applyHighlight(in textView: UITextView, context: Context) {
        let storage = textView.textStorage
        if let old = context.coordinator.highlightedRange, old.location + old.length <= storage.length {
            storage.removeAttribute(.backgroundColor, range: old)
        }
        context.coordinator.highlightedRange = nil
        guard let activeSegmentID,
              let slice = chapterText.slices.first(where: { $0.segmentID == activeSegmentID }) else { return }
        var range = nsRange(slice.range, in: chapterText.string)
        var wordLevel = false
        if let activeWord, let words = segmentWords, !words.isEmpty,
           let wordRange = ReadingText.wordRange(in: chapterText, slice: slice, words: words, word: activeWord) {
            range = nsRange(wordRange, in: chapterText.string)
            wordLevel = true
        }
        guard range.location >= 0, range.location + range.length <= storage.length, range.length > 0 else { return }
        storage.addAttribute(
            .backgroundColor,
            value: highlightColor(isDark: isDark, word: wordLevel),
            range: range
        )
        context.coordinator.highlightedRange = range
    }

    private func scroll(_ textView: UITextView, to segmentID: String, context: Context) {
        guard let slice = context.coordinator.slices.first(where: { $0.id == segmentID }),
              slice.range.location + slice.range.length <= textView.textStorage.length else { return }
        textView.layoutManager.ensureLayout(for: textView.textContainer)
        let glyphRange = textView.layoutManager.glyphRange(forCharacterRange: slice.range, actualCharacterRange: nil)
        var rect = textView.layoutManager.boundingRect(forGlyphRange: glyphRange, in: textView.textContainer)
        rect.origin.x += textView.textContainerInset.left
        rect.origin.y += textView.textContainerInset.top
        let padding = textView.bounds.height * 0.32
        let target = rect.insetBy(dx: 0, dy: -padding)
        textView.scrollRectToVisible(target, animated: true)
    }
}

private struct Slice {
    var id: String
    var range: NSRange
}

private func attributedChapter(_ chapter: ChapterText, fontSize: CGFloat) -> NSAttributedString {
    let font = readerFont(size: fontSize)
    let style = NSMutableParagraphStyle()
    style.lineSpacing = fontSize * 0.38
    style.paragraphSpacing = fontSize * 0.85
    style.hyphenationFactor = 0.35
    let attributes: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: UIColor.label,
        .paragraphStyle: style,
    ]
    return NSAttributedString(string: chapter.string, attributes: attributes)
}

private func readerFont(size: CGFloat) -> UIFont {
    let base = UIFont.systemFont(ofSize: size, weight: .regular)
    guard let descriptor = base.fontDescriptor.withDesign(.serif) else { return base }
    return UIFont(descriptor: descriptor, size: size)
}

private func highlightColor(isDark: Bool, word: Bool) -> UIColor {
    if isDark {
        return UIColor(red: 0.86, green: 0.62, blue: 0.28, alpha: word ? 0.72 : 0.36)
    }
    return UIColor(red: 1.0, green: 0.83, blue: 0.32, alpha: word ? 0.95 : 0.55)
}

private func nsRange(_ range: Range<String.Index>, in string: String) -> NSRange {
    let location = range.lowerBound.utf16Offset(in: string)
    let end = range.upperBound.utf16Offset(in: string)
    return NSRange(location: location, length: max(0, end - location))
}
