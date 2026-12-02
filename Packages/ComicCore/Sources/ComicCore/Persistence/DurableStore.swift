import Foundation

// MARK: - Persistent Application Snapshot (Strictly Off-Main-Thread Actor)

public struct PersistedLibrarySnapshot: Codable, Sendable, Equatable {
    public var schemaVersion: Int = 2
    public var readingProgress: [String: ReadingProgress] = [:]
    public var history: [HistoryEntry] = []
    public var favorites: [String: FavoriteRecord] = [:]
    public var favoriteCategoryNames: [Int: String] = [:]
    public var searchHistory: [String] = []
    public var quickSearches: [SavedQuickSearch] = []
    public var blockRules: [ContentBlockRule] = []
    public var offlineTasks: [String: OfflineDownloadTask] = [:]
    public var settings: AppSettings = AppSettings()
    public var didSeedMockFavorites: Bool = false

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, readingProgress, history, favorites, favoriteCategoryNames
        case searchHistory, quickSearches, blockRules, offlineTasks, settings, didSeedMockFavorites
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        self.readingProgress = try c.decodeIfPresent([String: ReadingProgress].self, forKey: .readingProgress) ?? [:]
        self.history = try c.decodeIfPresent([HistoryEntry].self, forKey: .history) ?? []
        self.favorites = try c.decodeIfPresent([String: FavoriteRecord].self, forKey: .favorites) ?? [:]
        self.favoriteCategoryNames = try c.decodeIfPresent([Int: String].self, forKey: .favoriteCategoryNames) ?? [:]
        self.searchHistory = try c.decodeIfPresent([String].self, forKey: .searchHistory) ?? []
        self.quickSearches = try c.decodeIfPresent([SavedQuickSearch].self, forKey: .quickSearches) ?? []
        self.blockRules = try c.decodeIfPresent([ContentBlockRule].self, forKey: .blockRules) ?? []
        self.offlineTasks = try c.decodeIfPresent([String: OfflineDownloadTask].self, forKey: .offlineTasks) ?? [:]
        self.settings = try c.decodeIfPresent(AppSettings.self, forKey: .settings) ?? AppSettings()
        // For existing snapshots that already have user state, default didSeedMockFavorites to true if any favorites/history exist
        let defaultSeeded = !self.favorites.isEmpty || !self.history.isEmpty
        self.didSeedMockFavorites = try c.decodeIfPresent(Bool.self, forKey: .didSeedMockFavorites) ?? defaultSeeded
    }
}

public actor DurableLibraryStore {
    private let fileURL: URL
    private var snapshot: PersistedLibrarySnapshot

    public init(directoryURL: URL) {
        self.fileURL = directoryURL.appendingPathComponent("comic_library_state_v1.json")
        self.snapshot = Self.loadFromDisk(url: self.fileURL) ?? PersistedLibrarySnapshot()
    }

    public static func defaultApplicationSupportDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("ios-comic-client", isDirectory: true)
    }

    public func currentSnapshot() -> PersistedLibrarySnapshot {
        snapshot
    }

    public func markMockFavoritesSeeded() throws {
        var candidate = snapshot
        candidate.didSeedMockFavorites = true
        try persist(candidate)
    }

    // MARK: - Reading Progress & History (Durable — Decoupled from Image Cache)

    public func saveProgress(_ progress: ReadingProgress, for gallery: GallerySummary) throws {
        var candidate = snapshot
        candidate.readingProgress[gallery.id] = progress
        if let index = candidate.history.firstIndex(where: { $0.gallery.id == gallery.id }) {
            candidate.history[index].lastOpenedAt = progress.updatedAt
            candidate.history[index].progress = progress
            let updated = candidate.history.remove(at: index)
            candidate.history.insert(updated, at: 0)
        } else {
            candidate.history.insert(HistoryEntry(gallery: gallery, lastOpenedAt: progress.updatedAt, progress: progress), at: 0)
        }
        if candidate.history.count > 200 {
            candidate.history = Array(candidate.history.prefix(200))
        }
        try persist(candidate)
    }

    public func recordHistoryOpen(gallery: GallerySummary, at date: Date = Date()) throws {
        var candidate = snapshot
        let existingProgress = candidate.readingProgress[gallery.id]
            ?? ReadingProgress(galleryID: gallery.id, currentPageIndex: 0, totalPages: gallery.pageCount, updatedAt: date)
        if let index = candidate.history.firstIndex(where: { $0.gallery.id == gallery.id }) {
            candidate.history[index].lastOpenedAt = date
            candidate.history[index].progress = existingProgress
            let updated = candidate.history.remove(at: index)
            candidate.history.insert(updated, at: 0)
        } else {
            candidate.history.insert(HistoryEntry(gallery: gallery, lastOpenedAt: date, progress: existingProgress), at: 0)
        }
        candidate.readingProgress[gallery.id] = existingProgress
        try persist(candidate)
    }

    public func progress(for galleryID: String) -> ReadingProgress? {
        snapshot.readingProgress[galleryID]
    }

    public func removeHistoryEntry(galleryID: String) throws {
        var candidate = snapshot
        candidate.history.removeAll { $0.gallery.id == galleryID }
        try persist(candidate)
    }

    public func clearHistory(alsoResetProgress: Bool = false) throws {
        var candidate = snapshot
        candidate.history.removeAll()
        if alsoResetProgress {
            candidate.readingProgress.removeAll()
        }
        try persist(candidate)
    }

    // MARK: - Favorites (10 Categories)

    public func setFavorite(gallery: GallerySummary, categoryIndex: Int, note: String? = nil) throws {
        var candidate = snapshot
        let clamped = max(0, min(categoryIndex, 9))
        let resolvedNote = note ?? candidate.favorites[gallery.id]?.note ?? ""
        candidate.favorites[gallery.id] = FavoriteRecord(
            gallery: gallery,
            categoryIndex: clamped,
            note: resolvedNote,
            favoritedAt: Date(),
            isSyncedWithRemote: false
        )
        try persist(candidate)
    }

    public func removeFavorite(galleryID: String) throws {
        var candidate = snapshot
        candidate.favorites.removeValue(forKey: galleryID)
        try persist(candidate)
    }

    public func moveFavorites(galleryIDs: Set<String>, toCategoryIndex categoryIndex: Int) throws {
        var candidate = snapshot
        let clamped = max(0, min(categoryIndex, 9))
        for id in galleryIDs {
            if var existing = candidate.favorites[id] {
                existing.categoryIndex = clamped
                candidate.favorites[id] = existing
            }
        }
        try persist(candidate)
    }

    public func removeFavorites(galleryIDs: Set<String>) throws {
        var candidate = snapshot
        for id in galleryIDs {
            candidate.favorites.removeValue(forKey: id)
        }
        try persist(candidate)
    }

    public func renameFavoriteCategory(index: Int, name: String) throws {
        guard (0...9).contains(index) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            var candidate = snapshot
            candidate.favoriteCategoryNames[index] = trimmed
            try persist(candidate)
        }
    }

    // MARK: - Search History, Quick Searches & Block Rules

    public func recordSearchQuery(_ query: String) throws {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var candidate = snapshot
        candidate.searchHistory.removeAll { $0.caseInsensitiveCompare(trimmed) == .orderedSame }
        candidate.searchHistory.insert(trimmed, at: 0)
        if candidate.searchHistory.count > 128 {
            candidate.searchHistory = Array(candidate.searchHistory.prefix(128))
        }
        try persist(candidate)
    }

    public func removeSearchQuery(_ query: String) throws {
        var candidate = snapshot
        candidate.searchHistory.removeAll { $0 == query }
        try persist(candidate)
    }

    public func clearSearchHistory() throws {
        var candidate = snapshot
        candidate.searchHistory.removeAll()
        try persist(candidate)
    }

    public func saveQuickSearch(_ quickSearch: SavedQuickSearch) throws {
        var candidate = snapshot
        if let idx = candidate.quickSearches.firstIndex(where: { $0.id == quickSearch.id }) {
            candidate.quickSearches[idx] = quickSearch
        } else {
            candidate.quickSearches.insert(quickSearch, at: 0)
        }
        try persist(candidate)
    }

    public func deleteQuickSearch(id: UUID) throws {
        var candidate = snapshot
        candidate.quickSearches.removeAll { $0.id == id }
        try persist(candidate)
    }

    public func reorderQuickSearches(_ ordered: [SavedQuickSearch]) throws {
        var candidate = snapshot
        candidate.quickSearches = ordered
        try persist(candidate)
    }

    public func upsertBlockRule(_ rule: ContentBlockRule) throws {
        var candidate = snapshot
        if let idx = candidate.blockRules.firstIndex(where: { $0.id == rule.id }) {
            candidate.blockRules[idx] = rule
        } else {
            candidate.blockRules.append(rule)
        }
        try persist(candidate)
    }

    public func deleteBlockRule(id: UUID) throws {
        var candidate = snapshot
        candidate.blockRules.removeAll { $0.id == id }
        try persist(candidate)
    }

    // MARK: - Offline Tasks & Settings

    public func saveOfflineTask(_ task: OfflineDownloadTask) throws {
        guard OfflineDownloadEngine.isValidGalleryID(task.id) else {
            throw ComicServiceError.invalidFilter("Invalid offline gallery identifier.")
        }
        var candidate = snapshot
        candidate.offlineTasks[task.id] = task
        try persist(candidate)
    }

    public func removeOfflineTask(galleryID: String) throws {
        var candidate = snapshot
        candidate.offlineTasks.removeValue(forKey: galleryID)
        try persist(candidate)
    }

    public func saveSettings(_ settings: AppSettings) throws {
        var candidate = snapshot
        candidate.settings = settings
        try persist(candidate)
    }

    public func resetAllData() throws {
        if FileManager.default.fileExists(atPath: fileURL.path) {
            try FileManager.default.removeItem(at: fileURL)
        }
        snapshot = PersistedLibrarySnapshot()
    }

    // MARK: - Backup Export & Import (Excludes Keychain Credentials & Foreign Local Files)

    public func exportBackupJSON() throws -> Data {
        var exportable = snapshot
        // Omit device-specific local file paths/tasks from portable backups
        exportable.offlineTasks = [:]
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(exportable)
    }

    public func importBackupJSON(_ data: Data) throws -> PersistedLibrarySnapshot {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var decoded = try decoder.decode(PersistedLibrarySnapshot.self, from: data)

        // Clamp numeric bounds on imported settings & records
        decoded.settings.downloadConcurrency = max(1, min(decoded.settings.downloadConcurrency, 6))
        decoded.settings.downloadDelayMs = max(0, min(decoded.settings.downloadDelayMs, 5000))
        decoded.settings.offlineStorageQuotaMB = max(64, min(decoded.settings.offlineStorageQuotaMB, 65_536))
        decoded.settings.pageCacheMaxAgeMinutes = max(0, min(decoded.settings.pageCacheMaxAgeMinutes, 10_080))
        decoded.favoriteCategoryNames = decoded.favoriteCategoryNames.filter { (0...9).contains($0.key) }
        decoded.favorites = decoded.favorites.reduce(into: [:]) { acc, pair in
            var rec = pair.value
            rec.categoryIndex = max(0, min(rec.categoryIndex, 9))
            acc[pair.key] = rec
        }
        decoded.readingProgress = decoded.readingProgress.reduce(into: [:]) { acc, pair in
            let p = pair.value
            let safeTotal = max(1, p.totalPages)
            let safePage = max(0, min(p.currentPageIndex, safeTotal - 1))
            acc[pair.key] = ReadingProgress(galleryID: p.galleryID, currentPageIndex: safePage, totalPages: safeTotal, updatedAt: p.updatedAt)
        }
        // Always keep ONLY locally verified offline download records (never import foreign/untrusted paths)
        decoded.offlineTasks = snapshot.offlineTasks.filter { OfflineDownloadEngine.isValidGalleryID($0.key) }

        try persist(decoded)
        return snapshot
    }

    // MARK: - Atomic Disk Serialization (Write Before In-Memory Commit)

    private func persist(_ candidate: PersistedLibrarySnapshot) throws {
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(candidate)
        try data.write(to: fileURL, options: [.atomic])
        self.snapshot = candidate
    }

    private static func loadFromDisk(url: URL) -> PersistedLibrarySnapshot? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode(PersistedLibrarySnapshot.self, from: data) {
            return decoded
        }
        // Preserve corrupt/unreadable snapshot for manual recovery rather than silently overwriting it
        let stamp = Int(Date().timeIntervalSince1970)
        let backupURL = url.deletingLastPathComponent()
            .appendingPathComponent("comic_library_state_corrupt_\(stamp).json")
        try? FileManager.default.copyItem(at: url, to: backupURL)
        return nil
    }
}
