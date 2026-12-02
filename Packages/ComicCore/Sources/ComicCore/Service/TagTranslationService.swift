import Foundation

// MARK: - Runtime Tag Translation & Bilingual Autocomplete (EhTagTranslation Database — Runtime Download)

public struct TagSuggestion: Sendable, Hashable, Identifiable {
    public var id: String { "\(namespace):\(name)" }
    public let namespace: String
    public let name: String
    public let chineseName: String?

    public var queryToken: String {
        if name.contains(" ") {
            return "\(namespace):\"\(name)$\""
        }
        return "\(namespace):\(name)$"
    }

    public init(namespace: String, name: String, chineseName: String?) {
        self.namespace = namespace
        self.name = name
        self.chineseName = chineseName
    }
}

public struct TagTranslationStatus: Sendable, Equatable {
    public let totalTags: Int
    public let updatedAt: Date?
    public let headTimestamp: String?
    public let sourceDescription: String

    public var isDownloaded: Bool { totalTags > 0 }

    public init(
        totalTags: Int,
        updatedAt: Date?,
        headTimestamp: String? = nil,
        sourceDescription: String
    ) {
        self.totalTags = totalTags
        self.updatedAt = updatedAt
        self.headTimestamp = headTimestamp
        self.sourceDescription = sourceDescription
    }
}

/// Thread-safe runtime E-Hentai tag translator and bilingual autocomplete index.
/// - Zero third-party translation dataset is bundled in the repository or app binary.
/// - Downloads `db.text.json` directly on-device from EhTagTranslation/DatabaseReleases (CC BY-NC-SA 3.0) via jsDelivr / GitHub Releases.
/// - Persists a compact local index in Application Support for fast offline lookups and reverse Chinese-to-English autocomplete.
public final class TagTranslationService: @unchecked Sendable {
    public static let shared = TagTranslationService()

    public static let attributionName = "EhTagTranslation/Database"
    public static let attributionLicense = "CC BY-NC-SA 3.0"
    public static let attributionURL = URL(string: "https://github.com/EhTagTranslation/Database")!

    /// Default automatic refresh interval (3 days).
    public static let defaultRefreshInterval: TimeInterval = 3 * 24 * 3600

    private struct PersistedDatabase: Codable {
        let version: Int
        let headTimestamp: String?
        let updatedAt: Date
        let tags: [String: [String: String]]
    }

    private let lock = NSLock()
    private var namespaceMap: [String: [String: String]] = [:]
    private var reverseEntries: [(namespace: String, name: String, chinese: String, chineseLower: String)] = []
    private var totalCount: Int = 0
    private var lastUpdatedAt: Date?
    private var headTimestamp: String?
    private var sourceDescription: String = "Not Downloaded"
    private let storageFileURL: URL

    /// Official upstream endpoints (fastly jsDelivr primary + fallbacks).
    public static let remoteURLs: [URL] = [
        URL(string: "https://fastly.jsdelivr.net/gh/EhTagTranslation/DatabaseReleases@master/db.text.json")!,
        URL(string: "https://cdn.jsdelivr.net/gh/EhTagTranslation/DatabaseReleases@master/db.text.json")!,
        URL(string: "https://github.com/EhTagTranslation/Database/releases/latest/download/db.text.json")!
    ]

    public init(overrideFileURL: URL? = nil) {
        if let overrideFileURL {
            self.storageFileURL = overrideFileURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.storageFileURL = appSupport
                .appendingPathComponent("ios-comic-client", isDirectory: true)
                .appendingPathComponent("ehtag-translations.json")
        }
        loadPersistedDatabase()
    }

    private func loadPersistedDatabase() {
        guard let data = try? Data(contentsOf: storageFileURL) else {
            resetInMemoryState()
            return
        }

        // Preferred envelope format with metadata
        if let persisted = try? JSONDecoder().decode(PersistedDatabase.self, from: data),
           !persisted.tags.isEmpty {
            applyCompactMap(
                persisted.tags,
                updatedAt: persisted.updatedAt,
                headTimestamp: persisted.headTimestamp,
                source: "\(Self.attributionName) (\(Self.attributionLicense))"
            )
            return
        }

        // Backward compatibility with legacy plain compact JSON
        if let decoded = try? JSONDecoder().decode([String: [String: String]].self, from: data),
           !decoded.isEmpty {
            let mtime = try? FileManager.default.attributesOfItem(atPath: storageFileURL.path)[.modificationDate] as? Date
            applyCompactMap(
                decoded,
                updatedAt: mtime,
                headTimestamp: nil,
                source: "\(Self.attributionName) (\(Self.attributionLicense))"
            )
            return
        }

        resetInMemoryState()
    }

    private func resetInMemoryState() {
        lock.lock()
        self.namespaceMap = [:]
        self.reverseEntries = []
        self.totalCount = 0
        self.lastUpdatedAt = nil
        self.headTimestamp = nil
        self.sourceDescription = "Not Downloaded"
        lock.unlock()
    }

    private func applyCompactMap(
        _ map: [String: [String: String]],
        updatedAt: Date?,
        headTimestamp: String?,
        source: String
    ) {
        var normalized: [String: [String: String]] = [:]
        var reverse: [(String, String, String, String)] = []
        var count = 0
        for (rawNS, entries) in map {
            let ns = rawNS.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            var inner: [String: String] = [:]
            inner.reserveCapacity(entries.count)
            for (rawKey, zh) in entries {
                let key = rawKey.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
                let cleanZh = zh.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !key.isEmpty, !cleanZh.isEmpty else { continue }
                inner[key] = cleanZh
                if ns != "rows" {
                    reverse.append((ns, key, cleanZh, cleanZh.lowercased()))
                }
                count += 1
            }
            normalized[ns] = inner
        }

        lock.lock()
        self.namespaceMap = normalized
        self.reverseEntries = reverse
        self.totalCount = count
        self.lastUpdatedAt = updatedAt
        self.headTimestamp = headTimestamp
        self.sourceDescription = source
        lock.unlock()
    }

    public func status() -> TagTranslationStatus {
        lock.lock()
        defer { lock.unlock() }
        return TagTranslationStatus(
            totalTags: totalCount,
            updatedAt: lastUpdatedAt,
            headTimestamp: headTimestamp,
            sourceDescription: sourceDescription
        )
    }

    /// Returns true if the local database is missing or older than `maxAge`.
    public func needsAutoRefresh(maxAge: TimeInterval = defaultRefreshInterval, now: Date = Date()) -> Bool {
        lock.lock()
        let count = totalCount
        let updated = lastUpdatedAt
        lock.unlock()
        guard count > 0, let updated else { return true }
        return now.timeIntervalSince(updated) >= maxAge
    }

    public func translateNamespace(_ namespace: String) -> String {
        let ns = namespace.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        lock.lock()
        let translated = namespaceMap["rows"]?[ns]
        lock.unlock()
        if let translated, !translated.isEmpty {
            return translated
        }
        switch ns {
        case "language": return "语言"
        case "parody": return "原作"
        case "character": return "角色"
        case "group": return "社团"
        case "artist": return "画师"
        case "cosplayer": return "Coser"
        case "male": return "男性"
        case "female": return "女性"
        case "mixed": return "混合"
        case "other": return "其他"
        case "reclass": return "重分类"
        case "location": return "地点"
        default: return namespace.capitalized
        }
    }

    public func translate(namespace: String, name: String) -> String? {
        let ns = namespace.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let norm = name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !norm.isEmpty else { return nil }

        lock.lock()
        defer { lock.unlock() }

        if let exact = namespaceMap[ns]?[norm] {
            return exact
        }

        // Normalize punctuation/underscores ("THE iDOLM@STER: Shiny Colors" -> "the idolmaster shiny colors")
        let simplified = norm
            .replacingOccurrences(of: #"[:_@]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if simplified != norm, let simpHit = namespaceMap[ns]?[simplified] {
            return simpHit
        }

        // Cross-namespace fallback for common shared tags
        if ["other", "mixed", "female", "male", "misc"].contains(ns) {
            for alt in ["other", "mixed", "female", "male", "reclass", "language"] where alt != ns {
                if let hit = namespaceMap[alt]?[norm] ?? namespaceMap[alt]?[simplified] {
                    return hit
                }
            }
        }
        return nil
    }

    public func displayLabel(for tag: ComicTag, enabled: Bool) -> String {
        guard enabled, let zh = translate(namespace: tag.namespace, name: tag.name) else {
            return tag.name
        }
        return zh
    }

    /// Bilingual tag autocomplete: matches BOTH Chinese translations (e.g. `巨乳`, `蔚蓝档案`)
    /// and canonical English tags (e.g. `big breasts`, `female:stock`), returning ready-to-search tokens.
    public func suggestTags(query: String, limit: Int = 14) -> [TagSuggestion] {
        guard let lastChar = query.last, !lastChar.isWhitespace else { return [] }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return [] }

        // Extract active trailing fragment:
        // - If user already has completed tag tokens (ending with `$` or `"` before a space), take the text after the last completed token.
        // - Otherwise, preserve multi-word input (e.g. "big breasts", "blue archive", or `female:"big bre`).
        let activeFragment = Self.extractActiveFragment(from: trimmed)
        guard !activeFragment.isEmpty else { return [] }

        var nsFilter: String?
        var needle = activeFragment
        if let colon = activeFragment.firstIndex(of: ":") {
            let prefix = String(activeFragment[..<colon]).trimmingCharacters(in: .whitespaces)
            let suffix = String(activeFragment[activeFragment.index(after: colon)...])
                .replacingOccurrences(of: "\"", with: "")
                .replacingOccurrences(of: "$", with: "")
                .trimmingCharacters(in: .whitespaces)
            if !prefix.isEmpty {
                nsFilter = Self.canonicalNamespace(for: prefix)
                needle = suffix
            }
        } else {
            needle = activeFragment
                .replacingOccurrences(of: "\"", with: "")
                .replacingOccurrences(of: "$", with: "")
                .trimmingCharacters(in: .whitespaces)
        }
        guard !needle.isEmpty else { return [] }

        lock.lock()
        let entries = reverseEntries
        lock.unlock()

        var exactHits: [TagSuggestion] = []
        var prefixHits: [TagSuggestion] = []
        var containsHits: [TagSuggestion] = []

        for entry in entries {
            if let nsFilter, entry.namespace != nsFilter { continue }

            if entry.chineseLower == needle || entry.name == needle {
                exactHits.append(TagSuggestion(namespace: entry.namespace, name: entry.name, chineseName: entry.chinese))
            } else if entry.chineseLower.hasPrefix(needle) || entry.name.hasPrefix(needle) {
                if prefixHits.count < limit {
                    prefixHits.append(TagSuggestion(namespace: entry.namespace, name: entry.name, chineseName: entry.chinese))
                }
            } else if containsHits.count < limit,
                      (entry.chineseLower.contains(needle) || entry.name.contains(needle)) {
                containsHits.append(TagSuggestion(namespace: entry.namespace, name: entry.name, chineseName: entry.chinese))
            }

            if exactHits.count >= limit {
                break
            }
        }

        var combined: [TagSuggestion] = []
        var seen: Set<String> = []
        for item in exactHits + prefixHits + containsHits {
            if seen.insert(item.id).inserted {
                combined.append(item)
                if combined.count >= limit { break }
            }
        }
        return combined
    }

    /// Replaces ONLY the active trailing fragment (matching `suggestTags` boundaries) with `token`.
    public static func replacingActiveFragment(in rawQuery: String, with token: String) -> String {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return token }
        if rawQuery.last?.isWhitespace == true {
            return trimmed + " " + token
        }
        let lower = rawQuery.lowercased()
        let boundary = activeFragmentStartIndex(in: lower)
        let prefix = String(rawQuery[..<boundary]).trimmingCharacters(in: .whitespaces)
        return prefix.isEmpty ? token : "\(prefix) \(token)"
    }

    private static func activeFragmentStartIndex(in lowercasedQuery: String) -> String.Index {
        var inQuotes = false
        var lastTokenBoundary: String.Index = lowercasedQuery.startIndex
        var currentTokenHasColon = false

        var idx = lowercasedQuery.startIndex
        while idx < lowercasedQuery.endIndex {
            let ch = lowercasedQuery[idx]
            if ch == "\"" {
                inQuotes.toggle()
            } else if ch == ":" && !inQuotes {
                currentTokenHasColon = true
            } else if ch.isWhitespace && !inQuotes {
                if currentTokenHasColon {
                    lastTokenBoundary = lowercasedQuery.index(after: idx)
                    currentTokenHasColon = false
                }
            }
            idx = lowercasedQuery.index(after: idx)
        }
        return lastTokenBoundary
    }

    private static func extractActiveFragment(from lowercasedQuery: String) -> String {
        let boundary = activeFragmentStartIndex(in: lowercasedQuery)
        if boundary > lowercasedQuery.startIndex && boundary < lowercasedQuery.endIndex {
            return String(lowercasedQuery[boundary...]).trimmingCharacters(in: .whitespaces)
        }
        return lowercasedQuery
    }

    private static func canonicalNamespace(for raw: String) -> String {
        switch raw {
        case "l", "lang", "语言", "語言", "言語": return "language"
        case "p", "parody", "原作", "同人", "パロディ": return "parody"
        case "c", "char", "character", "角色", "キャラクター": return "character"
        case "g", "group", "社团", "社團", "サークル": return "group"
        case "a", "artist", "画师", "畫師", "作者", "アーティスト": return "artist"
        case "cos", "coser", "cosplayer", "コスプレイヤー": return "cosplayer"
        case "m", "male", "男性": return "male"
        case "f", "female", "女性": return "female"
        case "x", "mixed", "混合": return "mixed"
        case "o", "other", "其他", "その他": return "other"
        case "r", "reclass", "重分类", "重分類": return "reclass"
        case "loc", "location", "地点", "地點": return "location"
        default: return raw
        }
    }

    /// Parses raw EhTagTranslation `db.text.json` (or `db.raw.json` / `db.html.json` compatible schema),
    /// persists a compact local copy in Application Support, and activates it in memory.
    @discardableResult
    public func loadFromRawDatabaseJSON(
        _ data: Data,
        source: String = "\(attributionName) (\(attributionLicense))",
        persist: Bool = true,
        force: Bool = false
    ) throws -> Int {
        struct RawDB: Decodable {
            struct Head: Decodable {
                struct Committer: Decodable {
                    let when: String?
                }
                let committer: Committer?
            }
            struct Group: Decodable {
                let namespace: String?
                let data: [String: RawEntry]?
            }
            enum RawEntry: Decodable {
                case string(String)
                case object(name: String?)

                private enum CodingKeys: String, CodingKey { case name }
                init(from decoder: any Decoder) throws {
                    if let single = try? decoder.singleValueContainer(), let s = try? single.decode(String.self) {
                        self = .string(s)
                        return
                    }
                    let c = try decoder.container(keyedBy: CodingKeys.self)
                    self = .object(name: try c.decodeIfPresent(String.self, forKey: .name))
                }

                var text: String? {
                    switch self {
                    case .string(let s): s
                    case .object(let name): name
                    }
                }
            }
            let head: Head?
            let data: [Group]?
        }

        let decoded = try JSONDecoder().decode(RawDB.self, from: data)
        let incomingTimestamp = decoded.head?.committer?.when

        // Fast-path: if remote commit timestamp matches our already-loaded local DB, just refresh `updatedAt`
        if !force, let incomingTimestamp, !incomingTimestamp.isEmpty {
            lock.lock()
            let existingTimestamp = self.headTimestamp
            let existingCount = self.totalCount
            let existingMap = self.namespaceMap
            lock.unlock()
            if existingCount > 0, existingTimestamp == incomingTimestamp {
                let now = Date()
                lock.lock()
                self.lastUpdatedAt = now
                lock.unlock()
                if persist {
                    try persistCompactMap(existingMap, headTimestamp: incomingTimestamp, updatedAt: now)
                }
                return existingCount
            }
        }

        var compact: [String: [String: String]] = [:]
        var count = 0
        for group in decoded.data ?? [] {
            guard let rawNS = group.namespace?.lowercased().trimmingCharacters(in: .whitespacesAndNewlines),
                  !rawNS.isEmpty,
                  let dict = group.data else { continue }
            var inner: [String: String] = [:]
            for (k, v) in dict {
                guard let rawZh = v.text else { continue }
                let clean = rawZh
                    .replacingOccurrences(of: #"!\[[^\]]*\]\([^)]*\)"#, with: "", options: .regularExpression)
                    .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !clean.isEmpty else { continue }
                inner[k.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)] = clean
                count += 1
            }
            if !inner.isEmpty {
                compact[rawNS] = inner
            }
        }
        guard count > 0 else {
            throw ComicServiceError.unknown("Empty tag translation payload")
        }

        let now = Date()
        if persist {
            try persistCompactMap(compact, headTimestamp: incomingTimestamp, updatedAt: now)
        }
        applyCompactMap(compact, updatedAt: now, headTimestamp: incomingTimestamp, source: source)
        return count
    }

    private func persistCompactMap(
        _ compact: [String: [String: String]],
        headTimestamp: String?,
        updatedAt: Date
    ) throws {
        try FileManager.default.createDirectory(
            at: storageFileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let persisted = PersistedDatabase(
            version: 1,
            headTimestamp: headTimestamp,
            updatedAt: updatedAt,
            tags: compact
        )
        let encoded = try JSONEncoder().encode(persisted)
        try encoded.write(to: storageFileURL, options: [.atomic])
    }

    /// Removes the locally downloaded tag translation file and resets in-memory index.
    public func clearDownloadedDatabase() throws {
        if FileManager.default.fileExists(atPath: storageFileURL.path) {
            try FileManager.default.removeItem(at: storageFileURL)
        }
        resetInMemoryState()
    }

    /// Runtime HTTPS download of latest EhTagTranslation `db.text.json` (fastly jsDelivr -> cdn jsDelivr -> GitHub Releases).
    public func syncFromRemote(session: URLSession = .shared, force: Bool = false) async throws -> Int {
        var lastError: Error = ComicServiceError.networkUnavailable
        for url in Self.remoteURLs {
            do {
                var request = URLRequest(url: url)
                request.timeoutInterval = 45
                request.setValue("ios-comic-client/1.0", forHTTPHeaderField: "User-Agent")
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                    continue
                }
                return try loadFromRawDatabaseJSON(data, force: force)
            } catch {
                lastError = error
            }
        }
        throw lastError
    }
}
