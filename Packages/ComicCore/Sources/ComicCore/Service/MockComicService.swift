import Foundation

// MARK: - Mock Fault Injection (For Automated Tests & QA Scenarios)

public struct MockFaultConfiguration: Sendable, Equatable {
    public var simulatedLatencyMs: UInt64
    public var failNextBrowseWith: ComicServiceError?
    public var failNextDetailWith: ComicServiceError?
    public var failingPageIndices: Set<Int>
    public var triggerQuotaExceededAtPage: Int?
    public var forceEmptyBrowse: Bool

    public init(
        simulatedLatencyMs: UInt64 = 0,
        failNextBrowseWith: ComicServiceError? = nil,
        failNextDetailWith: ComicServiceError? = nil,
        failingPageIndices: Set<Int> = [],
        triggerQuotaExceededAtPage: Int? = nil,
        forceEmptyBrowse: Bool = false
    ) {
        self.simulatedLatencyMs = simulatedLatencyMs
        self.failNextBrowseWith = failNextBrowseWith
        self.failNextDetailWith = failNextDetailWith
        self.failingPageIndices = failingPageIndices
        self.triggerQuotaExceededAtPage = triggerQuotaExceededAtPage
        self.forceEmptyBrowse = forceEmptyBrowse
    }
}

// MARK: - Fixture Decoder Envelope

private struct MockCatalogEnvelope: Codable {
    let schemaVersion: Int
    let mode: String
    let notice: String
    let favoriteCategories: [FavoriteCategory]
    let galleries: [GallerySummary]
}

// MARK: - Deterministic Sanitized Mock Service

public actor MockComicService: ComicServiceProtocol {
    public nonisolated let mode: ServiceMode = .mockSanitized

    private let catalog: [GallerySummary]
    private let categories: [FavoriteCategory]
    private var faultConfig: MockFaultConfiguration
    private var pageFetchCount: Int = 0
    private var detailFetchCount: Int = 0

    public var favoriteCategories: [FavoriteCategory] {
        categories
    }

    public init(faultConfig: MockFaultConfiguration = .init()) {
        self.faultConfig = faultConfig
        if let loaded = Self.loadBundledCatalog() {
            self.catalog = loaded.galleries
            self.categories = loaded.favoriteCategories
        } else {
            self.categories = Self.defaultCategories
            self.catalog = Self.fallbackCatalog
        }
    }

    public init(galleries: [GallerySummary], categories: [FavoriteCategory] = [], faultConfig: MockFaultConfiguration = .init()) {
        self.catalog = galleries
        self.categories = categories.isEmpty ? Self.defaultCategories : categories
        self.faultConfig = faultConfig
    }

    public func updateFaults(_ config: MockFaultConfiguration) {
        self.faultConfig = config
    }

    public func metricsSnapshot() -> (pageFetches: Int, detailFetches: Int) {
        (pageFetchCount, detailFetchCount)
    }

    public func allCatalogGalleries() -> [GallerySummary] {
        catalog
    }

    public func fetchGalleries(
        source: FeedSource,
        filter: SearchFilter,
        toplistTimeframe: ToplistTimeframe,
        cursor: String?,
        pageSize: Int = 10,
        blockRules: [ContentBlockRule] = []
    ) async throws -> GalleryPageResult {
        if let validation = filter.validationError() {
            throw ComicServiceError.invalidFilter(validation)
        }
        if faultConfig.simulatedLatencyMs > 0 {
            try await Task.sleep(for: .milliseconds(faultConfig.simulatedLatencyMs))
        }
        try Task.checkCancellation()

        if let injected = faultConfig.failNextBrowseWith {
            faultConfig.failNextBrowseWith = nil
            throw injected
        }
        if faultConfig.forceEmptyBrowse {
            return GalleryPageResult(items: [], nextCursor: nil, totalCount: 0, sourceMode: mode)
        }

        // 1. Source filter
        var filtered: [GallerySummary] = switch source {
        case .latest:
            catalog
        case .popular:
            catalog.filter(\.isPopular)
        case .toplist:
            catalog.sorted { ($0.rankPosition ?? 999) < ($1.rankPosition ?? 999) }
        case .watched:
            catalog.filter(\.isWatched)
        }

        // 2. Category, rating, pages, language, date seek, keyword/tag & block rules
        let trimmedQuery = filter.keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        let queryTokens = trimmedQuery.split(separator: " ").map(String.init)

        filtered = filtered.filter { gallery in
            guard filter.includedCategories.contains(gallery.category) else { return false }
            guard gallery.rating >= Double(filter.minRating) else { return false }
            if let minP = filter.minPages, gallery.pageCount < minP { return false }
            if let maxP = filter.maxPages, gallery.pageCount > maxP { return false }
            if let lang = filter.language, !lang.isEmpty,
               gallery.language.caseInsensitiveCompare(lang) != .orderedSame {
                return false
            }
            if let seekDate = filter.seekBeforeDate, gallery.publishedAt > seekDate {
                return false
            }
            for rule in blockRules where rule.matches(gallery) {
                return false
            }
            for token in queryTokens {
                let clean = token.replacingOccurrences(of: "\"", with: "").replacingOccurrences(of: "$", with: "")
                if clean.contains(":") {
                    let parts = clean.split(separator: ":", maxSplits: 1).map(String.init)
                    if parts.count == 2 {
                        let ns = parts[0]
                        let val = parts[1]
                        if ns.caseInsensitiveCompare("uploader") == .orderedSame {
                            guard gallery.uploader.localizedCaseInsensitiveContains(val) else { return false }
                        } else {
                            let tagMatch = gallery.tags.contains {
                                $0.namespace.caseInsensitiveCompare(ns) == .orderedSame &&
                                $0.name.localizedCaseInsensitiveContains(val)
                            }
                            guard tagMatch else { return false }
                        }
                        continue
                    }
                }
                let textMatch = gallery.title.localizedCaseInsensitiveContains(clean)
                    || gallery.subtitle.localizedCaseInsensitiveContains(clean)
                    || gallery.uploader.localizedCaseInsensitiveContains(clean)
                    || gallery.tags.contains { $0.name.localizedCaseInsensitiveContains(clean) }
                if !textMatch { return false }
            }
            return true
        }

        // 3. Sort (preserve rank order for Toplist unless explicitly changed)
        if source != .toplist {
            switch filter.sortOption {
            case .newest:
                filtered.sort { $0.publishedAt > $1.publishedAt }
            case .highestRated:
                filtered.sort { $0.rating > $1.rating }
            case .mostPages:
                filtered.sort { $0.pageCount > $1.pageCount }
            case .titleAscending:
                filtered.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            }
        } else if toplistTimeframe == .yesterday {
            filtered.sort { $0.rating > $1.rating }
        }

        // 4. Cursor pagination
        let offset = cursor.flatMap(Int.init) ?? 0
        let safePageSize = max(1, pageSize)
        guard offset < filtered.count else {
            return GalleryPageResult(items: [], nextCursor: nil, totalCount: filtered.count, sourceMode: mode)
        }
        let end = min(offset + safePageSize, filtered.count)
        let slice = Array(filtered[offset..<end])
        let next = end < filtered.count ? String(end) : nil

        return GalleryPageResult(
            items: slice,
            nextCursor: next,
            totalCount: filtered.count,
            sourceMode: mode
        )
    }

    public func fetchDetail(galleryID: String) async throws -> GalleryDetail {
        detailFetchCount += 1
        if faultConfig.simulatedLatencyMs > 0 {
            try await Task.sleep(for: .milliseconds(faultConfig.simulatedLatencyMs))
        }
        try Task.checkCancellation()

        if let injected = faultConfig.failNextDetailWith {
            faultConfig.failNextDetailWith = nil
            throw injected
        }
        guard let summary = catalog.first(where: { $0.id == galleryID }) else {
            throw ComicServiceError.notFound("galleryID=\(galleryID)")
        }
        let previewIndices = Array(0..<summary.pageCount)
        return GalleryDetail(summary: summary, previewPageIndices: previewIndices, sourceMode: mode)
    }

    public func fetchPageAsset(galleryID: String, pageIndex: Int) async throws -> ComicPageAsset {
        pageFetchCount += 1
        if faultConfig.simulatedLatencyMs > 0 {
            try await Task.sleep(for: .milliseconds(faultConfig.simulatedLatencyMs))
        }
        try Task.checkCancellation()

        if let quotaPage = faultConfig.triggerQuotaExceededAtPage, pageIndex == quotaPage {
            throw ComicServiceError.quotaExceeded
        }
        if faultConfig.failingPageIndices.contains(pageIndex) {
            throw ComicServiceError.corruptImage(pageIndex: pageIndex)
        }
        guard let summary = catalog.first(where: { $0.id == galleryID }) else {
            throw ComicServiceError.notFound("galleryID=\(galleryID)")
        }
        guard pageIndex >= 0, pageIndex < summary.pageCount else {
            throw ComicServiceError.notFound("page=\(pageIndex)")
        }

        // Deterministic synthetic geometric SVG/UTF-8 payload (~4 KB per page, non-explicit)
        let payload = Self.makeSyntheticPageData(gallery: summary, pageIndex: pageIndex)
        let width = 1200
        let height = Int((Double(width) / max(summary.coverAspectRatio, 0.45)).rounded())
        return ComicPageAsset(
            galleryID: galleryID,
            pageIndex: pageIndex,
            data: payload,
            pixelWidth: width,
            pixelHeight: height,
            isOfflineLocal: false
        )
    }

    private static func makeSyntheticPageData(gallery: GallerySummary, pageIndex: Int) -> Data {
        let primary = gallery.coverPalette.first ?? "#1B3B6F"
        let secondary = gallery.coverPalette.dropFirst().first ?? "#4E9AF1"
        let accent = gallery.coverPalette.dropFirst(2).first ?? "#F2C14E"
        let svg = """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1200 1700">
          <rect width="1200" height="1700" fill="\(primary)"/>
          <rect x="64" y="64" width="1072" height="1572" rx="28" fill="\(secondary)" fill-opacity="0.25" stroke="\(accent)" stroke-width="6"/>
          <text x="120" y="220" fill="#FFFFFF" font-size="56" font-family="sans-serif">\(gallery.id) · Page \(pageIndex + 1)/\(gallery.pageCount)</text>
          <text x="120" y="310" fill="\(accent)" font-size="36" font-family="sans-serif">\(gallery.category.displayName) · \(gallery.language)</text>
        </svg>
        """
        // Pad deterministically to ~4 KiB for realistic cache/quota accounting tests
        var data = Data(svg.utf8)
        if data.count < 4096 {
            data.append(Data(repeating: 0x20, count: 4096 - data.count))
        }
        return data
    }

    private static func loadBundledCatalog() -> MockCatalogEnvelope? {
        guard let url = Bundle.module.url(forResource: "MockCatalogFixture", withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(MockCatalogEnvelope.self, from: data)
    }

    private static let defaultCategories: [FavoriteCategory] = (0..<10).map {
        FavoriteCategory(index: $0, name: "Favorites \($0)", colorToken: "blue")
    }

    private static let fallbackCatalog: [GallerySummary] = [
        GallerySummary(
            id: "100001",
            token: "mocktok001",
            title: "Orbital Tramway Chronicles: Issue 01",
            subtitle: "軌道トラム紀行 第一集",
            category: .doujinshi,
            uploader: "studio_kurogane",
            publishedAt: Date(timeIntervalSince1970: 1_795_857_300),
            pageCount: 24,
            fileSizeBytes: 18_432_000,
            language: "Japanese",
            rating: 4.8,
            ratingCount: 412,
            coverAspectRatio: 0.707,
            coverPalette: ["#1B3B6F", "#4E9AF1", "#F2C14E"],
            coverStyle: "editorial_grid",
            isPopular: true,
            rankPosition: 1,
            isWatched: true,
            initialFavoriteCategory: 1,
            tags: [ComicTag(namespace: "language", name: "japanese"), ComicTag(namespace: "misc", name: "sci_fi")],
            comments: []
        )
    ]
}
