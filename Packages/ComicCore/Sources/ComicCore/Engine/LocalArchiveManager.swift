import Compression
import Foundation
import zlib

// MARK: - Pure-Swift Zero-Dependency CBZ / ZIP Reader & Writer (Apple Compression + zlib CRC-32)

public enum LocalArchiveError: Error, Sendable, LocalizedError {
    case invalidZipFormat
    case unsupportedCompression(UInt16)
    case decompressionFailed
    case noImagesFound

    public var errorDescription: String? {
        switch self {
        case .invalidZipFormat: "The file is not a valid ZIP / CBZ archive."
        case .unsupportedCompression(let method): "Unsupported ZIP compression method (\(method))."
        case .decompressionFailed: "Failed to decompress entry inside archive."
        case .noImagesFound: "No supported comic image pages were found inside the archive."
        }
    }
}

public enum LocalArchiveManager {
    private static let supportedImageExtensions: Set<String> = [
        "jpg", "jpeg", "png", "webp", "gif", "bmp", "heic", "avif"
    ]

    /// Extracts all image entries from a standard `.zip` / `.cbz` archive (supports Stored=0 & Deflate=8)
    /// sorted naturally by filename (`1.jpg`, `2.jpg`, ..., `10.jpg`).
    public static func extractImageEntries(from zipData: Data) throws -> [(filename: String, data: Data)] {
        let bytes = [UInt8](zipData)
        guard bytes.count >= 22 else { throw LocalArchiveError.invalidZipFormat }

        // Locate End of Central Directory (EOCD) signature 0x06054b50 from end
        let searchStart = max(0, bytes.count - 65_557)
        var eocdOffset: Int?
        var idx = bytes.count - 22
        while idx >= searchStart {
            if bytes[idx] == 0x50 && bytes[idx + 1] == 0x4b && bytes[idx + 2] == 0x05 && bytes[idx + 3] == 0x06 {
                eocdOffset = idx
                break
            }
            idx -= 1
        }
        guard let eocd = eocdOffset else { throw LocalArchiveError.invalidZipFormat }

        let totalEntries = Int(readUInt16LE(bytes, eocd + 10))
        let cdOffset = Int(readUInt32LE(bytes, eocd + 16))
        guard cdOffset >= 0 && cdOffset < bytes.count else { throw LocalArchiveError.invalidZipFormat }

        var cursor = cdOffset
        var images: [(filename: String, data: Data)] = []

        for _ in 0..<totalEntries {
            guard cursor + 46 <= bytes.count else { break }
            guard bytes[cursor] == 0x50 && bytes[cursor + 1] == 0x4b
                    && bytes[cursor + 2] == 0x01 && bytes[cursor + 3] == 0x02 else {
                break
            }

            let method = readUInt16LE(bytes, cursor + 10)
            let compressedSize = Int(readUInt32LE(bytes, cursor + 20))
            let uncompressedSize = Int(readUInt32LE(bytes, cursor + 24))
            let nameLen = Int(readUInt16LE(bytes, cursor + 28))
            let extraLen = Int(readUInt16LE(bytes, cursor + 30))
            let commentLen = Int(readUInt16LE(bytes, cursor + 32))
            let localHeaderOffset = Int(readUInt32LE(bytes, cursor + 42))

            guard cursor + 46 + nameLen <= bytes.count else { break }
            let nameData = Data(bytes[(cursor + 46)..<(cursor + 46 + nameLen)])
            let filename = String(data: nameData, encoding: .utf8) ?? ""

            cursor += 46 + nameLen + extraLen + commentLen

            // Skip directories and macOS resource forks
            guard !filename.hasSuffix("/"),
                  !filename.contains("__MACOSX"),
                  !(URL(fileURLWithPath: filename).lastPathComponent.hasPrefix("._")) else {
                continue
            }

            let ext = URL(fileURLWithPath: filename).pathExtension.lowercased()
            guard supportedImageExtensions.contains(ext) else { continue }

            // Read Local File Header to find exact payload offset
            guard localHeaderOffset + 30 <= bytes.count,
                  bytes[localHeaderOffset] == 0x50 && bytes[localHeaderOffset + 1] == 0x4b
                    && bytes[localHeaderOffset + 2] == 0x03 && bytes[localHeaderOffset + 3] == 0x04 else {
                continue
            }
            let localNameLen = Int(readUInt16LE(bytes, localHeaderOffset + 26))
            let localExtraLen = Int(readUInt16LE(bytes, localHeaderOffset + 28))
            let payloadStart = localHeaderOffset + 30 + localNameLen + localExtraLen
            let payloadEnd = payloadStart + compressedSize
            guard payloadStart >= 0 && payloadEnd <= bytes.count else { continue }

            let compressedSlice = Data(bytes[payloadStart..<payloadEnd])
            let fileData: Data
            switch method {
            case 0:
                fileData = compressedSlice
            case 8:
                fileData = try inflateRawDeflate(compressedSlice, expectedSize: max(uncompressedSize, compressedSize * 4))
            default:
                throw LocalArchiveError.unsupportedCompression(method)
            }
            if !fileData.isEmpty {
                images.append((filename: filename, data: fileData))
            }
        }

        guard !images.isEmpty else { throw LocalArchiveError.noImagesFound }
        images.sort { $0.filename.localizedStandardCompare($1.filename) == .orderedAscending }
        return images
    }

    /// Creates a standard Store-mode `.cbz` archive (images are already compressed JPEG/PNG/WebP).
    public static func createCBZArchive(pages: [(filename: String, data: Data)]) -> Data {
        var output = Data()
        var centralDirectory = Data()
        var entryCount: UInt16 = 0

        for page in pages {
            let nameBytes = Data(page.filename.utf8)
            let localOffset = UInt32(output.count)
            let crc = computeCRC32(page.data)
            let size = UInt32(page.data.count)

            // Local file header (30 bytes + name)
            appendUInt32LE(&output, 0x04034b50)
            appendUInt16LE(&output, 20) // version needed
            appendUInt16LE(&output, 0x0800) // UTF-8 filename flag
            appendUInt16LE(&output, 0) // method: store
            appendUInt16LE(&output, 0) // mod time
            appendUInt16LE(&output, 0) // mod date
            appendUInt32LE(&output, crc)
            appendUInt32LE(&output, size)
            appendUInt32LE(&output, size)
            appendUInt16LE(&output, UInt16(nameBytes.count))
            appendUInt16LE(&output, 0) // extra len
            output.append(nameBytes)
            output.append(page.data)

            // Central directory record (46 bytes + name)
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

            entryCount &+= 1
        }

        let cdOffset = UInt32(output.count)
        let cdSize = UInt32(centralDirectory.count)
        output.append(centralDirectory)

        // End of Central Directory (22 bytes)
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

    // MARK: - Low-Level Helpers

    private static func inflateRawDeflate(_ compressed: Data, expectedSize: Int) throws -> Data {
        let bufferCapacity = max(expectedSize + 64, 65_536)
        var output = Data(count: bufferCapacity)
        let decodedCount: Int = compressed.withUnsafeBytes { srcRaw in
            guard let srcPtr = srcRaw.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return output.withUnsafeMutableBytes { dstRaw in
                guard let dstPtr = dstRaw.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(
                    dstPtr,
                    bufferCapacity,
                    srcPtr,
                    compressed.count,
                    nil,
                    COMPRESSION_ZLIB
                )
            }
        }
        guard decodedCount > 0 else {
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
