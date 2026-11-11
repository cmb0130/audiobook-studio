import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

public final class LibraryRepository: @unchecked Sendable {
    public let resumeStore: ResumeStore
    private let lock = NSLock()
    private let root: URL
    private let booksDirectory: URL
    private let indexURL: URL

    public init(rootDirectory: URL) {
        root = rootDirectory
        booksDirectory = rootDirectory.appendingPathComponent("books", isDirectory: true)
        indexURL = rootDirectory.appendingPathComponent("library.json")
        resumeStore = ResumeStore(directory: rootDirectory.appendingPathComponent("resume", isDirectory: true))
        try? FileManager.default.createDirectory(at: booksDirectory, withIntermediateDirectories: true)
    }

    public func books() -> [LibraryBook] {
        lock.lock()
        defer { lock.unlock() }
        return loadIndex().sorted { $0.importedAt > $1.importedAt }
    }

    public func importPackage(at url: URL) throws -> LibraryBook {
        lock.lock()
        defer { lock.unlock() }

        let fileManager = FileManager.default
        let work = fileManager.temporaryDirectory.appendingPathComponent("abs-import-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: work) }

        let staged = work.appendingPathComponent("staged", isDirectory: true)
        try fileManager.createDirectory(at: staged, withIntermediateDirectories: true)

        if ZipArchive.isZipFile(at: url) {
            let values = try? url.resourceValues(forKeys: [.fileSizeKey])
            if let size = values?.fileSize, size > 2_000_000_000 {
                throw PackageError.unzipFailed("That zip is too large to import. Import the unzipped folder instead.")
            }
            try ZipArchive.extract(from: url, to: staged)
        } else {
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
                throw PackageError.notAPackage("Choose a .zip book package or a folder that contains package.json.")
            }
            try copyPackageTree(from: url, to: staged)
        }

        let packageRoot = try PackageLoader.locateRoot(in: staged)
        let parsed = try PackageLoader.load(from: packageRoot)
        let id = UUID()
        let destination = booksDirectory.appendingPathComponent(id.uuidString, isDirectory: true)
        try fileManager.createDirectory(at: booksDirectory, withIntermediateDirectories: true)
        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.removeItem(at: destination)
        }
        try fileManager.moveItem(at: packageRoot, to: destination)

        let chapters = parsed.chapters.map {
            LibraryChapter(
                index: $0.index,
                title: $0.title,
                durationSeconds: $0.duration,
                audioRelativePath: $0.audioRelativePath,
                timingRelativePath: $0.timingRelativePath
            )
        }
        let book = LibraryBook(
            id: id,
            title: parsed.title,
            author: parsed.author,
            durationSeconds: chapters.reduce(0) { $0 + max(0, $1.durationSeconds) },
            chapters: chapters,
            importedAt: Date()
        )
        var index = loadIndex()
        index.append(book)
        try saveIndex(index)
        return book
    }

    public func deleteBook(id: UUID) throws {
        lock.lock()
        defer { lock.unlock() }
        let folder = booksDirectory.appendingPathComponent(id.uuidString, isDirectory: true)
        if FileManager.default.fileExists(atPath: folder.path) {
            try FileManager.default.removeItem(at: folder)
        }
        try resumeStore.delete(bookID: id)
        var index = loadIndex()
        index.removeAll { $0.id == id }
        try saveIndex(index)
    }

    public func loadBook(id: UUID) throws -> LoadedBook {
        lock.lock()
        defer { lock.unlock() }
        guard let record = loadIndex().first(where: { $0.id == id }) else {
            throw PackageError.bookNotFound
        }
        let directory = booksDirectory.appendingPathComponent(id.uuidString, isDirectory: true)
        let parsed = try PackageLoader.load(from: directory)
        let chapters = parsed.chapters.map { chapter in
            let paragraphs = ReadingText.paragraphs(from: chapter.segments)
            return LoadedChapter(
                index: chapter.index,
                title: chapter.title,
                audioURL: Self.fileURL(in: directory, relativePath: chapter.audioRelativePath),
                duration: chapter.duration,
                segments: chapter.segments,
                paragraphs: paragraphs
            )
        }
        return LoadedBook(id: record.id, title: record.title, author: record.author, chapters: chapters)
    }

    public func progress(for book: LibraryBook) -> ListeningProgress {
        guard let position = resumeStore.load(bookID: book.id) else {
            return ListeningProgress(
                fraction: 0,
                chapterIndex: nil,
                chapterTitle: nil,
                timeSeconds: 0,
                rate: 1
            )
        }
        let fraction = Self.fraction(
            chapters: book.chapters,
            chapterIndex: position.chapterIndex,
            time: position.timeSeconds
        )
        let title = book.chapters.first(where: { $0.index == position.chapterIndex })?.title
        return ListeningProgress(
            fraction: fraction,
            chapterIndex: position.chapterIndex,
            chapterTitle: title,
            timeSeconds: position.timeSeconds,
            rate: position.rate
        )
    }

    public static func fraction(chapters: [LibraryChapter], chapterIndex: Int, time: Double) -> Double {
        let ordered = chapters.sorted { $0.index < $1.index }
        let total = ordered.reduce(0.0) { $0 + max(0, $1.durationSeconds) }
        guard total > 0 else { return 0 }
        var elapsed = 0.0
        var found = false
        for chapter in ordered {
            if chapter.index == chapterIndex {
                let duration = max(0, chapter.durationSeconds)
                elapsed += min(max(0, time), duration > 0 ? duration : max(0, time))
                found = true
                break
            }
            elapsed += max(0, chapter.durationSeconds)
        }
        guard found else { return 0 }
        return min(1, max(0, elapsed / total))
    }

    private static func fileURL(in directory: URL, relativePath: String) -> URL {
        var url = directory
        for part in relativePath.split(separator: "/") where !part.isEmpty && part != "." && part != ".." {
            url.appendPathComponent(String(part))
        }
        return url
    }

    /// Copies a folder package without following symlinks, so a package can't point outside itself.
    private func copyPackageTree(from source: URL, to destination: URL) throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
        let children = try fileManager.contentsOfDirectory(
            at: source,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        for child in children where child.lastPathComponent != "__MACOSX" {
            if isSymbolicLink(child) {
                throw PackageError.unsafePath("Symlinks aren't allowed in a book package (\(child.lastPathComponent)).")
            }
            let target = destination.appendingPathComponent(child.lastPathComponent)
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: child.path, isDirectory: &isDirectory) else { continue }
            if isDirectory.boolValue {
                try copyPackageTree(from: child, to: target)
            } else {
                try fileManager.copyItem(at: child, to: target)
            }
        }
    }

    private func isSymbolicLink(_ url: URL) -> Bool {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return false }
        return (info.st_mode & S_IFMT) == S_IFLNK
    }

    private struct IndexFile: Codable {
        var books: [LibraryBook]
    }

    private func loadIndex() -> [LibraryBook] {
        guard let data = try? Data(contentsOf: indexURL),
              let index = try? Self.decoder.decode(IndexFile.self, from: data) else {
            return []
        }
        return index.books
    }

    private func saveIndex(_ books: [LibraryBook]) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let data = try Self.encoder.encode(IndexFile(books: books))
        try data.write(to: indexURL, options: .atomic)
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
