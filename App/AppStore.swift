import ComicCore
import Foundation
import LocalAuthentication
import Network
import Observation
import SwiftUI

// MARK: - Root Navigation Destinations

public enum RootDestination: String, CaseIterable, Hashable, Identifiable {
    case browse = "Browse"
    case favorites = "Favorites"
    case history = "History"
    case downloads = "Downloads"
    case settings = "Settings"

    public var id: String { rawValue }

    public var systemImage: String {
        switch self {
        case .browse: "books.vertical"
        case .favorites: "heart"
        case .history: "clock.arrow.circlepath"
        case .downloads: "arrow.down.circle"
        case .settings: "gearshape"
        }
    }
}

public struct ReaderSessionRequest: Identifiable, Hashable {
    public let id: String
    public let gallery: GallerySummary
    public let startPageIndex: Int

    public init(gallery: GallerySummary, startPageIndex: Int) {
        self.id = "\(gallery.id)-\(startPageIndex)"
        self.gallery = gallery
        self.startPageIndex = max(0, min(startPageIndex, max(gallery.pageCount - 1, 0)))
    }
}

// MARK: - Main Application Store (Unified State & Dependency Container)

@Observable
@MainActor
public final class AppStore {
    // Dependencies
    public let mockService: MockComicService
    public let liveService: EHLiveService
    public let productionService: AuthorizedProductionServiceBoundary
    public let libraryStore: DurableLibraryStore
    public let pageCache: BoundedPageCache
    public let downloadEngine: OfflineDownloadEngine
    public let credentialStore: any CredentialStoreProtocol

    public var activeService: any ComicServiceProtocol {
        settings.serviceMode == .mockSanitized ? mockService : liveService
    }

    // Navigation & Active UI State
    public var selectedDestination: RootDestination = .browse
    public var selectedGallery: GallerySummary?
    public var browseNavigationPath: [GallerySummary] = []
    public var activeReaderRequest: ReaderSessionRequest?
    public var visibleBrowseGalleryIDs: Set<String> = []
    public var toastMessage: String?

    // Browse & Search State
    public var feedSource: FeedSource = .latest
    public var toplistTimeframe: ToplistTimeframe = .allTime
    public var searchFilter: SearchFilter = SearchFilter()
    public var browseState: LoadState<[GallerySummary]> = .idle
    public var nextCursor: String?
    public var isLoadingMore: Bool = false
    public var totalResultCount: Int = 0

    // Detail Cache (25-item bounded LRU)
    public var detailByID: [String: LoadState<GalleryDetail>] = [:]
    private var detailAccessOrder: [String] = []

    // Persisted Library Mirror
    public var settings: AppSettings = AppSettings()
    public var favoriteCategories: [FavoriteCategory] = []
    public var favorites: [String: FavoriteRecord] = [:]
    public var cloudFavoritesState: LoadState<[GallerySummary]> = .idle
    public var cloudFavoritesNextCursor: String?
    public var isLoadingMoreCloudFavorites: Bool = false
    public var cloudFavoriteCategories: [FavoriteCategory] = []
    public var cloudFavoriteCounts: [Int: Int] = [:]
    public var history: [HistoryEntry] = []
    public var readingProgress: [String: ReadingProgress] = [:]
    public var searchHistory: [String] = []
    public var quickSearches: [SavedQuickSearch] = []
    public var blockRules: [ContentBlockRule] = []
    public var offlineTasks: [OfflineDownloadTask] = []

    // Security, Session, Tag Translation & Network State
    public let tagTranslator: TagTranslationService = .shared
    public var tagTranslationStatus: TagTranslationStatus = TagTranslationService.shared.status()
    public var isSyncingTagDatabase: Bool = false
    public var lastTagSyncError: String? = nil
    public var cloudFavoriteSortOrder: CloudFavoriteSortOrder = .favoritedTime
    public var sessionStatus: SessionStatus = .mockActive
    public var imageLimits: ImageLimitsInfo?
    public var isAppLocked: Bool = false
    public var isDownloadQuotaTripped: Bool = false
    public var isOnCellularNetwork: Bool = false
    private let networkMonitor = NWPathMonitor()

    public var l10n: L10n {
        L10n(language: settings.language)
    }
    public var cacheStats: PageCacheStats = PageCacheStats(
        memoryEntryCount: 0,
        memoryBytes: 0,
        diskBytes: 0,
        activePrefetchCount: 0,
        cancelledPrefetchCount: 0
    )
    public var pageCacheStats: EHPageCacheStats = EHPageCacheStats(entryCount: 0, diskBytes: 0)

    private var browseTask: Task<Void, Never>?
    private var cloudFavoritesTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?

    public init(
        mockService: MockComicService = MockComicService(),
        credentialStore: any CredentialStoreProtocol = KeychainCredentialStore(),
        libraryDirectory: URL? = nil
    ) {
        let rootDir = libraryDirectory ?? DurableLibraryStore.defaultApplicationSupportDirectory()
        self.mockService = mockService
        self.credentialStore = credentialStore
        self.liveService = EHLiveService(credentialStore: credentialStore)
        self.productionService = AuthorizedProductionServiceBoundary(credentialStore: credentialStore)
        self.libraryStore = DurableLibraryStore(directoryURL: rootDir)
        self.pageCache = BoundedPageCache(
            maxMemoryBytes: 128 * 1024 * 1024,
            maxDiskBytes: 512 * 1024 * 1024,
            diskDirectory: rootDir.appendingPathComponent("PageCache", isDirectory: true)
        )
        self.downloadEngine = OfflineDownloadEngine(
            storageRoot: rootDir.appendingPathComponent("OfflineDownloads", isDirectory: true),
            libraryStore: self.libraryStore
        )
        networkMonitor.pathUpdateHandler = { [weak self] path in
            let cellular = path.usesInterfaceType(.cellular) && !path.usesInterfaceType(.wifi)
            Task { @MainActor [weak self] in
                self?.isOnCellularNetwork = cellular
            }
        }
        networkMonitor.start(queue: DispatchQueue(label: "ios-comic-client.network-monitor"))
    }

    // MARK: - Bootstrap

    public func bootstrap() async {
        let snapshot = await libraryStore.currentSnapshot()
        applySnapshot(snapshot)

        let baseCategories = await activeService.favoriteCategories
        self.favoriteCategories = baseCategories.map { cat in
            var copy = cat
            if let custom = snapshot.favoriteCategoryNames[cat.index] {
                copy.name = custom
            }
            return copy
        }

        // Seed initial mock favorites only on very first launch in mock mode
        if snapshot.favorites.isEmpty && snapshot.history.isEmpty && settings.serviceMode == .mockSanitized {
            let catalog = await mockService.allCatalogGalleries()
            for gallery in catalog {
                if let initialSlot = gallery.initialFavoriteCategory {
                    try? await libraryStore.setFavorite(gallery: gallery, categoryIndex: initialSlot)
                }
            }
            applySnapshot(await libraryStore.currentSnapshot())
        }

        await liveService.updatePageCacheMaxAgeMinutes(settings.pageCacheMaxAgeMinutes)
        await downloadEngine.updateQuotaBytes(Int64(settings.offlineStorageQuotaMB) * 1_048_576)
        await downloadEngine.updateRateLimit(
            concurrency: settings.downloadConcurrency,
            delayMs: settings.downloadDelayMs
        )
        await downloadEngine.restorePersistedTasks()
        self.offlineTasks = await downloadEngine.allTasks()
        self.isDownloadQuotaTripped = await downloadEngine.isQuotaCircuitTripped()
        self.isAppLocked = settings.appLockEnabled
        self.feedSource = settings.defaultStartupFeed
        await refreshSessionStatus()
        await refreshCacheStats()
        await loadBrowse(reset: true)

        // Runtime tag translation download & 3-day background refresh
        if settings.enableTagTranslation && tagTranslator.needsAutoRefresh() {
            Task { [weak self] in
                _ = await self?.syncTagTranslations(silent: true)
            }
        }
    }

    private func applySnapshot(_ snapshot: PersistedLibrarySnapshot) {
        self.settings = snapshot.settings
        self.favorites = snapshot.favorites
        self.history = snapshot.history
        self.readingProgress = snapshot.readingProgress
        self.searchHistory = snapshot.searchHistory
        self.quickSearches = snapshot.quickSearches
        self.blockRules = snapshot.blockRules
    }

    // MARK: - Browse & Pagination

    public func loadBrowse(reset: Bool = true, bypassCache: Bool = false) async {
        if bypassCache {
            await liveService.invalidateCatalogCache()
        }
        if reset {
            browseTask?.cancel()
            nextCursor = nil
            isLoadingMore = false
            browseState = .loading
        } else {
            guard nextCursor != nil, !isLoadingMore else { return }
            isLoadingMore = true
        }

        let currentSource = feedSource
        let currentFilter = searchFilter
        let currentTimeframe = toplistTimeframe
        let cursor = reset ? nil : nextCursor
        let rules = blockRules
        let service = activeService

        let task = Task {
            do {
                let page = try await service.fetchGalleries(
                    source: currentSource,
                    filter: currentFilter,
                    toplistTimeframe: currentTimeframe,
                    cursor: cursor,
                    pageSize: 10,
                    blockRules: rules
                )
                guard !Task.isCancelled else { return }

                let combined: [GallerySummary]
                if reset {
                    combined = page.items
                } else {
                    var existing = browseState.value ?? []
                    let seen = Set(existing.map(\.id))
                    existing.append(contentsOf: page.items.filter { !seen.contains($0.id) })
                    combined = existing
                }

                self.nextCursor = page.nextCursor
                self.totalResultCount = page.totalCount
                self.isLoadingMore = false
                if combined.isEmpty {
                    let msg = currentSource == .watched
                        ? "No galleries match your watched tags and active filters."
                        : "No galleries match the current search and filters."
                    self.browseState = .empty(msg)
                } else {
                    self.browseState = .loaded(combined)
                    if self.selectedGallery == nil, let first = combined.first {
                        self.selectedGallery = first
                    }
                }
            } catch let error as ComicServiceError {
                guard !Task.isCancelled else { return }
                self.isLoadingMore = false
                if reset {
                    self.browseState = .failed(error)
                } else {
                    self.showToast(error.localizedDescription)
                }
            } catch {
                guard !Task.isCancelled else { return }
                self.isLoadingMore = false
                if reset {
                    self.browseState = .failed(.unknown(error.localizedDescription))
                }
            }
        }
        browseTask = task
        await task.value
    }

    public func applyTagSearch(_ tag: ComicTag) async {
        searchFilter.keyword = tag.queryToken
        try? await libraryStore.recordSearchQuery(tag.queryToken)
        self.searchHistory = await libraryStore.currentSnapshot().searchHistory
        browseNavigationPath.removeAll()
        selectedDestination = .browse
        await loadBrowse(reset: true)
    }

    public func submitSearchQuery(_ query: String, navigateToBrowse: Bool = false) async {
        searchFilter.keyword = query
        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            try? await libraryStore.recordSearchQuery(query)
            self.searchHistory = await libraryStore.currentSnapshot().searchHistory
        }
        if navigateToBrowse {
            browseNavigationPath.removeAll()
            selectedDestination = .browse
        }
        await loadBrowse(reset: true)
    }

    public func clearSearchHistory() async {
        try? await libraryStore.clearSearchHistory()
        self.searchHistory = []
    }

    public func removeSearchHistoryEntry(_ entry: String) async {
        try? await libraryStore.removeSearchQuery(entry)
        self.searchHistory = await libraryStore.currentSnapshot().searchHistory
    }

    public func saveCurrentAsQuickSearch(name: String, filter: SearchFilter? = nil) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let item = SavedQuickSearch(name: trimmed, filter: filter ?? searchFilter)
        try? await libraryStore.saveQuickSearch(item)
        self.quickSearches = await libraryStore.currentSnapshot().quickSearches
        showToast("Saved quick search \"\(trimmed)\"")
    }

    public func applyQuickSearch(_ quickSearch: SavedQuickSearch) async {
        self.searchFilter = quickSearch.filter
        self.selectedDestination = .browse
        await loadBrowse(reset: true)
    }

    public func deleteQuickSearch(id: UUID) async {
        try? await libraryStore.deleteQuickSearch(id: id)
        self.quickSearches = await libraryStore.currentSnapshot().quickSearches
    }

    public func addBlockRule(kind: BlockRuleKind, pattern: String) async {
        let rule = ContentBlockRule(kind: kind, pattern: pattern)
        try? await libraryStore.upsertBlockRule(rule)
        self.blockRules = await libraryStore.currentSnapshot().blockRules
        await loadBrowse(reset: true)
        showToast("Added filter rule for \(pattern)")
    }

    public func toggleBlockRule(_ rule: ContentBlockRule) async {
        var updated = rule
        updated.isEnabled.toggle()
        try? await libraryStore.upsertBlockRule(updated)
        self.blockRules = await libraryStore.currentSnapshot().blockRules
        await loadBrowse(reset: true)
    }

    public func deleteBlockRule(id: UUID) async {
        try? await libraryStore.deleteBlockRule(id: id)
        self.blockRules = await libraryStore.currentSnapshot().blockRules
        await loadBrowse(reset: true)
    }

    // MARK: - Detail, Reading & History

    public func loadDetail(for gallery: GallerySummary, forceRefresh: Bool = false) async {
        await liveService.registerGallery(gallery)
        try? await libraryStore.recordHistoryOpen(gallery: gallery)
        let snap = await libraryStore.currentSnapshot()
        self.history = snap.history
        self.readingProgress = snap.readingProgress

        if !forceRefresh, case .loaded = detailByID[gallery.id] {
            return
        }
        detailByID[gallery.id] = .loading
        do {
            let detail: GalleryDetail
            if gallery.token.hasPrefix("mocktok") || settings.serviceMode == .mockSanitized {
                detail = try await mockService.fetchDetail(galleryID: gallery.id)
            } else {
                detail = try await liveService.fetchDetail(galleryID: gallery.id, bypassCache: forceRefresh)
            }
            detailByID[gallery.id] = .loaded(detail)
            detailAccessOrder.removeAll { $0 == gallery.id }
            detailAccessOrder.append(gallery.id)
            if detailAccessOrder.count > 25, let oldest = detailAccessOrder.first {
                detailAccessOrder.removeFirst()
                detailByID.removeValue(forKey: oldest)
            }
            await refreshCacheStats()
        } catch let error as ComicServiceError {
            detailByID[gallery.id] = .failed(error)
        } catch {
            detailByID[gallery.id] = .failed(.unknown(error.localizedDescription))
        }
    }

    public func openReader(for gallery: GallerySummary, startPage: Int? = nil) {
        Task { await liveService.registerGallery(gallery) }
        let targetPage = startPage ?? readingProgress[gallery.id]?.currentPageIndex ?? 0
        activeReaderRequest = ReaderSessionRequest(gallery: gallery, startPageIndex: targetPage)
    }

    public func updateReadingProgress(gallery: GallerySummary, pageIndex: Int) async {
        let progress = ReadingProgress(
            galleryID: gallery.id,
            currentPageIndex: pageIndex,
            totalPages: gallery.pageCount
        )
        readingProgress[gallery.id] = progress
        try? await libraryStore.saveProgress(progress, for: gallery)
        self.history = await libraryStore.currentSnapshot().history
    }

    public func removeHistory(galleryID: String) async {
        try? await libraryStore.removeHistoryEntry(galleryID: galleryID)
        self.history = await libraryStore.currentSnapshot().history
    }

    public func clearHistory(resetProgress: Bool = false) async {
        try? await libraryStore.clearHistory(alsoResetProgress: resetProgress)
        let snap = await libraryStore.currentSnapshot()
        self.history = snap.history
        self.readingProgress = snap.readingProgress
        showToast("Reading history cleared")
    }

    // MARK: - Favorites

    public func toggleFavorite(gallery: GallerySummary, categoryIndex: Int = 0) async {
        if favorites[gallery.id] != nil {
            try? await libraryStore.removeFavorite(galleryID: gallery.id)
            showToast("Removed from Favorites")
        } else {
            try? await libraryStore.setFavorite(gallery: gallery, categoryIndex: categoryIndex)
            let name = favoriteCategoryName(for: categoryIndex)
            showToast("Saved to \(name) (Local)")
        }
        self.favorites = await libraryStore.currentSnapshot().favorites
        ComicHaptics.success()
    }

    public func setFavorite(gallery: GallerySummary, categoryIndex: Int, note: String = "") async {
        try? await libraryStore.setFavorite(gallery: gallery, categoryIndex: categoryIndex, note: note)
        self.favorites = await libraryStore.currentSnapshot().favorites
        ComicHaptics.success()
        showToast("Saved to \(favoriteCategoryName(for: categoryIndex))")
    }

    public func moveFavorites(ids: Set<String>, toCategory index: Int) async {
        try? await libraryStore.moveFavorites(galleryIDs: ids, toCategoryIndex: index)
        self.favorites = await libraryStore.currentSnapshot().favorites
        showToast("Moved \(ids.count) item(s) to \(favoriteCategoryName(for: index))")
    }

    public func removeFavorites(ids: Set<String>) async {
        try? await libraryStore.removeFavorites(galleryIDs: ids)
        self.favorites = await libraryStore.currentSnapshot().favorites
        showToast("Removed \(ids.count) favorite(s)")
    }

    public func favoriteCategoryName(for index: Int) -> String {
        if settings.serviceMode == .authorizedProduction,
           let cloudCat = cloudFavoriteCategories.first(where: { $0.index == index }) {
            return cloudCat.name
        }
        return favoriteCategories.first(where: { $0.index == index })?.name ?? "Slot \(index)"
    }

    public func loadCloudFavorites(
        categoryIndex: Int?,
        query: String = "",
        reset: Bool = true
    ) async {
        guard settings.serviceMode == .authorizedProduction else { return }

        if reset {
            cloudFavoritesTask?.cancel()
            cloudFavoritesNextCursor = nil
            isLoadingMoreCloudFavorites = false
            cloudFavoritesState = .loading
        } else {
            guard cloudFavoritesNextCursor != nil, !isLoadingMoreCloudFavorites else { return }
            isLoadingMoreCloudFavorites = true
        }

        let cursor = reset ? nil : cloudFavoritesNextCursor
        let sortOrder = cloudFavoriteSortOrder
        let service = liveService

        let task = Task {
            do {
                let page = try await service.fetchCloudFavorites(
                    categoryIndex: categoryIndex,
                    query: query,
                    cursor: cursor,
                    sortOrder: sortOrder
                )
                guard !Task.isCancelled else { return }

                if !page.categories.isEmpty {
                    self.cloudFavoriteCategories = page.categories
                }
                if !page.countsBySlot.isEmpty {
                    self.cloudFavoriteCounts = page.countsBySlot
                }

                let combined: [GallerySummary]
                if reset {
                    combined = page.items
                } else {
                    var existing = self.cloudFavoritesState.value ?? []
                    let seen = Set(existing.map(\.id))
                    existing.append(contentsOf: page.items.filter { !seen.contains($0.id) })
                    combined = existing
                }

                self.cloudFavoritesNextCursor = page.nextCursor
                self.isLoadingMoreCloudFavorites = false
                if combined.isEmpty {
                    self.cloudFavoritesState = .empty("No cloud favorites found in this category.")
                } else {
                    self.cloudFavoritesState = .loaded(combined)
                }
            } catch let error as ComicServiceError {
                guard !Task.isCancelled else { return }
                self.isLoadingMoreCloudFavorites = false
                if reset {
                    self.cloudFavoritesState = .failed(error)
                } else {
                    self.showToast(error.localizedDescription)
                }
            } catch {
                guard !Task.isCancelled else { return }
                self.isLoadingMoreCloudFavorites = false
                if reset {
                    self.cloudFavoritesState = .failed(.unknown(error.localizedDescription))
                }
            }
        }
        cloudFavoritesTask = task
        await task.value
    }

    // MARK: - Offline Downloads

    public func startOfflineDownload(gallery: GallerySummary, label: String = "Default") async {
        do {
            _ = try await downloadEngine.enqueueDownload(gallery: gallery, label: label, service: activeService)
            await refreshOfflineTasks()
            ComicHaptics.success()
            showToast("Offline save started for \(gallery.title)")
            Task {
                await self.downloadEngine.waitForTaskToSettle(galleryID: gallery.id)
                await self.refreshOfflineTasks()
            }
        } catch {
            ComicHaptics.warning()
            showToast(error.localizedDescription)
        }
    }

    public func pauseOfflineDownload(galleryID: String) async {
        await downloadEngine.pause(galleryID: galleryID)
        await refreshOfflineTasks()
    }

    public func resumeOfflineDownload(galleryID: String) async {
        await downloadEngine.resume(galleryID: galleryID, service: activeService)
        await refreshOfflineTasks()
        Task {
            await self.downloadEngine.waitForTaskToSettle(galleryID: galleryID)
            await self.refreshOfflineTasks()
        }
    }

    public func cancelOfflineDownload(galleryID: String) async {
        await downloadEngine.cancel(galleryID: galleryID)
        await refreshOfflineTasks()
    }

    public func deleteOfflineDownload(galleryID: String) async {
        await downloadEngine.deleteDownload(galleryID: galleryID, removeFiles: true)
        await refreshOfflineTasks()
        showToast("Offline files removed")
    }

    public func refreshOfflineTasks() async {
        self.offlineTasks = await downloadEngine.allTasks()
        self.isDownloadQuotaTripped = await downloadEngine.isQuotaCircuitTripped()
    }

    // MARK: - Settings, Account, Security & Cache

    public func updateSettings(_ mutate: (inout AppSettings) -> Void) async {
        let oldMode = settings.serviceMode
        mutate(&settings)
        try? await libraryStore.saveSettings(settings)
        await liveService.updatePageCacheMaxAgeMinutes(settings.pageCacheMaxAgeMinutes)
        await downloadEngine.updateQuotaBytes(Int64(settings.offlineStorageQuotaMB) * 1_048_576)
        await downloadEngine.updateRateLimit(
            concurrency: settings.downloadConcurrency,
            delayMs: settings.downloadDelayMs
        )
        if !settings.visibleFeedOrder.contains(feedSource) {
            feedSource = settings.defaultStartupFeed
            await loadBrowse(reset: true)
        } else if oldMode != settings.serviceMode {
            await refreshSessionStatus()
            await loadBrowse(reset: true)
        }
    }

    public func configureAuthorizedAccount(endpointURLString: String, username: String, sessionToken: String) async -> String? {
        guard let url = URL(string: endpointURLString.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return "Invalid URL format."
        }
        let cleanUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanToken = sessionToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUser.isEmpty, !cleanToken.isEmpty else {
            return "Username and token are required."
        }
        do {
            let config = try AuthorizedEndpointConfiguration(baseURL: url, username: cleanUser)
            try await credentialStore.saveToken(cleanToken, forAccount: cleanUser)
            await productionService.configure(config)
            await refreshSessionStatus()
            showToast("Credentials stored securely in Keychain")
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    public func saveLiveEHSession(
        memberID: String,
        passHash: String,
        igneous: String? = nil,
        username: String,
        host: String = "e-hentai.org"
    ) async -> String? {
        let cleanID = memberID.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanHash = passHash.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanID.isEmpty, !cleanHash.isEmpty else {
            return "ipb_member_id and ipb_pass_hash are required."
        }
        let creds = EHSessionCredentials(
            memberID: cleanID,
            passHash: cleanHash,
            igneous: igneous?.trimmingCharacters(in: .whitespacesAndNewlines),
            username: cleanUser.isEmpty ? "Member \(cleanID)" : cleanUser,
            host: host
        )
        do {
            try await liveService.saveSession(creds)
            await refreshSessionStatus()
            if settings.serviceMode == .authorizedProduction {
                await loadBrowse(reset: true)
            }
            showToast("Session stored securely in iOS Keychain")
            return nil
        } catch {
            return LogRedactor.redact(error.localizedDescription)
        }
    }

    public var activeLiveHost: String {
        if case .authorized(_, let host, _) = sessionStatus {
            return host
        }
        return "e-hentai.org"
    }

    public var activeLiveHostLabel: String {
        if settings.serviceMode == .mockSanitized {
            return "Mock"
        }
        return activeLiveHost == "exhentai.org" ? "ExHentai" : "E-Hentai"
    }

    public func switchLiveHost(_ newHost: String) async -> String? {
        do {
            try await liveService.switchHost(newHost)
            await refreshSessionStatus()
            if settings.serviceMode == .authorizedProduction {
                await loadBrowse(reset: true)
                cloudFavoritesState = .idle
            }
            showToast("Switched site to \(newHost)")
            return nil
        } catch {
            let msg = newHost == "exhentai.org"
                ? "ExHentai requires a signed-in session with an authorized igneous cookie."
                : LogRedactor.redact(error.localizedDescription)
            showToast(msg)
            return msg
        }
    }

    public func signOut() async {
        await liveService.clearSession()
        try? await credentialStore.deleteAllTokens()
        await productionService.configure(nil)
        await refreshSessionStatus()
        showToast("Signed out and cleared Keychain credentials")
    }

    public func refreshSessionStatus() async {
        if settings.serviceMode == .mockSanitized {
            sessionStatus = .mockActive
            imageLimits = nil
        } else {
            sessionStatus = await liveService.currentSessionStatus()
        }
    }

    public func refreshImageLimits() async -> String? {
        guard settings.serviceMode == .authorizedProduction else {
            imageLimits = nil
            return nil
        }
        do {
            self.imageLimits = try await liveService.fetchImageLimits()
            return nil
        } catch {
            return LogRedactor.redact(error.localizedDescription)
        }
    }

    // MARK: - Full Comments, Posting, Cloud Favorite & Archive Inspection

    public func loadAllComments(for gallery: GallerySummary) async -> Result<[GalleryComment], ComicServiceError> {
        if gallery.token.hasPrefix("mocktok") || settings.serviceMode == .mockSanitized {
            return .success(gallery.comments)
        }
        await liveService.registerGallery(gallery)
        do {
            let comments = try await liveService.fetchAllComments(galleryID: gallery.id)
            return .success(comments)
        } catch let err as ComicServiceError {
            return .failure(err)
        } catch {
            return .failure(.unknown(LogRedactor.redact(error.localizedDescription)))
        }
    }

    public func postComment(for gallery: GallerySummary, text: String) async -> Result<[GalleryComment], ComicServiceError> {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 10 else {
            return .failure(.invalidFilter("Comment must be at least 10 characters."))
        }
        if gallery.token.hasPrefix("mocktok") || settings.serviceMode == .mockSanitized {
            let mockComment = GalleryComment(
                id: "mock-\(UUID().uuidString.prefix(6))",
                author: "You (Mock)",
                postedAt: Date(),
                score: 0,
                body: trimmed
            )
            var updated = gallery.comments
            updated.append(mockComment)
            showToast("Comment posted (Mock Mode)")
            return .success(updated)
        }
        await liveService.registerGallery(gallery)
        do {
            let updated = try await liveService.postComment(galleryID: gallery.id, text: trimmed)
            showToast("Comment posted")
            return .success(updated)
        } catch let err as ComicServiceError {
            return .failure(err)
        } catch {
            return .failure(.unknown(LogRedactor.redact(error.localizedDescription)))
        }
    }

    public func setCloudFavorite(gallery: GallerySummary, categoryIndex: Int?, note: String = "") async -> String? {
        guard settings.serviceMode == .authorizedProduction else {
            if let idx = categoryIndex {
                await setFavorite(gallery: gallery, categoryIndex: idx, note: note)
            } else {
                await toggleFavorite(gallery: gallery)
            }
            return nil
        }
        await liveService.registerGallery(gallery)
        do {
            try await liveService.updateCloudFavorite(galleryID: gallery.id, categoryIndex: categoryIndex, note: note)
            cloudFavoritesState = .idle
            if let idx = categoryIndex {
                showToast("Saved to Cloud \(favoriteCategoryName(for: idx))")
            } else {
                showToast("Removed from Cloud Favorites")
            }
            ComicHaptics.success()
            return nil
        } catch {
            let msg = LogRedactor.redact(error.localizedDescription)
            showToast(msg)
            return msg
        }
    }

    public func loadArchiveInfo(for gallery: GallerySummary) async -> Result<GalleryArchiveInfo, ComicServiceError> {
        if gallery.token.hasPrefix("mocktok") || settings.serviceMode == .mockSanitized {
            let sizeStr = ByteCountFormatter.string(fromByteCount: gallery.fileSizeBytes, countStyle: .file)
            let resSize = ByteCountFormatter.string(fromByteCount: max(gallery.fileSizeBytes / 2, 1_048_576), countStyle: .file)
            return .success(
                GalleryArchiveInfo(
                    galleryID: gallery.id,
                    archiverURL: nil,
                    options: [
                        ArchiveOption(resolution: .original, title: "Original Archive", costDescription: "Free! (Mock)", fileSizeDescription: sizeStr, isFree: true),
                        ArchiveOption(resolution: .resample, title: "Resample Archive", costDescription: "Free! (Mock)", fileSizeDescription: resSize, isFree: true)
                    ],
                    currentGP: "Mock Mode",
                    currentCredits: "0 Credits"
                )
            )
        }
        await liveService.registerGallery(gallery)
        do {
            let info = try await liveService.fetchArchiveInfo(galleryID: gallery.id)
            return .success(info)
        } catch let err as ComicServiceError {
            return .failure(err)
        } catch {
            return .failure(.unknown(LogRedactor.redact(error.localizedDescription)))
        }
    }

    public func requestArchiveDownload(for gallery: GallerySummary, resolution: ArchiveResolution) async -> Result<URL, ComicServiceError> {
        if gallery.token.hasPrefix("mocktok") || settings.serviceMode == .mockSanitized {
            showToast("Mock Mode: Offline page save is available directly via the Download button.")
            return .failure(.notConfiguredForProduction(reason: "Archive ZIP links require Live E-Hentai mode with an authorized account."))
        }
        await liveService.registerGallery(gallery)
        do {
            let url = try await liveService.requestArchiveDownloadURL(galleryID: gallery.id, resolution: resolution)
            return .success(url)
        } catch let err as ComicServiceError {
            return .failure(err)
        } catch {
            return .failure(.unknown(LogRedactor.redact(error.localizedDescription)))
        }
    }

    public func clearImageCache() async {
        await pageCache.clearAll()
        await refreshCacheStats()
        showToast("Image cache cleared (reading progress preserved)")
    }

    public func clearPageCache() async {
        await liveService.clearPageCache()
        detailByID.removeAll()
        detailAccessOrder.removeAll()
        await refreshCacheStats()
        showToast("Page HTML cache cleared")
    }

    public func refreshCacheStats() async {
        self.cacheStats = await pageCache.stats()
        self.pageCacheStats = await liveService.pageCacheStats()
    }

    public func wipeAllLocalData() async {
        await signOut()
        await pageCache.clearAll()
        await liveService.clearPageCache()
        await downloadEngine.clearAllDownloads()
        try? await libraryStore.resetAllData()
        selectedGallery = nil
        browseNavigationPath.removeAll()
        detailByID.removeAll()
        detailAccessOrder.removeAll()
        searchFilter = SearchFilter()
        applySnapshot(PersistedLibrarySnapshot())
        self.favoriteCategories = await activeService.favoriteCategories
        await liveService.updatePageCacheMaxAgeMinutes(settings.pageCacheMaxAgeMinutes)
        await downloadEngine.updateQuotaBytes(Int64(settings.offlineStorageQuotaMB) * 1_048_576)
        await downloadEngine.updateRateLimit(
            concurrency: settings.downloadConcurrency,
            delayMs: settings.downloadDelayMs
        )
        await refreshOfflineTasks()
        await refreshCacheStats()
        await loadBrowse(reset: true)
        showToast("All local data, cache, and credentials cleared")
    }

    public func unlockWithBiometrics() async {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            isAppLocked = false
            return
        }
        do {
            let granted = try await context.evaluatePolicy(
                .deviceOwnerAuthentication,
                localizedReason: "Unlock your private reading session."
            )
            if granted {
                isAppLocked = false
            }
        } catch {
            showToast("Authentication cancelled")
        }
    }

    public func showToast(_ message: String) {
        toastTask?.cancel()
        toastMessage = LogRedactor.redact(message)
        toastTask = Task {
            try? await Task.sleep(for: .seconds(2.4))
            guard !Task.isCancelled else { return }
            self.toastMessage = nil
        }
    }

    // MARK: - Tag Translation, Previews, Rating, Voting, Torrents, Stats, Image Search, MyTags, CBZ & Backup

    public func displayTag(_ tag: ComicTag) -> String {
        _ = tagTranslationStatus.totalTags
        return tagTranslator.displayLabel(for: tag, enabled: settings.enableTagTranslation)
    }

    public func displayNamespace(_ ns: String) -> String {
        _ = tagTranslationStatus.totalTags
        return settings.enableTagTranslation ? tagTranslator.translateNamespace(ns) : ns.capitalized
    }

    public func syncTagTranslations(silent: Bool = false, force: Bool = false) async -> String? {
        guard !isSyncingTagDatabase else { return nil }
        isSyncingTagDatabase = true
        lastTagSyncError = nil
        defer { isSyncingTagDatabase = false }
        do {
            let count = try await tagTranslator.syncFromRemote(force: force)
            self.tagTranslationStatus = tagTranslator.status()
            await DiagnosticLogBuffer.shared.record(category: "tags", message: "Synced \(count) tag translations")
            if !silent {
                showToast(
                    l10n.t(
                        en: "Synced \(count) Chinese tags",
                        zhHans: "已同步 \(count) 条中文标签",
                        zhHant: "已同步 \(count) 筆中文標籤",
                        ja: "\(count) 件のタグ翻訳を同期しました"
                    )
                )
            }
            return nil
        } catch {
            let msg = LogRedactor.redact(error.localizedDescription)
            self.lastTagSyncError = msg
            await DiagnosticLogBuffer.shared.record(category: "tags", message: "Sync failed: \(msg)")
            return msg
        }
    }

    public func clearTagTranslations() async {
        do {
            try tagTranslator.clearDownloadedDatabase()
            self.tagTranslationStatus = tagTranslator.status()
            self.lastTagSyncError = nil
            await DiagnosticLogBuffer.shared.record(category: "tags", message: "Cleared local tag translation database")
            showToast(
                l10n.t(
                    en: "Cleared local tag database",
                    zhHans: "已清除本地标签翻译库",
                    zhHant: "已清除本機標籤翻譯庫",
                    ja: "タグデータベースを削除しました"
                )
            )
        } catch {
            let msg = LogRedactor.redact(error.localizedDescription)
            self.lastTagSyncError = msg
        }
    }

    public func loadPreviewThumbnails(for gallery: GallerySummary, previewPage: Int) async -> [Int: GalleryPreviewThumbnail] {
        guard !gallery.token.hasPrefix("mocktok"), settings.serviceMode == .authorizedProduction else {
            return [:]
        }
        await liveService.registerGallery(gallery)
        do {
            let thumbs = try await liveService.fetchPreviewThumbnails(galleryID: gallery.id, previewPage: previewPage)
            if case .loaded(let existing) = detailByID[gallery.id] {
                var merged = existing.previewThumbnails
                for (k, v) in thumbs { merged[k] = v }
                detailByID[gallery.id] = .loaded(
                    GalleryDetail(
                        summary: existing.summary,
                        previewPageIndices: existing.previewPageIndices,
                        previewThumbnails: merged,
                        versionLinks: existing.versionLinks,
                        sourceMode: existing.sourceMode,
                        fetchedAt: existing.fetchedAt
                    )
                )
                return merged
            }
            return thumbs
        } catch {
            return await liveService.cachedPreviewThumbnails(galleryID: gallery.id)
        }
    }

    public func fetchPageAssetWithOptions(
        gallery: GallerySummary,
        pageIndex: Int,
        reloadWithAlternateNode: Bool,
        preferOriginal: Bool
    ) async throws -> ComicPageAsset {
        if gallery.token.hasPrefix("mocktok") || settings.serviceMode == .mockSanitized {
            return try await mockService.fetchPageAsset(galleryID: gallery.id, pageIndex: pageIndex)
        }
        await liveService.registerGallery(gallery)
        return try await liveService.fetchPageAsset(
            galleryID: gallery.id,
            pageIndex: pageIndex,
            reloadWithAlternateNode: reloadWithAlternateNode,
            preferOriginal: preferOriginal
        )
    }

    public func rateGallery(_ gallery: GallerySummary, rating: Double) async -> String? {
        if gallery.token.hasPrefix("mocktok") || settings.serviceMode == .mockSanitized {
            showToast(String(format: "Rated %.1f ★ (Mock)", rating))
            return nil
        }
        await liveService.registerGallery(gallery)
        do {
            let updated = try await liveService.rateGallery(galleryID: gallery.id, rating: rating)
            showToast(String(format: "Rated %.1f ★ (Avg %.2f)", rating, updated.average))
            ComicHaptics.success()
            return nil
        } catch {
            let msg = LogRedactor.redact(error.localizedDescription)
            showToast(msg)
            return msg
        }
    }

    public func voteComment(
        gallery: GallerySummary,
        commentID: String,
        vote: Int
    ) async -> Result<(score: Int, voteState: Int), ComicServiceError> {
        if gallery.token.hasPrefix("mocktok") || settings.serviceMode == .mockSanitized {
            return .success((score: vote, voteState: vote))
        }
        await liveService.registerGallery(gallery)
        do {
            let res = try await liveService.voteComment(galleryID: gallery.id, commentID: commentID, vote: vote)
            return .success(res)
        } catch let err as ComicServiceError {
            return .failure(err)
        } catch {
            return .failure(.unknown(LogRedactor.redact(error.localizedDescription)))
        }
    }

    public func editComment(
        gallery: GallerySummary,
        commentID: String,
        text: String
    ) async -> Result<[GalleryComment], ComicServiceError> {
        if gallery.token.hasPrefix("mocktok") || settings.serviceMode == .mockSanitized {
            showToast("Comment edited (Mock)")
            return .success(gallery.comments)
        }
        await liveService.registerGallery(gallery)
        do {
            let updated = try await liveService.editComment(galleryID: gallery.id, commentID: commentID, text: text)
            showToast("Comment updated")
            return .success(updated)
        } catch let err as ComicServiceError {
            return .failure(err)
        } catch {
            return .failure(.unknown(LogRedactor.redact(error.localizedDescription)))
        }
    }

    public func voteTag(gallery: GallerySummary, tag: ComicTag, vote: Int) async -> String? {
        if gallery.token.hasPrefix("mocktok") || settings.serviceMode == .mockSanitized {
            showToast(vote >= 0 ? "Upvoted \(displayTag(tag)) (Mock)" : "Downvoted \(displayTag(tag)) (Mock)")
            return nil
        }
        await liveService.registerGallery(gallery)
        do {
            try await liveService.voteTag(galleryID: gallery.id, tag: tag, vote: vote)
            showToast(vote >= 0 ? "Upvoted \(displayTag(tag))" : "Downvoted \(displayTag(tag))")
            ComicHaptics.success()
            return nil
        } catch {
            let msg = LogRedactor.redact(error.localizedDescription)
            showToast(msg)
            return msg
        }
    }

    public func loadTorrents(for gallery: GallerySummary) async -> Result<[GalleryTorrent], ComicServiceError> {
        if gallery.token.hasPrefix("mocktok") || settings.serviceMode == .mockSanitized {
            return .success([
                GalleryTorrent(
                    id: "mock-torrent-1",
                    name: "\(gallery.title) [Mock].zip",
                    sizeDescription: ByteCountFormatter.string(fromByteCount: gallery.fileSizeBytes, countStyle: .file),
                    seeds: 14,
                    peers: 2,
                    downloads: 238,
                    postedAt: "2026-12-01",
                    uploader: gallery.uploader,
                    downloadURL: nil,
                    magnetURI: "magnet:?xt=urn:btih:0000000000000000000000000000000000000000"
                )
            ])
        }
        await liveService.registerGallery(gallery)
        do {
            return .success(try await liveService.fetchTorrents(galleryID: gallery.id))
        } catch let err as ComicServiceError {
            return .failure(err)
        } catch {
            return .failure(.unknown(LogRedactor.redact(error.localizedDescription)))
        }
    }

    public func loadGalleryStats(for gallery: GallerySummary) async -> Result<GalleryStatsInfo, ComicServiceError> {
        if gallery.token.hasPrefix("mocktok") || settings.serviceMode == .mockSanitized {
            return .success(
                GalleryStatsInfo(
                    visitsAllTime: "12,480",
                    visitsPastYear: "6,210",
                    visitsPastMonth: "1,420",
                    visitsYesterday: "184",
                    rankAllTime: "#420",
                    rankPastYear: "#128",
                    rankPastMonth: "#34",
                    rankYesterday: "#12",
                    favoritesCount: "892"
                )
            )
        }
        await liveService.registerGallery(gallery)
        do {
            return .success(try await liveService.fetchGalleryStats(galleryID: gallery.id))
        } catch let err as ComicServiceError {
            return .failure(err)
        } catch {
            return .failure(.unknown(LogRedactor.redact(error.localizedDescription)))
        }
    }

    public func searchByImage(
        data: Data,
        filename: String = "lookup.jpg",
        options: ImageSearchOptions = ImageSearchOptions()
    ) async {
        guard settings.serviceMode == .authorizedProduction else {
            showToast("Image search requires Live E-Hentai mode")
            return
        }
        browseTask?.cancel()
        nextCursor = nil
        isLoadingMore = false
        browseState = .loading
        selectedDestination = .browse
        do {
            let page = try await liveService.searchByImage(imageData: data, filename: filename, options: options)
            self.nextCursor = page.nextCursor
            self.totalResultCount = page.totalCount
            if page.items.isEmpty {
                self.browseState = .empty("No matching galleries found for this image.")
            } else {
                self.browseState = .loaded(page.items)
            }
            showToast("Found \(page.items.count) matching galleries")
        } catch let err as ComicServiceError {
            self.browseState = .failed(err)
        } catch {
            self.browseState = .failed(.unknown(LogRedactor.redact(error.localizedDescription)))
        }
    }

    public func openGalleryByInput(_ input: String) async -> Result<GallerySummary, ComicServiceError> {
        guard let ref = EHHTMLParser.parseGalleryURL(input) else {
            return .failure(.invalidFilter("Invalid gallery URL or GID/Token format."))
        }
        if settings.serviceMode == .mockSanitized {
            return .failure(.notConfiguredForProduction(reason: "Switch to Live E-Hentai mode to open gallery URLs."))
        }
        do {
            let detail = try await liveService.openGalleryByRef(ref)
            detailByID[detail.summary.id] = .loaded(detail)
            return .success(detail.summary)
        } catch let err as ComicServiceError {
            return .failure(err)
        } catch {
            return .failure(.unknown(LogRedactor.redact(error.localizedDescription)))
        }
    }

    public func resetImageLimitsConfirmed() async -> String? {
        guard settings.serviceMode == .authorizedProduction else { return nil }
        do {
            self.imageLimits = try await liveService.resetImageLimits()
            showToast("Image viewing limit reset")
            ComicHaptics.success()
            return nil
        } catch {
            let msg = LogRedactor.redact(error.localizedDescription)
            showToast(msg)
            return msg
        }
    }

    public func loadMyTags(tagSetNo: Int = 1) async -> Result<MyTagsPageData, ComicServiceError> {
        guard settings.serviceMode == .authorizedProduction else {
            return .failure(.notConfiguredForProduction(reason: "My Tags requires Live E-Hentai mode."))
        }
        do {
            return .success(try await liveService.fetchMyTags(tagSetNo: tagSetNo))
        } catch let err as ComicServiceError {
            return .failure(err)
        } catch {
            return .failure(.unknown(LogRedactor.redact(error.localizedDescription)))
        }
    }

    public func addMyTag(
        tag: String,
        isWatched: Bool,
        isHidden: Bool,
        weight: Int = 10,
        tagSetNo: Int = 1
    ) async -> Result<MyTagsPageData, ComicServiceError> {
        do {
            let data = try await liveService.addMyTag(
                tag: tag,
                isWatched: isWatched,
                isHidden: isHidden,
                weight: weight,
                tagSetNo: tagSetNo
            )
            showToast("Added \(tag) to My Tags")
            return .success(data)
        } catch let err as ComicServiceError {
            return .failure(err)
        } catch {
            return .failure(.unknown(LogRedactor.redact(error.localizedDescription)))
        }
    }

    public func deleteMyTag(tagID: Int, tagSetNo: Int = 1) async -> Result<MyTagsPageData, ComicServiceError> {
        do {
            let data = try await liveService.deleteMyTag(tagID: tagID, tagSetNo: tagSetNo)
            showToast("Removed tag from My Tags")
            return .success(data)
        } catch let err as ComicServiceError {
            return .failure(err)
        } catch {
            return .failure(.unknown(LogRedactor.redact(error.localizedDescription)))
        }
    }

    public func batchModifyCloudFavorites(ids: Set<String>, action: String) async -> String? {
        guard settings.serviceMode == .authorizedProduction, !ids.isEmpty else { return nil }
        do {
            try await liveService.batchModifyCloudFavorites(galleryIDs: Array(ids), action: action)
            cloudFavoritesState = .idle
            showToast("Updated \(ids.count) cloud favorite(s)")
            ComicHaptics.success()
            return nil
        } catch {
            let msg = LogRedactor.redact(error.localizedDescription)
            showToast(msg)
            return msg
        }
    }

    public func downloadAndImportArchive(
        for gallery: GallerySummary,
        resolution: ArchiveResolution
    ) async -> Result<OfflineDownloadTask, ComicServiceError> {
        guard settings.serviceMode == .authorizedProduction else {
            return .failure(.notConfiguredForProduction(reason: "Archive downloads require Live E-Hentai mode."))
        }
        await liveService.registerGallery(gallery)
        do {
            let redirectURL = try await liveService.requestArchiveDownloadURL(galleryID: gallery.id, resolution: resolution)
            let zipData = try await liveService.downloadArchiveData(from: redirectURL)
            let pages = try LocalArchiveManager.extractImageEntries(from: zipData)
            let task = try await downloadEngine.importExtractedPages(gallery: gallery, pages: pages, label: "Archive")
            await refreshOfflineTasks()
            ComicHaptics.success()
            showToast("Imported \(pages.count) pages from Archive")
            return .success(task)
        } catch let err as ComicServiceError {
            return .failure(err)
        } catch {
            return .failure(.unknown(LogRedactor.redact(error.localizedDescription)))
        }
    }

    public func importLocalArchive(from fileURL: URL) async -> Result<OfflineDownloadTask, Error> {
        let accessed = fileURL.startAccessingSecurityScopedResource()
        defer { if accessed { fileURL.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: fileURL)
            let pages = try LocalArchiveManager.extractImageEntries(from: data)
            let title = fileURL.deletingPathExtension().lastPathComponent
            let localID = "local-\(Int(Date().timeIntervalSince1970))-\(abs(title.hashValue % 100_000))"
            let summary = GallerySummary(
                id: localID,
                token: "localcbz",
                title: title.isEmpty ? "Local Archive" : title,
                subtitle: "Imported CBZ/ZIP",
                category: .misc,
                uploader: "Local File",
                publishedAt: Date(),
                pageCount: pages.count,
                fileSizeBytes: Int64(data.count),
                language: "Local",
                rating: 0,
                ratingCount: 0,
                coverAspectRatio: 0.71,
                coverPalette: ["#1E3A8A", "#2563EB"],
                coverStyle: "local_archive",
                coverURL: nil,
                isPopular: false,
                rankPosition: nil,
                isWatched: false,
                initialFavoriteCategory: nil,
                tags: [ComicTag(namespace: "other", name: "local archive")],
                comments: []
            )
            let task = try await downloadEngine.importExtractedPages(gallery: summary, pages: pages, label: "Local CBZ")
            await refreshOfflineTasks()
            ComicHaptics.success()
            showToast("Imported \(pages.count) pages from \(summary.title)")
            return .success(task)
        } catch {
            return .failure(error)
        }
    }

    public func exportOfflineCBZ(galleryID: String) async -> Result<URL, Error> {
        do {
            let url = try await downloadEngine.exportCBZArchive(galleryID: galleryID)
            return .success(url)
        } catch {
            return .failure(error)
        }
    }

    public func exportLibraryBackupData() async throws -> Data {
        try await libraryStore.exportBackupJSON()
    }

    public func importLibraryBackupData(_ data: Data) async throws {
        let restored = try await libraryStore.importBackupJSON(data)
        applySnapshot(restored)
        await liveService.updatePageCacheMaxAgeMinutes(settings.pageCacheMaxAgeMinutes)
        await downloadEngine.updateQuotaBytes(Int64(settings.offlineStorageQuotaMB) * 1_048_576)
        await downloadEngine.updateRateLimit(
            concurrency: settings.downloadConcurrency,
            delayMs: settings.downloadDelayMs
        )
        await refreshOfflineTasks()
        showToast("Backup restored successfully")
        ComicHaptics.success()
    }

    public func exportDiagnosticLogText() async -> String {
        await DiagnosticLogBuffer.shared.exportText()
    }
}
