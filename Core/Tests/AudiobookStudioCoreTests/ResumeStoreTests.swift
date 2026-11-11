import AudiobookStudioCore
import XCTest

final class ResumeStoreTests: XCTestCase {
    func testSaveLoadOverwriteAndReopen() throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ResumeStore(directory: directory)
        let bookID = UUID()
        let first = PlaybackPosition(
            bookID: bookID,
            chapterIndex: 2,
            timeSeconds: 18.25,
            rate: 1.25,
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        try store.save(first)

        let reopened = ResumeStore(directory: directory)
        let loaded = try XCTUnwrap(reopened.load(bookID: bookID))
        XCTAssertEqual(loaded.bookID, bookID)
        XCTAssertEqual(loaded.chapterIndex, 2)
        XCTAssertEqual(loaded.timeSeconds, 18.25, accuracy: 0.001)
        XCTAssertEqual(loaded.rate, 1.25, accuracy: 0.001)
        XCTAssertEqual(loaded.updatedAt.timeIntervalSince1970, first.updatedAt.timeIntervalSince1970, accuracy: 1)

        let updated = PlaybackPosition(
            bookID: bookID,
            chapterIndex: 3,
            timeSeconds: 4,
            rate: 2,
            updatedAt: Date(timeIntervalSince1970: 1_700_000_100)
        )
        try reopened.save(updated)
        let latest = try XCTUnwrap(store.load(bookID: bookID))
        XCTAssertEqual(latest.chapterIndex, 3)
        XCTAssertEqual(latest.timeSeconds, 4, accuracy: 0.001)
        XCTAssertEqual(latest.rate, 2, accuracy: 0.001)
    }

    func testMissingAndCorruptFilesDoNotThrow() throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ResumeStore(directory: directory)
        let bookID = UUID()
        XCTAssertNil(store.load(bookID: bookID))
        XCTAssertNoThrow(try store.delete(bookID: bookID))

        let url = directory.appendingPathComponent(bookID.uuidString).appendingPathExtension("json")
        try Data("not json".utf8).write(to: url)
        XCTAssertNil(store.load(bookID: bookID))

        let partial = """
        {"bookID":"\(bookID.uuidString)","chapterIndex":4,"timeSeconds":9.5,"updatedAt":"2024-01-02T03:04:05Z"}
        """
        try partial.data(using: .utf8)?.write(to: url)
        let loaded = try XCTUnwrap(store.load(bookID: bookID))
        XCTAssertEqual(loaded.chapterIndex, 4)
        XCTAssertEqual(loaded.timeSeconds, 9.5, accuracy: 0.001)
        XCTAssertEqual(loaded.rate, 1, accuracy: 0.001)

        try store.delete(bookID: bookID)
        XCTAssertNil(ResumeStore(directory: directory).load(bookID: bookID))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testProgressAddsCompletedChaptersAndClamps() {
        let chapters = [
            LibraryChapter(index: 1, title: "One", durationSeconds: 100, audioRelativePath: "a", timingRelativePath: "a"),
            LibraryChapter(index: 3, title: "Three", durationSeconds: 100, audioRelativePath: "b", timingRelativePath: "b"),
        ]
        XCTAssertEqual(LibraryRepository.fraction(chapters: chapters, chapterIndex: 1, time: 0), 0, accuracy: 0.001)
        XCTAssertEqual(LibraryRepository.fraction(chapters: chapters, chapterIndex: 3, time: 50), 0.75, accuracy: 0.001)
        XCTAssertEqual(LibraryRepository.fraction(chapters: chapters, chapterIndex: 1, time: 500), 0.5, accuracy: 0.001)
        XCTAssertEqual(LibraryRepository.fraction(chapters: chapters, chapterIndex: 9, time: 10), 0, accuracy: 0.001)
        XCTAssertEqual(LibraryRepository.fraction(chapters: [], chapterIndex: 1, time: 10), 0, accuracy: 0.001)
    }
}
