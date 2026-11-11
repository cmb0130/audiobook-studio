import Foundation

public struct ManifestSegmentInput: Equatable, Sendable {
    public var paragraph: Int
    public var kind: SegmentKind
    public var speaker: String
    public var voice: String
    public var spokenText: String
    public var duration: TimeInterval

    public init(
        paragraph: Int,
        kind: SegmentKind,
        speaker: String,
        voice: String,
        spokenText: String,
        duration: TimeInterval
    ) {
        self.paragraph = paragraph
        self.kind = kind
        self.speaker = speaker
        self.voice = voice
        self.spokenText = spokenText
        self.duration = duration
    }
}

public struct ManifestChapterInput: Equatable, Sendable {
    public var index: Int
    public var title: String
    public var segments: [ManifestSegmentInput]

    public init(index: Int, title: String, segments: [ManifestSegmentInput]) {
        self.index = index
        self.title = title
        self.segments = segments
    }
}

public enum AudiobookManifestWriter {
    public static func write(
        title: String,
        author: String,
        chapters: [ManifestChapterInput],
        audioExtension: String = "m4a",
        to directory: URL
    ) throws {
        let fileManager = FileManager.default
        let audioDirectory = directory.appendingPathComponent("audio", isDirectory: true)
        try fileManager.createDirectory(at: audioDirectory, withIntermediateDirectories: true)
        var chapterRefs: [[String: Any]] = []
        for chapter in chapters.sorted(by: { $0.index < $1.index }) {
            let stem = String(format: "chapter-%02d", chapter.index)
            let audioName = "audio/\(stem).\(audioExtension)"
            let timingName = "audio/\(stem).json"
            var cursor = 0.0
            var segments: [[String: Any]] = []
            for (offset, segment) in chapter.segments.enumerated() {
                let duration = max(0, segment.duration)
                let start = cursor
                let end = cursor + duration
                cursor = end
                segments.append([
                    "id": "c\(chapter.index)-s\(offset)",
                    "start": start,
                    "end": end,
                    "type": segment.kind == .dialogue ? "dialogue" : "narration",
                    "speaker": segment.speaker,
                    "voice": segment.voice,
                    "spoken_text": segment.spokenText,
                    "paragraph": segment.paragraph,
                ])
            }
            let timing: [String: Any] = [
                "chapter": chapter.index,
                "title": chapter.title,
                "duration_seconds": cursor,
                "segments": segments,
            ]
            let timingData = try JSONSerialization.data(withJSONObject: timing, options: [.prettyPrinted, .sortedKeys])
            try timingData.write(to: directory.appendingPathComponent(timingName), options: .atomic)
            chapterRefs.append([
                "index": chapter.index,
                "title": chapter.title,
                "audio": audioName,
                "timing": timingName,
            ])
        }
        let package: [String: Any] = [
            "format": PackageLoader.formatIdentifier,
            "version": 1,
            "title": title,
            "author": author,
            "chapters": chapterRefs,
        ]
        let packageData = try JSONSerialization.data(withJSONObject: package, options: [.prettyPrinted, .sortedKeys])
        try packageData.write(to: directory.appendingPathComponent("package.json"), options: .atomic)
    }
}

public enum SpeechTextChunker {
    public static func chunks(_ text: String, limit: Int = 3500) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > limit, limit > 0 else { return trimmed.isEmpty ? [] : [trimmed] }
        var parts: [String] = []
        var remaining = trimmed[...]
        while remaining.count > limit {
            let window = remaining.prefix(limit)
            let splitAt = window.lastIndex(of: " ") ?? window.endIndex
            let piece = remaining[..<splitAt].trimmingCharacters(in: .whitespaces)
            if piece.isEmpty {
                parts.append(String(remaining.prefix(limit)))
                remaining = remaining.dropFirst(limit)
            } else {
                parts.append(String(piece))
                remaining = remaining[splitAt...].drop { $0 == " " }
            }
        }
        let tail = remaining.trimmingCharacters(in: .whitespaces)
        if !tail.isEmpty { parts.append(String(tail)) }
        return parts
    }
}
