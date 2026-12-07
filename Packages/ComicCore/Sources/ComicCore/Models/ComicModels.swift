import Foundation

// MARK: - Service Mode & Load State

public enum ServiceMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case mockSanitized = "mock"
    case authorizedProduction = "production"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .mockSanitized: "Mock Mode (Offline Fixtures)"
        case .authorizedProduction: "Live E-Hentai (HTTPS)"
        }
    }
}

public enum LoadState<Value: Sendable>: Sendable {
    case idle
    case loading
    case loaded(Value)
    case empty(String)
    case failed(ComicServiceError)

    public var value: Value? {
        if case .loaded(let v) = self { return v }
        return nil
    }

    public var isLoading: Bool {
        if case .loading = self { return true }
        return false
    }
}

// MARK: - Categories (10-bit exclusion mask)

public enum GalleryCategory: String, Codable, Sendable, CaseIterable, Identifiable, Hashable {
    case doujinshi
    case manga
    case artistCG
    case gameCG
    case western
    case nonH
    case imageSet
    case cosplay
    case asianPorn
    case misc

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .doujinshi: "Doujinshi"
        case .manga: "Manga"
        case .artistCG: "Artist CG"
        case .gameCG: "Game CG"
        case .western: "Western"
        case .nonH: "Non-H"
        case .imageSet: "Image Set"
        case .cosplay: "Cosplay"
        case .asianPorn: "Asian"
        case .misc: "Misc"
        }
    }

    public var bitMask: Int {
        switch self {
        case .misc: 1 << 0
        case .doujinshi: 1 << 1
        case .manga: 1 << 2
        case .artistCG: 1 << 3
        case .gameCG: 1 << 4
        case .imageSet: 1 << 5
        case .cosplay: 1 << 6
        case .asianPorn: 1 << 7
        case .nonH: 1 << 8
        case .western: 1 << 9
        }
    }

    public static func excludedMask(for included: Set<GalleryCategory>) -> Int {
        let allMask = 0x3FF
        let includedMask = included.reduce(0) { $0 | $1.bitMask }
        return (~includedMask) & allMask
    }
}

// MARK: - Feed Sources, Toplist, Density & Reader Modes

public enum FeedSource: String, Codable, Sendable, CaseIterable, Identifiable, Hashable {
    case latest
    case popular
    case toplist
    case watched

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .latest: "Latest"
        case .popular: "Popular"
        case .toplist: "Toplist"
        case .watched: "Watched"
        }
    }

    public var systemImage: String {
        switch self {
        case .latest: "sparkles.rectangle.stack"
        case .popular: "flame"
        case .toplist: "chart.bar.xaxis"
        case .watched: "eye"
        }
    }
}

public enum ToplistTimeframe: String, Codable, Sendable, CaseIterable, Identifiable, Hashable {
    case yesterday
    case pastMonth
    case pastYear
    case allTime

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .yesterday: "Yesterday"
        case .pastMonth: "Past Month"
        case .pastYear: "Past Year"
        case .allTime: "All Time"
        }
    }
}

public enum BrowseDensity: String, Codable, Sendable, CaseIterable, Identifiable, Hashable {
    case detailedList
    case compactGrid
    case waterfall

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .detailedList: "Detailed List"
        case .compactGrid: "Compact Grid"
        case .waterfall: "Waterfall"
        }
    }

    public var systemImage: String {
        switch self {
        case .detailedList: "list.bullet.below.rectangle"
        case .compactGrid: "square.grid.2x2"
        case .waterfall: "rectangle.3.group"
        }
    }
}

public enum FavoritesLayout: String, Codable, Sendable, CaseIterable, Identifiable, Hashable {
    case grid2
    case grid3
    case detailedList

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .grid2: "2-Column Grid"
        case .grid3: "3-Column Compact"
        case .detailedList: "Detailed List"
        }
    }

    public var systemImage: String {
        switch self {
        case .grid2: "square.grid.2x2"
        case .grid3: "square.grid.3x3"
        case .detailedList: "list.bullet"
        }
    }
}

public enum FavoritesViewStyle: String, Codable, Sendable, CaseIterable, Identifiable, Hashable {
    case folderDrawer
    case albumBookshelf

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .folderDrawer: "Folder Drawer"
        case .albumBookshelf: "Album Bookshelf"
        }
    }

    public var systemImage: String {
        switch self {
        case .folderDrawer: "rectangle.grid.2x2"
        case .albumBookshelf: "folder"
        }
    }
}

public enum ReadingDirection: String, Codable, Sendable, CaseIterable, Identifiable, Hashable {
    case rightToLeft
    case leftToRight
    case verticalWebtoon
    case dualPageRTL
    case dualPageLTR

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .rightToLeft: "Right to Left"
        case .leftToRight: "Left to Right"
        case .verticalWebtoon: "Vertical Webtoon"
        case .dualPageRTL: "Dual Page (RTL)"
        case .dualPageLTR: "Dual Page (LTR)"
        }
    }

    public var isRTL: Bool {
        self == .rightToLeft || self == .dualPageRTL
    }

    public var isDualPage: Bool {
        self == .dualPageRTL || self == .dualPageLTR
    }

    public var isVertical: Bool {
        self == .verticalWebtoon
    }
}

public enum AppAppearance: String, Codable, Sendable, CaseIterable, Identifiable {
    case system
    case light
    case dark

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
}

public enum AppLanguage: String, Codable, Sendable, CaseIterable, Identifiable {
    case system = "system"
    case zhHans = "zh-Hans"
    case zhHant = "zh-Hant"
    case english = "en"
    case japanese = "ja"

    public var id: String { rawValue }

    public var nativeDisplayName: String {
        switch self {
        case .system: "System / 跟随系统"
        case .zhHans: "简体中文"
        case .zhHant: "繁體中文"
        case .english: "English"
        case .japanese: "日本語"
        }
    }
}

// MARK: - Archive Downloads & Image Quota Models

public enum ArchiveResolution: String, Codable, Sendable, CaseIterable, Identifiable {
    case original = "org"
    case resample = "res"

    public var id: String { rawValue }
}

public struct ArchiveOption: Codable, Sendable, Hashable, Identifiable {
    public var id: String { resolution.rawValue }
    public let resolution: ArchiveResolution
    public let title: String
    public let costDescription: String
    public let fileSizeDescription: String
    public let isFree: Bool

    public init(
        resolution: ArchiveResolution,
        title: String,
        costDescription: String,
        fileSizeDescription: String,
        isFree: Bool
    ) {
        self.resolution = resolution
        self.title = title
        self.costDescription = costDescription
        self.fileSizeDescription = fileSizeDescription
        self.isFree = isFree
    }
}

public struct GalleryArchiveInfo: Codable, Sendable, Hashable {
    public let galleryID: String
    public let archiverURL: URL?
    public let options: [ArchiveOption]
    public let currentGP: String?
    public let currentCredits: String?

    public init(
        galleryID: String,
        archiverURL: URL?,
        options: [ArchiveOption],
        currentGP: String? = nil,
        currentCredits: String? = nil
    ) {
        self.galleryID = galleryID
        self.archiverURL = archiverURL
        self.options = options
        self.currentGP = currentGP
        self.currentCredits = currentCredits
    }
}

public struct ImageLimitsInfo: Codable, Sendable, Hashable {
    public enum IPStatus: String, Codable, Sendable {
        case normal
        case reducedResolution
    }

    public let currentUsage: Int?
    public let maxLimit: Int?
    public let resetCostGP: Int?
    public let ipStatus: IPStatus?
    public let currentGP: String?
    public let currentCredits: String?
    public let fetchedAt: Date

    public var usageFraction: Double {
        guard let currentUsage, let maxLimit, maxLimit > 0 else { return 0 }
        return min(max(Double(currentUsage) / Double(maxLimit), 0), 1)
    }

    public init(
        currentUsage: Int?,
        maxLimit: Int?,
        resetCostGP: Int?,
        ipStatus: IPStatus? = nil,
        currentGP: String? = nil,
        currentCredits: String? = nil,
        fetchedAt: Date = Date()
    ) {
        self.currentUsage = currentUsage
        self.maxLimit = maxLimit
        self.resetCostGP = resetCostGP
        self.ipStatus = ipStatus
        self.currentGP = currentGP
        self.currentCredits = currentCredits
        self.fetchedAt = fetchedAt
    }
}

public struct GalleryPreviewThumbnail: Codable, Sendable, Hashable {
    public let pageIndex: Int
    public let imageURL: URL
    public let isSprite: Bool
    public let spriteOffsetX: Int
    public let spriteOffsetY: Int
    public let spriteWidth: Int
    public let spriteHeight: Int

    public init(
        pageIndex: Int,
        imageURL: URL,
        isSprite: Bool = false,
        spriteOffsetX: Int = 0,
        spriteOffsetY: Int = 0,
        spriteWidth: Int = 0,
        spriteHeight: Int = 0
    ) {
        self.pageIndex = pageIndex
        self.imageURL = imageURL
        self.isSprite = isSprite
        self.spriteOffsetX = spriteOffsetX
        self.spriteOffsetY = spriteOffsetY
        self.spriteWidth = spriteWidth
        self.spriteHeight = spriteHeight
    }
}

public struct GalleryVersionLink: Codable, Sendable, Hashable, Identifiable {
    public var id: String { "\(isParent ? "parent" : "newer")-\(galleryID)" }
    public let galleryID: String
    public let token: String
    public let title: String
    public let addedDate: String
    public let isParent: Bool

    public init(galleryID: String, token: String, title: String, addedDate: String = "", isParent: Bool) {
        self.galleryID = galleryID
        self.token = token
        self.title = title
        self.addedDate = addedDate
        self.isParent = isParent
    }
}

public struct GalleryTorrent: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    public let sizeDescription: String
    public let seeds: Int
    public let peers: Int
    public let downloads: Int
    public let postedAt: String
    public let uploader: String
    public let downloadURL: URL?
    public let magnetURI: String?

    public init(
        id: String,
        name: String,
        sizeDescription: String,
        seeds: Int,
        peers: Int,
        downloads: Int,
        postedAt: String,
        uploader: String,
        downloadURL: URL?,
        magnetURI: String?
    ) {
        self.id = id
        self.name = name
        self.sizeDescription = sizeDescription
        self.seeds = seeds
        self.peers = peers
        self.downloads = downloads
        self.postedAt = postedAt
        self.uploader = uploader
        self.downloadURL = downloadURL
        self.magnetURI = magnetURI
    }
}

public struct GalleryStatsInfo: Codable, Sendable, Hashable {
    public let visitsAllTime: String
    public let visitsPastYear: String
    public let visitsPastMonth: String
    public let visitsYesterday: String
    public let rankAllTime: String?
    public let rankPastYear: String?
    public let rankPastMonth: String?
    public let rankYesterday: String?
    public let favoritesCount: String?

    public init(
        visitsAllTime: String,
        visitsPastYear: String,
        visitsPastMonth: String,
        visitsYesterday: String,
        rankAllTime: String? = nil,
        rankPastYear: String? = nil,
        rankPastMonth: String? = nil,
        rankYesterday: String? = nil,
        favoritesCount: String? = nil
    ) {
        self.visitsAllTime = visitsAllTime
        self.visitsPastYear = visitsPastYear
        self.visitsPastMonth = visitsPastMonth
        self.visitsYesterday = visitsYesterday
        self.rankAllTime = rankAllTime
        self.rankPastYear = rankPastYear
        self.rankPastMonth = rankPastMonth
        self.rankYesterday = rankYesterday
        self.favoritesCount = favoritesCount
    }
}

public struct MyTagEntry: Codable, Sendable, Hashable, Identifiable {
    public var id: Int { tagID }
    public let tagID: Int
    public let tag: String
    public let isWatched: Bool
    public let isHidden: Bool
    public let weight: Int
    public let colorHex: String?

    public init(
        tagID: Int,
        tag: String,
        isWatched: Bool,
        isHidden: Bool,
        weight: Int,
        colorHex: String? = nil
    ) {
        self.tagID = tagID
        self.tag = tag
        self.isWatched = isWatched
        self.isHidden = isHidden
        self.weight = weight
        self.colorHex = colorHex
    }
}

public struct MyTagSetSummary: Codable, Sendable, Hashable, Identifiable {
    public var id: Int { number }
    public let number: Int
    public let name: String

    public init(number: Int, name: String) {
        self.number = number
        self.name = name
    }
}

public struct MyTagsPageData: Codable, Sendable, Hashable {
    public let activeTagSetNo: Int
    public let tagSets: [MyTagSetSummary]
    public let entries: [MyTagEntry]

    public init(activeTagSetNo: Int, tagSets: [MyTagSetSummary], entries: [MyTagEntry]) {
        self.activeTagSetNo = activeTagSetNo
        self.tagSets = tagSets
        self.entries = entries
    }
}

public struct ImageSearchOptions: Codable, Sendable, Hashable {
    public var similarSearch: Bool
    public var coversOnly: Bool
    public var includeExpunged: Bool

    public init(similarSearch: Bool = true, coversOnly: Bool = false, includeExpunged: Bool = false) {
        self.similarSearch = similarSearch
        self.coversOnly = coversOnly
        self.includeExpunged = includeExpunged
    }
}

public enum CloudFavoriteSortOrder: String, Codable, Sendable, CaseIterable, Identifiable {
    case favoritedTime = "f"
    case publishedTime = "p"

    public var id: String { rawValue }
}

public enum ReaderTapZonePreset: String, Codable, Sendable, CaseIterable, Identifiable {
    case standard
    case oneHandedRight
    case oneHandedLeft
    case vertical

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .standard: "Standard (Left / Menu / Right)"
        case .oneHandedRight: "One-Handed Right (Next on Right & Bottom)"
        case .oneHandedLeft: "One-Handed Left (Next on Left & Bottom)"
        case .vertical: "Vertical (Top Prev / Bottom Next)"
        }
    }
}

public enum ReaderPageFitMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case fitScreen
    case fitWidth
    case fitHeight

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .fitScreen: "Fit Screen"
        case .fitWidth: "Fit Width"
        case .fitHeight: "Fit Height"
        }
    }
}

public enum ReaderBackdrop: String, Codable, Sendable, CaseIterable, Identifiable {
    case pureBlack
    case charcoal
    case followSystem

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .pureBlack: "Pure Black (OLED)"
        case .charcoal: "Charcoal"
        case .followSystem: "Follow System"
        }
    }
}

// MARK: - Gallery, Tag, Comment & Favorite Models

public struct ComicTag: Codable, Sendable, Hashable, Identifiable {
    public let namespace: String
    public let name: String

    public var id: String { "\(namespace):\(name)" }
    public var queryToken: String {
        name.contains(" ") ? "\(namespace):\"\(name)$\"" : "\(namespace):\(name)"
    }

    public init(namespace: String, name: String) {
        self.namespace = namespace
        self.name = name
    }
}

public struct GalleryComment: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let author: String
    public let postedAt: Date
    public let score: Int
    public let body: String
    public let isEditable: Bool
    public let voteState: Int // -1, 0, +1

    public init(
        id: String,
        author: String,
        postedAt: Date,
        score: Int,
        body: String,
        isEditable: Bool = false,
        voteState: Int = 0
    ) {
        self.id = id
        self.author = author
        self.postedAt = postedAt
        self.score = score
        self.body = body
        self.isEditable = isEditable
        self.voteState = voteState
    }

    private enum CodingKeys: String, CodingKey {
        case id, author, postedAt, score, body, isEditable, voteState
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.author = try c.decode(String.self, forKey: .author)
        self.postedAt = try c.decode(Date.self, forKey: .postedAt)
        self.score = try c.decode(Int.self, forKey: .score)
        self.body = try c.decode(String.self, forKey: .body)
        self.isEditable = try c.decodeIfPresent(Bool.self, forKey: .isEditable) ?? false
        self.voteState = try c.decodeIfPresent(Int.self, forKey: .voteState) ?? 0
    }
}

public struct FavoriteCategory: Codable, Sendable, Hashable, Identifiable {
    public let index: Int
    public var name: String
    public var colorToken: String

    public var id: Int { index }

    public init(index: Int, name: String, colorToken: String) {
        self.index = index
        self.name = name
        self.colorToken = colorToken
    }
}

public struct GallerySummary: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let token: String
    public let title: String
    public let subtitle: String
    public let category: GalleryCategory
    public let uploader: String
    public let publishedAt: Date
    public let pageCount: Int
    public let fileSizeBytes: Int64
    public let language: String
    public let rating: Double
    public let ratingCount: Int
    public let coverAspectRatio: Double
    public let coverPalette: [String]
    public let coverStyle: String
    public let coverURL: URL?
    public let isPopular: Bool
    public let rankPosition: Int?
    public let isWatched: Bool
    public let initialFavoriteCategory: Int?
    public let tags: [ComicTag]
    public let comments: [GalleryComment]

    public init(
        id: String,
        token: String,
        title: String,
        subtitle: String,
        category: GalleryCategory,
        uploader: String,
        publishedAt: Date,
        pageCount: Int,
        fileSizeBytes: Int64,
        language: String,
        rating: Double,
        ratingCount: Int,
        coverAspectRatio: Double,
        coverPalette: [String],
        coverStyle: String,
        coverURL: URL? = nil,
        isPopular: Bool,
        rankPosition: Int?,
        isWatched: Bool,
        initialFavoriteCategory: Int?,
        tags: [ComicTag],
        comments: [GalleryComment]
    ) {
        self.id = id
        self.token = token
        self.title = title
        self.subtitle = subtitle
        self.category = category
        self.uploader = uploader
        self.publishedAt = publishedAt
        self.pageCount = pageCount
        self.fileSizeBytes = fileSizeBytes
        self.language = language
        self.rating = rating
        self.ratingCount = ratingCount
        self.coverAspectRatio = coverAspectRatio
        self.coverPalette = coverPalette
        self.coverStyle = coverStyle
        self.coverURL = coverURL
        self.isPopular = isPopular
        self.rankPosition = rankPosition
        self.isWatched = isWatched
        self.initialFavoriteCategory = initialFavoriteCategory
        self.tags = tags
        self.comments = comments
    }

    public var tagsByNamespace: [(namespace: String, tags: [ComicTag])] {
        let grouped = Dictionary(grouping: tags, by: \.namespace)
        return grouped.keys.sorted().map { ns in
            (namespace: ns, tags: grouped[ns] ?? [])
        }
    }
}

public struct GalleryDetail: Codable, Sendable, Hashable {
    public let summary: GallerySummary
    public let previewPageIndices: [Int]
    public let previewThumbnails: [Int: GalleryPreviewThumbnail]
    public let pagesPerPreviewBatch: Int
    public let versionLinks: [GalleryVersionLink]
    public let sourceMode: ServiceMode
    public let fetchedAt: Date

    public init(
        summary: GallerySummary,
        previewPageIndices: [Int],
        previewThumbnails: [Int: GalleryPreviewThumbnail] = [:],
        pagesPerPreviewBatch: Int = 20,
        versionLinks: [GalleryVersionLink] = [],
        sourceMode: ServiceMode,
        fetchedAt: Date = Date()
    ) {
        self.summary = summary
        self.previewPageIndices = previewPageIndices
        self.previewThumbnails = previewThumbnails
        self.pagesPerPreviewBatch = max(1, pagesPerPreviewBatch)
        self.versionLinks = versionLinks
        self.sourceMode = sourceMode
        self.fetchedAt = fetchedAt
    }
}

public struct GalleryPageResult: Sendable, Equatable {
    public let items: [GallerySummary]
    public let nextCursor: String?
    public let totalCount: Int
    public let sourceMode: ServiceMode
    public let hasNoWatchedTags: Bool

    public init(
        items: [GallerySummary],
        nextCursor: String?,
        totalCount: Int,
        sourceMode: ServiceMode,
        hasNoWatchedTags: Bool = false
    ) {
        self.items = items
        self.nextCursor = nextCursor
        self.totalCount = totalCount
        self.sourceMode = sourceMode
        self.hasNoWatchedTags = hasNoWatchedTags
    }
}

// MARK: - Search, Filter, Quick Search & Content Block Rules

public struct SearchFilter: Codable, Sendable, Hashable {
    public var keyword: String
    public var includedCategories: Set<GalleryCategory>
    public var minRating: Int
    public var minPages: Int?
    public var maxPages: Int?
    public var language: String?
    public var sortOption: BrowseSortOption
    public var seekBeforeDate: Date?
    public var includeExpunged: Bool
    public var onlyWithTorrents: Bool
    public var searchName: Bool
    public var searchTags: Bool
    public var searchDescription: Bool
    public var searchTorrents: Bool

    public init(
        keyword: String = "",
        includedCategories: Set<GalleryCategory> = Set(GalleryCategory.allCases),
        minRating: Int = 1,
        minPages: Int? = nil,
        maxPages: Int? = nil,
        language: String? = nil,
        sortOption: BrowseSortOption = .newest,
        seekBeforeDate: Date? = nil,
        includeExpunged: Bool = false,
        onlyWithTorrents: Bool = false,
        searchName: Bool = true,
        searchTags: Bool = true,
        searchDescription: Bool = false,
        searchTorrents: Bool = false
    ) {
        self.keyword = keyword
        self.includedCategories = includedCategories
        self.minRating = minRating
        self.minPages = minPages
        self.maxPages = maxPages
        self.language = language
        self.sortOption = sortOption
        self.seekBeforeDate = seekBeforeDate
        self.includeExpunged = includeExpunged
        self.onlyWithTorrents = onlyWithTorrents
        self.searchName = searchName
        self.searchTags = searchTags
        self.searchDescription = searchDescription
        self.searchTorrents = searchTorrents
    }

    private enum CodingKeys: String, CodingKey {
        case keyword, includedCategories, minRating, minPages, maxPages, language, sortOption, seekBeforeDate
        case includeExpunged, onlyWithTorrents, searchName, searchTags, searchDescription, searchTorrents
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.keyword = try c.decodeIfPresent(String.self, forKey: .keyword) ?? ""
        self.includedCategories = try c.decodeIfPresent(Set<GalleryCategory>.self, forKey: .includedCategories) ?? Set(GalleryCategory.allCases)
        self.minRating = try c.decodeIfPresent(Int.self, forKey: .minRating) ?? 1
        self.minPages = try c.decodeIfPresent(Int.self, forKey: .minPages)
        self.maxPages = try c.decodeIfPresent(Int.self, forKey: .maxPages)
        self.language = try c.decodeIfPresent(String.self, forKey: .language)
        self.sortOption = try c.decodeIfPresent(BrowseSortOption.self, forKey: .sortOption) ?? .newest
        self.seekBeforeDate = try c.decodeIfPresent(Date.self, forKey: .seekBeforeDate)
        self.includeExpunged = try c.decodeIfPresent(Bool.self, forKey: .includeExpunged) ?? false
        self.onlyWithTorrents = try c.decodeIfPresent(Bool.self, forKey: .onlyWithTorrents) ?? false
        self.searchName = try c.decodeIfPresent(Bool.self, forKey: .searchName) ?? true
        self.searchTags = try c.decodeIfPresent(Bool.self, forKey: .searchTags) ?? true
        self.searchDescription = try c.decodeIfPresent(Bool.self, forKey: .searchDescription) ?? false
        self.searchTorrents = try c.decodeIfPresent(Bool.self, forKey: .searchTorrents) ?? false
    }

    public var isDefault: Bool {
        keyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        includedCategories.count == GalleryCategory.allCases.count &&
        minRating <= 1 &&
        minPages == nil &&
        maxPages == nil &&
        (language == nil || language?.isEmpty == true) &&
        sortOption == .newest &&
        seekBeforeDate == nil &&
        !includeExpunged &&
        !onlyWithTorrents &&
        searchName &&
        searchTags &&
        !searchDescription &&
        !searchTorrents
    }

    public var activeFilterCount: Int {
        var count = 0
        if includedCategories.count < GalleryCategory.allCases.count { count += 1 }
        if minRating > 1 { count += 1 }
        if minPages != nil || maxPages != nil { count += 1 }
        if let lang = language, !lang.isEmpty { count += 1 }
        if sortOption != .newest { count += 1 }
        if seekBeforeDate != nil { count += 1 }
        if includeExpunged { count += 1 }
        if onlyWithTorrents { count += 1 }
        if !searchName || !searchTags || searchDescription || searchTorrents { count += 1 }
        return count
    }

    /// Evaluates whether a gallery matches this filter locally (used for Mock mode and for Live feeds
    /// like Popular / Toplist where the remote endpoint does not accept server-side query parameters).
    public func matches(_ gallery: GallerySummary) -> Bool {
        guard includedCategories.contains(gallery.category) else { return false }
        if minRating > 1, gallery.rating < Double(minRating) {
            return false
        }
        if let minP = minPages, gallery.pageCount < minP { return false }
        if let maxP = maxPages, gallery.pageCount > maxP { return false }
        if let lang = language?.trimmingCharacters(in: .whitespacesAndNewlines), !lang.isEmpty {
            let directMatch = gallery.language.caseInsensitiveCompare(lang) == .orderedSame
            let tagMatch = gallery.tags.contains {
                $0.namespace.caseInsensitiveCompare("language") == .orderedSame &&
                $0.name.caseInsensitiveCompare(lang) == .orderedSame
            }
            if !directMatch && !tagMatch {
                return false
            }
        }
        if let seekDate = seekBeforeDate, gallery.publishedAt > seekDate {
            return false
        }

        for rawToken in Self.tokenizeQuery(keyword) {
            let isNegated = rawToken.hasPrefix("-") && rawToken.count > 1
            let tokenBody = isNegated ? String(rawToken.dropFirst()) : rawToken
            let isExact = tokenBody.hasSuffix("$") || tokenBody.hasSuffix("$\"")
            let clean = tokenBody.replacingOccurrences(of: "\"", with: "").replacingOccurrences(of: "$", with: "")
            guard !clean.isEmpty else { continue }

            let tokenMatched: Bool
            if clean.contains(":") {
                let parts = clean.split(separator: ":", maxSplits: 1).map(String.init)
                if parts.count == 2 {
                    let ns = parts[0]
                    let val = parts[1]
                    if ns.caseInsensitiveCompare("uploader") == .orderedSame {
                        tokenMatched = isExact
                            ? gallery.uploader.caseInsensitiveCompare(val) == .orderedSame
                            : gallery.uploader.localizedCaseInsensitiveContains(val)
                    } else if ns.caseInsensitiveCompare("language") == .orderedSame {
                        let direct = isExact
                            ? gallery.language.caseInsensitiveCompare(val) == .orderedSame
                            : gallery.language.localizedCaseInsensitiveContains(val)
                        let tagHit = gallery.tags.contains {
                            $0.namespace.caseInsensitiveCompare("language") == .orderedSame &&
                            (isExact
                                ? $0.name.caseInsensitiveCompare(val) == .orderedSame
                                : $0.name.localizedCaseInsensitiveContains(val))
                        }
                        tokenMatched = direct || tagHit
                    } else {
                        tokenMatched = searchTags && gallery.tags.contains {
                            $0.namespace.caseInsensitiveCompare(ns) == .orderedSame &&
                            (isExact
                                ? $0.name.caseInsensitiveCompare(val) == .orderedSame
                                : $0.name.localizedCaseInsensitiveContains(val))
                        }
                    }
                } else {
                    tokenMatched = false
                }
            } else {
                let titleMatch = searchName && (
                    gallery.title.localizedCaseInsensitiveContains(clean)
                        || gallery.subtitle.localizedCaseInsensitiveContains(clean)
                        || gallery.uploader.localizedCaseInsensitiveContains(clean)
                )
                let tagMatch = searchTags && gallery.tags.contains { tag in
                    (isExact
                        ? tag.name.caseInsensitiveCompare(clean) == .orderedSame
                        : tag.name.localizedCaseInsensitiveContains(clean))
                        || (TagTranslationService.shared.translate(namespace: tag.namespace, name: tag.name)?.localizedCaseInsensitiveContains(clean) == true)
                }
                tokenMatched = titleMatch || tagMatch
            }

            if isNegated {
                if tokenMatched { return false }
            } else {
                if !tokenMatched { return false }
            }
        }
        return true
    }

    public func applySort(to galleries: [GallerySummary], preserveDefaultOrder: Bool) -> [GallerySummary] {
        switch sortOption {
        case .newest:
            return preserveDefaultOrder ? galleries : galleries.sorted { $0.publishedAt > $1.publishedAt }
        case .highestRated:
            return galleries.sorted {
                if $0.rating != $1.rating { return $0.rating > $1.rating }
                return $0.publishedAt > $1.publishedAt
            }
        case .mostPages:
            return galleries.sorted {
                if $0.pageCount != $1.pageCount { return $0.pageCount > $1.pageCount }
                return $0.publishedAt > $1.publishedAt
            }
        case .titleAscending:
            return galleries.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
    }

    private static func tokenizeQuery(_ raw: String) -> [String] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        var tokens: [String] = []
        var current = ""
        var inQuotes = false
        for ch in trimmed {
            if ch == "\"" {
                inQuotes.toggle()
                current.append(ch)
            } else if ch.isWhitespace && !inQuotes {
                if !current.isEmpty {
                    tokens.append(current)
                    current = ""
                }
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty {
            tokens.append(current)
        }
        return tokens
    }

    public func validationError() -> String? {
        if let minP = minPages, minP < 1 {
            return "Minimum pages must be at least 1."
        }
        if let maxP = maxPages, maxP < 1 {
            return "Maximum pages must be at least 1."
        }
        if let minP = minPages, let maxP = maxPages, minP > maxP {
            return "Minimum pages (\(minP)) cannot exceed maximum pages (\(maxP))."
        }
        if includedCategories.isEmpty {
            return "Select at least one category."
        }
        return nil
    }
}

public enum BrowseSortOption: String, Codable, Sendable, CaseIterable, Identifiable {
    case newest
    case highestRated
    case mostPages
    case titleAscending

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .newest: "Newest"
        case .highestRated: "Highest Rated"
        case .mostPages: "Most Pages"
        case .titleAscending: "Title A–Z"
        }
    }
}

public struct SavedQuickSearch: Codable, Sendable, Hashable, Identifiable {
    public let id: UUID
    public var name: String
    public var filter: SearchFilter
    public var feedSource: FeedSource?
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        filter: SearchFilter,
        feedSource: FeedSource? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.filter = filter
        self.feedSource = feedSource
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, filter, feedSource, createdAt
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(UUID.self, forKey: .id)
        self.name = try c.decode(String.self, forKey: .name)
        self.filter = try c.decode(SearchFilter.self, forKey: .filter)
        self.feedSource = try c.decodeIfPresent(FeedSource.self, forKey: .feedSource)
        self.createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
    }
}

public enum BlockRuleKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case titleContains
    case uploaderExact
    case tagExact

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .titleContains: "Title Contains"
        case .uploaderExact: "Uploader"
        case .tagExact: "Tag"
        }
    }
}

public struct ContentBlockRule: Codable, Sendable, Hashable, Identifiable {
    public let id: UUID
    public var kind: BlockRuleKind
    public var pattern: String
    public var isEnabled: Bool

    public init(id: UUID = UUID(), kind: BlockRuleKind, pattern: String, isEnabled: Bool = true) {
        self.id = id
        self.kind = kind
        self.pattern = pattern
        self.isEnabled = isEnabled
    }

    public func matches(_ gallery: GallerySummary) -> Bool {
        guard isEnabled else { return false }
        let needle = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return false }
        switch kind {
        case .titleContains:
            return gallery.title.localizedCaseInsensitiveContains(needle)
                || gallery.subtitle.localizedCaseInsensitiveContains(needle)
        case .uploaderExact:
            return gallery.uploader.caseInsensitiveCompare(needle) == .orderedSame
        case .tagExact:
            return gallery.tags.contains {
                $0.id.caseInsensitiveCompare(needle) == .orderedSame ||
                $0.name.caseInsensitiveCompare(needle) == .orderedSame
            }
        }
    }
}

// MARK: - Durable Reading Progress, History & Favorites

public struct ReadingProgress: Codable, Sendable, Hashable {
    public let galleryID: String
    public var currentPageIndex: Int
    public var totalPages: Int
    public var updatedAt: Date

    public var fractionCompleted: Double {
        guard totalPages > 0 else { return 0 }
        return min(max(Double(currentPageIndex + 1) / Double(totalPages), 0), 1)
    }

    public init(galleryID: String, currentPageIndex: Int, totalPages: Int, updatedAt: Date = Date()) {
        self.galleryID = galleryID
        self.currentPageIndex = max(0, min(currentPageIndex, max(totalPages - 1, 0)))
        self.totalPages = max(1, totalPages)
        self.updatedAt = updatedAt
    }
}

public struct HistoryEntry: Codable, Sendable, Hashable, Identifiable {
    public var id: String { gallery.id }
    public let gallery: GallerySummary
    public var lastOpenedAt: Date
    public var progress: ReadingProgress

    public init(gallery: GallerySummary, lastOpenedAt: Date = Date(), progress: ReadingProgress? = nil) {
        self.gallery = gallery
        self.lastOpenedAt = lastOpenedAt
        self.progress = progress ?? ReadingProgress(galleryID: gallery.id, currentPageIndex: 0, totalPages: gallery.pageCount, updatedAt: lastOpenedAt)
    }
}

public struct FavoriteRecord: Codable, Sendable, Hashable, Identifiable {
    public var id: String { gallery.id }
    public let gallery: GallerySummary
    public var categoryIndex: Int
    public var note: String
    public var favoritedAt: Date
    public var isSyncedWithRemote: Bool

    public init(
        gallery: GallerySummary,
        categoryIndex: Int,
        note: String = "",
        favoritedAt: Date = Date(),
        isSyncedWithRemote: Bool = false
    ) {
        self.gallery = gallery
        self.categoryIndex = max(0, min(categoryIndex, 9))
        self.note = note
        self.favoritedAt = favoritedAt
        self.isSyncedWithRemote = isSyncedWithRemote
    }
}

// MARK: - Offline Download Tasks

public enum OfflineTaskStatus: String, Codable, Sendable, CaseIterable {
    case queued
    case downloading
    case paused
    case completed
    case failed
    case cancelled
}

public struct OfflineDownloadTask: Codable, Sendable, Hashable, Identifiable {
    public var id: String { gallery.id }
    public let gallery: GallerySummary
    public var status: OfflineTaskStatus
    public var completedPages: Set<Int>
    public var failedPages: Set<Int>
    public var label: String
    public var bytesStored: Int64
    public var lastErrorMessage: String?
    public var createdAt: Date
    public var updatedAt: Date

    public var progressFraction: Double {
        guard gallery.pageCount > 0 else { return 0 }
        return Double(completedPages.count) / Double(gallery.pageCount)
    }

    public init(
        gallery: GallerySummary,
        status: OfflineTaskStatus = .queued,
        completedPages: Set<Int> = [],
        failedPages: Set<Int> = [],
        label: String = "Default",
        bytesStored: Int64 = 0,
        lastErrorMessage: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.gallery = gallery
        self.status = status
        self.completedPages = completedPages
        self.failedPages = failedPages
        self.label = label
        self.bytesStored = bytesStored
        self.lastErrorMessage = lastErrorMessage
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

// MARK: - Session & App Settings

public enum SessionStatus: Codable, Sendable, Equatable {
    case mockActive
    case signedOut
    case authorized(username: String, endpointHost: String, expiresAt: Date?)
    case expired(username: String, endpointHost: String)
}

public struct AppSettings: Codable, Sendable, Equatable {
    public var serviceMode: ServiceMode = .authorizedProduction
    public var language: AppLanguage = .system
    public var appearance: AppAppearance = .system
    public var browseDensity: BrowseDensity = .compactGrid
    public var browseFeedOrder: [FeedSource] = FeedSource.allCases
    public var hiddenFeedSources: [FeedSource] = []
    public var favoritesLayout: FavoritesLayout = .grid2
    public var favoritesViewStyle: FavoritesViewStyle = .folderDrawer
    public var showJapaneseSubtitle: Bool = true
    public var enableTagTranslation: Bool = true
    public var defaultFavoriteSlot: Int? = nil
    public var defaultReadingDirection: ReadingDirection = .rightToLeft
    public var firstPageAloneInSpread: Bool = true
    public var keepScreenAwake: Bool = true
    public var readerBackdrop: ReaderBackdrop = .pureBlack
    public var preloadAheadCount: Int = 4
    public var autoReadIntervalSeconds: Double = 3.0
    public var readerCustomBrightnessEnabled: Bool = false
    public var readerCustomBrightness: Double = 0.65
    public var readerTapZonePreset: ReaderTapZonePreset = .standard
    public var readerPageFitMode: ReaderPageFitMode = .fitScreen
    public var readerWebtoonPageSpacing: Int = 6
    public var readerPreferOriginalImage: Bool = false
    public var readerSeparateLandscapeDirection: Bool = false
    public var readerLandscapeDirection: ReadingDirection = .dualPageRTL
    public var readerOrientationLock: String = "auto"
    public var warnOnCellularDownload: Bool = true
    public var memoryCacheLimitMB: Int = 128
    public var diskCacheLimitMB: Int = 512
    public var offlineStorageQuotaMB: Int = 2048
    public var pageCacheMaxAgeMinutes: Int = 60
    public var downloadConcurrency: Int = 3
    public var downloadDelayMs: Int = 1000
    public var appLockEnabled: Bool = false
    public var blurAppSwitcherPreview: Bool = true
    public var showReaderHUDStatus: Bool = true
    public var commentScoreThreshold: Int = -10

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case serviceMode
        case language
        case appearance
        case browseDensity
        case browseFeedOrder
        case hiddenFeedSources
        case favoritesLayout
        case favoritesViewStyle
        case showJapaneseSubtitle
        case enableTagTranslation
        case defaultFavoriteSlot
        case defaultReadingDirection
        case firstPageAloneInSpread
        case keepScreenAwake
        case readerBackdrop
        case preloadAheadCount
        case autoReadIntervalSeconds
        case readerCustomBrightnessEnabled
        case readerCustomBrightness
        case readerTapZonePreset
        case readerPageFitMode
        case readerWebtoonPageSpacing
        case readerPreferOriginalImage
        case readerSeparateLandscapeDirection
        case readerLandscapeDirection
        case readerOrientationLock
        case warnOnCellularDownload
        case memoryCacheLimitMB
        case diskCacheLimitMB
        case offlineStorageQuotaMB
        case pageCacheMaxAgeMinutes
        case downloadConcurrency
        case downloadDelayMs
        case appLockEnabled
        case blurAppSwitcherPreview
        case showReaderHUDStatus
        case commentScoreThreshold
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AppSettings()
        self.serviceMode = try c.decodeIfPresent(ServiceMode.self, forKey: .serviceMode) ?? defaults.serviceMode
        self.language = try c.decodeIfPresent(AppLanguage.self, forKey: .language) ?? defaults.language
        self.appearance = try c.decodeIfPresent(AppAppearance.self, forKey: .appearance) ?? defaults.appearance
        self.browseDensity = try c.decodeIfPresent(BrowseDensity.self, forKey: .browseDensity) ?? defaults.browseDensity
        self.browseFeedOrder = try c.decodeIfPresent([FeedSource].self, forKey: .browseFeedOrder) ?? defaults.browseFeedOrder
        self.hiddenFeedSources = try c.decodeIfPresent([FeedSource].self, forKey: .hiddenFeedSources) ?? defaults.hiddenFeedSources
        self.favoritesLayout = try c.decodeIfPresent(FavoritesLayout.self, forKey: .favoritesLayout) ?? defaults.favoritesLayout
        self.favoritesViewStyle = try c.decodeIfPresent(FavoritesViewStyle.self, forKey: .favoritesViewStyle) ?? defaults.favoritesViewStyle
        self.showJapaneseSubtitle = try c.decodeIfPresent(Bool.self, forKey: .showJapaneseSubtitle) ?? defaults.showJapaneseSubtitle
        self.enableTagTranslation = try c.decodeIfPresent(Bool.self, forKey: .enableTagTranslation) ?? defaults.enableTagTranslation
        self.defaultFavoriteSlot = try c.decodeIfPresent(Int.self, forKey: .defaultFavoriteSlot)
        self.defaultReadingDirection = try c.decodeIfPresent(ReadingDirection.self, forKey: .defaultReadingDirection) ?? defaults.defaultReadingDirection
        self.firstPageAloneInSpread = try c.decodeIfPresent(Bool.self, forKey: .firstPageAloneInSpread) ?? defaults.firstPageAloneInSpread
        self.keepScreenAwake = try c.decodeIfPresent(Bool.self, forKey: .keepScreenAwake) ?? defaults.keepScreenAwake
        self.readerBackdrop = try c.decodeIfPresent(ReaderBackdrop.self, forKey: .readerBackdrop) ?? defaults.readerBackdrop
        self.preloadAheadCount = try c.decodeIfPresent(Int.self, forKey: .preloadAheadCount) ?? defaults.preloadAheadCount
        self.autoReadIntervalSeconds = try c.decodeIfPresent(Double.self, forKey: .autoReadIntervalSeconds) ?? defaults.autoReadIntervalSeconds
        self.readerCustomBrightnessEnabled = try c.decodeIfPresent(Bool.self, forKey: .readerCustomBrightnessEnabled) ?? defaults.readerCustomBrightnessEnabled
        self.readerCustomBrightness = try c.decodeIfPresent(Double.self, forKey: .readerCustomBrightness) ?? defaults.readerCustomBrightness
        self.readerTapZonePreset = try c.decodeIfPresent(ReaderTapZonePreset.self, forKey: .readerTapZonePreset) ?? defaults.readerTapZonePreset
        self.readerPageFitMode = try c.decodeIfPresent(ReaderPageFitMode.self, forKey: .readerPageFitMode) ?? defaults.readerPageFitMode
        self.readerWebtoonPageSpacing = try c.decodeIfPresent(Int.self, forKey: .readerWebtoonPageSpacing) ?? defaults.readerWebtoonPageSpacing
        self.readerPreferOriginalImage = try c.decodeIfPresent(Bool.self, forKey: .readerPreferOriginalImage) ?? defaults.readerPreferOriginalImage
        self.readerSeparateLandscapeDirection = try c.decodeIfPresent(Bool.self, forKey: .readerSeparateLandscapeDirection) ?? defaults.readerSeparateLandscapeDirection
        self.readerLandscapeDirection = try c.decodeIfPresent(ReadingDirection.self, forKey: .readerLandscapeDirection) ?? defaults.readerLandscapeDirection
        self.readerOrientationLock = try c.decodeIfPresent(String.self, forKey: .readerOrientationLock) ?? defaults.readerOrientationLock
        self.warnOnCellularDownload = try c.decodeIfPresent(Bool.self, forKey: .warnOnCellularDownload) ?? defaults.warnOnCellularDownload
        self.memoryCacheLimitMB = try c.decodeIfPresent(Int.self, forKey: .memoryCacheLimitMB) ?? defaults.memoryCacheLimitMB
        self.diskCacheLimitMB = try c.decodeIfPresent(Int.self, forKey: .diskCacheLimitMB) ?? defaults.diskCacheLimitMB
        self.offlineStorageQuotaMB = try c.decodeIfPresent(Int.self, forKey: .offlineStorageQuotaMB) ?? defaults.offlineStorageQuotaMB
        self.pageCacheMaxAgeMinutes = try c.decodeIfPresent(Int.self, forKey: .pageCacheMaxAgeMinutes) ?? defaults.pageCacheMaxAgeMinutes
        self.downloadConcurrency = try c.decodeIfPresent(Int.self, forKey: .downloadConcurrency) ?? defaults.downloadConcurrency
        self.downloadDelayMs = try c.decodeIfPresent(Int.self, forKey: .downloadDelayMs) ?? defaults.downloadDelayMs
        self.appLockEnabled = try c.decodeIfPresent(Bool.self, forKey: .appLockEnabled) ?? defaults.appLockEnabled
        self.blurAppSwitcherPreview = try c.decodeIfPresent(Bool.self, forKey: .blurAppSwitcherPreview) ?? defaults.blurAppSwitcherPreview
        self.showReaderHUDStatus = try c.decodeIfPresent(Bool.self, forKey: .showReaderHUDStatus) ?? defaults.showReaderHUDStatus
        self.commentScoreThreshold = try c.decodeIfPresent(Int.self, forKey: .commentScoreThreshold) ?? defaults.commentScoreThreshold
    }

    /// Deduplicated complete feed ordering preserving user order and appending any missing feeds.
    public var normalizedFeedOrder: [FeedSource] {
        var result: [FeedSource] = []
        for source in browseFeedOrder where !result.contains(source) {
            result.append(source)
        }
        for source in FeedSource.allCases where !result.contains(source) {
            result.append(source)
        }
        return result
    }

    /// Ordered visible feed tabs on Browse (always guarantees at least one visible feed).
    public var visibleFeedOrder: [FeedSource] {
        let hiddenSet = Set(hiddenFeedSources)
        let visible = normalizedFeedOrder.filter { !hiddenSet.contains($0) }
        return visible.isEmpty ? [normalizedFeedOrder.first ?? .latest] : visible
    }

    /// The first visible feed becomes the startup default feed on launch.
    public var defaultStartupFeed: FeedSource {
        visibleFeedOrder.first ?? .latest
    }
}
