import Foundation

public enum PackageLoader {
    public static let formatIdentifier = "audiobook-studio-package"

    public static func locateRoot(in directory: URL) throws -> URL {
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: directory.appendingPathComponent("package.json").path) {
            return directory
        }
        let children = (try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        let matches = children.filter { url in
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
                return false
            }
            if url.lastPathComponent == "__MACOSX" { return false }
            return fileManager.fileExists(atPath: url.appendingPathComponent("package.json").path)
        }
        if matches.count == 1, let match = matches.first {
            return match
        }
        throw PackageError.notAPackage("No package.json found. Expected an Audiobook Studio book package.")
    }

    public static func load(from directory: URL) throws -> ParsedPackage {
        let manifestURL = directory.appendingPathComponent("package.json")
        let manifestData: Data
        do {
            manifestData = try Data(contentsOf: manifestURL)
        } catch {
            throw PackageError.notAPackage("package.json is missing.")
        }

        let decoder = JSONDecoder()
        let manifest: RawPackage
        do {
            manifest = try decoder.decode(RawPackage.self, from: manifestData)
        } catch {
            throw PackageError.invalidManifest("package.json could not be read. \(error.localizedDescription)")
        }

        let format = manifest.format?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard format == formatIdentifier else {
            throw PackageError.invalidManifest("This isn't an Audiobook Studio package.")
        }
        if let version = manifest.version, version < 1 {
            throw PackageError.invalidManifest("Package version \(version) isn't supported.")
        }
        let title = manifest.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !title.isEmpty else {
            throw PackageError.invalidManifest("The package needs a title.")
        }
        let author = manifest.author?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let rawChapters = manifest.chapters, !rawChapters.isEmpty else {
            throw PackageError.invalidManifest("The package has no chapters.")
        }

        var chapters: [ParsedChapter] = []
        for (position, raw) in rawChapters.enumerated() {
            let index = raw.index ?? (position + 1)
            guard let audio = raw.audio?.trimmingCharacters(in: .whitespacesAndNewlines), !audio.isEmpty else {
                throw PackageError.invalidManifest("Chapter \(index) is missing an audio file.")
            }
            guard let timing = raw.timing?.trimmingCharacters(in: .whitespacesAndNewlines), !timing.isEmpty else {
                throw PackageError.invalidManifest("Chapter \(index) is missing a timing file.")
            }
            let audioURL = try relativeURL(audio, under: directory)
            let timingURL = try relativeURL(timing, under: directory)
            let fileManager = FileManager.default
            guard fileManager.fileExists(atPath: audioURL.path) else {
                throw PackageError.missingFile("Missing audio \(audio).")
            }
            guard fileManager.fileExists(atPath: timingURL.path) else {
                throw PackageError.missingFile("Missing timing \(timing).")
            }
            let timingData: Data
            do {
                timingData = try Data(contentsOf: timingURL)
            } catch {
                throw PackageError.invalidManifest("Couldn't read \(timing).")
            }
            let rawTiming: RawTiming
            do {
                rawTiming = try decoder.decode(RawTiming.self, from: timingData)
            } catch {
                throw PackageError.invalidManifest("\(timing) could not be read. \(error.localizedDescription)")
            }
            guard rawTiming.segments != nil else {
                throw PackageError.invalidManifest("\(timing) has no segments.")
            }
            let segments = makeSegments(from: rawTiming.segments ?? [], chapterIndex: index)
            let duration = rawTiming.durationSeconds
                ?? segments.last?.end
                ?? 0
            let chapterTitle = raw.title?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
                ?? rawTiming.title?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
                ?? "Chapter \(index)"
            chapters.append(
                ParsedChapter(
                    index: index,
                    title: chapterTitle,
                    audioRelativePath: normalizedRelative(audio),
                    timingRelativePath: normalizedRelative(timing),
                    duration: duration,
                    segments: segments
                )
            )
        }
        chapters.sort { lhs, rhs in
            if lhs.index == rhs.index { return lhs.title < rhs.title }
            return lhs.index < rhs.index
        }
        return ParsedPackage(
            title: title,
            author: (author?.isEmpty == false ? author! : "Unknown"),
            chapters: chapters
        )
    }

    private static func makeSegments(from rawSegments: [RawSegment], chapterIndex: Int) -> [TimingSegment] {
        struct Draft {
            var order: Int
            var providedID: Bool
            var segment: TimingSegment
        }
        let drafts = rawSegments.enumerated().compactMap { offset, raw -> Draft? in
            guard let start = raw.start, let end = raw.end, start.isFinite, end.isFinite, end >= start else {
                return nil
            }
            let words = raw.words?.compactMap { word -> WordTiming? in
                guard let text = word.text, let wordStart = word.start, let wordEnd = word.end,
                      wordStart.isFinite, wordEnd.isFinite, wordEnd >= wordStart else {
                    return nil
                }
                return WordTiming(text: text, start: wordStart, end: wordEnd)
            }
            let provided = raw.id?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
            let segment = TimingSegment(
                id: provided ?? "",
                start: start,
                end: end,
                kind: segmentKind(raw.type),
                speaker: raw.speaker?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty,
                voice: raw.voice?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty,
                spokenText: raw.spokenText ?? "",
                paragraph: raw.paragraph,
                words: (words?.isEmpty == false) ? words : nil
            )
            return Draft(order: offset, providedID: provided != nil, segment: segment)
        }
        let ordered = drafts.sorted { lhs, rhs in
            if lhs.segment.start == rhs.segment.start { return lhs.order < rhs.order }
            return lhs.segment.start < rhs.segment.start
        }
        return ordered.enumerated().map { index, draft in
            var segment = draft.segment
            if !draft.providedID {
                segment.id = "c\(chapterIndex)-s\(index)"
            }
            return segment
        }
    }

    private static func segmentKind(_ raw: String?) -> SegmentKind {
        switch raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "dialogue":
            return .dialogue
        case nil, "", "narration":
            return .narration
        case let other?:
            return .other(other)
        }
    }

    private static func normalizedRelative(_ path: String) -> String {
        path.split(separator: "/").filter { !$0.isEmpty && $0 != "." }.joined(separator: "/")
    }

    private static func relativeURL(_ relative: String, under root: URL) throws -> URL {
        let trimmed = relative.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.hasPrefix("/") || trimmed.contains("\\") || trimmed.contains("\0") {
            throw PackageError.unsafePath(relative)
        }
        var url = root.standardizedFileURL
        for part in trimmed.split(separator: "/") {
            if part.isEmpty || part == "." { continue }
            if part == ".." {
                throw PackageError.unsafePath(relative)
            }
            url.appendPathComponent(String(part))
        }
        let standardized = url.standardizedFileURL
        let rootPath = root.standardizedFileURL.path
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        guard standardized.path == rootPath || standardized.path.hasPrefix(prefix) else {
            throw PackageError.unsafePath(relative)
        }
        return standardized
    }
}

private extension String {
    var nonEmpty: String? {
        isEmpty ? nil : self
    }
}

private struct RawPackage: Decodable {
    var format: String?
    var version: Int?
    var title: String?
    var author: String?
    var chapters: [RawChapter]?
}

private struct RawChapter: Decodable {
    var index: Int?
    var title: String?
    var audio: String?
    var timing: String?
}

private struct RawTiming: Decodable {
    var title: String?
    var durationSeconds: Double?
    var segments: [RawSegment]?

    enum CodingKeys: String, CodingKey {
        case title
        case durationSeconds = "duration_seconds"
        case segments
    }
}

private struct RawSegment: Decodable {
    var id: String?
    var start: Double?
    var end: Double?
    var type: String?
    var speaker: String?
    var voice: String?
    var spokenText: String?
    var paragraph: Int?
    var words: [RawWord]?

    enum CodingKeys: String, CodingKey {
        case id, start, end, type, speaker, voice, paragraph, words
        case spokenText = "spoken_text"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id)
        start = Self.decodeDouble(container, .start)
        end = Self.decodeDouble(container, .end)
        type = try container.decodeIfPresent(String.self, forKey: .type)
        speaker = try container.decodeIfPresent(String.self, forKey: .speaker)
        voice = try container.decodeIfPresent(String.self, forKey: .voice)
        spokenText = try container.decodeIfPresent(String.self, forKey: .spokenText)
        words = try container.decodeIfPresent([RawWord].self, forKey: .words)
        if let value = try? container.decodeIfPresent(Int.self, forKey: .paragraph) {
            paragraph = value
        } else if let value = try? container.decodeIfPresent(Double.self, forKey: .paragraph) {
            paragraph = Int(value)
        } else {
            paragraph = nil
        }
    }

    private static func decodeDouble(_ container: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> Double? {
        if let value = try? container.decodeIfPresent(Double.self, forKey: key) {
            return value
        }
        if let value = try? container.decodeIfPresent(Int.self, forKey: key) {
            return Double(value)
        }
        return nil
    }
}

private struct RawWord: Decodable {
    var text: String?
    var start: Double?
    var end: Double?
}
