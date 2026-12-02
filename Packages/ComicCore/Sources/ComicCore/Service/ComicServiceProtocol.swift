import Foundation

// MARK: - Typed Service Errors

public enum ComicServiceError: Error, Sendable, Equatable, LocalizedError {
    case networkUnavailable
    case timeout
    case unauthorized
    case sessionExpired
    case quotaExceeded
    case rateLimited(retryAfterSeconds: Int?)
    case notFound(String)
    case corruptImage(pageIndex: Int)
    case invalidFilter(String)
    case storageQuotaExceeded(requiredBytes: Int64, availableBytes: Int64)
    case contentWarningRequired(galleryID: String)
    case serviceBlocked(reason: String)
    case notConfiguredForProduction(reason: String)
    case cancelled
    case unknown(String)

    public var errorDescription: String? {
        switch self {
        case .networkUnavailable:
            "Network connection is unavailable. Check your connection or switch to Mock Mode."
        case .timeout:
            "The request timed out. Tap Retry to try again."
        case .unauthorized:
            "Sign-in or explicit user authorization is required for this operation."
        case .sessionExpired:
            "Your session has expired. Please sign in again in Account settings."
        case .quotaExceeded:
            "Service image quota reached. Downloads were paused automatically."
        case .rateLimited(let seconds):
            if let seconds {
                "Rate limit reached. Please wait \(seconds)s before retrying."
            } else {
                "Rate limit reached. Please retry shortly."
            }
        case .notFound(let detail):
            "Requested item could not be found (\(detail))."
        case .corruptImage(let pageIndex):
            "Page \(pageIndex + 1) failed to decode. Tap to reload this page."
        case .invalidFilter(let reason):
            reason
        case .storageQuotaExceeded(let req, let avail):
            "Insufficient offline storage quota (needed \(req / 1_048_576) MB, available \(avail / 1_048_576) MB)."
        case .contentWarningRequired:
            "This gallery displays a server content warning gate. This client does not bypass site consent warnings automatically."
        case .serviceBlocked(let reason):
            "Access blocked or challenge required by remote host: \(reason)"
        case .notConfiguredForProduction(let reason):
            "Authorized live service not active: \(reason)"
        case .cancelled:
            "Operation cancelled."
        case .unknown(let msg):
            msg
        }
    }
}

// MARK: - Synthetic / Loaded Page Payload

public struct ComicPageAsset: Sendable, Equatable {
    public let galleryID: String
    public let pageIndex: Int
    public let data: Data
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let isOfflineLocal: Bool

    public var byteCount: Int { data.count }

    public init(
        galleryID: String,
        pageIndex: Int,
        data: Data,
        pixelWidth: Int,
        pixelHeight: Int,
        isOfflineLocal: Bool = false
    ) {
        self.galleryID = galleryID
        self.pageIndex = pageIndex
        self.data = data
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.isOfflineLocal = isOfflineLocal
    }
}

// MARK: - Service Protocol

public protocol ComicServiceProtocol: Sendable {
    var mode: ServiceMode { get }
    var favoriteCategories: [FavoriteCategory] { get async }

    func fetchGalleries(
        source: FeedSource,
        filter: SearchFilter,
        toplistTimeframe: ToplistTimeframe,
        cursor: String?,
        pageSize: Int,
        blockRules: [ContentBlockRule]
    ) async throws -> GalleryPageResult

    func fetchDetail(galleryID: String) async throws -> GalleryDetail

    func fetchPageAsset(galleryID: String, pageIndex: Int) async throws -> ComicPageAsset
}
