import Foundation

/// A word span inside a segment. Later package versions can add these
/// without changing the rest of the timing file.
public struct WordTiming: Equatable, Sendable {
    public var text: String
    public var start: Double
    public var end: Double

    public init(text: String, start: Double, end: Double) {
        self.text = text
        self.start = start
        self.end = end
    }
}

public enum SegmentKind: Equatable, Sendable {
    case narration
    case dialogue
    case other(String)
}

public struct TimingSegment: Equatable, Identifiable, Sendable {
    public var id: String
    public var start: Double
    public var end: Double
    public var kind: SegmentKind
    public var speaker: String?
    public var voice: String?
    public var spokenText: String
    public var paragraph: Int?
    public var words: [WordTiming]?

    public init(
        id: String,
        start: Double,
        end: Double,
        kind: SegmentKind,
        speaker: String?,
        voice: String?,
        spokenText: String,
        paragraph: Int?,
        words: [WordTiming]?
    ) {
        self.id = id
        self.start = start
        self.end = end
        self.kind = kind
        self.speaker = speaker
        self.voice = voice
        self.spokenText = spokenText
        self.paragraph = paragraph
        self.words = words
    }
}

public struct ReadingParagraph: Equatable, Identifiable, Sendable {
    public let id: Int
    public let sourceParagraph: Int?
    public let segments: [TimingSegment]

    public init(id: Int, sourceParagraph: Int?, segments: [TimingSegment]) {
        self.id = id
        self.sourceParagraph = sourceParagraph
        self.segments = segments
    }
}

public struct TextSlice: Sendable {
    public let segmentID: String
    public let range: Range<String.Index>
    /// The spoken text inside `range`, excluding quotation marks the reader added.
    public let spokenRange: Range<String.Index>

    public init(segmentID: String, range: Range<String.Index>, spokenRange: Range<String.Index>) {
        self.segmentID = segmentID
        self.range = range
        self.spokenRange = spokenRange
    }
}

public struct ChapterText: Sendable {
    public let string: String
    public let slices: [TextSlice]

    public init(string: String, slices: [TextSlice]) {
        self.string = string
        self.slices = slices
    }
}

public struct ParsedChapter: Equatable, Sendable {
    public var index: Int
    public var title: String
    public var audioRelativePath: String
    public var timingRelativePath: String
    public var duration: Double
    public var segments: [TimingSegment]

    public init(
        index: Int,
        title: String,
        audioRelativePath: String,
        timingRelativePath: String,
        duration: Double,
        segments: [TimingSegment]
    ) {
        self.index = index
        self.title = title
        self.audioRelativePath = audioRelativePath
        self.timingRelativePath = timingRelativePath
        self.duration = duration
        self.segments = segments
    }
}

public struct ParsedPackage: Equatable, Sendable {
    public var title: String
    public var author: String
    public var chapters: [ParsedChapter]

    public init(title: String, author: String, chapters: [ParsedChapter]) {
        self.title = title
        self.author = author
        self.chapters = chapters
    }
}

public struct LibraryChapter: Codable, Equatable, Sendable {
    public var index: Int
    public var title: String
    public var durationSeconds: Double
    public var audioRelativePath: String
    public var timingRelativePath: String

    public init(
        index: Int,
        title: String,
        durationSeconds: Double,
        audioRelativePath: String,
        timingRelativePath: String
    ) {
        self.index = index
        self.title = title
        self.durationSeconds = durationSeconds
        self.audioRelativePath = audioRelativePath
        self.timingRelativePath = timingRelativePath
    }
}

public struct LibraryBook: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var title: String
    public var author: String
    public var durationSeconds: Double
    public var chapters: [LibraryChapter]
    public var importedAt: Date

    public init(
        id: UUID,
        title: String,
        author: String,
        durationSeconds: Double,
        chapters: [LibraryChapter],
        importedAt: Date
    ) {
        self.id = id
        self.title = title
        self.author = author
        self.durationSeconds = durationSeconds
        self.chapters = chapters
        self.importedAt = importedAt
    }
}

public struct LoadedChapter: Equatable, Identifiable, Sendable {
    public var index: Int
    public var title: String
    public var audioURL: URL
    public var duration: TimeInterval
    public var segments: [TimingSegment]
    public var paragraphs: [ReadingParagraph]

    public var id: Int { index }

    public init(
        index: Int,
        title: String,
        audioURL: URL,
        duration: TimeInterval,
        segments: [TimingSegment],
        paragraphs: [ReadingParagraph]
    ) {
        self.index = index
        self.title = title
        self.audioURL = audioURL
        self.duration = duration
        self.segments = segments
        self.paragraphs = paragraphs
    }
}

public struct LoadedBook: Equatable, Sendable {
    public var id: UUID
    public var title: String
    public var author: String
    public var chapters: [LoadedChapter]

    public init(id: UUID, title: String, author: String, chapters: [LoadedChapter]) {
        self.id = id
        self.title = title
        self.author = author
        self.chapters = chapters
    }
}

public struct ListeningProgress: Equatable, Sendable {
    public var fraction: Double
    public var chapterIndex: Int?
    public var chapterTitle: String?
    public var timeSeconds: Double
    public var rate: Double

    public init(
        fraction: Double,
        chapterIndex: Int?,
        chapterTitle: String?,
        timeSeconds: Double,
        rate: Double
    ) {
        self.fraction = fraction
        self.chapterIndex = chapterIndex
        self.chapterTitle = chapterTitle
        self.timeSeconds = timeSeconds
        self.rate = rate
    }
}

public struct PlaybackPosition: Codable, Equatable, Sendable {
    public var bookID: UUID
    public var chapterIndex: Int
    public var timeSeconds: Double
    public var rate: Double
    public var updatedAt: Date

    public init(
        bookID: UUID,
        chapterIndex: Int,
        timeSeconds: Double,
        rate: Double,
        updatedAt: Date
    ) {
        self.bookID = bookID
        self.chapterIndex = chapterIndex
        self.timeSeconds = timeSeconds
        self.rate = rate
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case bookID, chapterIndex, timeSeconds, rate, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        bookID = try container.decode(UUID.self, forKey: .bookID)
        chapterIndex = try container.decode(Int.self, forKey: .chapterIndex)
        timeSeconds = try container.decode(Double.self, forKey: .timeSeconds)
        rate = try container.decodeIfPresent(Double.self, forKey: .rate) ?? 1
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(bookID, forKey: .bookID)
        try container.encode(chapterIndex, forKey: .chapterIndex)
        try container.encode(timeSeconds, forKey: .timeSeconds)
        try container.encode(rate, forKey: .rate)
        try container.encode(updatedAt, forKey: .updatedAt)
    }
}

public enum PackageError: Error, Equatable, Sendable {
    case notAPackage(String)
    case invalidManifest(String)
    case missingFile(String)
    case unsafePath(String)
    case unzipFailed(String)
    case unsupportedCompression(Int, String)
    case bookNotFound
}

extension PackageError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .notAPackage(let message),
             .invalidManifest(let message),
             .missingFile(let message),
             .unsafePath(let message),
             .unzipFailed(let message):
            return message
        case .unsupportedCompression(let method, let name):
            return "\(name) uses zip compression method \(method), which this app can't read."
        case .bookNotFound:
            return "That book is no longer in the library."
        }
    }
}
