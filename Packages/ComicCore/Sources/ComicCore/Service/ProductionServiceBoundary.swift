import Foundation

// MARK: - Authorized Production Service Boundary (Strict Security & Compliance Guard)

public struct AuthorizedEndpointConfiguration: Codable, Sendable, Equatable {
    public let baseURL: URL
    public let username: String

    public init(baseURL: URL, username: String) throws {
        guard baseURL.scheme?.lowercased() == "https" else {
            throw ComicServiceError.notConfiguredForProduction(reason: "Only HTTPS endpoints with system TLS validation are permitted.")
        }
        self.baseURL = baseURL
        self.username = username
    }
}

/// Strictly segregated production adapter boundary.
/// - Never disables TLS/ATS validation or performs domain fronting.
/// - Never injects `nw=1`, scrapes external browsers, spoofs User-Agent, or bypasses Cloudflare/CAPTCHA.
/// - Never pretends live login or remote sync succeeded when credentials or authorized endpoints are absent.
public actor AuthorizedProductionServiceBoundary: ComicServiceProtocol {
    public nonisolated let mode: ServiceMode = .authorizedProduction

    private let credentialStore: any CredentialStoreProtocol
    private var configuration: AuthorizedEndpointConfiguration?
    private let session: URLSession

    public var favoriteCategories: [FavoriteCategory] {
        (0..<10).map { FavoriteCategory(index: $0, name: "Remote Slot \($0)", colorToken: "gray") }
    }

    public init(
        credentialStore: any CredentialStoreProtocol,
        configuration: AuthorizedEndpointConfiguration? = nil,
        session: URLSession? = nil
    ) {
        self.credentialStore = credentialStore
        self.configuration = configuration
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 30
            config.timeoutIntervalForResource = 60
            config.httpShouldSetCookies = false // Managed strictly via Keychain-backed explicit session headers
            config.tlsMinimumSupportedProtocolVersion = .TLSv12
            self.session = URLSession(configuration: config)
        }
    }

    public func configure(_ configuration: AuthorizedEndpointConfiguration?) {
        self.configuration = configuration
    }

    public func currentSessionStatus() async -> SessionStatus {
        guard let configuration else { return .signedOut }
        guard let token = try? await credentialStore.loadToken(forAccount: configuration.username),
              !token.isEmpty else {
            return .signedOut
        }
        return .authorized(
            username: configuration.username,
            endpointHost: configuration.baseURL.host() ?? configuration.baseURL.absoluteString,
            expiresAt: nil
        )
    }

    public func fetchGalleries(
        source: FeedSource,
        filter: SearchFilter,
        toplistTimeframe: ToplistTimeframe,
        cursor: String?,
        pageSize: Int,
        blockRules: [ContentBlockRule]
    ) async throws -> GalleryPageResult {
        try await assertAuthorizedBoundary()
        throw ComicServiceError.notConfiguredForProduction(
            reason: "Live remote catalog parsing requires user-verified endpoint schema and credentials. Use Mock Mode for offline verification."
        )
    }

    public func fetchDetail(galleryID: String) async throws -> GalleryDetail {
        try await assertAuthorizedBoundary()
        throw ComicServiceError.notConfiguredForProduction(
            reason: "Live remote detail adapter is intentionally gated until user authorizes live credentials and endpoint."
        )
    }

    public func fetchPageAsset(galleryID: String, pageIndex: Int) async throws -> ComicPageAsset {
        try await assertAuthorizedBoundary()
        throw ComicServiceError.notConfiguredForProduction(
            reason: "Live remote image fetching is gated until user authorizes live credentials."
        )
    }

    private func assertAuthorizedBoundary() async throws {
        guard let configuration else {
            throw ComicServiceError.notConfiguredForProduction(
                reason: "No authorized HTTPS service endpoint configured."
            )
        }
        let token = try await credentialStore.loadToken(forAccount: configuration.username)
        guard let token, !token.isEmpty else {
            throw ComicServiceError.unauthorized
        }
    }
}
