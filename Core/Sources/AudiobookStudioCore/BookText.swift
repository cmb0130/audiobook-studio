import Foundation

public struct SourceChapter: Codable, Equatable, Sendable, Identifiable {
    public var index: Int
    public var title: String
    public var paragraphs: [String]

    public var id: Int { index }

    public init(index: Int, title: String, paragraphs: [String]) {
        self.index = index
        self.title = title
        self.paragraphs = paragraphs
    }
}

public struct SourceBook: Codable, Equatable, Sendable {
    public var title: String
    public var author: String
    public var chapters: [SourceChapter]

    public init(title: String, author: String, chapters: [SourceChapter]) {
        self.title = title
        self.author = author
        self.chapters = chapters
    }

    public func selecting(indexes: IndexSet) -> SourceBook {
        let chosen = chapters.filter { indexes.contains($0.index) }
        let renumbered = chosen.enumerated().map { offset, chapter in
            SourceChapter(index: offset + 1, title: chapter.title, paragraphs: chapter.paragraphs)
        }
        return SourceBook(title: title, author: author, chapters: renumbered)
    }
}

public enum ChapterSplitter {
    public static func chapters(fromPlainText text: String, fallbackTitle: String) -> [SourceChapter] {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        var sections: [(title: String?, lines: [String])] = [(nil, [])]
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if isChapterHeading(trimmed) {
                sections.append((trimmed, []))
            } else {
                sections[sections.count - 1].lines.append(line)
            }
        }
        let hasHeading = sections.contains { $0.title != nil }
        var chapters: [SourceChapter] = []
        for section in sections {
            let paragraphs = paragraphs(from: section.lines.joined(separator: "\n"))
            guard !paragraphs.isEmpty else { continue }
            let title: String
            if let heading = section.title {
                title = heading
            } else if hasHeading {
                title = "Opening"
            } else {
                title = fallbackTitle
            }
            chapters.append(SourceChapter(index: chapters.count + 1, title: title, paragraphs: paragraphs))
        }
        return chapters
    }

    public static func isChapterHeading(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count < 80 else { return false }
        if trimmed.hasPrefix("#") {
            let rest = trimmed.drop { $0 == "#" || $0 == " " }
            return !rest.isEmpty
        }
        return headingPattern.matches(trimmed)
    }

    private static let headingPattern: NSRegularExpression = {
        let pattern = #"^(?:chapter|book|part)\s+([0-9]+|[ivxlcdm]+|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve)\b.*$"#
        return try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }()

    public static func paragraphs(from text: String) -> [String] {
        text.components(separatedBy: "\n\n")
            .map { $0.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines) }
            .map { $0.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression) }
            .filter { !$0.isEmpty }
    }
}

private extension NSRegularExpression {
    func matches(_ text: String) -> Bool {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return firstMatch(in: text, options: [], range: range) != nil
    }
}

public enum HTMLText {
    public static func blocks(from xhtml: String) -> [(tag: String, text: String)] {
        var blocks: [(String, String)] = []
        var currentTag = "p"
        var buffer = ""
        var index = xhtml.startIndex
        var skipping: String?

        func flush() {
            let decoded = decode(buffer).trimmingCharacters(in: .whitespacesAndNewlines)
            let collapsed = decoded.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            buffer = ""
            guard !collapsed.isEmpty else { return }
            blocks.append((currentTag, collapsed))
        }

        while index < xhtml.endIndex {
            let character = xhtml[index]
            if character == "<" {
                if xhtml[index...].hasPrefix("<!--") {
                    if let end = xhtml.range(of: "-->", range: index..<xhtml.endIndex) {
                        index = end.upperBound
                        continue
                    }
                }
                guard let close = xhtml[index...].firstIndex(of: ">") else { break }
                let raw = String(xhtml[xhtml.index(after: index)..<close])
                index = xhtml.index(after: close)
                let tag = tagName(raw)
                if tag == "script" || tag == "style" {
                    if !raw.hasPrefix("/") && !raw.hasSuffix("/") {
                        skipping = tag
                    }
                    continue
                }
                if let active = skipping, tag == "/\(active)" || (tag == active && raw.hasPrefix("/")) {
                    skipping = nil
                    continue
                }
                if skipping != nil { continue }
                if tag == "br" || tag == "br/" {
                    buffer.append(" ")
                    continue
                }
                if isBlock(tag) {
                    flush()
                    currentTag = tag.hasPrefix("/") ? "p" : String(tag.drop { $0 == "/" })
                }
                continue
            }
            if skipping == nil {
                buffer.append(character)
            }
            index = xhtml.index(after: index)
        }
        flush()
        return blocks
    }

    public static func paragraphs(from xhtml: String) -> [String] {
        blocks(from: xhtml).map(\.text)
    }

    private static func isBlock(_ tag: String) -> Bool {
        let name = tag.hasPrefix("/") ? String(tag.dropFirst()) : tag
        return ["p", "h1", "h2", "h3", "h4", "div", "li", "blockquote", "title", "tr"].contains(name)
    }

    private static func tagName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmed.prefix { $0 != " " && $0 != "/" && $0 != "\t" && $0 != "\n" }
        return String(name).lowercased()
    }

    static func decode(_ text: String) -> String {
        var result = ""
        var index = text.startIndex
        while index < text.endIndex {
            if text[index] == "&", let semi = text[index...].firstIndex(of: ";"), text.distance(from: index, to: semi) < 12 {
                let token = String(text[text.index(after: index)..<semi])
                if let replacement = entity(token) {
                    result.append(replacement)
                    index = text.index(after: semi)
                    continue
                }
            }
            result.append(text[index])
            index = text.index(after: index)
        }
        return result
    }

    private static func entity(_ token: String) -> String? {
        switch token {
        case "amp": return "&"
        case "lt": return "<"
        case "gt": return ">"
        case "quot": return "\""
        case "apos": return "'"
        case "nbsp": return " "
        default:
            if token.hasPrefix("#x"), let value = Int(token.dropFirst(2), radix: 16), let scalar = UnicodeScalar(value) {
                return String(Character(scalar))
            }
            if token.hasPrefix("#"), let value = Int(token.dropFirst()), let scalar = UnicodeScalar(value) {
                return String(Character(scalar))
            }
            return nil
        }
    }
}

public enum ProductionJobStore {
    public static func root() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AudiobookStudio", isDirectory: true)
            .appendingPathComponent("jobs", isDirectory: true)
    }

    public static func create(book: SourceBook) throws -> URL {
        let url = root().appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try save(book: book, to: url)
        return url
    }

    public static func save(book: SourceBook, to job: URL) throws {
        let data = try JSONEncoder.pretty.encode(book)
        try data.write(to: job.appendingPathComponent("source.json"), options: .atomic)
    }

    public static func loadBook(from job: URL) throws -> SourceBook {
        let data = try Data(contentsOf: job.appendingPathComponent("source.json"))
        return try JSONDecoder().decode(SourceBook.self, from: data)
    }

    public static func checkpointURL(in job: URL) -> URL {
        job.appendingPathComponent("checkpoint.json")
    }

    public static func packageDirectory(in job: URL) -> URL {
        job.appendingPathComponent("package", isDirectory: true)
    }

    public static func incompleteJobs() -> [URL] {
        let fileManager = FileManager.default
        guard let jobs = try? fileManager.contentsOfDirectory(at: root(), includingPropertiesForKeys: nil) else { return [] }
        return jobs.filter { job in
            guard let checkpoint = ProductionCheckpoint.load(from: checkpointURL(in: job)) else { return false }
            return checkpoint.phase != "done"
        }
    }
}

public enum EPUBChapterParser {
    public static func parse(epubURL: URL) throws -> SourceBook {
        let fileManager = FileManager.default
        let work = fileManager.temporaryDirectory.appendingPathComponent("abs-epub-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: work) }
        try ZipArchive.extract(from: epubURL, to: work)
        guard let container = findFile(named: "container.xml", under: work) else {
            throw PackageError.invalidManifest("This EPUB has no META-INF/container.xml.")
        }
        let containerXML = try String(contentsOf: container, encoding: .utf8)
        guard let opfRelative = firstAttribute("full-path", in: containerXML) else {
            throw PackageError.invalidManifest("This EPUB does not point at a package document.")
        }
        let opfURL = resolve(opfRelative, relativeTo: work, root: work)
        guard fileManager.fileExists(atPath: opfURL.path) else {
            throw PackageError.invalidManifest("Missing EPUB package \(opfRelative).")
        }
        let opf = try String(contentsOf: opfURL, encoding: .utf8)
        let title = firstTagText("title", in: opf) ?? epubURL.deletingPathExtension().lastPathComponent
        let author = firstTagText("creator", in: opf) ?? "Unknown"
        let manifest = manifestItems(in: opf)
        let spine = spineIDs(in: opf)
        var chapters: [SourceChapter] = []
        for id in spine {
            guard let item = manifest[id] else { continue }
            if item.properties.contains("nav") || item.mediaType.contains("ncx") { continue }
            let fileURL = resolve(item.href, relativeTo: opfURL.deletingLastPathComponent(), root: work)
            guard fileManager.fileExists(atPath: fileURL.path),
                  let xhtml = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }
            let blocks = HTMLText.blocks(from: xhtml)
            let pieces = chaptersFromBlocks(blocks, fallbackTitle: "Chapter \(chapters.count + 1)")
            for piece in pieces where !piece.paragraphs.isEmpty {
                chapters.append(SourceChapter(index: chapters.count + 1, title: piece.title, paragraphs: piece.paragraphs))
            }
        }
        guard !chapters.isEmpty else {
            throw PackageError.invalidManifest("No chapter text was found in this EPUB.")
        }
        return SourceBook(title: title, author: author, chapters: chapters)
    }

    private struct ManifestItem {
        var href: String
        var mediaType: String
        var properties: String
    }

    private static func chaptersFromBlocks(_ blocks: [(tag: String, text: String)], fallbackTitle: String) -> [(title: String, paragraphs: [String])] {
        let headings = blocks.filter { $0.tag == "h1" && ChapterSplitter.isChapterHeading($0.text) }
        if headings.count < 2 {
            let title = blocks.first { $0.tag == "h1" || $0.tag == "title" }?.text ?? fallbackTitle
            let paragraphs = blocks.filter { $0.tag != "title" && $0.tag != "h1" }.map(\.text)
            let body = paragraphs.isEmpty ? blocks.map(\.text).filter { $0 != title } : paragraphs
            return [(title, body)]
        }
        var chapters: [(String, [String])] = []
        var title = fallbackTitle
        var paragraphs: [String] = []
        for block in blocks {
            if block.tag == "h1", ChapterSplitter.isChapterHeading(block.text) {
                if !paragraphs.isEmpty {
                    chapters.append((title, paragraphs))
                }
                title = block.text
                paragraphs = []
            } else if block.tag != "title" {
                paragraphs.append(block.text)
            }
        }
        if !paragraphs.isEmpty {
            chapters.append((title, paragraphs))
        }
        return chapters
    }

    private static func manifestItems(in opf: String) -> [String: ManifestItem] {
        var items: [String: ManifestItem] = [:]
        for tag in tags(named: "item", in: opf) {
            guard let id = firstAttribute("id", in: tag), let href = firstAttribute("href", in: tag) else { continue }
            items[id] = ManifestItem(
                href: href,
                mediaType: firstAttribute("media-type", in: tag) ?? "",
                properties: firstAttribute("properties", in: tag) ?? ""
            )
        }
        return items
    }

    private static func spineIDs(in opf: String) -> [String] {
        tags(named: "itemref", in: opf).compactMap { firstAttribute("idref", in: $0) }
    }

    private static func tags(named name: String, in xml: String) -> [String] {
        var found: [String] = []
        var search = xml.startIndex
        let needle = "<\(name)"
        while let range = xml.range(of: needle, range: search..<xml.endIndex) {
            guard let end = xml.range(of: ">", range: range.lowerBound..<xml.endIndex) else { break }
            found.append(String(xml[range.lowerBound..<end.upperBound]))
            search = end.upperBound
        }
        return found
    }

    static func firstAttribute(_ name: String, in tag: String) -> String? {
        let patterns = ["\(name)=\"", "\(name)='"]
        for pattern in patterns {
            guard let start = tag.range(of: pattern, options: .caseInsensitive) else { continue }
            let quote = pattern.last!
            guard let end = tag.range(of: String(quote), range: start.upperBound..<tag.endIndex) else { continue }
            return String(tag[start.upperBound..<end.lowerBound])
        }
        return nil
    }

    private static func firstTagText(_ name: String, in xml: String) -> String? {
        let pattern = "<(?:[A-Za-z0-9]+:)?\(name)[^>]*>(.*?)</(?:[A-Za-z0-9]+:)?\(name)>"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators, .caseInsensitive]) else {
            return nil
        }
        let range = NSRange(xml.startIndex..<xml.endIndex, in: xml)
        guard let match = regex.firstMatch(in: xml, options: [], range: range), match.numberOfRanges > 1,
              let textRange = Range(match.range(at: 1), in: xml) else { return nil }
        let text = HTMLText.decode(String(xml[textRange])).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    private static func findFile(named name: String, under root: URL) -> URL? {
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { return nil }
        for case let url as URL in enumerator where url.lastPathComponent == name {
            return url
        }
        return nil
    }

    private static func resolve(_ relative: String, relativeTo base: URL, root: URL) -> URL {
        let cleaned = relative.removingPercentEncoding ?? relative
        let pathOnly = cleaned.split(separator: "#", maxSplits: 1).first.map(String.init) ?? cleaned
        var url = base
        for part in pathOnly.split(separator: "/") {
            if part == "." || part.isEmpty { continue }
            if part == ".." {
                url.deleteLastPathComponent()
                continue
            }
            url.appendPathComponent(String(part))
        }
        let rootPath = root.standardizedFileURL.path
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        let standard = url.standardizedFileURL
        if standard.path != rootPath && !standard.path.hasPrefix(prefix) {
            return root
        }
        return standard
    }
}
