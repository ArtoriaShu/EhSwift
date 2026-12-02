import Foundation

// MARK: - Compliant Live E-Hentai Service Adapter (Strict HTTPS + System TLS + Keychain Cookies)

public struct EHSessionCredentials: Codable, Sendable, Equatable {
    public let memberID: String
    public let passHash: String
    public let igneous: String?
    public let username: String
    public let host: String

    public init(
        memberID: String,
        passHash: String,
        igneous: String? = nil,
        username: String,
        host: String = "e-hentai.org"
    ) {
        self.memberID = memberID
        self.passHash = passHash
        self.igneous = igneous
        self.username = username
        self.host = host
    }

    /// Strict cookie header containing ONLY user-authorized identity cookies (NEVER `nw=1`).
    public var cookieHeaderValue: String {
        var parts = [
            "ipb_member_id=\(memberID)",
            "ipb_pass_hash=\(passHash)"
        ]
        if let igneous, !igneous.isEmpty {
            parts.append("igneous=\(igneous)")
        }
        return parts.joined(separator: "; ")
    }
}

public struct EHCloudFavoritesPage: Sendable, Equatable {
    public let items: [GallerySummary]
    public let nextCursor: String?
    public let categories: [FavoriteCategory]
    public let countsBySlot: [Int: Int]

    public init(
        items: [GallerySummary],
        nextCursor: String?,
        categories: [FavoriteCategory],
        countsBySlot: [Int: Int]
    ) {
        self.items = items
        self.nextCursor = nextCursor
        self.categories = categories
        self.countsBySlot = countsBySlot
    }
}

/// Clean-room live E-Hentai client built strictly on Apple `URLSession` + direct HTML parsing
/// (zero `gdata` API calls during normal list browsing,
/// persistent disk+memory HTML page cache for `/g/` and `/s/`, and strict 509 quota detection).
/// Security & compliance guarantees:
/// - Strict HTTPS + system TLS/ATS validation only (zero `badCertificateCallback`, zero domain fronting).
/// - Zero Cloudflare/CAPTCHA bypass (surfaces `.serviceBlocked` transparently).
/// - Zero silent `nw=1` warning injection (surfaces `.contentWarningRequired` transparently).
/// - Zero unprompted background crawling.
/// - Credentials stored exclusively in Keychain via `CredentialStoreProtocol`.
public actor EHLiveService: ComicServiceProtocol {
    public nonisolated let mode: ServiceMode = .authorizedProduction
    public static let keychainAccountKey = "eh_live_session_v1"

    private let credentialStore: any CredentialStoreProtocol
    private let session: URLSession
    public let pageCache: EHPageCache
    private var baseHost: String = "e-hentai.org"
    private var lastBatchTimestamp: Date = .distantPast
    private let minBatchSpacingSeconds: TimeInterval = 0.50

    // In-memory metadata & link tables (populated directly from list & detail HTML)
    private var galleryCache: [String: GallerySummary] = [:]
    private var pageLinksByGallery: [String: [Int: URL]] = [:]
    private var previewThumbnailsByGallery: [String: [Int: GalleryPreviewThumbnail]] = [:]
    private var previewBatchSizeByGallery: [String: Int] = [:]
    private var archiverURLByGallery: [String: URL] = [:]
    private var versionLinksByGallery: [String: [GalleryVersionLink]] = [:]
    private var apiUIDByGallery: [String: Int64] = [:]
    private var apiKeyByGallery: [String: String] = [:]
    private var reloadKeyByPageKey: [String: String] = [:]

    public var favoriteCategories: [FavoriteCategory] {
        (0..<10).map { FavoriteCategory(index: $0, name: "Favorites \($0)", colorToken: Self.slotColor($0)) }
    }

    public init(
        credentialStore: any CredentialStoreProtocol,
        session: URLSession? = nil,
        pageCache: EHPageCache = EHPageCache()
    ) {
        self.credentialStore = credentialStore
        self.pageCache = pageCache
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 25
            config.timeoutIntervalForResource = 60
            config.httpShouldSetCookies = false
            config.tlsMinimumSupportedProtocolVersion = .TLSv12
            self.session = URLSession(configuration: config)
        }
    }

    public func updatePageCacheMaxAgeMinutes(_ minutes: Int) async {
        await pageCache.updateMaxAgeMinutes(minutes)
    }

    public func clearPageCache() async {
        await pageCache.clearAll()
    }

    public func pageCacheStats() async -> EHPageCacheStats {
        await pageCache.stats()
    }

    // MARK: - Session Lifecycle (Keychain-Backed)

    public func saveSession(_ credentials: EHSessionCredentials) async throws {
        guard credentials.host == "e-hentai.org" || credentials.host == "exhentai.org" else {
            throw ComicServiceError.notConfiguredForProduction(reason: "Unsupported host. Only https://e-hentai.org or https://exhentai.org is permitted.")
        }
        if credentials.host == "exhentai.org" {
            let cleanIgneous = credentials.igneous?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !cleanIgneous.isEmpty, cleanIgneous.lowercased() != "mystery" else {
                throw ComicServiceError.unauthorized
            }
        }
        let data = try JSONEncoder().encode(credentials)
        guard let encoded = String(data: data, encoding: .utf8) else {
            throw ComicServiceError.unknown("Failed to encode session credentials.")
        }
        try await credentialStore.saveToken(encoded, forAccount: Self.keychainAccountKey)
        self.baseHost = credentials.host
    }

    public func switchHost(_ newHost: String) async throws {
        guard newHost == "e-hentai.org" || newHost == "exhentai.org" else {
            throw ComicServiceError.notConfiguredForProduction(reason: "Unsupported host.")
        }
        guard let existing = await loadSession() else {
            if newHost == "exhentai.org" {
                throw ComicServiceError.unauthorized
            }
            self.baseHost = "e-hentai.org"
            return
        }
        let updated = EHSessionCredentials(
            memberID: existing.memberID,
            passHash: existing.passHash,
            igneous: existing.igneous,
            username: existing.username,
            host: newHost
        )
        try await saveSession(updated)
    }

    public func loadSession() async -> EHSessionCredentials? {
        guard let raw = try? await credentialStore.loadToken(forAccount: Self.keychainAccountKey),
              let data = raw.data(using: .utf8),
              let creds = try? JSONDecoder().decode(EHSessionCredentials.self, from: data) else {
            return nil
        }
        return creds
    }

    public func clearSession() async {
        try? await credentialStore.deleteToken(forAccount: Self.keychainAccountKey)
        self.baseHost = "e-hentai.org"
    }

    public func currentSessionStatus() async -> SessionStatus {
        if let creds = await loadSession() {
            return .authorized(username: creds.username, endpointHost: creds.host, expiresAt: nil)
        }
        return .signedOut
    }

    /// Registers a persisted gallery summary (e.g., from Favorites, History, or Downloads)
    /// so detail & page requests work seamlessly across app restarts.
    public func registerGallery(_ gallery: GallerySummary) {
        if galleryCache[gallery.id] == nil {
            galleryCache[gallery.id] = gallery
        }
    }

    // MARK: - Cloud Favorites Fetch (favorites.php)

    public func fetchCloudFavorites(
        categoryIndex: Int?,
        query: String = "",
        cursor: String? = nil,
        sortOrder: CloudFavoriteSortOrder? = nil
    ) async throws -> EHCloudFavoritesPage {
        guard let creds = await loadSession() else {
            throw ComicServiceError.unauthorized
        }

        var components = URLComponents()
        components.scheme = "https"
        components.host = creds.host
        components.path = "/favorites.php"

        var queryItems: [URLQueryItem] = []
        if let sortOrder {
            queryItems.append(URLQueryItem(name: "inline_set", value: "fs_\(sortOrder.rawValue)"))
        }
        if let categoryIndex, (0...9).contains(categoryIndex) {
            queryItems.append(URLQueryItem(name: "favcat", value: String(categoryIndex)))
        }
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedQuery.isEmpty {
            queryItems.append(URLQueryItem(name: "f_search", value: trimmedQuery))
        }
        if let cursor, !cursor.isEmpty {
            queryItems.append(URLQueryItem(name: "next", value: cursor))
        }
        if !queryItems.isEmpty {
            components.queryItems = queryItems
        }

        guard let url = components.url else {
            throw ComicServiceError.unknown("Failed to build favorites URL.")
        }

        let (html, statusCode) = try await fetchText(url: url, credentials: creds)
        if let blocked = EHHTMLParser.detectBlockedOrChallenge(html: html, statusCode: statusCode) {
            throw blocked
        }

        let parsed = EHHTMLParser.parseFavoritesPage(html: html)
        guard !parsed.catalog.refs.isEmpty else {
            return EHCloudFavoritesPage(
                items: [],
                nextCursor: nil,
                categories: parsed.categories,
                countsBySlot: parsed.countsBySlot
            )
        }

        let summaries = try await hydrateCatalogSummaries(
            parsed: parsed.catalog,
            limit: 50,
            rankStartOffset: 0,
            isPopular: false,
            isWatched: false,
            isToplist: false
        )

        return EHCloudFavoritesPage(
            items: summaries,
            nextCursor: parsed.catalog.nextCursor,
            categories: parsed.categories,
            countsBySlot: parsed.countsBySlot
        )
    }

    // MARK: - Catalog Fetch (Direct HTML Parsing — Zero gdata Calls in Standard Views)

    public func fetchGalleries(
        source: FeedSource,
        filter: SearchFilter,
        toplistTimeframe: ToplistTimeframe,
        cursor: String?,
        pageSize: Int,
        blockRules: [ContentBlockRule]
    ) async throws -> GalleryPageResult {
        if let validation = filter.validationError() {
            throw ComicServiceError.invalidFilter(validation)
        }

        let creds = await loadSession()
        // toplist.php is hosted exclusively on e-hentai.org even when signed into exhentai.org
        let activeHost = source == .toplist ? "e-hentai.org" : (creds?.host ?? "e-hentai.org")
        if source == .watched && creds == nil {
            throw ComicServiceError.unauthorized
        }

        let toplistPageIndex: Int? = if source == .toplist {
            if let cursor, cursor.hasPrefix("p:"), let parsedPage = Int(cursor.dropFirst(2)) {
                parsedPage
            } else {
                0
            }
        } else {
            nil
        }

        let url = try buildCatalogURL(
            host: activeHost,
            source: source,
            filter: filter,
            toplistTimeframe: toplistTimeframe,
            cursor: cursor
        )

        let (html, statusCode) = try await fetchText(url: url, credentials: creds)
        if let blocked = EHHTMLParser.detectBlockedOrChallenge(html: html, statusCode: statusCode) {
            throw blocked
        }

        let parsed = EHHTMLParser.parseCatalog(
            html: html,
            currentToplistPage: toplistPageIndex,
            isPopular: source == .popular,
            isWatched: source == .watched,
            isToplist: source == .toplist
        )
        guard !parsed.refs.isEmpty else {
            return GalleryPageResult(items: [], nextCursor: nil, totalCount: 0, sourceMode: mode)
        }

        let rankOffset = (toplistPageIndex ?? 0) * 50
        let summaries = try await hydrateCatalogSummaries(
            parsed: parsed,
            limit: 50,
            rankStartOffset: rankOffset,
            isPopular: source == .popular,
            isWatched: source == .watched,
            isToplist: source == .toplist
        )

        let filtered = summaries.filter { gallery in
            for rule in blockRules where rule.matches(gallery) {
                return false
            }
            return true
        }

        return GalleryPageResult(
            items: filtered,
            nextCursor: parsed.nextCursor,
            totalCount: parsed.totalCountEstimate ?? filtered.count,
            sourceMode: mode
        )
    }

    /// Hydrates list results directly from HTML-parsed metadata (zero `gdata` API requests in normal views).
    /// Only falls back to batched `gdata` if a specific ref could not be parsed from HTML.
    private func hydrateCatalogSummaries(
        parsed: EHCatalogParseResult,
        limit: Int,
        rankStartOffset: Int,
        isPopular: Bool,
        isWatched: Bool,
        isToplist: Bool
    ) async throws -> [GallerySummary] {
        let refsToLoad = Array(parsed.refs.prefix(limit))
        let htmlByID = Dictionary(uniqueKeysWithValues: parsed.galleries.map { ($0.id, $0) })

        var missingRefs: [EHGalleryRef] = []
        for ref in refsToLoad {
            if let fromHTML = htmlByID[ref.idString] {
                galleryCache[ref.idString] = mergeWithExistingDetailMetadata(fromHTML)
            } else if galleryCache[ref.idString] == nil {
                missingRefs.append(ref)
            }
        }

        if !missingRefs.isEmpty {
            _ = try await fetchGDataChunked(
                refs: missingRefs,
                rankStartOffset: rankStartOffset,
                isPopular: isPopular,
                isWatched: isWatched,
                isToplist: isToplist
            )
        }

        var ordered: [GallerySummary] = []
        for (idx, ref) in refsToLoad.enumerated() {
            guard let item = galleryCache[ref.idString] else { continue }
            if isToplist {
                let rank = htmlByID[ref.idString]?.rankPosition ?? (rankStartOffset + idx + 1)
                ordered.append(
                    GallerySummary(
                        id: item.id,
                        token: item.token,
                        title: item.title,
                        subtitle: item.subtitle,
                        category: item.category,
                        uploader: item.uploader,
                        publishedAt: item.publishedAt,
                        pageCount: item.pageCount,
                        fileSizeBytes: item.fileSizeBytes,
                        language: item.language,
                        rating: item.rating,
                        ratingCount: item.ratingCount,
                        coverAspectRatio: item.coverAspectRatio,
                        coverPalette: item.coverPalette,
                        coverStyle: item.coverStyle,
                        coverURL: item.coverURL,
                        isPopular: isPopular || item.isPopular,
                        rankPosition: rank,
                        isWatched: isWatched || item.isWatched,
                        initialFavoriteCategory: item.initialFavoriteCategory,
                        tags: item.tags,
                        comments: item.comments
                    )
                )
            } else {
                ordered.append(item)
            }
        }
        return ordered
    }

    private func mergeWithExistingDetailMetadata(_ fresh: GallerySummary) -> GallerySummary {
        guard let existing = galleryCache[fresh.id] else { return fresh }
        return GallerySummary(
            id: fresh.id,
            token: fresh.token,
            title: fresh.title,
            subtitle: existing.subtitle.isEmpty ? fresh.subtitle : existing.subtitle,
            category: fresh.category,
            uploader: fresh.uploader == "unknown" ? existing.uploader : fresh.uploader,
            publishedAt: fresh.publishedAt,
            pageCount: max(fresh.pageCount, existing.pageCount),
            fileSizeBytes: existing.fileSizeBytes > 0 ? existing.fileSizeBytes : fresh.fileSizeBytes,
            language: fresh.language,
            rating: fresh.rating > 0 ? fresh.rating : existing.rating,
            ratingCount: max(fresh.ratingCount, existing.ratingCount),
            coverAspectRatio: fresh.coverAspectRatio,
            coverPalette: fresh.coverPalette,
            coverStyle: fresh.coverStyle,
            coverURL: fresh.coverURL ?? existing.coverURL,
            isPopular: fresh.isPopular,
            rankPosition: fresh.rankPosition,
            isWatched: fresh.isWatched,
            initialFavoriteCategory: existing.initialFavoriteCategory ?? fresh.initialFavoriteCategory,
            tags: existing.tags.count > fresh.tags.count ? existing.tags : fresh.tags,
            comments: existing.comments.isEmpty ? fresh.comments : existing.comments
        )
    }

    // MARK: - Detail Fetch (/g/<gid>/<token>/ — Persistent Page Cache + Rich HTML Parsing)

    public func fetchDetail(galleryID: String) async throws -> GalleryDetail {
        try await fetchDetail(galleryID: galleryID, bypassCache: false)
    }

    public func fetchDetail(galleryID: String, bypassCache: Bool) async throws -> GalleryDetail {
        guard let cached = galleryCache[galleryID] else {
            throw ComicServiceError.notFound("Gallery metadata not cached for \(galleryID)")
        }
        let creds = await loadSession()
        let host = creds?.host ?? "e-hentai.org"
        guard let detailURL = URL(string: "https://\(host)/g/\(cached.id)/\(cached.token)/") else {
            throw ComicServiceError.notFound(galleryID)
        }

        let html: String
        if !bypassCache, let cachedHTML = await pageCache.cachedHTML(for: detailURL.absoluteString) {
            html = cachedHTML
        } else {
            let (fetchedHTML, statusCode) = try await fetchText(url: detailURL, credentials: creds)
            if let blocked = EHHTMLParser.detectBlockedOrChallenge(html: fetchedHTML, statusCode: statusCode) {
                throw blocked
            }
            let check = EHHTMLParser.parseDetailPage(html: fetchedHTML, galleryID: cached.id)
            if check.hasContentWarning {
                throw ComicServiceError.contentWarningRequired(galleryID: cached.id)
            }
            await pageCache.store(html: fetchedHTML, for: detailURL.absoluteString)
            html = fetchedHTML
        }

        let parsed = EHHTMLParser.parseDetailPage(html: html, galleryID: cached.id)
        if parsed.hasContentWarning {
            throw ComicServiceError.contentWarningRequired(galleryID: cached.id)
        }

        var existingLinks = pageLinksByGallery[cached.id] ?? [:]
        for (idx, link) in parsed.pageLinks {
            existingLinks[idx] = link
        }
        pageLinksByGallery[cached.id] = existingLinks

        var existingThumbs = previewThumbnailsByGallery[cached.id] ?? [:]
        for (idx, thumb) in parsed.previewThumbnails {
            existingThumbs[idx] = thumb
        }
        previewThumbnailsByGallery[cached.id] = existingThumbs

        previewBatchSizeByGallery[cached.id] = parsed.pagesPerPreviewBatch
        if let archURL = parsed.archiverURL {
            archiverURLByGallery[cached.id] = archURL
        }
        if !parsed.versionLinks.isEmpty {
            versionLinksByGallery[cached.id] = parsed.versionLinks
        }
        if let uid = parsed.apiUID {
            apiUIDByGallery[cached.id] = uid
        }
        if let key = parsed.apiKey {
            apiKeyByGallery[cached.id] = key
        }

        let mergedTags = parsed.tags.isEmpty ? cached.tags : parsed.tags
        let derivedLanguage = mergedTags
            .first(where: { $0.namespace == "language" && $0.name != "translated" && $0.name != "rewrite" })?
            .name.capitalized ?? cached.language

        let enrichedSummary = GallerySummary(
            id: cached.id,
            token: cached.token,
            title: parsed.title ?? cached.title,
            subtitle: parsed.japaneseTitle ?? cached.subtitle,
            category: parsed.category ?? cached.category,
            uploader: parsed.uploader ?? cached.uploader,
            publishedAt: cached.publishedAt,
            pageCount: parsed.pageCount ?? cached.pageCount,
            fileSizeBytes: parsed.fileSizeBytes ?? cached.fileSizeBytes,
            language: derivedLanguage,
            rating: parsed.rating ?? cached.rating,
            ratingCount: parsed.ratingCount ?? cached.ratingCount,
            coverAspectRatio: cached.coverAspectRatio,
            coverPalette: cached.coverPalette,
            coverStyle: cached.coverStyle,
            coverURL: cached.coverURL ?? parsed.coverURL,
            isPopular: cached.isPopular,
            rankPosition: cached.rankPosition,
            isWatched: cached.isWatched,
            initialFavoriteCategory: cached.initialFavoriteCategory,
            tags: mergedTags,
            comments: parsed.comments.isEmpty ? cached.comments : parsed.comments
        )
        galleryCache[cached.id] = enrichedSummary

        return GalleryDetail(
            summary: enrichedSummary,
            previewPageIndices: Array(0..<enrichedSummary.pageCount),
            previewThumbnails: existingThumbs,
            versionLinks: versionLinksByGallery[cached.id] ?? [],
            sourceMode: mode
        )
    }

    /// Loads additional preview thumbnail pages (`?p=N`) on demand with persistent pageCache.
    public func fetchPreviewThumbnails(galleryID: String, previewPage: Int) async throws -> [Int: GalleryPreviewThumbnail] {
        guard let cached = galleryCache[galleryID] else {
            throw ComicServiceError.notFound("Gallery \(galleryID) not cached")
        }
        let creds = await loadSession()
        let host = creds?.host ?? "e-hentai.org"
        guard let batchURL = URL(string: "https://\(host)/g/\(cached.id)/\(cached.token)/?p=\(max(0, previewPage))") else {
            throw ComicServiceError.notFound("preview page \(previewPage)")
        }

        let batchHTML: String
        if let cachedHTML = await pageCache.cachedHTML(for: batchURL.absoluteString) {
            batchHTML = cachedHTML
        } else {
            let (fetchedHTML, statusCode) = try await fetchText(url: batchURL, credentials: creds)
            if let blocked = EHHTMLParser.detectBlockedOrChallenge(html: fetchedHTML, statusCode: statusCode) {
                throw blocked
            }
            let check = EHHTMLParser.parseDetailPage(html: fetchedHTML, galleryID: cached.id)
            if check.hasContentWarning {
                throw ComicServiceError.contentWarningRequired(galleryID: cached.id)
            }
            await pageCache.store(html: fetchedHTML, for: batchURL.absoluteString)
            batchHTML = fetchedHTML
        }

        let parsed = EHHTMLParser.parseDetailPage(html: batchHTML, galleryID: cached.id)
        var links = pageLinksByGallery[galleryID] ?? [:]
        for (idx, url) in parsed.pageLinks { links[idx] = url }
        pageLinksByGallery[galleryID] = links

        var thumbs = previewThumbnailsByGallery[galleryID] ?? [:]
        for (idx, thumb) in parsed.previewThumbnails { thumbs[idx] = thumb }
        previewThumbnailsByGallery[galleryID] = thumbs
        return thumbs
    }

    public func cachedPreviewThumbnails(galleryID: String) -> [Int: GalleryPreviewThumbnail] {
        previewThumbnailsByGallery[galleryID] ?? [:]
    }

    public func previewBatchSize(for galleryID: String) -> Int {
        max(previewBatchSizeByGallery[galleryID] ?? 20, 1)
    }

    // MARK: - Page Image Fetch (/s/<ptoken>/<gid>-<page> with nl= Node Switch & Original Image)

    public func fetchPageAsset(galleryID: String, pageIndex: Int) async throws -> ComicPageAsset {
        try await fetchPageAsset(galleryID: galleryID, pageIndex: pageIndex, reloadWithAlternateNode: false, preferOriginal: false)
    }

    public func fetchPageAsset(
        galleryID: String,
        pageIndex: Int,
        reloadWithAlternateNode: Bool,
        preferOriginal: Bool
    ) async throws -> ComicPageAsset {
        guard galleryCache[galleryID] != nil else {
            throw ComicServiceError.notFound("Gallery \(galleryID) not in live session cache")
        }
        let creds = await loadSession()

        // Ensure we have the /s/ page link (checks persistent pageCache for ?p=N preview batch pages)
        if pageLinksByGallery[galleryID]?[pageIndex] == nil {
            let batchSize = max(previewBatchSizeByGallery[galleryID] ?? 20, 1)
            let previewPage = pageIndex / batchSize
            _ = try await fetchPreviewThumbnails(galleryID: galleryID, previewPage: previewPage)
        }

        guard let baseShowURL = pageLinksByGallery[galleryID]?[pageIndex] else {
            throw ComicServiceError.notFound("page \(pageIndex + 1)")
        }

        let pageKey = "\(galleryID)-\(pageIndex)"
        let showPageURL: URL
        if reloadWithAlternateNode, let nlKey = reloadKeyByPageKey[pageKey], !nlKey.isEmpty,
           var comps = URLComponents(url: baseShowURL, resolvingAgainstBaseURL: false) {
            var q = comps.queryItems ?? []
            q.removeAll { $0.name == "nl" }
            q.append(URLQueryItem(name: "nl", value: nlKey))
            comps.queryItems = q
            showPageURL = comps.url ?? baseShowURL
        } else {
            showPageURL = baseShowURL
        }

        // Check persistent pageCache for /s/ HTML unless explicitly reloading node
        var usedCachedShowPage = false
        let pageHTML: String
        if !reloadWithAlternateNode, let cachedShowHTML = await pageCache.cachedHTML(for: baseShowURL.absoluteString) {
            usedCachedShowPage = true
            pageHTML = cachedShowHTML
        } else {
            if reloadWithAlternateNode {
                await pageCache.remove(urlString: baseShowURL.absoluteString)
            }
            let (fetchedHTML, pageStatus) = try await fetchText(url: showPageURL, credentials: creds)
            if let blocked = EHHTMLParser.detectBlockedOrChallenge(html: fetchedHTML, statusCode: pageStatus) {
                throw blocked
            }
            // Validate before caching so 509/broken HTML is never persisted
            _ = try EHHTMLParser.parseSinglePageInfo(html: fetchedHTML)
            await pageCache.store(html: fetchedHTML, for: baseShowURL.absoluteString)
            pageHTML = fetchedHTML
        }

        let parsedPage = try EHHTMLParser.parseSinglePageInfo(html: pageHTML)
        if let nlKey = parsedPage.reloadKey {
            reloadKeyByPageKey[pageKey] = nlKey
        }

        let targetURL = (preferOriginal ? parsedPage.originalImageURL : nil) ?? parsedPage.imageURL
        let imageData: Data
        do {
            imageData = try await fetchBinary(url: targetURL, credentials: creds)
        } catch let error as ComicServiceError where usedCachedShowPage && error != .quotaExceeded && error != .cancelled {
            // Cached H@H signed image URL may have expired; evict /s/ cache and re-fetch once
            await pageCache.remove(urlString: baseShowURL.absoluteString)
            let (freshHTML, freshStatus) = try await fetchText(url: baseShowURL, credentials: creds)
            if let blocked = EHHTMLParser.detectBlockedOrChallenge(html: freshHTML, statusCode: freshStatus) {
                throw blocked
            }
            let freshParsed = try EHHTMLParser.parseSinglePageInfo(html: freshHTML)
            if let nlKey = freshParsed.reloadKey {
                reloadKeyByPageKey[pageKey] = nlKey
            }
            await pageCache.store(html: freshHTML, for: baseShowURL.absoluteString)
            let retryURL = (preferOriginal ? freshParsed.originalImageURL : nil) ?? freshParsed.imageURL
            imageData = try await fetchBinary(url: retryURL, credentials: creds)
        }

        guard !imageData.isEmpty else {
            throw ComicServiceError.corruptImage(pageIndex: pageIndex)
        }

        return ComicPageAsset(
            galleryID: galleryID,
            pageIndex: pageIndex,
            data: imageData,
            pixelWidth: 0,
            pixelHeight: 0,
            isOfflineLocal: false
        )
    }

    // MARK: - URL Construction & Official gdata Batch Call

    public func buildCatalogURL(
        host: String,
        source: FeedSource,
        filter: SearchFilter,
        toplistTimeframe: ToplistTimeframe,
        cursor: String?
    ) throws -> URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = host

        var queryItems: [URLQueryItem] = []

        switch source {
        case .latest:
            components.path = "/"
        case .popular:
            components.path = "/popular"
        case .watched:
            components.path = "/watched"
        case .toplist:
            components.path = "/toplist.php"
            let tlValue: String = switch toplistTimeframe {
            case .yesterday: "15"
            case .pastMonth: "13"
            case .pastYear: "12"
            case .allTime: "11"
            }
            queryItems.append(URLQueryItem(name: "tl", value: tlValue))
            if let cursor, cursor.hasPrefix("p:") {
                queryItems.append(URLQueryItem(name: "p", value: String(cursor.dropFirst(2))))
            }
            components.queryItems = queryItems
            guard let url = components.url else { throw ComicServiceError.unknown("Invalid Toplist URL") }
            return url
        }

        if source == .latest || source == .watched {
            let fCats = GalleryCategory.excludedMask(for: filter.includedCategories)
            if fCats != 0 {
                queryItems.append(URLQueryItem(name: "f_cats", value: String(fCats)))
            }

            var searchTerms = filter.keyword.trimmingCharacters(in: .whitespacesAndNewlines)
            if let lang = filter.language, !lang.isEmpty {
                let langToken = "language:\(lang.lowercased())"
                searchTerms = searchTerms.isEmpty ? langToken : "\(searchTerms) \(langToken)"
            }
            if !searchTerms.isEmpty {
                queryItems.append(URLQueryItem(name: "f_search", value: searchTerms))
            }

            if filter.minRating > 1 {
                queryItems.append(URLQueryItem(name: "advsearch", value: "1"))
                queryItems.append(URLQueryItem(name: "f_sr", value: "on"))
                queryItems.append(URLQueryItem(name: "f_srdd", value: String(filter.minRating)))
            }

            if filter.minPages != nil || filter.maxPages != nil {
                queryItems.append(URLQueryItem(name: "advsearch", value: "1"))
                queryItems.append(URLQueryItem(name: "f_sp", value: "on"))
                if let minP = filter.minPages {
                    queryItems.append(URLQueryItem(name: "f_spf", value: String(minP)))
                }
                if let maxP = filter.maxPages {
                    queryItems.append(URLQueryItem(name: "f_spt", value: String(maxP)))
                }
            }

            if filter.includeExpunged {
                queryItems.append(URLQueryItem(name: "f_sh", value: "on"))
            }
            if filter.onlyWithTorrents {
                queryItems.append(URLQueryItem(name: "f_sto", value: "on"))
            }
            if !filter.searchName || !filter.searchTags || filter.searchDescription || filter.searchTorrents {
                queryItems.append(URLQueryItem(name: "advsearch", value: "1"))
                if filter.searchName { queryItems.append(URLQueryItem(name: "f_sname", value: "on")) }
                if filter.searchTags { queryItems.append(URLQueryItem(name: "f_stags", value: "on")) }
                if filter.searchDescription { queryItems.append(URLQueryItem(name: "f_sdesc", value: "on")) }
                if filter.searchTorrents { queryItems.append(URLQueryItem(name: "f_storr", value: "on")) }
            }

            if let seekDate = filter.seekBeforeDate {
                let formatter = DateFormatter()
                formatter.calendar = Calendar(identifier: .gregorian)
                formatter.timeZone = TimeZone(secondsFromGMT: 0)
                formatter.dateFormat = "yyyy-MM-dd"
                queryItems.append(URLQueryItem(name: "seek", value: formatter.string(from: seekDate)))
            }

            if let cursor, !cursor.isEmpty, !cursor.hasPrefix("p:") {
                queryItems.append(URLQueryItem(name: "next", value: cursor))
            }
        }

        if !queryItems.isEmpty {
            components.queryItems = queryItems
        }

        guard let url = components.url else {
            throw ComicServiceError.unknown("Failed to build catalog URL")
        }
        return url
    }

    public func invalidateCatalogCache() async {
        // List browsing parses HTML directly without a short-TTL catalog cache.
        // Explicit pull-to-refresh can still call this hook safely.
    }

    // MARK: - Full Comments (hc=1), User-Triggered Comment Post, Cloud Favorite, Archives & Image Limits

    public func fetchAllComments(galleryID: String) async throws -> [GalleryComment] {
        guard let cached = galleryCache[galleryID] else {
            throw ComicServiceError.notFound("Gallery \(galleryID) not cached")
        }
        let creds = await loadSession()
        let host = creds?.host ?? "e-hentai.org"
        guard let url = URL(string: "https://\(host)/g/\(cached.id)/\(cached.token)/?hc=1") else {
            throw ComicServiceError.notFound(galleryID)
        }
        let (html, statusCode) = try await fetchText(url: url, credentials: creds)
        if let blocked = EHHTMLParser.detectBlockedOrChallenge(html: html, statusCode: statusCode) {
            throw blocked
        }
        let parsed = EHHTMLParser.parseDetailPage(html: html, galleryID: cached.id)
        if parsed.hasContentWarning {
            throw ComicServiceError.contentWarningRequired(galleryID: cached.id)
        }
        return parsed.comments
    }

    /// Explicitly user-triggered comment submission (never called automatically).
    public func postComment(galleryID: String, text: String) async throws -> [GalleryComment] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 10 else {
            throw ComicServiceError.invalidFilter("Comment must be at least 10 characters.")
        }
        guard let creds = await loadSession() else {
            throw ComicServiceError.unauthorized
        }
        guard let cached = galleryCache[galleryID],
              let url = URL(string: "https://\(creds.host)/g/\(cached.id)/\(cached.token)/") else {
            throw ComicServiceError.notFound(galleryID)
        }

        let (html, statusCode) = try await postForm(
            url: url,
            fields: ["commenttext_new": trimmed],
            credentials: creds
        )
        if let blocked = EHHTMLParser.detectBlockedOrChallenge(html: html, statusCode: statusCode) {
            throw blocked
        }
        let parsed = EHHTMLParser.parseDetailPage(html: html, galleryID: cached.id)
        return parsed.comments
    }

    /// Explicitly user-triggered cloud favorite add/move/remove (categoryIndex == nil removes).
    public func updateCloudFavorite(galleryID: String, categoryIndex: Int?, note: String = "") async throws {
        guard let creds = await loadSession() else {
            throw ComicServiceError.unauthorized
        }
        guard let cached = galleryCache[galleryID],
              let url = URL(string: "https://\(creds.host)/gallerypopups.php?gid=\(cached.id)&t=\(cached.token)&act=addfav") else {
            throw ComicServiceError.notFound(galleryID)
        }

        let favcatValue = categoryIndex.map { String(max(0, min($0, 9))) } ?? "favdel"
        let (html, statusCode) = try await postForm(
            url: url,
            fields: [
                "favcat": favcatValue,
                "favnote": String(note.prefix(200)),
                "apply": "Apply Changes",
                "update": "1"
            ],
            credentials: creds
        )
        if let blocked = EHHTMLParser.detectBlockedOrChallenge(html: html, statusCode: statusCode) {
            throw blocked
        }
    }

    /// Read-only inspection of archive download sizes & GP/Credit costs (never spends GP/Credits).
    public func fetchArchiveInfo(galleryID: String) async throws -> GalleryArchiveInfo {
        guard let creds = await loadSession() else {
            throw ComicServiceError.unauthorized
        }
        if archiverURLByGallery[galleryID] == nil {
            _ = try await fetchDetail(galleryID: galleryID)
        }
        guard let archiverURL = archiverURLByGallery[galleryID] else {
            throw ComicServiceError.notFound("Archive download is not available for this gallery.")
        }
        let (html, statusCode) = try await fetchText(url: archiverURL, credentials: creds)
        if let blocked = EHHTMLParser.detectBlockedOrChallenge(html: html, statusCode: statusCode) {
            throw blocked
        }
        return EHHTMLParser.parseArchiveInfo(html: html, galleryID: galleryID, archiverURL: archiverURL)
    }

    /// Explicitly user-confirmed archive download URL request (only called AFTER user confirms GP/Credit cost).
    public func requestArchiveDownloadURL(galleryID: String, resolution: ArchiveResolution) async throws -> URL {
        guard let creds = await loadSession() else {
            throw ComicServiceError.unauthorized
        }
        guard let archiverURL = archiverURLByGallery[galleryID] else {
            throw ComicServiceError.notFound("Archiver URL missing; reload archive options first.")
        }
        let dlcheck = resolution == .original ? "Download Original Archive" : "Download Resample Archive"
        let (html, statusCode) = try await postForm(
            url: archiverURL,
            fields: [
                "dltype": resolution.rawValue,
                "dlcheck": dlcheck
            ],
            credentials: creds
        )
        if let blocked = EHHTMLParser.detectBlockedOrChallenge(html: html, statusCode: statusCode) {
            throw blocked
        }
        guard let downloadURL = EHHTMLParser.parseArchiveDownloadRedirectURL(html: html) else {
            throw ComicServiceError.serviceBlocked(reason: "Archive link was not returned (insufficient GP/Credits or server restriction).")
        }
        return downloadURL
    }

    /// Read-only image viewing quota check (https://e-hentai.org/home.php). Never resets or spends GP.
    public func fetchImageLimits() async throws -> ImageLimitsInfo {
        guard let creds = await loadSession() else {
            throw ComicServiceError.unauthorized
        }
        guard let url = URL(string: "https://e-hentai.org/home.php") else {
            throw ComicServiceError.unknown("Invalid home.php URL")
        }
        let (html, statusCode) = try await fetchText(url: url, credentials: creds)
        if let blocked = EHHTMLParser.detectBlockedOrChallenge(html: html, statusCode: statusCode) {
            throw blocked
        }
        guard let limits = EHHTMLParser.parseImageLimits(html: html) else {
            throw ComicServiceError.unknown("Could not parse image limits from home.php.")
        }
        return limits
    }

    /// Explicitly user-confirmed image viewing limit reset (spends GP ONLY after secondary confirmation).
    public func resetImageLimits() async throws -> ImageLimitsInfo {
        guard let creds = await loadSession() else {
            throw ComicServiceError.unauthorized
        }
        guard let url = URL(string: "https://e-hentai.org/home.php") else {
            throw ComicServiceError.unknown("Invalid home.php URL")
        }
        let (html, statusCode) = try await postForm(
            url: url,
            fields: ["act": "limits"],
            credentials: creds
        )
        if let blocked = EHHTMLParser.detectBlockedOrChallenge(html: html, statusCode: statusCode) {
            throw blocked
        }
        guard let limits = EHHTMLParser.parseImageLimits(html: html) else {
            throw ComicServiceError.unknown("Could not parse updated image limits after reset.")
        }
        return limits
    }

    // MARK: - Rating, Comment Vote/Edit, Tag Vote, Torrents, Stats, Image Search, My Tags & Direct Open

    /// Official E-Hentai rating API (`rategallery`, 0.5–5.0 stars in 0.5 increments).
    public func rateGallery(galleryID: String, rating: Double) async throws -> (average: Double, count: Int) {
        guard let creds = await loadSession() else { throw ComicServiceError.unauthorized }
        if apiUIDByGallery[galleryID] == nil || apiKeyByGallery[galleryID] == nil {
            _ = try await fetchDetail(galleryID: galleryID, bypassCache: true)
        }
        guard let cached = galleryCache[galleryID],
              let gid = Int64(cached.id),
              let apiUID = apiUIDByGallery[galleryID],
              let apiKey = apiKeyByGallery[galleryID],
              let apiURL = URL(string: "https://\(creds.host)/api.php") else {
            throw ComicServiceError.unauthorized
        }

        let clampedHalfStars = max(1, min(10, Int((rating * 2.0).rounded())))
        let payload: [String: Any] = [
            "method": "rategallery",
            "apiuid": apiUID,
            "apikey": apiKey,
            "gid": gid,
            "token": cached.token,
            "rating": clampedHalfStars
        ]
        let data = try await postJSONAPI(url: apiURL, payload: payload, credentials: creds)
        struct RateResp: Decodable {
            let rating_avg: Double?
            let rating_cnt: Int?
            let error: String?
        }
        let decoded = try JSONDecoder().decode(RateResp.self, from: data)
        if let err = decoded.error {
            throw ComicServiceError.serviceBlocked(reason: err)
        }
        return (decoded.rating_avg ?? rating, decoded.rating_cnt ?? cached.ratingCount)
    }

    /// Official E-Hentai comment vote API (`votecomment`, vote = +1 or -1).
    public func voteComment(galleryID: String, commentID: String, vote: Int) async throws -> (score: Int, voteState: Int) {
        guard let creds = await loadSession() else { throw ComicServiceError.unauthorized }
        if apiUIDByGallery[galleryID] == nil || apiKeyByGallery[galleryID] == nil {
            _ = try await fetchDetail(galleryID: galleryID, bypassCache: true)
        }
        guard let cached = galleryCache[galleryID],
              let gid = Int64(cached.id),
              let cid = Int64(commentID),
              let apiUID = apiUIDByGallery[galleryID],
              let apiKey = apiKeyByGallery[galleryID],
              let apiURL = URL(string: "https://\(creds.host)/api.php") else {
            throw ComicServiceError.unauthorized
        }

        let payload: [String: Any] = [
            "method": "votecomment",
            "apiuid": apiUID,
            "apikey": apiKey,
            "gid": gid,
            "token": cached.token,
            "comment_id": cid,
            "comment_vote": vote >= 0 ? 1 : -1
        ]
        let data = try await postJSONAPI(url: apiURL, payload: payload, credentials: creds)
        struct VoteResp: Decodable {
            let comment_score: Int?
            let comment_vote: Int?
            let error: String?
        }
        let decoded = try JSONDecoder().decode(VoteResp.self, from: data)
        if let err = decoded.error {
            throw ComicServiceError.serviceBlocked(reason: err)
        }
        return (decoded.comment_score ?? 0, decoded.comment_vote ?? 0)
    }

    /// Edit user's own comment (`edit_comment` + `commenttext_edit`).
    public func editComment(galleryID: String, commentID: String, text: String) async throws -> [GalleryComment] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 10 else {
            throw ComicServiceError.invalidFilter("Comment must be at least 10 characters.")
        }
        guard let creds = await loadSession() else { throw ComicServiceError.unauthorized }
        guard let cached = galleryCache[galleryID],
              let url = URL(string: "https://\(creds.host)/g/\(cached.id)/\(cached.token)/") else {
            throw ComicServiceError.notFound(galleryID)
        }

        let (html, statusCode) = try await postForm(
            url: url,
            fields: [
                "edit_comment": commentID,
                "commenttext_edit": trimmed
            ],
            credentials: creds
        )
        if let blocked = EHHTMLParser.detectBlockedOrChallenge(html: html, statusCode: statusCode) {
            throw blocked
        }
        await pageCache.remove(urlString: url.absoluteString)
        return EHHTMLParser.parseDetailPage(html: html, galleryID: cached.id).comments
    }

    /// Official E-Hentai tag vote API (`votetag`, vote = +1 upvote / -1 downvote).
    public func voteTag(galleryID: String, tag: ComicTag, vote: Int) async throws {
        guard let creds = await loadSession() else { throw ComicServiceError.unauthorized }
        if apiUIDByGallery[galleryID] == nil || apiKeyByGallery[galleryID] == nil {
            _ = try await fetchDetail(galleryID: galleryID, bypassCache: true)
        }
        guard let cached = galleryCache[galleryID],
              let gid = Int64(cached.id),
              let apiUID = apiUIDByGallery[galleryID],
              let apiKey = apiKeyByGallery[galleryID],
              let apiURL = URL(string: "https://\(creds.host)/api.php") else {
            throw ComicServiceError.unauthorized
        }

        let payload: [String: Any] = [
            "method": "votetag",
            "apiuid": apiUID,
            "apikey": apiKey,
            "gid": gid,
            "token": cached.token,
            "tags": tag.id,
            "vote": vote >= 0 ? 1 : -1
        ]
        let data = try await postJSONAPI(url: apiURL, payload: payload, credentials: creds)
        struct TagResp: Decodable { let error: String? }
        if let decoded = try? JSONDecoder().decode(TagResp.self, from: data), let err = decoded.error {
            throw ComicServiceError.serviceBlocked(reason: err)
        }
    }

    /// Fetch BT torrent list (`gallerytorrents.php`, cached in persistent `pageCache`).
    public func fetchTorrents(galleryID: String) async throws -> [GalleryTorrent] {
        guard let cached = galleryCache[galleryID] else { throw ComicServiceError.notFound(galleryID) }
        let creds = await loadSession()
        let host = creds?.host ?? "e-hentai.org"
        guard let url = URL(string: "https://\(host)/gallerytorrents.php?gid=\(cached.id)&t=\(cached.token)") else {
            throw ComicServiceError.notFound(galleryID)
        }
        let html: String
        if let cachedHTML = await pageCache.cachedHTML(for: url.absoluteString) {
            html = cachedHTML
        } else {
            let (fetchedHTML, statusCode) = try await fetchText(url: url, credentials: creds)
            if let blocked = EHHTMLParser.detectBlockedOrChallenge(html: fetchedHTML, statusCode: statusCode) {
                throw blocked
            }
            await pageCache.store(html: fetchedHTML, for: url.absoluteString)
            html = fetchedHTML
        }
        return EHHTMLParser.parseTorrents(html: html)
    }

    /// Fetch gallery stats & ranking summary (`gallerypopups.php?act=stats`).
    public func fetchGalleryStats(galleryID: String) async throws -> GalleryStatsInfo {
        guard let cached = galleryCache[galleryID] else { throw ComicServiceError.notFound(galleryID) }
        let creds = await loadSession()
        guard let url = URL(string: "https://e-hentai.org/stats.php?gid=\(cached.id)&t=\(cached.token)") else {
            throw ComicServiceError.notFound(galleryID)
        }
        let html: String
        if let cachedHTML = await pageCache.cachedHTML(for: url.absoluteString) {
            html = cachedHTML
        } else {
            let (fetchedHTML, statusCode) = try await fetchText(url: url, credentials: creds)
            if let blocked = EHHTMLParser.detectBlockedOrChallenge(html: fetchedHTML, statusCode: statusCode) {
                throw blocked
            }
            await pageCache.store(html: fetchedHTML, for: url.absoluteString)
            html = fetchedHTML
        }
        return EHHTMLParser.parseGalleryStats(html: html)
    }

    /// Upload an image to `image_lookup.php` to find matching/similar galleries.
    public func searchByImage(
        imageData: Data,
        filename: String = "lookup.jpg",
        options: ImageSearchOptions = ImageSearchOptions()
    ) async throws -> GalleryPageResult {
        let creds = await loadSession()
        let host = creds?.host ?? "e-hentai.org"
        let lookupURLString = host == "exhentai.org"
            ? "https://exhentai.org/upld/image_lookup.php"
            : "https://upld.e-hentai.org/image_lookup.php"
        guard let url = URL(string: lookupURLString) else {
            throw ComicServiceError.unknown("Invalid image lookup URL")
        }

        let boundary = "Boundary-\(UUID().uuidString)"
        var body = Data()
        func appendField(name: String, value: String) {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".data(using: .utf8)!)
            body.append("\(value)\r\n".data(using: .utf8)!)
        }

        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"sfile\"; filename=\"\(filename)\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: image/jpeg\r\n\r\n".data(using: .utf8)!)
        body.append(imageData)
        body.append("\r\n".data(using: .utf8)!)

        if options.similarSearch { appendField(name: "fs_similar", value: "on") }
        if options.coversOnly { appendField(name: "fs_covers", value: "on") }
        if options.includeExpunged { appendField(name: "fs_exp", value: "on") }
        appendField(name: "f_sfile", value: "File Search")
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.setValue("ios-comic-client/1.0", forHTTPHeaderField: "User-Agent")
        if let creds {
            request.setValue(creds.cookieHeaderValue, forHTTPHeaderField: "Cookie")
        }

        let (data, response) = try await performRequest(request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let html = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        if let blocked = EHHTMLParser.detectBlockedOrChallenge(html: html, statusCode: status) {
            throw blocked
        }
        let parsed = EHHTMLParser.parseCatalog(html: html)
        let summaries = try await hydrateCatalogSummaries(
            parsed: parsed,
            limit: 50,
            rankStartOffset: 0,
            isPopular: false,
            isWatched: false,
            isToplist: false
        )
        return GalleryPageResult(
            items: summaries,
            nextCursor: parsed.nextCursor,
            totalCount: parsed.totalCountEstimate ?? summaries.count,
            sourceMode: mode
        )
    }

    /// Cloud Favorites batch move (`fav0`..`fav9`) or batch delete (`delete`).
    public func batchModifyCloudFavorites(galleryIDs: [String], action: String) async throws {
        guard let creds = await loadSession() else { throw ComicServiceError.unauthorized }
        guard !galleryIDs.isEmpty else { return }
        guard let url = URL(string: "https://\(creds.host)/favorites.php") else {
            throw ComicServiceError.unknown("Invalid favorites URL")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.setValue("ios-comic-client/1.0", forHTTPHeaderField: "User-Agent")
        request.setValue(creds.cookieHeaderValue, forHTTPHeaderField: "Cookie")

        var items: [URLQueryItem] = [
            URLQueryItem(name: "ddact", value: action),
            URLQueryItem(name: "apply", value: "Apply")
        ]
        for gid in galleryIDs {
            items.append(URLQueryItem(name: "modifygids[]", value: gid))
        }
        var comps = URLComponents()
        comps.queryItems = items
        request.httpBody = Data((comps.percentEncodedQuery ?? "").utf8)

        let (data, response) = try await performRequest(request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let html = String(data: data, encoding: .utf8) ?? ""
        if let blocked = EHHTMLParser.detectBlockedOrChallenge(html: html, statusCode: status) {
            throw blocked
        }
    }

    /// Fetch E-Hentai cloud My Tags (`mytags`) watched/hidden tag list.
    public func fetchMyTags(tagSetNo: Int = 1) async throws -> MyTagsPageData {
        guard let creds = await loadSession() else { throw ComicServiceError.unauthorized }
        guard let url = URL(string: "https://\(creds.host)/mytags?tagset=\(max(1, tagSetNo))") else {
            throw ComicServiceError.unknown("Invalid mytags URL")
        }
        let (html, statusCode) = try await fetchText(url: url, credentials: creds)
        if let blocked = EHHTMLParser.detectBlockedOrChallenge(html: html, statusCode: statusCode) {
            throw blocked
        }
        return EHHTMLParser.parseMyTagsPage(html: html)
    }

    public func addMyTag(
        tag: String,
        isWatched: Bool,
        isHidden: Bool,
        weight: Int = 10,
        tagSetNo: Int = 1
    ) async throws -> MyTagsPageData {
        guard let creds = await loadSession() else { throw ComicServiceError.unauthorized }
        guard let url = URL(string: "https://\(creds.host)/mytags?tagset=\(max(1, tagSetNo))") else {
            throw ComicServiceError.unknown("Invalid mytags URL")
        }
        var fields: [String: String] = [
            "usertag_action": "add",
            "tagname_new": tag.trimmingCharacters(in: .whitespacesAndNewlines),
            "tagweight_new": String(max(-99, min(99, weight))),
            "tagcolor_new": ""
        ]
        if isWatched { fields["tagwatch_new"] = "on" }
        if isHidden { fields["taghide_new"] = "on" }
        let (html, statusCode) = try await postForm(url: url, fields: fields, credentials: creds)
        if let blocked = EHHTMLParser.detectBlockedOrChallenge(html: html, statusCode: statusCode) {
            throw blocked
        }
        return EHHTMLParser.parseMyTagsPage(html: html)
    }

    public func deleteMyTag(tagID: Int, tagSetNo: Int = 1) async throws -> MyTagsPageData {
        guard let creds = await loadSession() else { throw ComicServiceError.unauthorized }
        guard let url = URL(string: "https://\(creds.host)/mytags?tagset=\(max(1, tagSetNo))") else {
            throw ComicServiceError.unknown("Invalid mytags URL")
        }
        let (html, statusCode) = try await postForm(
            url: url,
            fields: [
                "usertag_action": "mass",
                "modify_usertags[]": String(tagID),
                "usertag_target": "0"
            ],
            credentials: creds
        )
        if let blocked = EHHTMLParser.detectBlockedOrChallenge(html: html, statusCode: statusCode) {
            throw blocked
        }
        return EHHTMLParser.parseMyTagsPage(html: html)
    }

    /// Open any gallery directly by pasted URL or `(gid, token)` reference without prior catalog listing.
    public func openGalleryByRef(_ ref: EHGalleryRef) async throws -> GalleryDetail {
        if galleryCache[ref.idString] == nil {
            let stub = GallerySummary(
                id: ref.idString,
                token: ref.token,
                title: "Gallery #\(ref.gid)",
                subtitle: "",
                category: .misc,
                uploader: "unknown",
                publishedAt: Date(),
                pageCount: 1,
                fileSizeBytes: 0,
                language: "Japanese",
                rating: 0,
                ratingCount: 0,
                coverAspectRatio: 0.71,
                coverPalette: ["#1F2937", "#4B5563"],
                coverStyle: "live_thumbnail",
                coverURL: nil,
                isPopular: false,
                rankPosition: nil,
                isWatched: false,
                initialFavoriteCategory: nil,
                tags: [],
                comments: []
            )
            galleryCache[ref.idString] = stub
        }
        return try await fetchDetail(galleryID: ref.idString, bypassCache: false)
    }

    /// Direct HTTPS binary download for in-app Archive `.zip` import into offline library.
    public func downloadArchiveData(from url: URL) async throws -> Data {
        guard url.scheme?.lowercased() == "https" else {
            throw ComicServiceError.serviceBlocked(reason: "Only HTTPS archive downloads are permitted.")
        }
        let creds = await loadSession()
        return try await fetchBinary(url: url, credentials: creds)
    }

    private func postJSONAPI(url: URL, payload: [String: Any], credentials: EHSessionCredentials) async throws -> Data {
        let body = try JSONSerialization.data(withJSONObject: payload)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("ios-comic-client/1.0", forHTTPHeaderField: "User-Agent")
        if isPermittedCookieHost(url: url, credentials: credentials) {
            request.setValue(credentials.cookieHeaderValue, forHTTPHeaderField: "Cookie")
        }
        let (data, response) = try await performRequest(request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw ComicServiceError.serviceBlocked(reason: "API returned HTTP \(code).")
        }
        return data
    }

    private func fetchGDataChunked(
        refs: [EHGalleryRef],
        rankStartOffset: Int = 0,
        isPopular: Bool,
        isWatched: Bool,
        isToplist: Bool
    ) async throws -> [GallerySummary] {
        // Reuse already-cached gdata metadata to reduce API calls by 80%+ and prevent rate limits
        let uncachedRefs = refs.filter { galleryCache[$0.idString] == nil }
        var offset = 0
        while offset < uncachedRefs.count {
            let end = min(offset + 25, uncachedRefs.count)
            let chunk = Array(uncachedRefs[offset..<end])
            let batch = try await fetchGDataBatch(
                refs: chunk,
                rankStartOffset: 0,
                isPopular: isPopular,
                isWatched: isWatched,
                isToplist: false
            )
            for item in batch {
                galleryCache[item.id] = item
            }
            offset = end
        }

        var ordered: [GallerySummary] = []
        for (idx, ref) in refs.enumerated() {
            guard let cached = galleryCache[ref.idString] else { continue }
            if isToplist {
                ordered.append(
                    GallerySummary(
                        id: cached.id,
                        token: cached.token,
                        title: cached.title,
                        subtitle: cached.subtitle,
                        category: cached.category,
                        uploader: cached.uploader,
                        publishedAt: cached.publishedAt,
                        pageCount: cached.pageCount,
                        fileSizeBytes: cached.fileSizeBytes,
                        language: cached.language,
                        rating: cached.rating,
                        ratingCount: cached.ratingCount,
                        coverAspectRatio: cached.coverAspectRatio,
                        coverPalette: cached.coverPalette,
                        coverStyle: cached.coverStyle,
                        coverURL: cached.coverURL,
                        isPopular: cached.isPopular,
                        rankPosition: rankStartOffset + idx + 1,
                        isWatched: cached.isWatched,
                        initialFavoriteCategory: cached.initialFavoriteCategory,
                        tags: cached.tags,
                        comments: cached.comments
                    )
                )
            } else {
                ordered.append(cached)
            }
        }
        return ordered
    }

    private func fetchGDataBatch(
        refs: [EHGalleryRef],
        rankStartOffset: Int = 0,
        isPopular: Bool,
        isWatched: Bool,
        isToplist: Bool
    ) async throws -> [GallerySummary] {
        guard let apiURL = URL(string: "https://api.e-hentai.org/api.php") else {
            throw ComicServiceError.unknown("Invalid gdata API URL")
        }

        struct GDataPayload: Encodable {
            let method: String = "gdata"
            let gidlist: [[AnyCodableValue]]
            let namespace: Int = 1
        }

        let gidList: [[AnyCodableValue]] = refs.map { [.int($0.gid), .string($0.token)] }
        let body = try JSONEncoder().encode(GDataPayload(gidlist: gidList))

        var request = URLRequest(url: apiURL)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("ios-comic-client/1.0", forHTTPHeaderField: "User-Agent")

        await enforceBatchSpacing()
        try Task.checkCancellation()

        let (data, response) = try await performRequest(request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw ComicServiceError.serviceBlocked(reason: "Official gdata API returned HTTP \(code).")
        }

        let decoded = try JSONDecoder().decode(EHGDataEnvelope.self, from: data)
        let byID = Dictionary(uniqueKeysWithValues: decoded.gmetadata.map { ($0.gid, $0) })

        var ordered: [GallerySummary] = []
        for (idx, ref) in refs.enumerated() {
            guard let meta = byID[ref.gid], meta.error == nil else { continue }
            ordered.append(
                EHHTMLParser.mapGDataItem(
                    meta,
                    rankPosition: isToplist ? (rankStartOffset + idx + 1) : nil,
                    isPopular: isPopular,
                    isWatched: isWatched
                )
            )
        }
        return ordered
    }

    // MARK: - Low-Level Safe Transport

    private func fetchText(url: URL, credentials: EHSessionCredentials?) async throws -> (String, Int) {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("ios-comic-client/1.0", forHTTPHeaderField: "User-Agent")
        if let credentials, isPermittedCookieHost(url: url, credentials: credentials) {
            request.setValue(credentials.cookieHeaderValue, forHTTPHeaderField: "Cookie")
        }

        try Task.checkCancellation()

        let (data, response) = try await performRequest(request)
        let http = response as? HTTPURLResponse
        let status = http?.statusCode ?? 0
        // Detect Sad Panda / image response when exhentai.org denies access (never bypass)
        if let contentType = http?.value(forHTTPHeaderField: "Content-Type")?.lowercased(),
           contentType.hasPrefix("image/") {
            throw ComicServiceError.unauthorized
        }
        let text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        return (text, status)
    }

    private func postForm(url: URL, fields: [String: String], credentials: EHSessionCredentials) async throws -> (String, Int) {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.setValue("ios-comic-client/1.0", forHTTPHeaderField: "User-Agent")
        if isPermittedCookieHost(url: url, credentials: credentials) {
            request.setValue(credentials.cookieHeaderValue, forHTTPHeaderField: "Cookie")
        }

        var form = URLComponents()
        form.queryItems = fields.map { URLQueryItem(name: $0.key, value: $0.value) }
        request.httpBody = Data((form.percentEncodedQuery ?? "").utf8)

        try Task.checkCancellation()

        let (data, response) = try await performRequest(request)
        let http = response as? HTTPURLResponse
        let status = http?.statusCode ?? 0
        let text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        return (text, status)
    }

    private func isPermittedCookieHost(url: URL, credentials: EHSessionCredentials) -> Bool {
        guard let host = url.host()?.lowercased() else { return false }
        if host.hasSuffix(credentials.host.lowercased()) {
            return true
        }
        // Allow home.php / toplist.php on e-hentai.org with user's authorized session when signed in
        if host == "e-hentai.org" {
            return true
        }
        return false
    }

    private func fetchBinary(url: URL, credentials: EHSessionCredentials? = nil) async throws -> Data {
        if url.absoluteString.contains("/509.gif") || url.absoluteString.contains("/509s.gif") {
            throw ComicServiceError.quotaExceeded
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("ios-comic-client/1.0", forHTTPHeaderField: "User-Agent")
        if let credentials, isPermittedCookieHost(url: url, credentials: credentials) {
            request.setValue(credentials.cookieHeaderValue, forHTTPHeaderField: "Cookie")
        }

        try Task.checkCancellation()

        let (data, response) = try await performRequest(request)
        if let http = response as? HTTPURLResponse {
            if let finalURL = http.url?.absoluteString,
               finalURL.contains("/509.gif") || finalURL.contains("/509s.gif") {
                throw ComicServiceError.quotaExceeded
            }
            if http.statusCode == 509 {
                throw ComicServiceError.quotaExceeded
            }
            if !(200..<300).contains(http.statusCode) {
                if http.statusCode == 429 {
                    throw ComicServiceError.rateLimited(retryAfterSeconds: 10)
                }
                throw ComicServiceError.serviceBlocked(reason: "Image host returned HTTP \(http.statusCode).")
            }
        }
        return data
    }

    private func performRequest(_ request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await session.data(for: request)
        } catch let error as URLError {
            switch error.code {
            case .cancelled:
                throw ComicServiceError.cancelled
            case .timedOut:
                throw ComicServiceError.timeout
            case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost:
                throw ComicServiceError.networkUnavailable
            default:
                throw ComicServiceError.unknown(LogRedactor.redact(error.localizedDescription))
            }
        } catch is CancellationError {
            throw ComicServiceError.cancelled
        }
    }

    private func enforceBatchSpacing() async {
        let elapsed = Date().timeIntervalSince(lastBatchTimestamp)
        if elapsed < minBatchSpacingSeconds {
            let waitMs = UInt64(((minBatchSpacingSeconds - elapsed) * 1000).rounded())
            try? await Task.sleep(for: .milliseconds(waitMs))
        }
        lastBatchTimestamp = Date()
    }

    private static func slotColor(_ index: Int) -> String {
        let tokens = ["blue", "indigo", "teal", "orange", "green", "purple", "pink", "red", "yellow", "gray"]
        return tokens[index % tokens.count]
    }
}

private enum AnyCodableValue: Encodable {
    case int(Int64)
    case string(String)

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .int(let v): try container.encode(v)
        case .string(let s): try container.encode(s)
        }
    }
}
