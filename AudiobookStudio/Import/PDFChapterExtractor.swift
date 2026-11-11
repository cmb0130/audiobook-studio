import AudiobookStudioCore
import Foundation
import PDFKit

enum PDFChapterExtractor {
    static func extract(url: URL) throws -> SourceBook {
        guard let document = PDFDocument(url: url) else {
            throw PackageError.invalidManifest("This PDF could not be opened.")
        }
        var pages: [String] = []
        for index in 0..<document.pageCount {
            let pageText = document.page(at: index)?.string ?? ""
            pages.append(pageText)
        }
        let text = pages.joined(separator: "\n\n")
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw PackageError.invalidManifest("This PDF has no extractable text.")
        }
        let attributes = document.documentAttributes
        let title = (attributes?[PDFDocumentAttribute.titleAttribute] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let author = (attributes?[PDFDocumentAttribute.authorAttribute] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = url.deletingPathExtension().lastPathComponent
        let chapters = ChapterSplitter.chapters(fromPlainText: text, fallbackTitle: title?.isEmpty == false ? title! : fallback)
        return SourceBook(
            title: title?.isEmpty == false ? title! : fallback,
            author: author?.isEmpty == false ? author! : "Unknown",
            chapters: chapters
        )
    }
}
