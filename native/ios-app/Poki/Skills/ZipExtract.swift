import Compression
import Foundation

enum ZipExtractError: LocalizedError, Equatable {
    case invalidArchive
    case corrupted
    case unsupported(String)
    case tooLarge
    case traversal(String)

    var errorDescription: String? {
        switch self {
        case .invalidArchive: return "Not a valid ZIP archive."
        case .corrupted: return "The ZIP archive is damaged or truncated."
        case .unsupported(let what): return "Unsupported ZIP feature: \(what)."
        case .tooLarge: return "The archive is too large to unpack."
        case .traversal(let name): return "The archive contains an unsafe path: \(name)."
        }
    }
}

/// A small ZIP reader for installing skill and plugin packages on device. It supports stored and
/// deflate entries (the two methods every zip tool writes), refuses encrypted entries, ZIP64,
/// absolute paths and ".." traversal, and caps the number of entries and total unpacked bytes.
enum ZipExtract {
    static let maxEntries = 1000
    static let maxTotalBytes = 40 * 1024 * 1024

    static func extract(data: Data, to destination: URL) throws -> [URL] {
        let bytes = [UInt8](data)
        guard bytes.count >= 22 else { throw ZipExtractError.invalidArchive }
        let minimum = max(0, bytes.count - 22 - 65535)
        var eocd = -1
        var probe = bytes.count - 22
        while probe >= minimum {
            if u32(bytes, probe) == 0x06054b50 { eocd = probe; break }
            probe -= 1
        }
        guard eocd >= 0 else { throw ZipExtractError.invalidArchive }
        let entryCount = Int(u16(bytes, eocd + 10))
        var offset = Int(u32(bytes, eocd + 16))
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
        let base = destination.standardizedFileURL.path
        var written: [URL] = []
        var total = 0

        for _ in 0..<entryCount {
            guard offset + 46 <= bytes.count, u32(bytes, offset) == 0x02014b50 else { throw ZipExtractError.corrupted }
            let flags = u16(bytes, offset + 8)
            let method = u16(bytes, offset + 10)
            let compressedSize = Int(u32(bytes, offset + 20))
            let uncompressedSize = Int(u32(bytes, offset + 24))
            let nameLength = Int(u16(bytes, offset + 28))
            let extraLength = Int(u16(bytes, offset + 30))
            let commentLength = Int(u16(bytes, offset + 32))
            let localOffset = Int(u32(bytes, offset + 42))
            guard offset + 46 + nameLength + extraLength + commentLength <= bytes.count else { throw ZipExtractError.corrupted }
            let nameData = Data(bytes[(offset + 46)..<(offset + 46 + nameLength)])
            let name = String(decoding: nameData, as: UTF8.self)
            offset += 46 + nameLength + extraLength + commentLength
            if flags & 0x1 != 0 { throw ZipExtractError.unsupported("encrypted entries") }
            if compressedSize == 0xFFFF_FFFF || uncompressedSize == 0xFFFF_FFFF || localOffset == 0xFFFF_FFFF {
                throw ZipExtractError.unsupported("ZIP64 archives")
            }
            let normalized = name.replacingOccurrences(of: "\\", with: "/")
            if normalized.hasPrefix("/") || normalized.hasPrefix("~") || normalized.split(separator: "/").contains("..") {
                throw ZipExtractError.traversal(name)
            }
            if normalized.isEmpty || normalized == "." { continue }
            guard localOffset + 30 <= bytes.count, u32(bytes, localOffset) == 0x04034b50 else { throw ZipExtractError.corrupted }
            let localNameLength = Int(u16(bytes, localOffset + 26))
            let localExtraLength = Int(u16(bytes, localOffset + 28))
            let dataStart = localOffset + 30 + localNameLength + localExtraLength
            guard dataStart + compressedSize <= bytes.count else { throw ZipExtractError.corrupted }
            total += uncompressedSize
            if written.count >= maxEntries || total > maxTotalBytes { throw ZipExtractError.tooLarge }
            let target = destination.appendingPathComponent(normalized).standardizedFileURL
            guard target.path == base || target.path.hasPrefix(base + "/") else { throw ZipExtractError.traversal(name) }
            if normalized.hasSuffix("/") {
                try fileManager.createDirectory(at: target, withIntermediateDirectories: true)
                continue
            }
            try fileManager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            let payload = Data(bytes[dataStart..<(dataStart + compressedSize)])
            let output: Data
            if method == 0 {
                output = payload
            } else if method == 8 {
                output = try inflate(payload, expected: uncompressedSize)
            } else {
                throw ZipExtractError.unsupported("compression method \(method)")
            }
            try output.write(to: target, options: .atomic)
            written.append(target)
        }
        return written
    }

    private static func inflate(_ data: Data, expected: Int) throws -> Data {
        if expected == 0 { return Data() }
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: expected)
        defer { buffer.deallocate() }
        let decoded: Int = data.withUnsafeBytes { raw -> Int in
            guard let source = raw.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return compression_decode_buffer(buffer, expected, source, data.count, nil, COMPRESSION_ZLIB)
        }
        guard decoded > 0 else { throw ZipExtractError.corrupted }
        return Data(bytes: buffer, count: decoded)
    }

    private static func u16(_ bytes: [UInt8], _ at: Int) -> UInt16 {
        guard at >= 0, at + 2 <= bytes.count else { return 0 }
        return UInt16(bytes[at]) | (UInt16(bytes[at + 1]) << 8)
    }

    private static func u32(_ bytes: [UInt8], _ at: Int) -> UInt32 {
        guard at >= 0, at + 4 <= bytes.count else { return 0 }
        return UInt32(bytes[at]) | (UInt32(bytes[at + 1]) << 8) | (UInt32(bytes[at + 2]) << 16) | (UInt32(bytes[at + 3]) << 24)
    }
}
