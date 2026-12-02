import Foundation

// MARK: - Persistent Application Snapshot (Strictly Off-Main-Thread Actor)

public struct PersistedLibrarySnapshot: Codable, Sendable, Equatable {
    public var schemaVersion: Int = 1
    public var readingProgress: [String: ReadingProgress] = [:]
    public var history: [HistoryEntry] = []
    public var favorites: [String: FavoriteRecord] = [:]
    public var favoriteCategoryNames: [Int: String] = [:]
    public var searchHistory: [String] = []
    public var quickSearches: [SavedQuickSearch] = []
    public var blockRules: [ContentBlockRule] = []
    public var offlineTasks: [String: OfflineDownloadTask] = [:]
    public var settings: AppSettings = AppSettings()

    public init() {}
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

    // MARK: - Reading Progress & History (Durable — Decoupled from Image Cache)

    public func saveProgress(_ progress: ReadingProgress, for gallery: GallerySummary) throws {
        snapshot.readingProgress[gallery.id] = progress
        if let index = snapshot.history.firstIndex(where: { $0.gallery.id == gallery.id }) {
            snapshot.history[index].lastOpenedAt = progress.updatedAt
            snapshot.history[index].progress = progress
            let updated = snapshot.history.remove(at: index)
            snapshot.history.insert(updated, at: 0)
        } else {
            snapshot.history.insert(HistoryEntry(gallery: gallery, lastOpenedAt: progress.updatedAt, progress: progress), at: 0)
        }
        if snapshot.history.count > 200 {
            snapshot.history = Array(snapshot.history.prefix(200))
        }
        try persist()
    }

    public func recordHistoryOpen(gallery: GallerySummary, at date: Date = Date()) throws {
        let existingProgress = snapshot.readingProgress[gallery.id]
            ?? ReadingProgress(galleryID: gallery.id, currentPageIndex: 0, totalPages: gallery.pageCount, updatedAt: date)
        if let index = snapshot.history.firstIndex(where: { $0.gallery.id == gallery.id }) {
            snapshot.history[index].lastOpenedAt = date
            snapshot.history[index].progress = existingProgress
            let updated = snapshot.history.remove(at: index)
            snapshot.history.insert(updated, at: 0)
        } else {
            snapshot.history.insert(HistoryEntry(gallery: gallery, lastOpenedAt: date, progress: existingProgress), at: 0)
        }
        snapshot.readingProgress[gallery.id] = existingProgress
        try persist()
    }

    public func progress(for galleryID: String) -> ReadingProgress? {
        snapshot.readingProgress[galleryID]
    }

    public func removeHistoryEntry(galleryID: String) throws {
        snapshot.history.removeAll { $0.gallery.id == galleryID }
        try persist()
    }

    public func clearHistory(alsoResetProgress: Bool = false) throws {
        snapshot.history.removeAll()
        if alsoResetProgress {
            snapshot.readingProgress.removeAll()
        }
        try persist()
    }

    // MARK: - Favorites (10 Categories)

    public func setFavorite(gallery: GallerySummary, categoryIndex: Int, note: String = "") throws {
        snapshot.favorites[gallery.id] = FavoriteRecord(
            gallery: gallery,
            categoryIndex: categoryIndex,
            note: note,
            favoritedAt: Date(),
            isSyncedWithRemote: false
        )
        try persist()
    }

    public func removeFavorite(galleryID: String) throws {
        snapshot.favorites.removeValue(forKey: galleryID)
        try persist()
    }

    public func moveFavorites(galleryIDs: Set<String>, toCategoryIndex categoryIndex: Int) throws {
        let clamped = max(0, min(categoryIndex, 9))
        for id in galleryIDs {
            if var existing = snapshot.favorites[id] {
                existing.categoryIndex = clamped
                snapshot.favorites[id] = existing
            }
        }
        try persist()
    }

    public func removeFavorites(galleryIDs: Set<String>) throws {
        for id in galleryIDs {
            snapshot.favorites.removeValue(forKey: id)
        }
        try persist()
    }

    public func renameFavoriteCategory(index: Int, name: String) throws {
        guard (0...9).contains(index) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            snapshot.favoriteCategoryNames[index] = trimmed
            try persist()
        }
    }

    // MARK: - Search History, Quick Searches & Block Rules

    public func recordSearchQuery(_ query: String) throws {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        snapshot.searchHistory.removeAll { $0.caseInsensitiveCompare(trimmed) == .orderedSame }
        snapshot.searchHistory.insert(trimmed, at: 0)
        if snapshot.searchHistory.count > 128 {
            snapshot.searchHistory = Array(snapshot.searchHistory.prefix(128))
        }
        try persist()
    }

    public func removeSearchQuery(_ query: String) throws {
        snapshot.searchHistory.removeAll { $0 == query }
        try persist()
    }

    public func clearSearchHistory() throws {
        snapshot.searchHistory.removeAll()
        try persist()
    }

    public func saveQuickSearch(_ quickSearch: SavedQuickSearch) throws {
        if let idx = snapshot.quickSearches.firstIndex(where: { $0.id == quickSearch.id }) {
            snapshot.quickSearches[idx] = quickSearch
        } else {
            snapshot.quickSearches.insert(quickSearch, at: 0)
        }
        try persist()
    }

    public func deleteQuickSearch(id: UUID) throws {
        snapshot.quickSearches.removeAll { $0.id == id }
        try persist()
    }

    public func reorderQuickSearches(_ ordered: [SavedQuickSearch]) throws {
        snapshot.quickSearches = ordered
        try persist()
    }

    public func upsertBlockRule(_ rule: ContentBlockRule) throws {
        if let idx = snapshot.blockRules.firstIndex(where: { $0.id == rule.id }) {
            snapshot.blockRules[idx] = rule
        } else {
            snapshot.blockRules.append(rule)
        }
        try persist()
    }

    public func deleteBlockRule(id: UUID) throws {
        snapshot.blockRules.removeAll { $0.id == id }
        try persist()
    }

    // MARK: - Offline Tasks & Settings

    public func saveOfflineTask(_ task: OfflineDownloadTask) throws {
        snapshot.offlineTasks[task.id] = task
        try persist()
    }

    public func removeOfflineTask(galleryID: String) throws {
        snapshot.offlineTasks.removeValue(forKey: galleryID)
        try persist()
    }

    public func saveSettings(_ settings: AppSettings) throws {
        snapshot.settings = settings
        try persist()
    }

    public func resetAllData() throws {
        snapshot = PersistedLibrarySnapshot()
        if FileManager.default.fileExists(atPath: fileURL.path) {
            try FileManager.default.removeItem(at: fileURL)
        }
    }

    // MARK: - Backup Export & Import (Excludes Keychain Credentials)

    public func exportBackupJSON() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(snapshot)
    }

    public func importBackupJSON(_ data: Data) throws -> PersistedLibrarySnapshot {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(PersistedLibrarySnapshot.self, from: data)
        // Preserve current offlineTasks file records while restoring settings, favorites, history, progress, quick searches & block rules
        var merged = decoded
        if merged.offlineTasks.isEmpty && !snapshot.offlineTasks.isEmpty {
            merged.offlineTasks = snapshot.offlineTasks
        }
        snapshot = merged
        try persist()
        return snapshot
    }

    // MARK: - Atomic Disk Serialization

    private func persist() throws {
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(snapshot)
        try data.write(to: fileURL, options: [.atomic])
    }

    private static func loadFromDisk(url: URL) -> PersistedLibrarySnapshot? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(PersistedLibrarySnapshot.self, from: data)
    }
}
