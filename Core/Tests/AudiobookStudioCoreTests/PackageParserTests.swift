import AudiobookStudioCore
import XCTest

final class PackageParserTests: XCTestCase {
    func testParsesPrideAndPrejudiceFixture() throws {
        let parsed = try loadFixturePackage()
        XCTAssertEqual(parsed.title, "Pride and Prejudice")
        XCTAssertEqual(parsed.author, "Jane Austen")
        XCTAssertEqual(parsed.chapters.count, 1)

        let chapter = try XCTUnwrap(parsed.chapters.first)
        XCTAssertEqual(chapter.index, 1)
        XCTAssertEqual(chapter.title, "Chapter I")
        XCTAssertEqual(chapter.audioRelativePath, "audio/chapter-01.mp3")
        XCTAssertEqual(chapter.timingRelativePath, "audio/chapter-01.json")
        XCTAssertEqual(chapter.duration, 275.748125, accuracy: 0.001)
        XCTAssertEqual(chapter.segments.count, 43)

        let opening = try XCTUnwrap(chapter.segments.first)
        XCTAssertEqual(opening.id, "c1-s0")
        XCTAssertEqual(opening.kind, .narration)
        XCTAssertEqual(opening.speaker, "Narrator")
        XCTAssertEqual(opening.voice, "af_heart")
        XCTAssertEqual(
            opening.spokenText,
            "It is a truth universally acknowledged, that a single man in possession of a good fortune must be in want of a wife."
        )

        let dear = try XCTUnwrap(chapter.segments.first { $0.id == "c0001-p0003-q0000" })
        XCTAssertEqual(dear.kind, .dialogue)
        XCTAssertEqual(dear.speaker, "Mrs. Bennet")
        XCTAssertEqual(dear.spokenText, "My dear Mr. Bennet,")

        let paragraphs = ReadingText.paragraphs(from: chapter.segments)
        XCTAssertEqual(paragraphs.count, 34)
        let mixed = try XCTUnwrap(paragraphs.first { $0.sourceParagraph == 3 })
        XCTAssertEqual(mixed.segments.count, 3)
        XCTAssertEqual(
            ReadingText.joined(mixed),
            "\u{201C}My dear Mr. Bennet,\u{201D} said his lady to him one day, \u{201C}have you heard that Netherfield Park is let at last?\u{201D}"
        )
        XCTAssertFalse(ReadingText.joined(paragraphs[0]).hasPrefix("\u{201C}"))

        let timeline = SegmentTimeline(segments: chapter.segments)
        XCTAssertEqual(timeline.segment(at: 0)?.id, opening.id)
        XCTAssertEqual(timeline.segment(at: 24)?.speaker, "Mrs. Bennet")
        XCTAssertEqual(timeline.segment(at: 7.5)?.id, opening.id)
        XCTAssertEqual(timeline.segment(at: 1_000)?.id, chapter.segments.last?.id)
    }

    func testLibraryImportOfFixtureSurvivesReopenAndDelete() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = LibraryRepository(rootDirectory: root)
        let book = try repository.importPackage(at: Fixtures.url(name: "pp-ch1", ext: "zip"))
        XCTAssertEqual(book.title, "Pride and Prejudice")
        XCTAssertEqual(book.author, "Jane Austen")
        XCTAssertEqual(book.chapters.count, 1)
        XCTAssertEqual(book.durationSeconds, 275.748125, accuracy: 0.001)

        let reopened = LibraryRepository(rootDirectory: root)
        let loaded = try reopened.loadBook(id: book.id)
        XCTAssertEqual(loaded.chapters.count, 1)
        XCTAssertEqual(loaded.chapters[0].segments.count, 43)
        XCTAssertTrue(FileManager.default.fileExists(atPath: loaded.chapters[0].audioURL.path))
        XCTAssertEqual(reopened.progress(for: book).fraction, 0, accuracy: 0.001)

        let halfway = book.chapters[0].durationSeconds / 2
        try reopened.resumeStore.save(
            PlaybackPosition(
                bookID: book.id,
                chapterIndex: 1,
                timeSeconds: halfway,
                rate: 1.5,
                updatedAt: Date()
            )
        )
        let progress = reopened.progress(for: book)
        XCTAssertEqual(progress.fraction, 0.5, accuracy: 0.01)
        XCTAssertEqual(progress.chapterTitle, "Chapter I")
        XCTAssertEqual(progress.rate, 1.5, accuracy: 0.001)

        try reopened.deleteBook(id: book.id)
        XCTAssertTrue(reopened.books().isEmpty)
        XCTAssertNil(reopened.resumeStore.load(bookID: book.id))
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: root.appendingPathComponent("books").appendingPathComponent(book.id.uuidString).path
            )
        )
        XCTAssertThrowsError(try reopened.loadBook(id: book.id))
    }

    func testWordTimingsAndTolerantManifestFields() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let timing = """
        {
          "chapter": 4,
          "title": "From timing",
          "duration_seconds": 3.5,
          "engine": "future-engine",
          "segments": [
            {
              "start": 0,
              "end": 1.2,
              "type": "Whisper",
              "speaker": "Aside",
              "spoken_text": "Hello there",
              "paragraph": 2.9,
              "unexpected": true,
              "words": [
                {"text": "Hello", "start": 0, "end": 0.4, "confidence": 0.9},
                {"text": "there", "start": 0.5, "end": 1.0}
              ]
            },
            {
              "start": 1.2,
              "end": 2.0,
              "type": "dialogue",
              "speaker": "Ada",
              "spoken_text": "Hello there",
              "paragraph": null
            },
            { "start": "nope", "end": 3, "spoken_text": "skip me" }
          ]
        }
        """
        try writeTextPackage(
            root: root,
            title: "Future",
            author: nil,
            version: 2,
            chapters: [(
                index: nil,
                title: "",
                audio: "audio/ch.mp3",
                timing: "audio/ch.json",
                json: timing,
                writeAudio: true
            )]
        )
        let parsed = try PackageLoader.load(from: root)
        XCTAssertEqual(parsed.author, "Unknown")
        let chapter = try XCTUnwrap(parsed.chapters.first)
        XCTAssertEqual(chapter.index, 1)
        XCTAssertEqual(chapter.title, "From timing")
        XCTAssertEqual(chapter.segments.count, 2)
        XCTAssertEqual(chapter.segments[0].kind, .other("whisper"))
        XCTAssertEqual(chapter.segments[0].paragraph, 2)
        XCTAssertEqual(chapter.segments[0].words?.map(\.text), ["Hello", "there"])
        XCTAssertEqual(chapter.segments[1].kind, .dialogue)

        let paragraphs = ReadingText.paragraphs(from: chapter.segments)
        XCTAssertEqual(paragraphs.count, 2, "A null paragraph does not merge with the previous one")

        let text = ReadingText.chapterText(from: paragraphs)
        let slice = try XCTUnwrap(text.slices.first)
        let words = try XCTUnwrap(chapter.segments[0].words)
        let range = try XCTUnwrap(ReadingText.wordRange(in: text, slice: slice, words: words, word: words[1]))
        XCTAssertEqual(String(text.string[range]), "there")
        XCTAssertTrue(text.string.hasPrefix("Hello there"))
        XCTAssertTrue(text.string.contains("\u{201C}Hello there\u{201D}"))
    }

    func testMissingAudioAndUnsafePathsFail() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        try writeTextPackage(
            root: root,
            chapters: [(
                index: 1,
                title: "One",
                audio: "audio/missing.mp3",
                timing: "audio/ch.json",
                json: #"{"duration_seconds": 1, "segments": [{"start": 0, "end": 1, "spoken_text": "Hi"}]}"#,
                writeAudio: false
            )]
        )
        XCTAssertThrowsError(try PackageLoader.load(from: root)) { error in
            guard case PackageError.missingFile = error else {
                return XCTFail("Expected missing file, got \(error)")
            }
        }

        let escape = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: escape) }
        try writeTextPackage(
            root: escape,
            chapters: [(
                index: 1,
                title: "One",
                audio: "../secret.mp3",
                timing: "audio/ch.json",
                json: #"{"segments": [{"start": 0, "end": 1, "spoken_text": "Hi"}]}"#,
                writeAudio: true
            )]
        )
        XCTAssertThrowsError(try PackageLoader.load(from: escape)) { error in
            guard case PackageError.unsafePath = error else {
                return XCTFail("Expected unsafe path, got \(error)")
            }
        }
    }

    func testStoredZipRoundTripChecksumAndPathTraversal() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let hello = Data("hello".utf8)
        let zipURL = root.appendingPathComponent("ok.zip")
        try StoredZip.archive(entries: [("notes/hello.txt", hello, nil)]).write(to: zipURL)
        let extracted = root.appendingPathComponent("out", isDirectory: true)
        try ZipArchive.extract(from: zipURL, to: extracted)
        let written = try Data(contentsOf: extracted.appendingPathComponent("notes").appendingPathComponent("hello.txt"))
        XCTAssertEqual(written, hello)

        let badURL = root.appendingPathComponent("bad.zip")
        try StoredZip.archive(entries: [("hello.txt", hello, 0)]).write(to: badURL)
        XCTAssertThrowsError(try ZipArchive.extract(from: badURL, to: root.appendingPathComponent("bad-out"))) { error in
            guard case PackageError.unzipFailed = error else {
                return XCTFail("Expected checksum failure, got \(error)")
            }
        }

        let slipURL = root.appendingPathComponent("slip.zip")
        try StoredZip.archive(entries: [("../evil.txt", Data("no".utf8), nil)]).write(to: slipURL)
        XCTAssertThrowsError(try ZipArchive.extract(from: slipURL, to: root.appendingPathComponent("slip-out")))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("evil.txt").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("slip-out").appendingPathComponent("evil.txt").path))
    }

    private func loadFixturePackage() throws -> ParsedPackage {
        let root = try makeTempDirectory()
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        try ZipArchive.extract(from: Fixtures.url(name: "pp-ch1", ext: "zip"), to: root)
        let packageRoot = try PackageLoader.locateRoot(in: root)
        return try PackageLoader.load(from: packageRoot)
    }
}
