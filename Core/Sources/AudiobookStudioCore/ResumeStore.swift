import Foundation

/// One JSON file per book. Writes are atomic so a kill mid-save can't leave a torn file.
public final class ResumeStore: @unchecked Sendable {
    private let lock = NSLock()
    private let directory: URL

    public init(directory: URL) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    public func save(_ position: PlaybackPosition) throws {
        lock.lock()
        defer { lock.unlock() }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try Self.encoder.encode(position)
        try data.write(to: fileURL(for: position.bookID), options: .atomic)
    }

    public func load(bookID: UUID) -> PlaybackPosition? {
        lock.lock()
        defer { lock.unlock() }
        let url = fileURL(for: bookID)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? Self.decoder.decode(PlaybackPosition.self, from: data)
    }

    public func delete(bookID: UUID) throws {
        lock.lock()
        defer { lock.unlock() }
        let url = fileURL(for: bookID)
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    private func fileURL(for bookID: UUID) -> URL {
        directory.appendingPathComponent(bookID.uuidString).appendingPathExtension("json")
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
