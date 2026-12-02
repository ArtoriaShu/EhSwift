import CryptoKit
import Foundation

// MARK: - Persistent Detail & Single-Page HTML Cache

public struct EHPageCacheStats: Sendable, Equatable {
    public let entryCount: Int
    public let diskBytes: Int64

    public init(entryCount: Int, diskBytes: Int64) {
        self.entryCount = entryCount
        self.diskBytes = diskBytes
    }
}

/// Persistent disk + in-memory HTML cache for gallery detail pages (`/g/...`) and image show pages (`/s/...`).
/// - Default TTL: 60 minutes (sliding expiration refreshed on hit).
/// - Setting `maxAgeMinutes = 0` disables caching transparently.
/// - Bounded on-disk size (32 MiB) with automatic eviction of oldest/expired entries.
public actor EHPageCache {
    private struct StoredEntry: Codable, Sendable {
        let url: String
        let html: String
        var fetchedAt: Date
    }

    private let directoryURL: URL
    private let maxDiskBytes: Int64
    private var maxAgeSeconds: TimeInterval
    private var memoryCache: [String: StoredEntry] = [:]
    private let maxMemoryEntries: Int = 64

    public init(
        directoryURL: URL = EHPageCache.defaultCacheDirectory(),
        maxAgeMinutes: Int = 60,
        maxDiskBytes: Int64 = 32 * 1024 * 1024
    ) {
        self.directoryURL = directoryURL
        self.maxAgeSeconds = TimeInterval(max(0, maxAgeMinutes) * 60)
        self.maxDiskBytes = max(1_048_576, maxDiskBytes)
        try? FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
    }

    public static func defaultCacheDirectory() -> URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("ios-comic-client/EHPageCache", isDirectory: true)
    }

    public func updateMaxAgeMinutes(_ minutes: Int) {
        self.maxAgeSeconds = TimeInterval(max(0, minutes) * 60)
        if maxAgeSeconds == 0 {
            memoryCache.removeAll()
        }
    }

    public func currentMaxAgeMinutes() -> Int {
        Int(maxAgeSeconds / 60)
    }

    public func cachedHTML(for urlString: String) -> String? {
        guard maxAgeSeconds > 0 else { return nil }
        let key = cacheKey(for: urlString)
        let now = Date()

        // 1. Check in-memory fast path
        if var mem = memoryCache[key], mem.url == urlString {
            if now.timeIntervalSince(mem.fetchedAt) < maxAgeSeconds {
                // Sliding TTL refresh on hit
                mem.fetchedAt = now
                memoryCache[key] = mem
                writeEntryToDisk(mem, key: key)
                return mem.html
            } else {
                memoryCache.removeValue(forKey: key)
                removeFile(forKey: key)
                return nil
            }
        }

        // 2. Check persistent disk cache
        let fileURL = fileURL(forKey: key)
        guard let data = try? Data(contentsOf: fileURL),
              var decoded = try? JSONDecoder().decode(StoredEntry.self, from: data),
              decoded.url == urlString else {
            return nil
        }

        if now.timeIntervalSince(decoded.fetchedAt) >= maxAgeSeconds {
            try? FileManager.default.removeItem(at: fileURL)
            return nil
        }

        // Sliding TTL refresh on hit + promote into memory
        decoded.fetchedAt = now
        writeEntryToDisk(decoded, key: key)
        insertMemory(decoded, key: key)
        return decoded.html
    }

    public func store(html: String, for urlString: String) {
        guard maxAgeSeconds > 0, !html.isEmpty else { return }
        let sanitizedHTML = Self.stripSensitiveTokens(from: html)
        let key = cacheKey(for: urlString)
        let entry = StoredEntry(url: urlString, html: sanitizedHTML, fetchedAt: Date())
        insertMemory(entry, key: key)
        writeEntryToDisk(entry, key: key)
        trimDiskIfNeeded()
    }

    /// Strips per-session API keys/UIDs before persisting HTML to disk so credentials cannot leak across sessions.
    public static func stripSensitiveTokens(from html: String) -> String {
        var output = html
        let replacements: [(String, String)] = [
            (#"(?i)\bvar\s+apikey\s*=\s*["'][^"']*["']"#, #"var apikey = """#),
            (#"(?i)\bvar\s+apiuid\s*=\s*-?\d+"#, "var apiuid = -1"),
            (#"(?i)(ipb_pass_hash|ipb_member_id|igneous|sk)=[^;\"'\s&<>]+"#, "$1=[REDACTED]")
        ]
        for (pattern, template) in replacements {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(output.startIndex..., in: output)
            output = regex.stringByReplacingMatches(in: output, range: range, withTemplate: template)
        }
        return output
    }

    public func remove(urlString: String) {
        let key = cacheKey(for: urlString)
        memoryCache.removeValue(forKey: key)
        removeFile(forKey: key)
    }

    public func clearAll() {
        memoryCache.removeAll()
        let fm = FileManager.default
        if let files = try? fm.contentsOfDirectory(at: directoryURL, includingPropertiesForKeys: nil) {
            for file in files {
                try? fm.removeItem(at: file)
            }
        }
    }

    public func stats() -> EHPageCacheStats {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.fileSizeKey]
        ) else {
            return EHPageCacheStats(entryCount: 0, diskBytes: 0)
        }
        var totalBytes: Int64 = 0
        var count = 0
        for file in files where file.pathExtension == "json" {
            count += 1
            if let values = try? file.resourceValues(forKeys: [.fileSizeKey]),
               let size = values.fileSize {
                totalBytes += Int64(size)
            }
        }
        return EHPageCacheStats(entryCount: count, diskBytes: totalBytes)
    }

    // MARK: - Helpers

    private func insertMemory(_ entry: StoredEntry, key: String) {
        if memoryCache.count >= maxMemoryEntries, memoryCache[key] == nil {
            if let oldestKey = memoryCache.min(by: { $0.value.fetchedAt < $1.value.fetchedAt })?.key {
                memoryCache.removeValue(forKey: oldestKey)
            }
        }
        memoryCache[key] = entry
    }

    private func writeEntryToDisk(_ entry: StoredEntry, key: String) {
        try? FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(entry) else { return }
        try? data.write(to: fileURL(forKey: key), options: [.atomic])
    }

    private func removeFile(forKey key: String) {
        try? FileManager.default.removeItem(at: fileURL(forKey: key))
    }

    private func fileURL(forKey key: String) -> URL {
        directoryURL.appendingPathComponent("\(key).json")
    }

    private func cacheKey(for urlString: String) -> String {
        let digest = SHA256.hash(data: Data(urlString.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func trimDiskIfNeeded() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]
        ) else { return }

        var items: [(url: URL, size: Int64, date: Date)] = []
        var totalBytes: Int64 = 0
        for file in files where file.pathExtension == "json" {
            let values = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let size = Int64(values?.fileSize ?? 0)
            let date = values?.contentModificationDate ?? .distantPast
            totalBytes += size
            items.append((file, size, date))
        }

        guard totalBytes > maxDiskBytes else { return }
        items.sort { $0.date < $1.date }
        for item in items where totalBytes > maxDiskBytes {
            try? fm.removeItem(at: item.url)
            totalBytes -= item.size
        }
    }
}
