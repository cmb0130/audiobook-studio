import Foundation
import ZipC

public enum ZipArchive {
    /// Extracts a standard (non-ZIP64) archive. Supports store and deflate.
    /// Rejects encrypted entries, symlinks, and paths that escape `destination`.
    public static func extract(from zipURL: URL, to destination: URL) throws {
        let data: Data
        do {
            data = try Data(contentsOf: zipURL)
        } catch {
            throw PackageError.unzipFailed("Couldn't read \(zipURL.lastPathComponent).")
        }
        guard data.count >= 22 else {
            throw PackageError.unzipFailed("\(zipURL.lastPathComponent) is not a zip archive.")
        }

        let fileManager = FileManager.default
        try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
        let root = destination.standardizedFileURL

        let eocd = try locateEndOfCentralDirectory(in: data)
        if eocd.diskNumber != 0 || eocd.cdDisk != 0 {
            throw PackageError.unzipFailed("Split zip archives aren't supported.")
        }
        if eocd.entryCount == 0xFFFF || eocd.cdOffset == 0xFFFF_FFFF || eocd.cdSize == 0xFFFF_FFFF {
            throw PackageError.unzipFailed("ZIP64 archives aren't supported. Export the book as a standard zip.")
        }

        var cursor = Int(eocd.cdOffset)
        let centralEnd = cursor + Int(eocd.cdSize)
        guard centralEnd <= data.count else {
            throw PackageError.unzipFailed("The zip central directory is truncated.")
        }

        for _ in 0..<Int(eocd.entryCount) {
            let entry = try readCentralEntry(data: data, offset: &cursor)
            try extractEntry(entry, from: data, to: root, fileManager: fileManager)
        }
    }

    public static func isZipFile(at url: URL) -> Bool {
        if url.pathExtension.lowercased() == "zip" {
            return true
        }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let magic = try? handle.read(upToCount: 4), magic.count >= 2 else { return false }
        return magic[0] == 0x50 && magic[1] == 0x4B
    }
}

private struct EndOfCentralDirectory {
    var diskNumber: UInt16
    var cdDisk: UInt16
    var entryCount: UInt16
    var cdSize: UInt32
    var cdOffset: UInt32
}

private struct CentralEntry {
    var flags: UInt16
    var method: UInt16
    var crc: UInt32
    var compressedSize: UInt32
    var uncompressedSize: UInt32
    var localHeaderOffset: UInt32
    var externalAttributes: UInt32
    var name: String
}

private func locateEndOfCentralDirectory(in data: Data) throws -> EndOfCentralDirectory {
    let minimum = 22
    let maxScan = min(data.count, 65_557)
    var index = data.count - minimum
    let lower = data.count - maxScan
    var found: Int?
    while index >= lower {
        if data[index] == 0x50 && data[index + 1] == 0x4B && data[index + 2] == 0x05 && data[index + 3] == 0x06 {
            found = index
            break
        }
        if index == 0 { break }
        index -= 1
    }
    guard let eocd = found else {
        throw PackageError.unzipFailed("The file is not a zip archive.")
    }
    return EndOfCentralDirectory(
        diskNumber: readU16(data, eocd + 4),
        cdDisk: readU16(data, eocd + 6),
        entryCount: readU16(data, eocd + 10),
        cdSize: readU32(data, eocd + 12),
        cdOffset: readU32(data, eocd + 16)
    )
}

private func readCentralEntry(data: Data, offset: inout Int) throws -> CentralEntry {
    guard offset + 46 <= data.count else {
        throw PackageError.unzipFailed("The zip central directory is truncated.")
    }
    let signature = readU32(data, offset)
    guard signature == 0x0201_4B50 else {
        throw PackageError.unzipFailed("The zip central directory is damaged.")
    }
    let flags = readU16(data, offset + 8)
    let method = readU16(data, offset + 10)
    let crc = readU32(data, offset + 16)
    let compressedSize = readU32(data, offset + 20)
    let uncompressedSize = readU32(data, offset + 24)
    let nameLength = Int(readU16(data, offset + 28))
    let extraLength = Int(readU16(data, offset + 30))
    let commentLength = Int(readU16(data, offset + 32))
    let externalAttributes = readU32(data, offset + 38)
    let localHeaderOffset = readU32(data, offset + 42)
    let nameStart = offset + 46
    let next = nameStart + nameLength + extraLength + commentLength
    guard next <= data.count else {
        throw PackageError.unzipFailed("The zip central directory is truncated.")
    }
    let nameData = data.subdata(in: nameStart..<(nameStart + nameLength))
    offset = next
    return CentralEntry(
        flags: flags,
        method: method,
        crc: crc,
        compressedSize: compressedSize,
        uncompressedSize: uncompressedSize,
        localHeaderOffset: localHeaderOffset,
        externalAttributes: externalAttributes,
        name: decodeZipName(nameData)
    )
}

private func extractEntry(_ entry: CentralEntry, from data: Data, to root: URL, fileManager: FileManager) throws {
    if entry.flags & 0x1 != 0 {
        throw PackageError.unzipFailed("Encrypted zip entries aren't supported (\(entry.name)).")
    }
    if entry.uncompressedSize > 1_000_000_000 {
        throw PackageError.unzipFailed("\(entry.name) is too large to import.")
    }
    let unixMode = (entry.externalAttributes >> 16) & 0xFFFF
    let fileType = unixMode & 0o170000
    if fileType == 0o120000 {
        throw PackageError.unzipFailed("Symlinks inside a package aren't supported (\(entry.name)).")
    }

    let local = Int(entry.localHeaderOffset)
    guard local + 30 <= data.count else {
        throw PackageError.unzipFailed("A zip entry header is truncated (\(entry.name)).")
    }
    let signature = readU32(data, local)
    guard signature == 0x0403_4B50 else {
        throw PackageError.unzipFailed("A zip entry header is damaged (\(entry.name)).")
    }
    let nameLength = Int(readU16(data, local + 26))
    let extraLength = Int(readU16(data, local + 28))
    let dataStart = local + 30 + nameLength + extraLength
    let dataEnd = dataStart + Int(entry.compressedSize)
    guard dataStart >= 0, dataEnd <= data.count else {
        throw PackageError.unzipFailed("A zip entry is truncated (\(entry.name)).")
    }

    let destination = try safeDestination(for: entry.name, under: root)
    if entry.name.hasSuffix("/") || fileType == 0o040000 {
        try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
        return
    }
    try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)

    let payload: Data
    switch entry.method {
    case 0:
        guard entry.compressedSize == entry.uncompressedSize else {
            throw PackageError.unzipFailed("Stored zip entry has a mismatched size (\(entry.name)).")
        }
        payload = data.subdata(in: dataStart..<dataEnd)
    case 8:
        if entry.uncompressedSize == 0 {
            payload = Data()
        } else {
            let compressed = data.subdata(in: dataStart..<dataEnd)
            payload = try inflate(compressed, expectedSize: Int(entry.uncompressedSize), name: entry.name)
        }
    default:
        throw PackageError.unsupportedCompression(Int(entry.method), entry.name)
    }

    let checksum = payload.withUnsafeBytes { buffer -> UInt32 in
        guard let base = buffer.bindMemory(to: UInt8.self).baseAddress else {
            return abs_crc32(0, nil, 0)
        }
        return abs_crc32(0, base, buffer.count)
    }
    guard checksum == entry.crc else {
        throw PackageError.unzipFailed("Checksum mismatch for \(entry.name). The zip may be damaged.")
    }
    try payload.write(to: destination, options: .atomic)
}

private func inflate(_ compressed: Data, expectedSize: Int, name: String) throws -> Data {
        var output = Data(count: expectedSize)
        var produced = 0
        let status: Int32 = output.withUnsafeMutableBytes { destination in
        compressed.withUnsafeBytes { source in
            let sourceBase = source.bindMemory(to: UInt8.self).baseAddress
            let destinationBase = destination.bindMemory(to: UInt8.self).baseAddress
            return abs_zip_inflate_raw(sourceBase, compressed.count, destinationBase, expectedSize, &produced)
        }
    }
    guard status == 0 else {
        throw PackageError.unzipFailed("Couldn't decompress \(name).")
    }
    guard produced == expectedSize else {
        throw PackageError.unzipFailed("Decompressed size of \(name) didn't match the zip header.")
    }
    return output
}

private func safeDestination(for name: String, under root: URL) throws -> URL {
    let normalized = name.replacingOccurrences(of: "\\", with: "/")
    if normalized.isEmpty || normalized.hasPrefix("/") || normalized.contains("\0") {
        throw PackageError.unsafePath(name)
    }
    var url = root
    let parts = normalized.split(separator: "/", omittingEmptySubsequences: false)
    if parts.isEmpty {
        throw PackageError.unsafePath(name)
    }
    for part in parts {
        if part.isEmpty { continue }
        if part == "." { continue }
        if part == ".." {
            throw PackageError.unsafePath(name)
        }
        url.appendPathComponent(String(part))
    }
    let standardized = url.standardizedFileURL
    let rootPath = root.standardizedFileURL.path
    let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
    let path = standardized.path
    guard path == rootPath || path.hasPrefix(prefix) else {
        throw PackageError.unsafePath(name)
    }
    return standardized
}

private func decodeZipName(_ data: Data) -> String {
    if let utf8 = String(data: data, encoding: .utf8) {
        return utf8
    }
    return String(data: data, encoding: .isoLatin1) ?? "unnamed"
}

private func readU16(_ data: Data, _ offset: Int) -> UInt16 {
    UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
}

private func readU32(_ data: Data, _ offset: Int) -> UInt32 {
    UInt32(data[offset])
        | (UInt32(data[offset + 1]) << 8)
        | (UInt32(data[offset + 2]) << 16)
        | (UInt32(data[offset + 3]) << 24)
}
