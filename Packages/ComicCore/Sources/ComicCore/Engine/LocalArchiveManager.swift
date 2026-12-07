import Compression
import Foundation
import zlib

// MARK: - Pure-Swift Zero-Dependency CBZ / ZIP Reader & Writer (Apple Compression + zlib CRC-32)

public enum LocalArchiveError: Error, Sendable, LocalizedError {
    case invalidZipFormat
    case unsupportedCompression(UInt16)
    case decompressionFailed
    case checksumMismatch
    case archiveTooLarge
    case noImagesFound

    public var errorDescription: String? {
        switch self {
        case .invalidZipFormat: "The file is not a valid ZIP / CBZ archive."
        case .unsupportedCompression(let method): "Unsupported ZIP compression method (\(method))."
        case .decompressionFailed: "Failed to decompress entry inside archive."
        case .checksumMismatch: "Archive entry failed CRC-32 or size integrity check."
        case .archiveTooLarge: "Archive exceeds safe memory, quota, or ZIP32 size limits."
        case .noImagesFound: "No supported comic image pages were found inside the archive."
        }
    }
}

public enum LocalArchiveManager {
    public static let defaultMaxEntryBytes: Int = 64 * 1024 * 1024
    public static let defaultMaxTotalExpandedBytes: Int64 = 1024 * 1024 * 1024
    public static let maxEntryCount: Int = 5_000

    private static let supportedImageExtensions: Set<String> = [
        "jpg", "jpeg", "png", "webp", "gif", "bmp", "heic", "avif"
    ]

    private struct CentralEntry {
        let filename: String
        let method: UInt16
        let expectedCRC32: UInt32
        let compressedSize: Int
        let uncompressedSize: Int
        let localHeaderOffset: Int
    }

    /// Extracts all image entries from an in-memory `.zip` / `.cbz` archive (supports Stored=0 & Deflate=8)
    /// with strict entry/total size limits, CRC-32 verification, and natural filename sorting.
    public static func extractImageEntries(
        from zipData: Data,
        maxTotalBytes: Int64 = defaultMaxTotalExpandedBytes,
        validateImages: Bool = false
    ) throws -> [(filename: String, data: Data)] {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("extract-\(UUID().uuidString).zip")
        try zipData.write(to: tempURL, options: [.atomic])
        defer { try? FileManager.default.removeItem(at: tempURL) }

        var results: [(filename: String, data: Data)] = []
        _ = try streamImageEntries(
            fromFileAt: tempURL,
            maxTotalBytes: maxTotalBytes,
            validateImages: validateImages
        ) { filename, data in
            results.append((filename: filename, data: data))
        }
        return results
    }

    /// Streams image entries one-by-one from a ZIP/CBZ file on disk without loading the full archive or all pages into memory.
    /// Validates entry bounds, total expanded size against `maxTotalBytes`, size match, and CRC-32 before invoking `onEntry`.
    @discardableResult
    public static func streamImageEntries(
        fromFileAt fileURL: URL,
        maxTotalBytes: Int64 = defaultMaxTotalExpandedBytes,
        validateImages: Bool = true,
        onEntry: (String, Data) throws -> Void
    ) throws -> (pageCount: Int, totalBytes: Int64) {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }

        let fileSize64 = try handle.seekToEnd()
        guard fileSize64 >= 22, fileSize64 <= UInt64(Int.max) else {
            throw LocalArchiveError.invalidZipFormat
        }
        let fileSize = Int(fileSize64)

        // Read tail window (up to 65,557 bytes) to find End of Central Directory (EOCD)
        let tailLen = min(fileSize, 65_557)
        let tailStart = fileSize - tailLen
        try handle.seek(toOffset: UInt64(tailStart))
        let tailData = try handle.read(upToCount: tailLen) ?? Data()
        let tailBytes = [UInt8](tailData)
        guard tailBytes.count >= 22 else { throw LocalArchiveError.invalidZipFormat }

        var eocdRelOffset: Int?
        var idx = tailBytes.count - 22
        while idx >= 0 {
            if tailBytes[idx] == 0x50 && tailBytes[idx + 1] == 0x4b && tailBytes[idx + 2] == 0x05 && tailBytes[idx + 3] == 0x06 {
                eocdRelOffset = idx
                break
            }
            idx -= 1
        }
        guard let eocd = eocdRelOffset else { throw LocalArchiveError.invalidZipFormat }

        let totalEntries = Int(readUInt16LE(tailBytes, eocd + 10))
        let cdSize = Int(readUInt32LE(tailBytes, eocd + 12))
        let cdOffset = Int(readUInt32LE(tailBytes, eocd + 16))
        guard totalEntries <= maxEntryCount else { throw LocalArchiveError.archiveTooLarge }
        guard cdOffset >= 0, cdSize >= 0, cdOffset + cdSize <= fileSize, cdSize <= 32 * 1024 * 1024 else {
            throw LocalArchiveError.invalidZipFormat
        }

        try handle.seek(toOffset: UInt64(cdOffset))
        let cdData = try handle.read(upToCount: cdSize) ?? Data()
        let cdBytes = [UInt8](cdData)

        var cursor = 0
        var entries: [CentralEntry] = []
        var declaredTotalExpanded: Int64 = 0

        for _ in 0..<totalEntries {
            guard cursor + 46 <= cdBytes.count else { break }
            guard cdBytes[cursor] == 0x50 && cdBytes[cursor + 1] == 0x4b
                    && cdBytes[cursor + 2] == 0x01 && cdBytes[cursor + 3] == 0x02 else {
                break
            }

            let method = readUInt16LE(cdBytes, cursor + 10)
            let crc32 = readUInt32LE(cdBytes, cursor + 16)
            let compressedSize = Int(readUInt32LE(cdBytes, cursor + 20))
            let uncompressedSize = Int(readUInt32LE(cdBytes, cursor + 24))
            let nameLen = Int(readUInt16LE(cdBytes, cursor + 28))
            let extraLen = Int(readUInt16LE(cdBytes, cursor + 30))
            let commentLen = Int(readUInt16LE(cdBytes, cursor + 32))
            let localHeaderOffset = Int(readUInt32LE(cdBytes, cursor + 42))

            guard cursor + 46 + nameLen <= cdBytes.count else { break }
            let nameData = Data(cdBytes[(cursor + 46)..<(cursor + 46 + nameLen)])
            let filename = String(data: nameData, encoding: .utf8) ?? ""
            cursor += 46 + nameLen + extraLen + commentLen

            guard !filename.hasSuffix("/"),
                  !filename.contains("__MACOSX"),
                  !(URL(fileURLWithPath: filename).lastPathComponent.hasPrefix("._")) else {
                continue
            }

            let ext = URL(fileURLWithPath: filename).pathExtension.lowercased()
            guard supportedImageExtensions.contains(ext) else { continue }

            guard compressedSize >= 0,
                  uncompressedSize >= 0,
                  compressedSize <= defaultMaxEntryBytes,
                  uncompressedSize <= defaultMaxEntryBytes else {
                throw LocalArchiveError.archiveTooLarge
            }
            declaredTotalExpanded += Int64(max(uncompressedSize, compressedSize))
            if declaredTotalExpanded > maxTotalBytes {
                throw LocalArchiveError.archiveTooLarge
            }

            entries.append(
                CentralEntry(
                    filename: filename,
                    method: method,
                    expectedCRC32: crc32,
                    compressedSize: compressedSize,
                    uncompressedSize: uncompressedSize,
                    localHeaderOffset: localHeaderOffset
                )
            )
        }

        guard !entries.isEmpty else { throw LocalArchiveError.noImagesFound }
        entries.sort { $0.filename.localizedStandardCompare($1.filename) == .orderedAscending }

        var emittedPages = 0
        var actualTotalBytes: Int64 = 0

        for entry in entries {
            guard entry.localHeaderOffset >= 0, entry.localHeaderOffset + 30 <= fileSize else {
                throw LocalArchiveError.invalidZipFormat
            }
            try handle.seek(toOffset: UInt64(entry.localHeaderOffset))
            guard let localHeaderData = try handle.read(upToCount: 30), localHeaderData.count == 30 else {
                throw LocalArchiveError.invalidZipFormat
            }
            let lhBytes = [UInt8](localHeaderData)
            guard lhBytes[0] == 0x50 && lhBytes[1] == 0x4b && lhBytes[2] == 0x03 && lhBytes[3] == 0x04 else {
                throw LocalArchiveError.invalidZipFormat
            }
            let localNameLen = Int(readUInt16LE(lhBytes, 26))
            let localExtraLen = Int(readUInt16LE(lhBytes, 28))
            let payloadStart = entry.localHeaderOffset + 30 + localNameLen + localExtraLen
            let payloadEnd = payloadStart + entry.compressedSize
            guard payloadStart >= 0, payloadEnd <= fileSize else {
                throw LocalArchiveError.invalidZipFormat
            }

            try handle.seek(toOffset: UInt64(payloadStart))
            let compressedSlice = try handle.read(upToCount: entry.compressedSize) ?? Data()
            guard compressedSlice.count == entry.compressedSize else {
                throw LocalArchiveError.invalidZipFormat
            }

            let fileData: Data
            switch entry.method {
            case 0:
                fileData = compressedSlice
            case 8:
                let cap = min(defaultMaxEntryBytes, max(entry.uncompressedSize, entry.compressedSize * 4))
                fileData = try inflateRawDeflate(compressedSlice, expectedSize: entry.uncompressedSize, maxOutputBytes: cap)
            default:
                throw LocalArchiveError.unsupportedCompression(entry.method)
            }

            guard !fileData.isEmpty else { continue }
            if entry.uncompressedSize > 0 && fileData.count != entry.uncompressedSize {
                throw LocalArchiveError.checksumMismatch
            }
            if entry.expectedCRC32 != 0 && computeCRC32(fileData) != entry.expectedCRC32 {
                throw LocalArchiveError.checksumMismatch
            }
            if validateImages && !EHLiveService.isValidRasterImageData(fileData) {
                throw LocalArchiveError.decompressionFailed
            }

            actualTotalBytes += Int64(fileData.count)
            if actualTotalBytes > maxTotalBytes {
                throw LocalArchiveError.archiveTooLarge
            }

            try onEntry(entry.filename, fileData)
            emittedPages += 1
        }

        guard emittedPages > 0 else { throw LocalArchiveError.noImagesFound }
        return (emittedPages, actualTotalBytes)
    }

    /// Creates a standard Store-mode `.cbz` archive in memory (for small archives & tests).
    public static func createCBZArchive(pages: [(filename: String, data: Data)]) -> Data {
        var output = Data()
        var centralDirectory = Data()
        var entryCount: UInt16 = 0

        for page in pages {
            guard entryCount < UInt16.max else { break }
            let nameBytes = Data(page.filename.utf8)
            guard nameBytes.count <= Int(UInt16.max),
                  output.count <= Int(UInt32.max),
                  page.data.count <= Int(UInt32.max) else { break }
            let localOffset = UInt32(output.count)
            let crc = computeCRC32(page.data)
            let size = UInt32(page.data.count)

            appendUInt32LE(&output, 0x04034b50)
            appendUInt16LE(&output, 20)
            appendUInt16LE(&output, 0x0800)
            appendUInt16LE(&output, 0)
            appendUInt16LE(&output, 0)
            appendUInt16LE(&output, 0)
            appendUInt32LE(&output, crc)
            appendUInt32LE(&output, size)
            appendUInt32LE(&output, size)
            appendUInt16LE(&output, UInt16(nameBytes.count))
            appendUInt16LE(&output, 0)
            output.append(nameBytes)
            output.append(page.data)

            appendUInt32LE(&centralDirectory, 0x02014b50)
            appendUInt16LE(&centralDirectory, 20)
            appendUInt16LE(&centralDirectory, 20)
            appendUInt16LE(&centralDirectory, 0x0800)
            appendUInt16LE(&centralDirectory, 0)
            appendUInt16LE(&centralDirectory, 0)
            appendUInt16LE(&centralDirectory, 0)
            appendUInt32LE(&centralDirectory, crc)
            appendUInt32LE(&centralDirectory, size)
            appendUInt32LE(&centralDirectory, size)
            appendUInt16LE(&centralDirectory, UInt16(nameBytes.count))
            appendUInt16LE(&centralDirectory, 0)
            appendUInt16LE(&centralDirectory, 0)
            appendUInt16LE(&centralDirectory, 0)
            appendUInt16LE(&centralDirectory, 0)
            appendUInt32LE(&centralDirectory, 0)
            appendUInt32LE(&centralDirectory, localOffset)
            centralDirectory.append(nameBytes)

            entryCount += 1
        }

        let cdOffset = UInt32(min(output.count, Int(UInt32.max)))
        let cdSize = UInt32(min(centralDirectory.count, Int(UInt32.max)))
        output.append(centralDirectory)

        appendUInt32LE(&output, 0x06054b50)
        appendUInt16LE(&output, 0)
        appendUInt16LE(&output, 0)
        appendUInt16LE(&output, entryCount)
        appendUInt16LE(&output, entryCount)
        appendUInt32LE(&output, cdSize)
        appendUInt32LE(&output, cdOffset)
        appendUInt16LE(&output, 0)

        return output
    }

    /// Streams a Store-mode `.cbz` archive directly to `destinationURL` with explicit ZIP32 bounds checks.
    public static func writeCBZArchive(
        fromFiles files: [(filename: String, fileURL: URL)],
        to destinationURL: URL
    ) throws {
        guard !files.isEmpty else { throw LocalArchiveError.noImagesFound }
        guard files.count <= Int(UInt16.max) else { throw LocalArchiveError.archiveTooLarge }

        let tempURL = destinationURL.deletingLastPathComponent()
            .appendingPathComponent(".\(UUID().uuidString).cbz.tmp")
        FileManager.default.createFile(atPath: tempURL.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let outHandle = try FileHandle(forWritingTo: tempURL)
        defer { try? outHandle.close() }

        var centralDirectory = Data()
        var currentOffset: UInt64 = 0
        var entryCount: UInt16 = 0

        for entry in files {
            if Task.isCancelled {
                throw CancellationError()
            }
            let data = try Data(contentsOf: entry.fileURL, options: [.mappedIfSafe])
            guard !data.isEmpty else { continue }
            let nameBytes = Data(entry.filename.utf8)
            guard nameBytes.count <= Int(UInt16.max),
                  data.count <= Int(UInt32.max),
                  currentOffset <= UInt64(UInt32.max) else {
                throw LocalArchiveError.archiveTooLarge
            }

            let localOffset = UInt32(currentOffset)
            let crc = computeCRC32(data)
            let size = UInt32(data.count)

            var header = Data()
            appendUInt32LE(&header, 0x04034b50)
            appendUInt16LE(&header, 20)
            appendUInt16LE(&header, 0x0800)
            appendUInt16LE(&header, 0)
            appendUInt16LE(&header, 0)
            appendUInt16LE(&header, 0)
            appendUInt32LE(&header, crc)
            appendUInt32LE(&header, size)
            appendUInt32LE(&header, size)
            appendUInt16LE(&header, UInt16(nameBytes.count))
            appendUInt16LE(&header, 0)
            header.append(nameBytes)

            try outHandle.write(contentsOf: header)
            try outHandle.write(contentsOf: data)
            currentOffset += UInt64(header.count + data.count)

            appendUInt32LE(&centralDirectory, 0x02014b50)
            appendUInt16LE(&centralDirectory, 20)
            appendUInt16LE(&centralDirectory, 20)
            appendUInt16LE(&centralDirectory, 0x0800)
            appendUInt16LE(&centralDirectory, 0)
            appendUInt16LE(&centralDirectory, 0)
            appendUInt16LE(&centralDirectory, 0)
            appendUInt32LE(&centralDirectory, crc)
            appendUInt32LE(&centralDirectory, size)
            appendUInt32LE(&centralDirectory, size)
            appendUInt16LE(&centralDirectory, UInt16(nameBytes.count))
            appendUInt16LE(&centralDirectory, 0)
            appendUInt16LE(&centralDirectory, 0)
            appendUInt16LE(&centralDirectory, 0)
            appendUInt16LE(&centralDirectory, 0)
            appendUInt32LE(&centralDirectory, 0)
            appendUInt32LE(&centralDirectory, localOffset)
            centralDirectory.append(nameBytes)

            entryCount += 1
        }

        guard entryCount > 0 else { throw LocalArchiveError.noImagesFound }
        guard currentOffset <= UInt64(UInt32.max),
              centralDirectory.count <= Int(UInt32.max) else {
            throw LocalArchiveError.archiveTooLarge
        }

        try outHandle.write(contentsOf: centralDirectory)
        var eocd = Data()
        appendUInt32LE(&eocd, 0x06054b50)
        appendUInt16LE(&eocd, 0)
        appendUInt16LE(&eocd, 0)
        appendUInt16LE(&eocd, entryCount)
        appendUInt16LE(&eocd, entryCount)
        appendUInt32LE(&eocd, UInt32(centralDirectory.count))
        appendUInt32LE(&eocd, UInt32(currentOffset))
        appendUInt16LE(&eocd, 0)
        try outHandle.write(contentsOf: eocd)
        try outHandle.close()

        let fm = FileManager.default
        if fm.fileExists(atPath: destinationURL.path) {
            try fm.removeItem(at: destinationURL)
        }
        try fm.moveItem(at: tempURL, to: destinationURL)
    }

    // MARK: - Low-Level Helpers

    private static func inflateRawDeflate(_ compressed: Data, expectedSize: Int, maxOutputBytes: Int) throws -> Data {
        let cap = min(max(expectedSize + 64, 65_536), maxOutputBytes)
        var output = Data(count: cap)
        let decodedCount: Int = compressed.withUnsafeBytes { srcRaw in
            guard let srcPtr = srcRaw.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return output.withUnsafeMutableBytes { dstRaw in
                guard let dstPtr = dstRaw.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(
                    dstPtr,
                    cap,
                    srcPtr,
                    compressed.count,
                    nil,
                    COMPRESSION_ZLIB
                )
            }
        }
        guard decodedCount > 0, decodedCount <= maxOutputBytes else {
            throw LocalArchiveError.decompressionFailed
        }
        output.count = decodedCount
        return output
    }

    private static func computeCRC32(_ data: Data) -> UInt32 {
        data.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: Bytef.self).baseAddress else { return 0 }
            return UInt32(zlib.crc32(0, base, uInt(data.count)))
        }
    }

    private static func readUInt16LE(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
        UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    private static func readUInt32LE(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }

    private static func appendUInt16LE(_ data: inout Data, _ value: UInt16) {
        var v = value.littleEndian
        withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
    }

    private static func appendUInt32LE(_ data: inout Data, _ value: UInt32) {
        var v = value.littleEndian
        withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
    }
}
