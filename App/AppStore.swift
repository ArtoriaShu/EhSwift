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
    case account = "Account"
    case settings = "Settings"

    public var id: String { rawValue }

    public var systemImage: String {
        switch self {
        case .browse: "books.vertical"
        case .favorites: "heart"
        case .history: "clock.arrow.circlepath"
        case .downloads: "arrow.down.circle"
        case .account: "person.crop.circle"
        case .settings: "gearshape"
        }
    }
}

public struct ReaderSessionRequest: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let gallery: GallerySummary
    public let startPageIndex: Int
    public let isExplicitStartPage: Bool

    public init(gallery: GallerySummary, startPageIndex: Int, isExplicitStartPage: Bool = false) {
        self.id = "\(gallery.id)-\(startPageIndex)"
        self.gallery = gallery
        self.startPageIndex = max(0, min(startPageIndex, max(gallery.pageCount - 1, 0)))
        self.isExplicitStartPage = isExplicitStartPage
    }
}

/// Stable macOS multi-window reader identity. Equality and hashing use `galleryID` only so
/// reopening the same gallery (even after metadata refresh or progress change) always focuses
/// the existing reader window instead of creating a duplicate window.
public struct ReaderWindowDescriptor: Codable, Hashable, Sendable {
    public let galleryID: String
    public let gallery: GallerySummary

    public init(gallery: GallerySummary) {
        self.galleryID = gallery.id
        self.gallery = gallery
    }

    public static func == (lhs: ReaderWindowDescriptor, rhs: ReaderWindowDescriptor) -> Bool {
        lhs.galleryID == rhs.galleryID
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(galleryID)
    }
}

public struct PendingMacReaderOpen: Equatable, Sendable {
    public let id: UUID
    public let descriptor: ReaderWindowDescriptor

    public init(descriptor: ReaderWindowDescriptor) {
        self.id = UUID()
        self.descriptor = descriptor
    }
}

public struct ReaderPageJumpCommand: Equatable, Sendable {
    public let id: UUID
    public let galleryID: String
    public let pageIndex: Int

    public init(galleryID: String, pageIndex: Int) {
        self.id = UUID()
        self.galleryID = galleryID
        self.pageIndex = max(0, pageIndex)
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
        liveService
    }

    // Navigation & Active UI State
    public var selectedDestination: RootDestination = .browse
    public var selectedGallery: GallerySummary?
    public var browseNavigationPath: [GallerySummary] = []
    public var activeReaderRequest: ReaderSessionRequest?
    public var pendingMacReaderOpen: PendingMacReaderOpen?
    public var pendingReaderJump: ReaderPageJumpCommand?
    public var visibleBrowseGalleryIDs: Set<String> = []
    public var toastMessage: String?
    public var lockScreenToastMessage: String?

    // Browse & Search State
    public var feedSource: FeedSource = .latest
    public var toplistTimeframe: ToplistTimeframe = .allTime
    public var searchFilter: SearchFilter = SearchFilter()
    public var browseState: LoadState<[GallerySummary]> = .idle
    public var nextCursor: String?
    public var activeImageSearchNextURL: URL?
    public var isImageSearchActive: Bool = false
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
    public var sessionStatus: SessionStatus = .signedOut
    public var imageLimits: ImageLimitsInfo?
    public private(set) var isBootstrapping: Bool = true
    public private(set) var hasBootstrapped: Bool = false
    private var bootstrapTask: Task<Void, Never>? = nil
    public var isAppLocked: Bool = false
    public private(set) var lockEpoch: UInt64 = 0
    public private(set) var libraryWipeEpoch: UInt64 = 0
    public private(set) var isWipingLibrary: Bool = false
    public private(set) var sessionRevision: UInt64 = 0
    public var isApplicationInactiveForPrivacy: Bool = false
    public var isDownloadQuotaTripped: Bool = false
    public var isOnCellularNetwork: Bool = false
    public var pendingCellularActionTitle: String? = nil
    private var pendingCellularAction: (() async -> Void)? = nil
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
        #if os(macOS)
        ComicPlatform.isExportAuthorized = { [weak self] in
            guard let self else { return false }
            return !self.isBootstrapping && !self.isAppLocked && !self.isWipingLibrary
        }
        #endif
    }

    // MARK: - Bootstrap

    public func bootstrap() async {
        if hasBootstrapped {
            isBootstrapping = false
            return
        }
        if let existingTask = bootstrapTask {
            await existingTask.value
            return
        }
        let task = Task { @MainActor in
            await self.performInitialBootstrap()
        }
        bootstrapTask = task
        await task.value
        bootstrapTask = nil
    }

    private func performInitialBootstrap() async {
        let snapshot = await libraryStore.currentSnapshot()
        applySnapshot(snapshot)

        // Mock Mode has been removed; migrate any legacy persisted settings directly to Live E-Hentai.
        if settings.serviceMode != .authorizedProduction {
            settings.serviceMode = .authorizedProduction
            try? await libraryStore.saveSettings(settings)
        }

        // Enforce persisted App Lock policy fail-closed before exposing any scene UI.
        if settings.appLockEnabled {
            lockEpoch &+= 1
            isAppLocked = true
        } else {
            isAppLocked = false
        }

        let baseCategories = await activeService.favoriteCategories
        self.favoriteCategories = baseCategories.map { cat in
            var copy = cat
            if let custom = snapshot.favoriteCategoryNames[cat.index] {
                copy.name = custom
            }
            return copy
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
        self.feedSource = settings.defaultStartupFeed
        self.hasBootstrapped = true
        self.isBootstrapping = false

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
            activeImageSearchNextURL = nil
            isImageSearchActive = false
            isLoadingMore = false
            browseState = .loading
        } else {
            guard (nextCursor != nil || activeImageSearchNextURL != nil), !isLoadingMore else { return }
            isLoadingMore = true
            if browseState.value == nil {
                browseState = .loading
            }
        }

        let currentSource = feedSource
        let currentFilter = searchFilter
        let currentTimeframe = toplistTimeframe
        let cursor = reset ? nil : nextCursor
        let imageNextURL = reset ? nil : activeImageSearchNextURL
        let rules = blockRules
        let service = activeService
        let hadNoItemsBefore = reset || (browseState.value?.isEmpty ?? true)

        let task = Task {
            do {
                var page: GalleryPageResult
                var nextImageURL: URL? = nil
                if let imageNextURL {
                    let cont = try await self.liveService.fetchCatalogContinuation(url: imageNextURL, blockRules: rules)
                    page = cont.page
                    nextImageURL = cont.nextPageURL
                } else {
                    page = try await service.fetchGalleries(
                        source: currentSource,
                        filter: currentFilter,
                        toplistTimeframe: currentTimeframe,
                        cursor: cursor,
                        pageSize: 10,
                        blockRules: rules
                    )
                    // On E-Hentai /watched, the newest range slice can contain 0 matches while earlier
                    // slices (via `nextCursor`) do contain watched galleries. Auto-advance up to 5 empty slices.
                    if hadNoItemsBefore && currentSource == .watched && page.items.isEmpty && !page.hasNoWatchedTags {
                        var hops = 0
                        while page.items.isEmpty,
                              !page.hasNoWatchedTags,
                              let next = page.nextCursor,
                              hops < 5 {
                            try Task.checkCancellation()
                            hops += 1
                            page = try await service.fetchGalleries(
                                source: currentSource,
                                filter: currentFilter,
                                toplistTimeframe: currentTimeframe,
                                cursor: next,
                                pageSize: 10,
                                blockRules: rules
                            )
                        }
                    }
                }
                guard !Task.isCancelled else { return }

                var combined: [GallerySummary]
                if reset {
                    combined = page.items
                } else {
                    var existing = browseState.value ?? []
                    let seen = Set(existing.map(\.id))
                    existing.append(contentsOf: page.items.filter { !seen.contains($0.id) })
                    combined = existing
                }
                if !reset && currentFilter.sortOption != .newest {
                    combined = currentFilter.applySort(to: combined, preserveDefaultOrder: true)
                }

                self.nextCursor = page.nextCursor
                if imageNextURL != nil {
                    self.activeImageSearchNextURL = nextImageURL
                }
                self.totalResultCount = page.totalCount
                self.isLoadingMore = false
                if combined.isEmpty {
                    let msg: String
                    if page.hasNoWatchedTags {
                        msg = l10n.t(
                            en: "Add a watched tag in Account → My Tags and make sure its tag set is enabled on the site.",
                            zhHans: "请在「账号 → 我的标签」添加关注标签，并确认该标签组已在网站上启用。",
                            zhHant: "請在「帳號 → 我的標籤」新增關注標籤，並確認該標籤組已在網站上啟用。",
                            ja: "「アカウント → マイタグ」でウォッチタグを追加し、サイトでそのタグセットが有効か確認してください。"
                        )
                    } else if currentSource == .watched {
                        msg = l10n.t(
                            en: "No galleries match your watched tags and active filters.",
                            zhHans: "没有符合当前关注标签和筛选条件的画廊。",
                            zhHant: "沒有符合目前關注標籤與篩選條件的畫廊。",
                            ja: "ウォッチタグと現在のフィルターに一致するギャラリーはありません。"
                        )
                    } else {
                        msg = l10n.t(
                            en: "No galleries match the current search and filters.",
                            zhHans: "没有符合当前搜索和筛选条件的画廊。",
                            zhHant: "沒有符合目前搜尋與篩選條件的畫廊。",
                            ja: "現在の検索・フィルター条件に一致するギャラリーはありません。"
                        )
                    }
                    self.browseState = .empty(msg)
                } else {
                    self.browseState = .loaded(combined)
                    #if os(iOS)
                    if self.selectedGallery == nil, let first = combined.first {
                        self.selectedGallery = first
                    }
                    #endif
                }
            } catch let error as ComicServiceError {
                guard !Task.isCancelled else { return }
                self.isLoadingMore = false
                if reset {
                    self.browseState = .failed(error)
                } else {
                    self.showToast(l10n.serviceErrorMessage(error))
                }
                await refreshSessionIfExpired(error)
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
        if feedSource == .popular || feedSource == .toplist {
            feedSource = .latest
        }
        try? await libraryStore.recordSearchQuery(tag.queryToken)
        self.searchHistory = await libraryStore.currentSnapshot().searchHistory
        browseNavigationPath.removeAll()
        selectedDestination = .browse
        await loadBrowse(reset: true)
    }

    public func submitSearchQuery(_ query: String, navigateToBrowse: Bool = false) async {
        searchFilter.keyword = query
        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if feedSource == .popular || feedSource == .toplist {
                feedSource = .latest
            }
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

    public func saveCurrentAsQuickSearch(name: String, filter: SearchFilter? = nil, feedSource scope: FeedSource? = nil) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let item = SavedQuickSearch(name: trimmed, filter: filter ?? searchFilter, feedSource: scope ?? feedSource)
        try? await libraryStore.saveQuickSearch(item)
        self.quickSearches = await libraryStore.currentSnapshot().quickSearches
        showToast(
            l10n.t(
                en: "Saved quick search \"\(trimmed)\"",
                zhHans: "已保存快捷搜索「\(trimmed)」",
                zhHant: "已儲存快捷搜尋「\(trimmed)」",
                ja: "クイック検索「\(trimmed)」を保存しました"
            )
        )
    }

    public func applyQuickSearch(_ quickSearch: SavedQuickSearch) async {
        self.searchFilter = quickSearch.filter
        if let savedSource = quickSearch.feedSource {
            self.feedSource = savedSource
        } else if feedSource == .popular || feedSource == .toplist {
            self.feedSource = .latest
        }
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
        showToast(
            l10n.t(
                en: "Added filter rule for \(pattern)",
                zhHans: "已添加屏蔽规则：\(pattern)",
                zhHant: "已新增封鎖規則：\(pattern)",
                ja: "ブロックルールを追加しました: \(pattern)"
            )
        )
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
            await refreshSessionIfExpired(error)
        } catch {
            detailByID[gallery.id] = .failed(.unknown(error.localizedDescription))
        }
    }

    public func openReader(for gallery: GallerySummary, startPage: Int? = nil) {
        guard !isBootstrapping && !isAppLocked && !isWipingLibrary else { return }
        Task { await liveService.registerGallery(gallery) }
        #if os(macOS)
        if let startPage {
            let clamped = max(0, min(startPage, max(gallery.pageCount - 1, 0)))
            pendingReaderJump = ReaderPageJumpCommand(galleryID: gallery.id, pageIndex: clamped)
        }
        pendingMacReaderOpen = PendingMacReaderOpen(descriptor: ReaderWindowDescriptor(gallery: gallery))
        #else
        let targetPage = startPage ?? readingProgress[gallery.id]?.currentPageIndex ?? 0
        activeReaderRequest = ReaderSessionRequest(
            gallery: gallery,
            startPageIndex: targetPage,
            isExplicitStartPage: startPage != nil
        )
        #endif
    }

    public func consumePendingMacReaderOpen() -> ReaderWindowDescriptor? {
        let pending = pendingMacReaderOpen
        pendingMacReaderOpen = nil
        return pending?.descriptor
    }

    public func consumePendingReaderJump(for galleryID: String) -> Int? {
        guard let jump = pendingReaderJump, jump.galleryID == galleryID else { return nil }
        pendingReaderJump = nil
        return jump.pageIndex
    }

    public func updateReadingProgress(gallery: GallerySummary, pageIndex: Int, wipeEpoch: UInt64? = nil) async {
        guard !isAppLocked && !isWipingLibrary else { return }
        if let wipeEpoch, wipeEpoch != libraryWipeEpoch {
            return
        }
        let progress = ReadingProgress(
            galleryID: gallery.id,
            currentPageIndex: pageIndex,
            totalPages: gallery.pageCount
        )
        readingProgress[gallery.id] = progress
        try? await libraryStore.saveProgress(progress, for: gallery)
        guard !isWipingLibrary else { return }
        if let wipeEpoch, wipeEpoch != libraryWipeEpoch {
            return
        }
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
        showToast(l10n.t(en: "Reading history cleared", zhHans: "已清空阅读历史", zhHant: "已清空閱讀歷史", ja: "閲覧履歴を消去しました"))
    }

    // MARK: - Favorites

    public func toggleFavorite(gallery: GallerySummary, categoryIndex: Int = 0) async {
        if favorites[gallery.id] != nil {
            try? await libraryStore.removeFavorite(galleryID: gallery.id)
            showToast(l10n.t(en: "Removed from Favorites", zhHans: "已取消收藏", zhHant: "已取消收藏", ja: "お気に入りから削除しました"))
        } else {
            try? await libraryStore.setFavorite(gallery: gallery, categoryIndex: categoryIndex)
            let name = favoriteCategoryName(for: categoryIndex)
            showToast(
                l10n.t(
                    en: "Saved to \(name) (Local)",
                    zhHans: "已保存到本地「\(name)」",
                    zhHant: "已儲存到本機「\(name)」",
                    ja: "ローカル「\(name)」に保存しました"
                )
            )
        }
        self.favorites = await libraryStore.currentSnapshot().favorites
        ComicHaptics.success()
    }

    public func setFavorite(gallery: GallerySummary, categoryIndex: Int, note: String? = nil) async {
        try? await libraryStore.setFavorite(gallery: gallery, categoryIndex: categoryIndex, note: note)
        self.favorites = await libraryStore.currentSnapshot().favorites
        ComicHaptics.success()
        let name = favoriteCategoryName(for: categoryIndex)
        showToast(
            l10n.t(
                en: "Saved to \(name)",
                zhHans: "已保存到「\(name)」",
                zhHant: "已儲存到「\(name)」",
                ja: "「\(name)」に保存しました"
            )
        )
    }

    public func moveFavorites(ids: Set<String>, toCategory index: Int) async {
        try? await libraryStore.moveFavorites(galleryIDs: ids, toCategoryIndex: index)
        self.favorites = await libraryStore.currentSnapshot().favorites
        let name = favoriteCategoryName(for: index)
        showToast(
            l10n.t(
                en: "Moved \(ids.count) item(s) to \(name)",
                zhHans: "已将 \(ids.count) 项移动到「\(name)」",
                zhHant: "已將 \(ids.count) 項移動到「\(name)」",
                ja: "\(ids.count) 件を「\(name)」へ移動しました"
            )
        )
    }

    public func removeFavorites(ids: Set<String>) async {
        try? await libraryStore.removeFavorites(galleryIDs: ids)
        self.favorites = await libraryStore.currentSnapshot().favorites
        showToast(
            l10n.t(
                en: "Removed \(ids.count) favorite(s)",
                zhHans: "已移除 \(ids.count) 项收藏",
                zhHant: "已移除 \(ids.count) 項收藏",
                ja: "\(ids.count) 件のお気に入りを削除しました"
            )
        )
    }

    public func favoriteCategoryName(for index: Int) -> String {
        if settings.serviceMode == .authorizedProduction,
           let cloudCat = cloudFavoriteCategories.first(where: { $0.index == index }) {
            return l10n.favoriteCategoryDisplayName(cloudCat)
        }
        if let localCat = favoriteCategories.first(where: { $0.index == index }) {
            return l10n.favoriteCategoryDisplayName(localCat)
        }
        return l10n.t(en: "Favorites \(index)", zhHans: "收藏夹 \(index)", zhHant: "收藏夾 \(index)", ja: "お気に入り \(index)")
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

                self.cloudFavoritesNextCursor = page.nextCursor == cursor ? nil : page.nextCursor
                self.isLoadingMoreCloudFavorites = false
                if combined.isEmpty {
                    let message = if self.cloudFavoritesNextCursor != nil {
                        l10n.t(
                            en: "This page is empty. Load the next page to keep looking.",
                            zhHans: "这一页没有收藏，可以继续加载下一页。",
                            zhHant: "這一頁沒有收藏，可以繼續載入下一頁。",
                            ja: "このページにお気に入りはありません。次のページを読み込めます。"
                        )
                    } else {
                        l10n.t(
                            en: "No cloud favorites found in this category.",
                            zhHans: "该分组下暂无云端收藏。",
                            zhHant: "此分組下暫無雲端收藏。",
                            ja: "このカテゴリにクラウドお気に入りはありません。"
                        )
                    }
                    self.cloudFavoritesState = .empty(message)
                } else {
                    self.cloudFavoritesState = .loaded(combined)
                }
            } catch let error as ComicServiceError {
                guard !Task.isCancelled else { return }
                self.isLoadingMoreCloudFavorites = false
                if reset {
                    self.cloudFavoritesState = .failed(error)
                } else {
                    self.showToast(l10n.serviceErrorMessage(error))
                }
                await refreshSessionIfExpired(error)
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

    public func confirmPendingCellularDownload() async {
        let action = pendingCellularAction
        pendingCellularAction = nil
        pendingCellularActionTitle = nil
        await action?()
    }

    public func cancelPendingCellularDownload() {
        pendingCellularAction = nil
        pendingCellularActionTitle = nil
    }

    private func shouldRequireCellularConfirmation(isMock: Bool, bypassWarning: Bool) -> Bool {
        !bypassWarning && !isMock && settings.serviceMode == .authorizedProduction && settings.warnOnCellularDownload && isOnCellularNetwork
    }

    public func startOfflineDownload(gallery: GallerySummary, label: String = "Default", bypassCellularWarning: Bool = false) async {
        let isMock = gallery.token.hasPrefix("mocktok") || settings.serviceMode == .mockSanitized
        if shouldRequireCellularConfirmation(isMock: isMock, bypassWarning: bypassCellularWarning) {
            pendingCellularActionTitle = gallery.title
            pendingCellularAction = { [weak self] in
                await self?.startOfflineDownload(gallery: gallery, label: label, bypassCellularWarning: true)
            }
            return
        }
        if !isMock {
            await liveService.registerGallery(gallery)
        }
        let service: any ComicServiceProtocol = isMock ? mockService : activeService
        do {
            _ = try await downloadEngine.enqueueDownload(gallery: gallery, label: label, service: service)
            await refreshOfflineTasks()
            ComicHaptics.success()
            showToast(
                l10n.t(
                    en: "Offline save started for \(gallery.title)",
                    zhHans: "已开始离线保存：\(gallery.title)",
                    zhHant: "已開始離線儲存：\(gallery.title)",
                    ja: "オフライン保存を開始しました: \(gallery.title)"
                )
            )
            Task {
                await self.downloadEngine.waitForTaskToSettle(galleryID: gallery.id)
                await self.refreshOfflineTasks()
            }
        } catch let err as ComicServiceError {
            ComicHaptics.warning()
            showToast(l10n.serviceErrorMessage(err))
        } catch {
            ComicHaptics.warning()
            showToast(LogRedactor.redact(error.localizedDescription))
        }
    }

    public func pauseOfflineDownload(galleryID: String) async {
        await downloadEngine.pause(galleryID: galleryID)
        await refreshOfflineTasks()
    }

    public func resumeOfflineDownload(galleryID: String, bypassCellularWarning: Bool = false) async {
        let storedTask = await downloadEngine.task(for: galleryID)
        let isMock = storedTask?.gallery.token.hasPrefix("mocktok") == true || settings.serviceMode == .mockSanitized
        if shouldRequireCellularConfirmation(isMock: isMock, bypassWarning: bypassCellularWarning) {
            pendingCellularActionTitle = storedTask?.gallery.title ?? galleryID
            pendingCellularAction = { [weak self] in
                await self?.resumeOfflineDownload(galleryID: galleryID, bypassCellularWarning: true)
            }
            return
        }
        if let gallery = storedTask?.gallery, !isMock {
            await liveService.registerGallery(gallery)
        }
        let service: any ComicServiceProtocol = isMock ? mockService : activeService
        await downloadEngine.resume(galleryID: galleryID, service: service)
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
        showToast(l10n.t(en: "Offline files removed", zhHans: "已删除离线文件", zhHant: "已刪除離線檔案", ja: "オフラインファイルを削除しました"))
    }

    public func refreshOfflineTasks() async {
        self.offlineTasks = await downloadEngine.allTasks()
        self.isDownloadQuotaTripped = await downloadEngine.isQuotaCircuitTripped()
    }

    // MARK: - Settings, Account, Security & Cache

    public func updateSettings(_ mutate: (inout AppSettings) -> Void) async {
        guard !isAppLocked else { return }
        mutate(&settings)
        settings.serviceMode = .authorizedProduction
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
            let capturedLockEpoch = lockEpoch
            guard !isAppLocked else {
                return l10n.t(en: "Session is locked.", zhHans: "应用已锁定。", zhHant: "應用程式已鎖定。", ja: "セッションはロックされています。")
            }
            try creds.validate()
            await resetSessionScopedUIState()
            guard !isAppLocked && lockEpoch == capturedLockEpoch else {
                return l10n.t(en: "Session is locked.", zhHans: "应用已锁定。", zhHant: "應用程式已鎖定。", ja: "セッションはロックされています。")
            }
            try await liveService.saveSession(creds)
            await finalizeSessionTransition()
            await refreshSessionStatus()
            if settings.serviceMode == .authorizedProduction {
                await loadBrowse(reset: true)
            }
            showToast(
                ComicPlatform.isMacOS
                    ? l10n.t(en: "Session stored securely in macOS Keychain", zhHans: "会话凭据已安全存入 macOS 钥匙串", zhHant: "連線憑據已安全存入 macOS 鑰匙圈", ja: "セッションを macOS キーチェーンに保存しました")
                    : l10n.t(en: "Session stored securely in iOS Keychain", zhHans: "会话凭据已安全存入 iOS 钥匙串", zhHant: "連線憑據已安全存入 iOS 鑰匙圈", ja: "セッションを Keychain に保存しました")
            )
            return nil
        } catch let err as ComicServiceError {
            return l10n.serviceErrorMessage(err)
        } catch {
            return LogRedactor.redact(error.localizedDescription)
        }
    }

    public var activeLiveHost: String {
        switch sessionStatus {
        case .authorized(_, let host, _), .expired(_, let host): host
        case .signedOut, .mockActive: "e-hentai.org"
        }
    }

    public var activeLiveHostLabel: String {
        activeLiveHost == "exhentai.org" ? "ExHentai" : "E-Hentai"
    }

    public func switchLiveHost(_ newHost: String) async -> String? {
        let capturedLockEpoch = lockEpoch
        guard !isAppLocked else {
            return l10n.t(en: "Session is locked.", zhHans: "应用已锁定。", zhHant: "應用程式已鎖定。", ja: "セッションはロックされています。")
        }
        do {
            await resetSessionScopedUIState()
            guard !isAppLocked && lockEpoch == capturedLockEpoch else {
                return l10n.t(en: "Session is locked.", zhHans: "应用已锁定。", zhHant: "應用程式已鎖定。", ja: "セッションはロックされています。")
            }
            try await liveService.switchHost(newHost)
            await finalizeSessionTransition()
            await refreshSessionStatus()
            if settings.serviceMode == .authorizedProduction {
                await loadBrowse(reset: true)
            }
            showToast(
                l10n.t(
                    en: "Switched site to \(newHost)",
                    zhHans: "已切换站点至 \(newHost)",
                    zhHant: "已切換站點至 \(newHost)",
                    ja: "サイトを \(newHost) に切り替えました"
                )
            )
            return nil
        } catch {
            let msg = newHost == "exhentai.org"
                ? l10n.t(
                    en: "ExHentai requires a signed-in session with an authorized igneous cookie.",
                    zhHans: "访问 ExHentai 需要已登录且包含有效 igneous Cookie 的账号。",
                    zhHant: "存取 ExHentai 需要已登入且包含有效 igneous Cookie 的帳號。",
                    ja: "ExHentai には有効な igneous Cookie を含むログイン済みセッションが必要です。"
                )
                : LogRedactor.redact(error.localizedDescription)
            showToast(msg)
            return msg
        }
    }

    public func signOut() async {
        await resetSessionScopedUIState()
        await liveService.clearSession()
        try? await credentialStore.deleteAllTokens()
        await productionService.configure(nil)
        await finalizeSessionTransition()
        await refreshSessionStatus()
        await refreshCacheStats()
        if settings.serviceMode == .authorizedProduction {
            await loadBrowse(reset: true)
        }
        showToast(l10n.t(en: "Signed out and cleared Keychain credentials", zhHans: "已退出登录并清除钥匙串凭据", zhHant: "已登出並清除鑰匙圈憑據", ja: "サインアウトして Keychain の認証情報を消去しました"))
    }

    private func finalizeSessionTransition() async {
        sessionRevision &+= 1
        await liveService.clearPageCache()
        await pageCache.clearAll()
        ReaderRenderedImageCache.shared.removeAll()
    }

    private func resetSessionScopedUIState() async {
        sessionRevision &+= 1
        browseTask?.cancel()
        cloudFavoritesTask?.cancel()
        await downloadEngine.pauseAllActiveDownloads()
        self.offlineTasks = await downloadEngine.allTasks()
        detailByID.removeAll()
        detailAccessOrder.removeAll()
        cloudFavoritesState = .idle
        cloudFavoritesNextCursor = nil
        isLoadingMoreCloudFavorites = false
        cloudFavoriteCategories = []
        cloudFavoriteCounts = [:]
        imageLimits = nil
        selectedGallery = nil
        browseNavigationPath.removeAll()
        await liveService.clearPageCache()
        await pageCache.clearAll()
        ReaderRenderedImageCache.shared.removeAll()
    }

    public func refreshSessionStatus() async {
        let status = await liveService.currentSessionStatus()
        sessionStatus = status
        if case .expired = status { imageLimits = nil }
    }

    private func refreshSessionIfExpired(_ error: ComicServiceError) async {
        if error == .sessionExpired {
            await refreshSessionStatus()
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
        } catch let error as ComicServiceError {
            if error == .unauthorized {
                imageLimits = nil
            }
            await refreshSessionIfExpired(error)
            return l10n.serviceErrorMessage(error)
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
            showToast(l10n.t(en: "Comment posted (Mock Mode)", zhHans: "评论已发表（模拟模式）", zhHant: "評論已發表（模擬模式）", ja: "コメントを投稿しました（モック）"))
            return .success(updated)
        }
        await liveService.registerGallery(gallery)
        do {
            let updated = try await liveService.postComment(galleryID: gallery.id, text: trimmed)
            showToast(l10n.t(en: "Comment posted", zhHans: "评论已发表", zhHant: "評論已發表", ja: "コメントを投稿しました"))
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
                let name = favoriteCategoryName(for: idx)
                showToast(
                    l10n.t(
                        en: "Saved to Cloud \(name)",
                        zhHans: "已保存到云端「\(name)」",
                        zhHant: "已儲存到雲端「\(name)」",
                        ja: "クラウド「\(name)」に保存しました"
                    )
                )
            } else {
                showToast(l10n.t(en: "Removed from Cloud Favorites", zhHans: "已从云端收藏移除", zhHant: "已從雲端收藏移除", ja: "クラウドお気に入りから削除しました"))
            }
            ComicHaptics.success()
            return nil
        } catch let error as ComicServiceError {
            await refreshSessionIfExpired(error)
            let message = LogRedactor.redact(l10n.serviceErrorMessage(error))
            showToast(message)
            return message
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
        ReaderRenderedImageCache.shared.removeAll()
        await refreshCacheStats()
        showToast(l10n.t(en: "Image cache cleared (reading progress preserved)", zhHans: "已清除图片缓存（阅读进度已保留）", zhHant: "已清除圖片快取（閱讀進度已保留）", ja: "画像キャッシュを消去しました（閲覧進捗は保持）"))
    }

    public func clearPageCache() async {
        await liveService.clearPageCache()
        detailByID.removeAll()
        detailAccessOrder.removeAll()
        await refreshCacheStats()
        showToast(l10n.t(en: "Page HTML cache cleared", zhHans: "已清除详情/单图页缓存", zhHant: "已清除詳情/單圖頁快取", ja: "HTML ページキャッシュを消去しました"))
    }

    public func refreshCacheStats() async {
        self.cacheStats = await pageCache.stats()
        self.pageCacheStats = await liveService.pageCacheStats()
    }

    public func wipeAllLocalData() async {
        guard !isAppLocked && !isWipingLibrary else { return }
        isWipingLibrary = true
        libraryWipeEpoch &+= 1
        sessionRevision &+= 1
        activeReaderRequest = nil
        pendingMacReaderOpen = nil
        pendingReaderJump = nil
        defer {
            libraryWipeEpoch &+= 1
            sessionRevision &+= 1
            isWipingLibrary = false
        }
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
        showToast(l10n.t(en: "All local data, cache, and credentials cleared", zhHans: "已清除全部本地数据、缓存与凭据", zhHant: "已清除全部本地資料、快取與憑據", ja: "すべてのローカルデータ・キャッシュ・認証情報を消去しました"))
    }

    public func lockAppNow() {
        lockEpoch &+= 1
        isAppLocked = true
        toastTask?.cancel()
        toastTask = nil
        toastMessage = nil
        lockScreenToastMessage = nil
        #if os(macOS)
        ComicPlatform.cancelActiveSavePanels()
        #endif
    }

    public func canAuthenticateDeviceOwner() -> Bool {
        let context = LAContext()
        var error: NSError?
        return context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error)
    }

    public func unlockWithBiometrics() async {
        let capturedEpoch = lockEpoch
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            // Fail closed: never clear isAppLocked when device authentication is unavailable.
            showLockScreenToast(
                ComicPlatform.isMacOS
                    ? l10n.t(
                        en: "Touch ID or Mac login password is unavailable. Configure authentication in System Settings to unlock.",
                        zhHans: "无法使用触控 ID 或 Mac 登录密码，请先在“系统设置”中配置身份验证后再解锁。",
                        zhHant: "無法使用 Touch ID 或 Mac 登入密碼，請先在「系統設定」中設定驗證後再解鎖。",
                        ja: "Touch ID または Mac のパスワードが利用できません。システム設定で認証を有効にしてください。"
                    )
                    : l10n.t(
                        en: "Device passcode or biometrics are unavailable. Enable a device passcode in iOS Settings to unlock.",
                        zhHans: "无法使用生物识别或设备密码，请先在系统设置中开启设备密码后再解锁。",
                        zhHant: "無法使用生物辨識或裝置密碼，請先在系統設定中開啟裝置密碼後再解鎖。",
                        ja: "生体認証またはパスコードが利用できません。設定でパスコードを有効にしてください。"
                    )
            )
            return
        }
        do {
            let granted = try await context.evaluatePolicy(
                .deviceOwnerAuthentication,
                localizedReason: l10n.t(en: "Unlock your private reading session.", zhHans: "解锁您的隐私阅读会话。", zhHant: "解鎖您的隱私閱讀連線。", ja: "プライベート閲覧のロックを解除します。")
            )
            if granted && lockEpoch == capturedEpoch {
                lockScreenToastMessage = nil
                isAppLocked = false
            }
        } catch {
            showLockScreenToast(l10n.t(en: "Authentication cancelled", zhHans: "已取消身份验证", zhHant: "已取消身分驗證", ja: "認証をキャンセルしました"))
        }
    }

    public func showToast(_ message: String) {
        guard !isAppLocked else { return }
        toastTask?.cancel()
        toastMessage = LogRedactor.redact(message)
        toastTask = Task {
            try? await Task.sleep(for: .seconds(2.4))
            guard !Task.isCancelled else { return }
            self.toastMessage = nil
        }
    }

    public func showLockScreenToast(_ message: String) {
        toastTask?.cancel()
        lockScreenToastMessage = LogRedactor.redact(message)
        toastTask = Task {
            try? await Task.sleep(for: .seconds(2.4))
            guard !Task.isCancelled else { return }
            self.lockScreenToastMessage = nil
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
            let formatted = String(format: "%.1f", rating)
            showToast(l10n.t(en: "Rated \(formatted) ★ (Mock)", zhHans: "已评分 \(formatted) ★（模拟）", zhHant: "已評分 \(formatted) ★（模擬）", ja: "\(formatted) ★ と評価しました（モック）"))
            return nil
        }
        await liveService.registerGallery(gallery)
        do {
            let updated = try await liveService.rateGallery(galleryID: gallery.id, rating: rating)
            let ratedStr = String(format: "%.1f", rating)
            let avgStr = String(format: "%.2f", updated.average)
            showToast(l10n.t(en: "Rated \(ratedStr) ★ (Avg \(avgStr))", zhHans: "已评分 \(ratedStr) ★（均分 \(avgStr)）", zhHant: "已評分 \(ratedStr) ★（均分 \(avgStr)）", ja: "\(ratedStr) ★ で評価（平均 \(avgStr)）"))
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
            showToast(l10n.t(en: "Comment edited (Mock)", zhHans: "评论已修改（模拟）", zhHant: "評論已修改（模擬）", ja: "コメントを編集しました（モック）"))
            return .success(gallery.comments)
        }
        await liveService.registerGallery(gallery)
        do {
            let updated = try await liveService.editComment(galleryID: gallery.id, commentID: commentID, text: text)
            showToast(l10n.t(en: "Comment updated", zhHans: "评论已更新", zhHant: "評論已更新", ja: "コメントを更新しました"))
            return .success(updated)
        } catch let err as ComicServiceError {
            return .failure(err)
        } catch {
            return .failure(.unknown(LogRedactor.redact(error.localizedDescription)))
        }
    }

    public func voteTag(gallery: GallerySummary, tag: ComicTag, vote: Int) async -> String? {
        let tagLabel = displayTag(tag)
        if gallery.token.hasPrefix("mocktok") || settings.serviceMode == .mockSanitized {
            showToast(
                vote >= 0
                    ? l10n.t(en: "Upvoted \(tagLabel) (Mock)", zhHans: "已赞成标签「\(tagLabel)」（模拟）", zhHant: "已贊成標籤「\(tagLabel)」（模擬）", ja: "タグ「\(tagLabel)」に賛成（モック）")
                    : l10n.t(en: "Downvoted \(tagLabel) (Mock)", zhHans: "已反对标签「\(tagLabel)」（模拟）", zhHant: "已反對標籤「\(tagLabel)」（模擬）", ja: "タグ「\(tagLabel)」に反対（モック）")
            )
            return nil
        }
        await liveService.registerGallery(gallery)
        do {
            try await liveService.voteTag(galleryID: gallery.id, tag: tag, vote: vote)
            showToast(
                vote >= 0
                    ? l10n.t(en: "Upvoted \(tagLabel)", zhHans: "已赞成标签「\(tagLabel)」", zhHant: "已贊成標籤「\(tagLabel)」", ja: "タグ「\(tagLabel)」に賛成しました")
                    : l10n.t(en: "Downvoted \(tagLabel)", zhHans: "已反对标签「\(tagLabel)」", zhHant: "已反對標籤「\(tagLabel)」", ja: "タグ「\(tagLabel)」に反対しました")
            )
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
            showToast(l10n.t(en: "Image search requires Live E-Hentai mode", zhHans: "以图搜图需要切换到 E-Hentai 实时模式", zhHant: "以圖搜圖需要切換到 E-Hentai 即時模式", ja: "画像検索にはライブ E-Hentai モードが必要です"))
            return
        }
        browseTask?.cancel()
        nextCursor = nil
        activeImageSearchNextURL = nil
        isImageSearchActive = true
        isLoadingMore = false
        browseState = .loading
        selectedDestination = .browse
        let rules = blockRules

        let task = Task {
            do {
                let result = try await self.liveService.searchByImage(
                    imageData: data,
                    filename: filename,
                    options: options,
                    blockRules: rules
                )
                guard !Task.isCancelled else { return }
                self.nextCursor = result.page.nextCursor
                self.activeImageSearchNextURL = result.nextPageURL
                self.totalResultCount = result.page.totalCount
                if result.page.items.isEmpty {
                    self.browseState = .empty(l10n.t(en: "No matching galleries found for this image.", zhHans: "未找到与此图片匹配的画廊。", zhHant: "找不到與此圖片相符的畫廊。", ja: "この画像に一致するギャラリーは見つかりませんでした。"))
                } else {
                    self.browseState = .loaded(result.page.items)
                }
                showToast(l10n.t(en: "Found \(result.page.items.count) matching galleries", zhHans: "找到 \(result.page.items.count) 个匹配画廊", zhHant: "找到 \(result.page.items.count) 個相符畫廊", ja: "\(result.page.items.count) 件の一致するギャラリーが見つかりました"))
            } catch let err as ComicServiceError {
                guard !Task.isCancelled else { return }
                self.browseState = .failed(err)
            } catch {
                guard !Task.isCancelled else { return }
                self.browseState = .failed(.unknown(LogRedactor.redact(error.localizedDescription)))
            }
        }
        browseTask = task
        await task.value
    }

    public func openGalleryByInput(_ input: String) async -> Result<GallerySummary, ComicServiceError> {
        guard let ref = EHHTMLParser.parseGalleryURL(input) else {
            return .failure(.invalidFilter(l10n.t(en: "Invalid gallery URL or GID/Token format.", zhHans: "画廊链接或 GID/Token 格式无效。", zhHant: "畫廊連結或 GID/Token 格式無效。", ja: "ギャラリー URL または GID/Token の形式が正しくありません。")))
        }
        if settings.serviceMode == .mockSanitized {
            return .failure(.notConfiguredForProduction(reason: l10n.t(en: "Switch to Live E-Hentai mode to open gallery URLs.", zhHans: "请切换到 E-Hentai 实时模式以通过链接打开画廊。", zhHant: "請切換到 E-Hentai 即時模式以透過連結開啟畫廊。", ja: "URL から開くにはライブ E-Hentai モードに切り替えてください。")))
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
            showToast(l10n.t(en: "Image viewing limit reset", zhHans: "图片浏览配额已重置", zhHant: "圖片瀏覽配額已重置", ja: "画像閲覧上限をリセットしました"))
            ComicHaptics.success()
            return nil
        } catch let error as ComicServiceError {
            await refreshSessionIfExpired(error)
            let message = LogRedactor.redact(l10n.serviceErrorMessage(error))
            showToast(message)
            return message
        } catch {
            let msg = LogRedactor.redact(error.localizedDescription)
            showToast(msg)
            return msg
        }
    }

    public func loadMyTags(tagSetNo: Int = 1) async -> Result<MyTagsPageData, ComicServiceError> {
        guard settings.serviceMode == .authorizedProduction else {
            return .failure(.notConfiguredForProduction(reason: l10n.t(en: "My Tags requires Live E-Hentai mode.", zhHans: "我的标签需要切换到 E-Hentai 实时模式。", zhHant: "我的標籤需要切換到 E-Hentai 即時模式。", ja: "マイタグにはライブ E-Hentai モードが必要です。")))
        }
        do {
            return .success(try await liveService.fetchMyTags(tagSetNo: tagSetNo))
        } catch let err as ComicServiceError {
            await refreshSessionIfExpired(err)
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
            if feedSource == .watched, settings.serviceMode == .authorizedProduction {
                Task { await loadBrowse(reset: true) }
            }
            showToast(l10n.t(en: "Added \(tag) to My Tags", zhHans: "已添加「\(tag)」到我的标签", zhHant: "已新增「\(tag)」到我的標籤", ja: "「\(tag)」をマイタグに追加しました"))
            return .success(data)
        } catch let err as ComicServiceError {
            await refreshSessionIfExpired(err)
            return .failure(err)
        } catch {
            return .failure(.unknown(LogRedactor.redact(error.localizedDescription)))
        }
    }

    public func deleteMyTag(tagID: Int, tagSetNo: Int = 1) async -> Result<MyTagsPageData, ComicServiceError> {
        do {
            let data = try await liveService.deleteMyTag(tagID: tagID, tagSetNo: tagSetNo)
            if feedSource == .watched, settings.serviceMode == .authorizedProduction {
                Task { await loadBrowse(reset: true) }
            }
            showToast(l10n.t(en: "Removed tag from My Tags", zhHans: "已从我的标签移除", zhHant: "已從我的標籤移除", ja: "マイタグから削除しました"))
            return .success(data)
        } catch let err as ComicServiceError {
            await refreshSessionIfExpired(err)
            return .failure(err)
        } catch {
            return .failure(.unknown(LogRedactor.redact(error.localizedDescription)))
        }
    }

    public func batchModifyCloudFavorites(
        ids: Set<String>,
        action: String,
        activeCategoryIndex: Int? = nil,
        activeQuery: String = ""
    ) async -> String? {
        guard settings.serviceMode == .authorizedProduction, !ids.isEmpty else { return nil }
        do {
            try await liveService.batchModifyCloudFavorites(
                galleryIDs: Array(ids),
                action: action,
                activeCategoryIndex: activeCategoryIndex,
                activeQuery: activeQuery
            )
            cloudFavoritesState = .idle
            showToast(l10n.t(en: "Updated \(ids.count) cloud favorite(s)", zhHans: "已更新 \(ids.count) 项云端收藏", zhHant: "已更新 \(ids.count) 項雲端收藏", ja: "\(ids.count) 件のクラウドお気に入りを更新しました"))
            ComicHaptics.success()
            return nil
        } catch let err as ComicServiceError {
            await refreshSessionIfExpired(err)
            let msg = l10n.serviceErrorMessage(err)
            showToast(msg)
            return msg
        } catch {
            let msg = LogRedactor.redact(error.localizedDescription)
            showToast(msg)
            return msg
        }
    }

    public func downloadAndImportArchive(
        for gallery: GallerySummary,
        resolution: ArchiveResolution,
        bypassCellularWarning: Bool = false
    ) async -> Result<OfflineDownloadTask, ComicServiceError> {
        guard settings.serviceMode == .authorizedProduction else {
            return .failure(.notConfiguredForProduction(reason: l10n.t(en: "Archive downloads require Live E-Hentai mode.", zhHans: "归档下载需要 E-Hentai 实时模式。", zhHant: "歸檔下載需要 E-Hentai 即時模式。", ja: "アーカイブダウンロードにはライブ E-Hentai モードが必要です。")))
        }
        if shouldRequireCellularConfirmation(isMock: false, bypassWarning: bypassCellularWarning) {
            return .failure(.serviceBlocked(reason: l10n.t(
                en: "Cellular download warning is enabled. Switch to Wi-Fi or disable the cellular warning in Settings to download archives.",
                zhHans: "当前处于蜂窝网络且已开启流量提醒，请切换到 Wi-Fi 或在设置中关闭蜂窝下载提醒后再下载归档。",
                zhHant: "目前處於行動網路且已開啟流量提醒，請切換到 Wi-Fi 或在設定中關閉行動網路下載提醒後再下載歸檔。",
                ja: "モバイル通信時のダウンロード警告が有効です。Wi-Fi に切り替えるか設定を変更してください。"
            )))
        }
        await liveService.registerGallery(gallery)
        do {
            let redirectURL = try await liveService.requestArchiveDownloadURL(galleryID: gallery.id, resolution: resolution)
            let zipTempURL = try await liveService.downloadArchiveToTempFile(from: redirectURL)
            defer { try? FileManager.default.removeItem(at: zipTempURL) }
            let task = try await downloadEngine.importArchiveFile(gallery: gallery, zipFileURL: zipTempURL, label: "Archive")
            await liveService.clearPreparedArchiveURL(galleryID: gallery.id, resolution: resolution)
            await refreshOfflineTasks()
            ComicHaptics.success()
            showToast(l10n.t(en: "Imported \(task.gallery.pageCount) pages from Archive", zhHans: "已从归档导入 \(task.gallery.pageCount) 页", zhHant: "已從歸檔匯入 \(task.gallery.pageCount) 頁", ja: "アーカイブから \(task.gallery.pageCount) ページを読み込みました"))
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
            let title = fileURL.deletingPathExtension().lastPathComponent
            let localID = "local-\(UUID().uuidString.lowercased())"
            let summary = GallerySummary(
                id: localID,
                token: "localcbz",
                title: title.isEmpty ? "Local Archive" : title,
                subtitle: "Imported CBZ/ZIP",
                category: .misc,
                uploader: "Local File",
                publishedAt: Date(),
                pageCount: 1,
                fileSizeBytes: 0,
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
            let task = try await downloadEngine.importArchiveFile(gallery: summary, zipFileURL: fileURL, label: "Local CBZ")
            await refreshOfflineTasks()
            ComicHaptics.success()
            showToast(
                l10n.t(
                    en: "Imported \(task.gallery.pageCount) pages from \(summary.title)",
                    zhHans: "已导入「\(summary.title)」（共 \(task.gallery.pageCount) 页）",
                    zhHant: "已匯入「\(summary.title)」（共 \(task.gallery.pageCount) 頁）",
                    ja: "「\(summary.title)」から \(task.gallery.pageCount) ページを読み込みました"
                )
            )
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
        guard !isAppLocked else { throw ComicServiceError.unauthorized }
        return try await libraryStore.exportBackupJSON()
    }

    public func importLibraryBackupData(_ data: Data) async throws {
        guard !isAppLocked else { throw ComicServiceError.unauthorized }
        let restored = try await libraryStore.importBackupJSON(data)
        applySnapshot(restored)
        await liveService.updatePageCacheMaxAgeMinutes(settings.pageCacheMaxAgeMinutes)
        await downloadEngine.updateQuotaBytes(Int64(settings.offlineStorageQuotaMB) * 1_048_576)
        await downloadEngine.updateRateLimit(
            concurrency: settings.downloadConcurrency,
            delayMs: settings.downloadDelayMs
        )
        await refreshOfflineTasks()
        showToast(l10n.t(en: "Backup restored successfully", zhHans: "备份数据已成功恢复", zhHant: "備份資料已成功還原", ja: "バックアップを復元しました"))
        ComicHaptics.success()
    }

    public func exportDiagnosticLogText() async -> String {
        await DiagnosticLogBuffer.shared.exportText()
    }
}
