import Foundation
import XCTest

final class FixtureAnchor: NSObject {}

enum Fixtures {
    static func url(name: String, ext: String) -> URL {
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle(for: FixtureAnchor.self)
        #endif
        let file = "\(name).\(ext)"
        let candidates = [
            bundle.url(forResource: name, withExtension: ext, subdirectory: "Fixtures"),
            bundle.url(forResource: name, withExtension: ext),
            bundle.resourceURL?.appendingPathComponent("Fixtures").appendingPathComponent(file),
            bundle.resourceURL?.appendingPathComponent(file),
        ]
        for candidate in candidates {
            if let candidate, FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        fatalError("Missing fixture \(file) in \(bundle.bundlePath)")
    }
}

func makeTempDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("abs-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

func checksum(_ data: Data) -> UInt32 {
    var crc: UInt32 = 0xFFFF_FFFF
    for byte in data {
        crc ^= UInt32(byte)
        for _ in 0..<8 {
            let mask: UInt32 = (crc & 1) == 1 ? 0xEDB8_8320 : 0
            crc = (crc >> 1) ^ mask
        }
    }
    return crc ^ 0xFFFF_FFFF
}

enum StoredZip {
    static func archive(entries: [(name: String, data: Data, crc: UInt32?)]) -> Data {
        var locals = Data()
        var centrals = Data()
        for entry in entries {
            let nameData = Data(entry.name.utf8)
            let crc = entry.crc ?? checksum(entry.data)
            let localOffset = UInt32(locals.count)
            var local = Data()
            local.appendLE(UInt32(0x0403_4B50))
            local.appendLE(UInt16(20))
            local.appendLE(UInt16(0))
            local.appendLE(UInt16(0))
            local.appendLE(UInt16(0))
            local.appendLE(UInt16(0))
            local.appendLE(crc)
            local.appendLE(UInt32(entry.data.count))
            local.appendLE(UInt32(entry.data.count))
            local.appendLE(UInt16(nameData.count))
            local.appendLE(UInt16(0))
            local.append(nameData)
            local.append(entry.data)
            locals.append(local)

            var central = Data()
            central.appendLE(UInt32(0x0201_4B50))
            central.appendLE(UInt16(20))
            central.appendLE(UInt16(20))
            central.appendLE(UInt16(0))
            central.appendLE(UInt16(0))
            central.appendLE(UInt16(0))
            central.appendLE(UInt16(0))
            central.appendLE(crc)
            central.appendLE(UInt32(entry.data.count))
            central.appendLE(UInt32(entry.data.count))
            central.appendLE(UInt16(nameData.count))
            central.appendLE(UInt16(0))
            central.appendLE(UInt16(0))
            central.appendLE(UInt16(0))
            central.appendLE(UInt16(0))
            central.appendLE(UInt32(0))
            central.appendLE(localOffset)
            central.append(nameData)
            centrals.append(central)
        }

        var end = Data()
        end.appendLE(UInt32(0x0605_4B50))
        end.appendLE(UInt16(0))
        end.appendLE(UInt16(0))
        end.appendLE(UInt16(entries.count))
        end.appendLE(UInt16(entries.count))
        end.appendLE(UInt32(centrals.count))
        end.appendLE(UInt32(locals.count))
        end.appendLE(UInt16(0))

        var result = Data()
        result.append(locals)
        result.append(centrals)
        result.append(end)
        return result
    }
}

private extension Data {
    mutating func appendLE(_ value: UInt16) {
        append(UInt8(value & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
    }

    mutating func appendLE(_ value: UInt32) {
        append(UInt8(value & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
        append(UInt8((value >> 16) & 0xFF))
        append(UInt8((value >> 24) & 0xFF))
    }
}

func writeTextPackage(
    root: URL,
    title: String = "Sample",
    author: String? = "Author",
    version: Int? = 1,
    extraManifest: String = "",
    chapters: [(index: Int?, title: String, audio: String, timing: String, json: String, writeAudio: Bool)]
) throws {
    let fileManager = FileManager.default
    try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
    let chapterJSON = chapters.map { chapter in
        let indexField = chapter.index.map { "\"index\": \($0)," } ?? ""
        return """
        { \(indexField) "title": \(jsonString(chapter.title)), "audio": \(jsonString(chapter.audio)), "timing": \(jsonString(chapter.timing)) }
        """
    }.joined(separator: ",")
    let authorField = author.map { "\"author\": \(jsonString($0))," } ?? ""
    let versionField = version.map { "\"version\": \($0)," } ?? ""
    let manifest = """
    {
      "format": "audiobook-studio-package",
      \(versionField)
      "title": \(jsonString(title)),
      \(authorField)
      "future_field": "ignored",
      \(extraManifest)
      "chapters": [\(chapterJSON)]
    }
    """
    try manifest.data(using: .utf8)?.write(to: root.appendingPathComponent("package.json"))
    for chapter in chapters {
        let timingURL = root.appendingRelativePath(chapter.timing)
        try fileManager.createDirectory(at: timingURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try chapter.json.data(using: .utf8)?.write(to: timingURL)
        if chapter.writeAudio {
            let audioURL = root.appendingRelativePath(chapter.audio)
            try fileManager.createDirectory(at: audioURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([0x49, 0x44, 0x33]).write(to: audioURL)
        }
    }
}

extension URL {
    func appendingRelativePath(_ relative: String) -> URL {
        var url = self
        for part in relative.split(separator: "/") where !part.isEmpty && part != "." {
            url.appendPathComponent(String(part))
        }
        return url
    }
}

func jsonString(_ value: String) -> String {
    let escaped = value
        .replacingOccurrences(of: "\\", with: "\\\\")
        .replacingOccurrences(of: "\"", with: "\\\"")
    return "\"\(escaped)\""
}
