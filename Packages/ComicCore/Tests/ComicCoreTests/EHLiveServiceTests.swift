import Foundation
import Testing
@testable import ComicCore

@Suite("EHLiveService & EHHTMLParser Clean-Room Tests")
struct EHLiveServiceTests {

    @Test("EHHTMLParser extracts deduplicated gallery refs, next cursor, and total estimate from catalog HTML")
    func parseCatalogHTML() {
        let sampleHTML = """
        <table class="itg gltc">
          <tr><td><a href="https://e-hentai.org/g/4372585/c62606d2d7/">Item 1</a></td></tr>
          <tr><td><a href="https://e-hentai.org/g/4372585/c62606d2d7/">Duplicate Link</a></td></tr>
          <tr><td><a href="https://e-hentai.org/g/4372240/4d51378946/">Item 2</a></td></tr>
        </table>
        <div class="searchtext"><p>Found 12,345 results.</p></div>
        <a id="dnext" href="https://e-hentai.org/?f_cats=767&amp;next=4369799">Next &gt;</a>
        """

        let parsed = EHHTMLParser.parseCatalog(html: sampleHTML)
        #expect(parsed.refs.count == 2)
        #expect(parsed.refs[0] == EHGalleryRef(gid: 4372585, token: "c62606d2d7"))
        #expect(parsed.refs[1] == EHGalleryRef(gid: 4372240, token: "4d51378946"))
        #expect(parsed.nextCursor == "4369799")
        #expect(parsed.totalCountEstimate == 12345)

        let aboutHTML = #"<div class="searchtext"><p>Found about 1,450+ results.</p></div>"#
        #expect(EHHTMLParser.parseCatalog(html: aboutHTML).totalCountEstimate == 1450)
        let singularHTML = #"<div class="searchtext"><p>Found 1 result.</p></div>"#
        #expect(EHHTMLParser.parseCatalog(html: singularHTML).totalCountEstimate == 1)
    }

    @Test("Authenticated reads distinguish an expired session, empty watched tags, pagination, and IP quota")
    func authenticatedReadStates() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [AccountFixtureURLProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        let cacheDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: cacheDirectory) }
        let service = EHLiveService(
            credentialStore: InMemoryCredentialStore(),
            session: session,
            pageCache: EHPageCache(directoryURL: cacheDirectory)
        )

        func fetchWatched(cursor: String? = nil) async throws -> GalleryPageResult {
            try await service.fetchGalleries(
                source: .watched,
                filter: SearchFilter(),
                toplistTimeframe: .allTime,
                cursor: cursor,
                pageSize: 10,
                blockRules: []
            )
        }

        await #expect(throws: ComicServiceError.unauthorized) {
            try await fetchWatched()
        }

        try await service.saveSession(EHSessionCredentials(memberID: "1", passHash: "expired", username: "Test"))
        await #expect(throws: ComicServiceError.sessionExpired) {
            try await fetchWatched()
        }
        #expect(await service.currentSessionStatus() == .expired(username: "Test", endpointHost: "e-hentai.org"))
        try await service.saveSession(EHSessionCredentials(memberID: "1", passHash: "expired", username: "Test"))
        await #expect(throws: ComicServiceError.sessionExpired) {
            try await service.fetchImageLimits()
        }
        #expect(await service.currentSessionStatus() == .expired(username: "Test", endpointHost: "e-hentai.org"))

        try await service.saveSession(EHSessionCredentials(memberID: "1", passHash: "valid", username: "Test"))
        let quota = try await service.fetchImageLimits()
        #expect(await service.currentSessionStatus() == .authorized(username: "Test", endpointHost: "e-hentai.org", expiresAt: nil))
        #expect(quota.ipStatus == .normal)
        #expect(quota.currentUsage == nil)
        #expect(quota.maxLimit == nil)
        #expect(quota.resetCostGP == nil)

        let noTags = try await fetchWatched()
        #expect(noTags.items.isEmpty)
        #expect(noTags.hasNoWatchedTags)

        let emptyPage = try await fetchWatched(cursor: "100")
        #expect(emptyPage.items.isEmpty)
        #expect(!emptyPage.hasNoWatchedTags)
        #expect(emptyPage.nextCursor == "99")

        let nextPage = try await fetchWatched(cursor: emptyPage.nextCursor)
        #expect(nextPage.items.map(\.id) == ["98"])
        #expect(nextPage.items.first?.isWatched == true)
    }

    @Test("Cloud favorites retain an empty page cursor and reject failed writes")
    func cloudFavoritesPaginationAndWrites() async throws {
        try await withCatalogFixture { service in
            try await service.saveSession(EHSessionCredentials(memberID: "1", passHash: "valid", username: "Test"))
            let first = try await service.fetchCloudFavorites(categoryIndex: nil)
            #expect(first.items.isEmpty)
            #expect(first.nextCursor == "100")

            let second = try await service.fetchCloudFavorites(categoryIndex: nil, cursor: first.nextCursor)
            #expect(second.items.map(\.id) == ["1", "2", "3"])

            await #expect(throws: ComicServiceError.serviceBlocked(reason: "Cloud favorites update returned HTTP 500.")) {
                try await service.updateCloudFavorite(galleryID: "1", categoryIndex: 0)
            }
            await #expect(throws: ComicServiceError.serviceBlocked(reason: "Favorite category is full.")) {
                try await service.updateCloudFavorite(galleryID: "2", categoryIndex: 0)
            }
            try await service.updateCloudFavorite(galleryID: "3", categoryIndex: 0)
            #expect(await service.currentSessionStatus() == .authorized(username: "Test", endpointHost: "e-hentai.org", expiresAt: nil))
        }
    }

    @Test("Cached and partial list rows are hydrated before applying exact block rules", arguments: ["e-hentai.org", "exhentai.org"])
    func hydratesBlockedCatalog(host: String) async throws {
        try await withCatalogFixture { service in
            try await service.saveSession(EHSessionCredentials(memberID: "1", passHash: "valid", igneous: "example", username: "Test", host: host))

            func fetch(_ rules: [ContentBlockRule]) async throws -> GalleryPageResult {
                try await service.fetchGalleries(
                    source: .latest,
                    filter: SearchFilter(),
                    toplistTimeframe: .allTime,
                    cursor: nil,
                    pageSize: 10,
                    blockRules: rules
                )
            }

            let unfiltered = try await fetch([])
            #expect(unfiltered.items.map(\.id) == ["1", "2", "3"])
            #expect(unfiltered.items.first { $0.id == "1" }?.uploader == "unknown")
            #expect(unfiltered.items.first { $0.id == "2" }?.tags.map(\.id) == ["language:english"])

            let rules = [
                ContentBlockRule(kind: .uploaderExact, pattern: "BlockedUploader"),
                ContentBlockRule(kind: .tagExact, pattern: "artist:blocked")
            ]
            let filtered = try await fetch(rules)
            #expect(filtered.items.map(\.id) == ["3"])
            let refreshed = try await fetch(rules)
            #expect(refreshed.items.map(\.id) == ["3"])
        }
    }

    @Test("Direct E-Hentai gallery keeps its site through subsequent preview and image requests")
    func crossSiteGalleryPreviewAndImage() async throws {
        try await withCatalogFixture { service in
            try await service.saveSession(EHSessionCredentials(memberID: "1", passHash: "valid", igneous: "example", username: "Test", host: "exhentai.org"))
            let ref = EHGalleryRef(gid: 1, token: "abcdef0123", host: "e-hentai.org")
            let detail = try await service.openGalleryByRef(ref)
            #expect(detail.summary.pageCount == 40)

            let asset = try await service.fetchPageAsset(galleryID: ref.idString, pageIndex: 20)
            #expect(asset.pageIndex == 20)
            #expect(EHLiveService.isValidRasterImageData(asset.data))
            #expect(await service.cachedPreviewThumbnails(galleryID: ref.idString)[20]?.imageURL.host() == "ehgt.org")
        }
    }

    private func withCatalogFixture(_ run: (EHLiveService) async throws -> Void) async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CatalogRepairFixtureURLProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let cacheDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: cacheDirectory) }
        let service = EHLiveService(
            credentialStore: InMemoryCredentialStore(),
            session: session,
            pageCache: EHPageCache(directoryURL: cacheDirectory)
        )
        try await run(service)
    }

    @Test("Quota parser handles the account layout and IP resolution restriction")
    func parseQuotaLayouts() throws {
        let accountHTML = """
        <div class="homebox">
          <h2>Image Limits</h2>
          <p><strong>145</strong> / <strong>5,000</strong></p>
          <p>The reset would cost <strong>1,250</strong> GP.</p>
          <form><p><input name="reset_imagelimit" value="Reset Quota"></p></form>
        </div>
        """
        let account = try #require(EHHTMLParser.parseImageLimits(html: accountHTML))
        #expect(account.currentUsage == 145)
        #expect(account.maxLimit == 5000)
        #expect(account.resetCostGP == 1250)
        #expect(account.ipStatus == nil)

        let restrictedHTML = """
        <div class="homebox">
          <h2>Image Limits</h2>
          <p>Due to a high request rate, your IP is currently restricted to lower-resolution images.</p>
          <p>Unlock account quota for <strong>20,000</strong> GP.</p>
          <form><p><input name="reset_imagelimit" value="Unlock Quota"></p></form>
        </div>
        """
        let restricted = try #require(EHHTMLParser.parseImageLimits(html: restrictedHTML))
        #expect(restricted.ipStatus == .reducedResolution)
        #expect(restricted.resetCostGP == nil)

        let missingCostHTML = "<div class=\"homebox\"><p><b>0</b> towards a limit of <b>5,000</b></p></div>"
        let missingCost = try #require(EHHTMLParser.parseImageLimits(html: missingCostHTML))
        #expect(missingCost.currentUsage == 0)
        #expect(missingCost.maxLimit == 5000)
        #expect(missingCost.resetCostGP == nil)

        #expect(EHHTMLParser.parseImageLimits(html: "<div class=\"homebox\"><h2>Image Limits</h2></div>") == nil)

        let resetFeeHTML = """
        <p>35 Credits</p>
        <div class="homebox">
          <p><strong>145</strong> towards a limit of <strong>5,000</strong></p>
          <p>Reset Cost: 1,250 GP</p>
        </div>
        """
        let resetFee = try #require(EHHTMLParser.parseImageLimits(html: resetFeeHTML))
        #expect(resetFee.resetCostGP == 1250)
        #expect(resetFee.currentGP == nil)

        let balanceHTML = "<p>Current Funds: <strong>35 Credits</strong> &nbsp; <strong>12,400 GP</strong></p>" + resetFeeHTML
        let balances = try #require(EHHTMLParser.parseImageLimits(html: balanceHTML))
        #expect(balances.currentCredits == "35 Credits")
        #expect(balances.currentGP == "12,400 GP")
    }

    @Test("EHHTMLParser parses detail /s/ page links, comments, and refuses to bypass Content Warning")
    func parseDetailAndContentWarning() {
        let detailHTML = """
        <a href="https://e-hentai.org/s/3cd6a83681/4372585-1"><img /></a>
        <a href="https://e-hentai.org/s/28fa961022/4372585-2"><img /></a>
        <span id="comment_score_9001">+12</span>
        <div class="c6" id="comment_9001">Great architectural linework &amp; crisp scans!<br/>Loved page 2.</div>
        """

        let parsed = EHHTMLParser.parseDetailPage(html: detailHTML, galleryID: "4372585")
        #expect(!parsed.hasContentWarning)
        #expect(parsed.pageLinks.count == 2)
        #expect(parsed.pageLinks[0]?.absoluteString == "https://e-hentai.org/s/3cd6a83681/4372585-1")
        #expect(parsed.comments.count == 1)
        #expect(parsed.comments.first?.score == 12)
        #expect(parsed.comments.first?.body.contains("Great architectural linework & crisp scans!") == true)

        let warningHTML = "<h1>Content Warning</h1><p>This gallery has been flagged. Never Warn Me Again</p>"
        let warnParsed = EHHTMLParser.parseDetailPage(html: warningHTML, galleryID: "4372585")
        #expect(warnParsed.hasContentWarning == true)
    }

    @Test("EHHTMLParser extracts HTTPS image URL, rejects HTTP, detects 509 quota, and flags Cloudflare challenge")
    func parseImageURLAndRedLines() throws {
        let validPage = #"<img id="img" src="https://example.hath.network:443/h/abcdef/page.jpg" />"#
        let url = try EHHTMLParser.parseImageSourceURL(html: validPage)
        #expect(url.scheme == "https")

        let insecurePage = #"<img id="img" src="http://insecure.example.com/page.jpg" />"#
        #expect(throws: ComicServiceError.self) {
            _ = try EHHTMLParser.parseImageSourceURL(html: insecurePage)
        }

        let quotaPage = #"<img id="img" src="https://e-hentai.org/img/509.gif" />"#
        #expect(throws: ComicServiceError.quotaExceeded) {
            _ = try EHHTMLParser.parseImageSourceURL(html: quotaPage)
        }

        let cfError = EHHTMLParser.detectBlockedOrChallenge(html: "<title>Just a moment...</title>cloudflare", statusCode: 403)
        if case .serviceBlocked = cfError {
            // Expected transparent block without bypass
        } else {
            Issue.record("Expected .serviceBlocked on Cloudflare 403")
        }
    }

    @Test("EHLiveService builds valid URLs, never injects nw=1 in cookies, and persists session in Keychain store")
    func liveServiceURLsAndSessionHygiene() async throws {
        let credStore = InMemoryCredentialStore()
        let service = EHLiveService(credentialStore: credStore)

        let creds = EHSessionCredentials(memberID: "12345", passHash: "abcdef012345", username: "reader_test", host: "e-hentai.org")
        #expect(!creds.cookieHeaderValue.contains("nw=1"))
        #expect(creds.cookieHeaderValue.contains("ipb_member_id=12345"))

        try await service.saveSession(creds)
        let status = await service.currentSessionStatus()
        #expect(status == .authorized(username: "reader_test", endpointHost: "e-hentai.org", expiresAt: nil))

        let filter = SearchFilter(
            keyword: "architecture",
            includedCategories: [.nonH],
            minRating: 4,
            minPages: 10,
            maxPages: 100,
            language: "English"
        )
        let url = try await service.buildCatalogURL(
            host: "e-hentai.org",
            source: .latest,
            filter: filter,
            toplistTimeframe: .allTime,
            cursor: "4369799"
        )
        let query = url.query() ?? ""
        #expect(url.scheme == "https")
        #expect(query.contains("f_cats=767"))
        #expect(query.contains("f_sr=on"))
        #expect(query.contains("f_srdd=4"))
        #expect(query.contains("next=4369799"))

        // Verify advsearch=1 appears once and is included for f_sh / f_sto + f_sp bounds
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let advItems = comps?.queryItems?.filter { $0.name == "advsearch" } ?? []
        #expect(advItems.count == 1)
        #expect(comps?.queryItems?.first(where: { $0.name == "f_spf" })?.value == "10")
        #expect(comps?.queryItems?.first(where: { $0.name == "f_spt" })?.value == "100")
        #expect(comps?.queryItems?.first(where: { $0.name == "f_search" })?.value?.contains("language:english$") == true)

        let expungedFilter = SearchFilter(includeExpunged: true, onlyWithTorrents: true)
        let expungedURL = try await service.buildCatalogURL(
            host: "e-hentai.org",
            source: .latest,
            filter: expungedFilter,
            toplistTimeframe: .allTime,
            cursor: nil
        )
        let expComps = URLComponents(url: expungedURL, resolvingAgainstBaseURL: false)
        #expect(expComps?.queryItems?.contains(URLQueryItem(name: "advsearch", value: "1")) == true)
        #expect(expComps?.queryItems?.contains(URLQueryItem(name: "f_sh", value: "on")) == true)
        #expect(expComps?.queryItems?.contains(URLQueryItem(name: "f_sto", value: "on")) == true)

        await service.clearSession()
        #expect(await service.currentSessionStatus() == .signedOut)
    }

    @Test("SearchFilter matches quoted tags, language, categories, rating/pages, and sorts deterministically")
    func searchFilterClientMatchingAndSorting() {
        let g1 = GallerySummary(
            id: "1",
            token: "aaa",
            title: "Beta Album",
            subtitle: "",
            category: .manga,
            uploader: "alice",
            publishedAt: Date(timeIntervalSince1970: 1_700_000_000),
            pageCount: 40,
            fileSizeBytes: 1000,
            language: "Chinese",
            rating: 4.5,
            ratingCount: 10,
            coverAspectRatio: 0.71,
            coverPalette: ["#111111"],
            coverStyle: "live",
            isPopular: true,
            rankPosition: 2,
            isWatched: false,
            initialFavoriteCategory: nil,
            tags: [ComicTag(namespace: "language", name: "chinese"), ComicTag(namespace: "parody", name: "blue archive")],
            comments: []
        )
        let g2 = GallerySummary(
            id: "2",
            token: "bbb",
            title: "Alpha Folio",
            subtitle: "",
            category: .doujinshi,
            uploader: "bob",
            publishedAt: Date(timeIntervalSince1970: 1_700_100_000),
            pageCount: 120,
            fileSizeBytes: 2000,
            language: "Japanese",
            rating: 3.8,
            ratingCount: 5,
            coverAspectRatio: 0.71,
            coverPalette: ["#222222"],
            coverStyle: "live",
            isPopular: true,
            rankPosition: 1,
            isWatched: false,
            initialFavoriteCategory: nil,
            tags: [ComicTag(namespace: "artist", name: "bob")],
            comments: []
        )

        let filter = SearchFilter(
            keyword: "parody:\"blue archive$\"",
            includedCategories: [.manga],
            minRating: 4,
            minPages: 20,
            maxPages: 60,
            language: "Chinese",
            sortOption: .highestRated
        )
        #expect(filter.matches(g1) == true)
        #expect(filter.matches(g2) == false)

        let sortOnly = SearchFilter(sortOption: .mostPages)
        #expect(sortOnly.isDefault == false)
        #expect(sortOnly.activeFilterCount == 1)
        let sortedByPages = sortOnly.applySort(to: [g1, g2], preserveDefaultOrder: true)
        #expect(sortedByPages.map(\.id) == ["2", "1"])

        let sortedByRating = SearchFilter(sortOption: .highestRated).applySort(to: [g2, g1], preserveDefaultOrder: true)
        #expect(sortedByRating.map(\.id) == ["1", "2"])

        let sortedByTitle = SearchFilter(sortOption: .titleAscending).applySort(to: [g1, g2], preserveDefaultOrder: true)
        #expect(sortedByTitle.map(\.id) == ["2", "1"])
    }

    @Test("EHGDataItem maps official gdata JSON cleanly into GallerySummary with HTTPS coverURL")
    func gdataJSONMapping() throws {
        let json = """
        {
          "gmetadata": [
            {
              "gid": 4372585,
              "token": "c62606d2d7",
              "title": "Sample Non-H &amp; Architecture Folio",
              "title_jpn": "建築画集",
              "category": "Non-H",
              "thumb": "https://ehgt.org/w/02/833/sample.webp",
              "uploader": "studio_test",
              "posted": "1795857300",
              "filecount": "42",
              "filesize": 20480000,
              "rating": "4.56",
              "tags": ["language:english", "artist:clara_voss", "misc:architecture"]
            }
          ]
        }
        """
        let envelope = try JSONDecoder().decode(EHGDataEnvelope.self, from: Data(json.utf8))
        let mapped = EHHTMLParser.mapGDataItem(envelope.gmetadata[0])
        #expect(mapped.id == "4372585")
        #expect(mapped.title == "Sample Non-H & Architecture Folio")
        #expect(mapped.category == .nonH)
        #expect(mapped.pageCount == 42)
        #expect(mapped.language == "English")
        #expect(mapped.coverURL?.absoluteString == "https://ehgt.org/w/02/833/sample.webp")
    }

    @Test("EHHTMLParser parses favorites.php 10 categories, counts, gallery refs, and login-required error")
    func parseFavoritesPageHTML() {
        let favHTML = """
        <div class="fp" onclick="document.location='https://e-hentai.org/favorites.php?favcat=0'"><div>12</div><div class="i"></div><div>Favorites 0</div></div>
        <div class="fp" onclick="document.location='https://e-hentai.org/favorites.php?favcat=1'"><div>5</div><div class="i"></div><div>Architecture &amp; Art</div></div>
        <table class="itg gltc">
          <tr><td><a href="https://e-hentai.org/g/4372585/c62606d2d7/">Fav Item 1</a></td></tr>
        </table>
        <a id="dnext" href="https://e-hentai.org/favorites.php?next=4372585">Next</a>
        """
        let parsed = EHHTMLParser.parseFavoritesPage(html: favHTML)
        #expect(parsed.categories.count == 10)
        #expect(parsed.categories[0].name == "Favorites 0")
        #expect(parsed.categories[1].name == "Architecture & Art")
        #expect(parsed.countsBySlot[0] == 12)
        #expect(parsed.countsBySlot[1] == 5)
        #expect(parsed.catalog.refs.count == 1)
        #expect(parsed.catalog.nextCursor == "4372585")

        let loginRequired = EHHTMLParser.detectBlockedOrChallenge(html: "<p>This page requires you to log on.</p>", statusCode: 200)
        #expect(loginRequired == .unauthorized)
    }

    @Test("Toplist ptt numeric pagination and ExHentai igneous requirement are strictly enforced")
    func toplistPaginationAndExHentaiGuard() async throws {
        let toplistHTML = """
        <a href="https://e-hentai.org/g/4370659/bd0b21ac78/">Top 1</a>
        <a href="https://e-hentai.org/g/4363510/9d00ef17e5/">Top 2</a>
        <table class="ptt"><tr><td><a href="https://e-hentai.org/toplist.php?tl=15&amp;p=1">2</a></td></tr></table>
        """
        let parsed = EHHTMLParser.parseCatalog(html: toplistHTML, currentToplistPage: 0)
        #expect(parsed.refs.count == 2)
        #expect(parsed.nextCursor == "p:1")

        let credStore = InMemoryCredentialStore()
        let service = EHLiveService(credentialStore: credStore)
        // Reject exhentai.org without valid igneous
        await #expect(throws: ComicServiceError.unauthorized) {
            try await service.saveSession(EHSessionCredentials(memberID: "1", passHash: "abc", igneous: nil, username: "u", host: "exhentai.org"))
        }
        await #expect(throws: ComicServiceError.unauthorized) {
            try await service.saveSession(EHSessionCredentials(memberID: "1", passHash: "abc", igneous: "mystery", username: "u", host: "exhentai.org"))
        }
        // Accept exhentai.org with user's authorized igneous
        try await service.saveSession(EHSessionCredentials(memberID: "1", passHash: "abc", igneous: "valid123", username: "u", host: "exhentai.org"))
        #expect(await service.currentSessionStatus() == .authorized(username: "u", endpointHost: "exhentai.org", expiresAt: nil))
    }

    @Test("EHHTMLParser parses archiver.php GP/Credit costs, home.php Image Limits, and real comment authors")
    func parseArchiveLimitsAndRichComments() {
        let archHTML = """
        <p>Current Funds: 12,400 GP  &nbsp; 35 Credits</p>
        <div><strong>Free!</strong> <strong>48.2 MB</strong><input type="hidden" name="dltype" value="res" /></div>
        <div><strong>250 GP</strong> <strong>112.5 MB</strong><input type="hidden" name="dltype" value="org" /></div>
        """
        let arch = EHHTMLParser.parseArchiveInfo(html: archHTML, galleryID: "4372585", archiverURL: URL(string: "https://e-hentai.org/archiver.php?gid=4372585&token=abc&or=xyz"))
        #expect(arch.options.count == 2)
        #expect(arch.options[0].resolution == .resample)
        #expect(arch.options[0].isFree == true)
        #expect(arch.options[1].resolution == .original)
        #expect(arch.options[1].costDescription == "250 GP")
        #expect(arch.currentGP == "12,400 GP")

        let homeHTML = "<p>You are currently at <strong>145</strong> towards a limit of <strong>5,000</strong>. Reset Cost: <strong>100</strong> GP</p>"
        let limits = EHHTMLParser.parseImageLimits(html: homeHTML)
        #expect(limits?.currentUsage == 145)
        #expect(limits?.maxLimit == 5000)
        #expect(limits?.resetCostGP == 100)

        let richCommentHTML = """
        <div class="c1">
          <div class="c2"><div class="c3">Posted on 01 December 2026, 14:30 by &nbsp;<a href="#">kurogane_fan</a></div>
          <div class="c5"><span id="comment_score_777">+19</span></div></div>
          <div class="c6" id="comment_777">Crisp scans and great translation!</div>
        </div>
        """
        let parsedDetail = EHHTMLParser.parseDetailPage(html: richCommentHTML, galleryID: "4372585")
        #expect(parsedDetail.comments.count == 1)
        #expect(parsedDetail.comments.first?.author == "kurogane_fan")
        #expect(parsedDetail.comments.first?.score == 19)
    }

    @Test("Direct HTML list parsing extracts complete metadata from Compact, Toplist, and Thumbnail views (0 gdata calls)")
    func directHTMLListMetadataParsing() {
        let compactAndToplistHTML = """
        <table class="itg gltc">
          <tr>
            <td><p>#1</p><p>479,990</p></td>
            <td class="gl1c glcat"><div class="cn ct4">Artist CG</div></td>
            <td class="gl2c">
              <div class="glthumb">
                <div><img style="height:334px;width:250px" data-src="https://ehgt.org/w/01/833/sample-cover.webp" src="https://ehgt.org/g/blank.gif" /></div>
              </div>
              <div id="posted_4370659">2026-12-01 03:08</div>
              <div class="ir" style="background-position:0px -21px;opacity:1"></div>
              <div class="gldown"><img src="https://ehgt.org/g/td.png" /></div>
            </td>
            <td class="gl3c glname">
              <a href="https://e-hentai.org/g/4370659/bd0b21ac78/">
                <div class="glink">[Studio] Architectural Folio &amp; Sketches</div>
                <div>
                  <div class="gt" title="language:chinese">chinese</div>
                  <div class="gt" title="artist:nuo">nuo</div>
                </div>
              </a>
            </td>
            <td class="gl4c glhide">
              <div><a href="https://e-hentai.org/uploader/StudioAlpha">StudioAlpha</a></div>
              <div>495 pages</div>
            </td>
          </tr>
        </table>
        """

        let parsed = EHHTMLParser.parseCatalog(
            html: compactAndToplistHTML,
            currentToplistPage: 0,
            isToplist: true
        )
        #expect(parsed.refs.count == 1)
        #expect(parsed.galleries.count == 1)
        let first = parsed.galleries[0]
        #expect(first.id == "4370659")
        #expect(first.title == "[Studio] Architectural Folio & Sketches")
        #expect(first.category == .artistCG)
        #expect(first.rankPosition == 1)
        #expect(first.pageCount == 495)
        #expect(first.rating == 4.5)
        #expect(first.uploader == "StudioAlpha")
        #expect(first.language == "Chinese")
        #expect(first.coverURL?.absoluteString == "https://ehgt.org/w/01/833/sample-cover.webp")
        #expect(first.tags.count == 2)

        // Thumbnail mode (.gl1t)
        let thumbHTML = """
        <div class="itg gld">
          <div class="gl1t">
            <div class="gl4t glname"><a href="https://e-hentai.org/g/4372828/105cfcfbbb/"><span class="glink">Thumbnail Book</span></a></div>
            <div class="gl3t"><a href="https://e-hentai.org/g/4372828/105cfcfbbb/"><img style="height:365px;width:250px" src="https://ehgt.org/w/02/844/thumb.webp" /></a></div>
            <div class="gl5t">
              <div class="cs ct9">Non-H</div>
              <div id="posted_4372828">2026-12-01 23:24</div>
              <div class="ir" style="background-position:-16px -1px"></div>
              <div>20 pages</div>
            </div>
          </div>
        </div>
        """
        let thumbParsed = EHHTMLParser.parseCatalog(html: thumbHTML)
        #expect(thumbParsed.galleries.count == 1)
        #expect(thumbParsed.galleries[0].category == .nonH)
        #expect(thumbParsed.galleries[0].rating == 4.0)
        #expect(thumbParsed.galleries[0].pageCount == 20)
        #expect(thumbParsed.galleries[0].coverURL?.absoluteString == "https://ehgt.org/w/02/844/thumb.webp")
    }

    @Test("Detail HTML parsing extracts Japanese title, exact size, rating count, and full tag table")
    func detailHTMLRichMetadataParsing() {
        let html = """
        <h1 id="gn">English Gallery Title</h1>
        <h1 id="gj">日本語ギャラリータイトル</h1>
        <div id="gdc"><div class="cs ct9">Non-H</div></div>
        <div id="gdn"><a href="https://e-hentai.org/uploader/Archivist">Archivist</a></div>
        <table>
          <tr><td class="gdt1">Length:</td><td class="gdt2">64 pages</td></tr>
          <tr><td class="gdt1">File Size:</td><td class="gdt2">42.5 MiB</td></tr>
        </table>
        <td id="rating_label">Average: 4.82</td>
        <span id="rating_count">312</span>
        <div id="td_language:japanese"></div>
        <div id="td_artist:kurogane_studio"></div>
        <a href="https://e-hentai.org/s/3cd6a83681/4372585-1"><img /></a>
        """
        let parsed = EHHTMLParser.parseDetailPage(html: html, galleryID: "4372585")
        #expect(parsed.title == "English Gallery Title")
        #expect(parsed.japaneseTitle == "日本語ギャラリータイトル")
        #expect(parsed.category == .nonH)
        #expect(parsed.uploader == "Archivist")
        #expect(parsed.pageCount == 64)
        #expect(parsed.rating == 4.82)
        #expect(parsed.ratingCount == 312)
        #expect((parsed.fileSizeBytes ?? 0) > 40_000_000)
        #expect(parsed.tags.contains(ComicTag(namespace: "artist", name: "kurogane studio")))
    }

    @Test("EHPageCache persists HTML on disk across instances, honors TTL=0 disable, and clears cleanly")
    func persistentPageCacheLifecycle() async {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("eh-page-cache-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let cacheA = EHPageCache(directoryURL: tempDir, maxAgeMinutes: 60)
        let testURL = "https://e-hentai.org/g/4372585/c62606d2d7/"
        await cacheA.store(html: "<html>cached detail</html>", for: testURL)
        #expect(await cacheA.cachedHTML(for: testURL) == "<html>cached detail</html>")

        // New actor instance pointing at the same directory should read from disk
        let cacheB = EHPageCache(directoryURL: tempDir, maxAgeMinutes: 60)
        #expect(await cacheB.cachedHTML(for: testURL) == "<html>cached detail</html>")
        let stats = await cacheB.stats()
        #expect(stats.entryCount == 1)
        #expect(stats.diskBytes > 0)

        // Setting maxAgeMinutes = 0 disables cache reads transparently
        await cacheB.updateMaxAgeMinutes(0)
        #expect(await cacheB.cachedHTML(for: testURL) == nil)

        await cacheB.clearAll()
        #expect(await cacheB.stats().entryCount == 0)
    }

    @Test("OfflineDownloadEngine honors configurable concurrency/delay and trips global 509 circuit breaker")
    func downloadEngine509CircuitBreaker() async throws {
        struct QuotaTrippingService: ComicServiceProtocol {
            let mode: ServiceMode = .authorizedProduction
            var favoriteCategories: [FavoriteCategory] { [] }
            func fetchGalleries(source: FeedSource, filter: SearchFilter, toplistTimeframe: ToplistTimeframe, cursor: String?, pageSize: Int, blockRules: [ContentBlockRule]) async throws -> GalleryPageResult {
                GalleryPageResult(items: [], nextCursor: nil, totalCount: 0, sourceMode: mode)
            }
            func fetchDetail(galleryID: String) async throws -> GalleryDetail {
                throw ComicServiceError.notFound(galleryID)
            }
            func fetchPageAsset(galleryID: String, pageIndex: Int) async throws -> ComicPageAsset {
                throw ComicServiceError.quotaExceeded
            }
        }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("dl-509-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = DurableLibraryStore(directoryURL: tempDir)
        let engine = OfflineDownloadEngine(
            storageRoot: tempDir.appendingPathComponent("files", isDirectory: true),
            libraryStore: store,
            maxConcurrentPages: 3,
            requestDelayMs: 0
        )
        await engine.updateRateLimit(concurrency: 4, delayMs: 0)
        let limits = await engine.currentRateLimit()
        #expect(limits.concurrency == 4)
        #expect(limits.delayMs == 0)

        let sample = GallerySummary(
            id: "999001",
            token: "tok123",
            title: "Quota Test Gallery",
            subtitle: "",
            category: .nonH,
            uploader: "tester",
            publishedAt: Date(),
            pageCount: 5,
            fileSizeBytes: 500_000,
            language: "English",
            rating: 4.5,
            ratingCount: 10,
            coverAspectRatio: 0.71,
            coverPalette: ["#111111"],
            coverStyle: "test",
            isPopular: false,
            rankPosition: nil,
            isWatched: false,
            initialFavoriteCategory: nil,
            tags: [],
            comments: []
        )

        _ = try await engine.enqueueDownload(gallery: sample, service: QuotaTrippingService())
        await engine.waitForTaskToSettle(galleryID: sample.id)

        let pausedTask = await engine.task(for: sample.id)
        #expect(pausedTask?.status == .paused)
        #expect(await engine.isQuotaCircuitTripped() == true)
    }

    @Test("AppSettings decodes legacy persisted JSON cleanly with sensible defaults")
    func legacyAppSettingsBackwardsCompatibleDecode() throws {
        let legacyJSON = #"{"serviceMode":"\#(ServiceMode.authorizedProduction.rawValue)","language":"zh-Hans","offlineStorageQuotaMB":4096}"#
        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data(legacyJSON.utf8))
        #expect(decoded.serviceMode == .authorizedProduction)
        #expect(decoded.language == .zhHans)
        #expect(decoded.offlineStorageQuotaMB == 4096)
        #expect(decoded.pageCacheMaxAgeMinutes == 60)
        #expect(decoded.downloadConcurrency == 3)
        #expect(decoded.downloadDelayMs == 1000)
        #expect(decoded.normalizedFeedOrder == FeedSource.allCases)
        #expect(decoded.defaultStartupFeed == .latest)
        #expect(decoded.favoritesLayout == .grid2)
        #expect(decoded.favoritesViewStyle == .folderDrawer)
    }

    @Test("AppSettings feed order normalization, hidden feed guard, and favorites display preferences persist")
    func customFeedOrderAndFavoritesSettings() throws {
        var settings = AppSettings()
        settings.browseFeedOrder = [.toplist, .popular, .toplist]
        settings.hiddenFeedSources = [.toplist, .watched]
        settings.favoritesLayout = .grid3
        settings.favoritesViewStyle = .albumBookshelf

        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: data)
        #expect(decoded.normalizedFeedOrder == [.toplist, .popular, .latest, .watched])
        #expect(decoded.visibleFeedOrder == [.popular, .latest])
        #expect(decoded.defaultStartupFeed == .popular)
        #expect(decoded.favoritesLayout == .grid3)
        #expect(decoded.favoritesViewStyle == .albumBookshelf)

        var allHidden = decoded
        allHidden.hiddenFeedSources = FeedSource.allCases
        #expect(allHidden.visibleFeedOrder == [.toplist])
        #expect(allHidden.defaultStartupFeed == .toplist)
    }

    @Test("TagTranslationService uses runtime-downloaded EhTagTranslation JSON with persistence, autocomplete, and clear")
    func tagTranslationAndAutocomplete() throws {
        let tempFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("ehtag-runtime-test-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("ehtag-translations.json")
        defer { try? FileManager.default.removeItem(at: tempFile.deletingLastPathComponent()) }

        // 1. Clean runtime-only start: zero bundled dataset (ADR-0002 compliant)
        let translator = TagTranslationService(overrideFileURL: tempFile)
        #expect(translator.status().isDownloaded == false)
        #expect(translator.status().totalTags == 0)
        #expect(translator.needsAutoRefresh() == true)
        #expect(translator.translateNamespace("parody") == "原作")

        // 2. Load a synthetic EhTagTranslation db.text.json payload at runtime
        let rawPayload = """
        {
          "head": {
            "committer": {
              "when": "2026-12-01T12:00:00Z"
            }
          },
          "data": [
            {
              "namespace": "rows",
              "data": {
                "parody": { "name": "原作" },
                "female": { "name": "女性" }
              }
            },
            {
              "namespace": "language",
              "data": {
                "chinese": { "name": "中文" }
              }
            },
            {
              "namespace": "female",
              "data": {
                "big breasts": { "name": "![icon](https://example.com/a.png) 巨乳" },
                "stockings": { "name": "<p>长筒袜</p>" }
              }
            },
            {
              "namespace": "parody",
              "data": {
                "blue archive": { "name": "蔚蓝档案" }
              }
            }
          ]
        }
        """
        let importedCount = try translator.loadFromRawDatabaseJSON(Data(rawPayload.utf8))
        #expect(importedCount == 6)
        #expect(translator.status().isDownloaded == true)
        #expect(translator.status().headTimestamp == "2026-12-01T12:00:00Z")
        #expect(translator.needsAutoRefresh() == false)
        #expect(translator.translate(namespace: "female", name: "big breasts") == "巨乳")
        #expect(translator.translate(namespace: "female", name: "stockings") == "长筒袜")
        #expect(translator.translate(namespace: "language", name: "chinese") == "中文")

        let zhHits = translator.suggestTags(query: "蔚蓝档案", limit: 10)
        #expect(zhHits.contains { $0.namespace == "parody" && $0.name == "blue archive" && $0.queryToken == "parody:\"blue archive$\"" })

        let enHits = translator.suggestTags(query: "female:stockings", limit: 10)
        #expect(enHits.contains { $0.namespace == "female" && $0.name == "stockings" })

        let multiWordHits = translator.suggestTags(query: "big breasts", limit: 10)
        #expect(multiWordHits.contains { $0.namespace == "female" && $0.name == "big breasts" })

        let zhNamespaceHits = translator.suggestTags(query: "女性:巨乳", limit: 10)
        #expect(zhNamespaceHits.contains { $0.namespace == "female" && $0.name == "big breasts" })

        let chainedHits = translator.suggestTags(query: "parody:\"blue archive$\" 长筒袜", limit: 10)
        #expect(chainedHits.contains { $0.namespace == "female" && $0.name == "stockings" })

        // Trailing space means user is starting a new token -> don't re-suggest previous tag
        #expect(translator.suggestTags(query: "parody:\"blue archive$\" ", limit: 10).isEmpty)

        // 3. Reload persisted local cache in a fresh instance
        let reloaded = TagTranslationService(overrideFileURL: tempFile)
        #expect(reloaded.status().isDownloaded == true)
        #expect(reloaded.status().totalTags == 6)
        #expect(reloaded.status().headTimestamp == "2026-12-01T12:00:00Z")
        #expect(reloaded.translate(namespace: "parody", name: "blue archive") == "蔚蓝档案")

        // 4. Clear local cache resets cleanly
        try reloaded.clearDownloadedDatabase()
        #expect(reloaded.status().isDownloaded == false)
        #expect(reloaded.status().totalTags == 0)
        #expect(!FileManager.default.fileExists(atPath: tempFile.path))
    }

    @Test("EHHTMLParser parses preview sprites, nl reload key, fullimg, torrents, stats, MyTags, and gallery URLs")
    func parseExtendedLiveFeatures() throws {
        let detailHTML = """
        <script>var apiuid = 54321; var apikey = "deadbeef1234";</script>
        <div id="gd1"><div style="background:transparent url(https://ehgt.org/w/01/cover.webp) 0 0 no-repeat"></div></div>
        <table><tr><td class="gdt1">Parent:</td><td class="gdt2"><a href="https://e-hentai.org/g/111111/aaaaaaaaaa/">111111</a></td></tr></table>
        <div id="gnd"><a href="https://e-hentai.org/g/222222/bbbbbbbbbb/">Newer Revision v2</a>, added 2026-12-01</div>
        <div id="gdt">
          <a href="https://e-hentai.org/s/aa11bb22cc/4372585-1"><div style="margin:1px auto 0; width:100px; height:145px; background:transparent url(https://ehgt.org/m/001/sprite-00.jpg) -200px 0 no-repeat"></div></a>
          <a href="https://e-hentai.org/s/dd33ee44ff/4372585-2"><img src="https://ehgt.org/t/001/thumb2.webp" /></a>
        </div>
        """
        let parsedDetail = EHHTMLParser.parseDetailPage(html: detailHTML, galleryID: "4372585")
        #expect(parsedDetail.apiUID == 54321)
        #expect(parsedDetail.apiKey == "deadbeef1234")
        #expect(parsedDetail.coverURL?.absoluteString == "https://ehgt.org/w/01/cover.webp")
        #expect(parsedDetail.versionLinks.count == 2)
        #expect(parsedDetail.previewThumbnails[0]?.isSprite == true)
        #expect(parsedDetail.previewThumbnails[0]?.spriteOffsetX == 200)
        #expect(parsedDetail.previewThumbnails[1]?.isSprite == false)

        let showHTML = """
        <img id="img" src="https://hath.example.org/h/123/page.jpg" />
        <a id="loadfail" onclick="return nl('12345-67890')">Click here if the image fails loading</a>
        <a href="https://e-hentai.org/fullimg.php?gid=4372585&amp;page=1&amp;key=origkey">Download original 2400 x 3400</a>
        """
        let single = try EHHTMLParser.parseSinglePageInfo(html: showHTML)
        #expect(single.reloadKey == "12345-67890")
        #expect(single.originalImageURL?.absoluteString.contains("fullimg.php") == true)

        let torrentHTML = """
        <form method="post"><table>
          <tr><td><span>Posted:</span> 2026-12-01 10:00</td><td><span>Size:</span> 120.4 MiB</td><td><span>Seeds:</span> 18</td><td><span>Peers:</span> 3</td><td><span>Downloads:</span> 99</td></tr>
          <tr><td><span>Uploader:</span> Archiver</td></tr>
          <tr><td><a href="https://ehtracker.org/get/4372585/0123456789abcdef0123456789abcdef01234567.torrent">Sample Archive.zip</a></td></tr>
        </table></form>
        """
        let torrents = EHHTMLParser.parseTorrents(html: torrentHTML)
        #expect(torrents.count == 1)
        #expect(torrents[0].seeds == 18)
        #expect(torrents[0].magnetURI == "magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567")

        let ref1 = EHHTMLParser.parseGalleryURL("https://exhentai.org/g/4372585/c62606d2d7/")
        let ref2 = EHHTMLParser.parseGalleryURL("4372585/c62606d2d7")
        #expect(ref1 == EHGalleryRef(gid: 4372585, token: "c62606d2d7", host: "exhentai.org"))
        #expect(ref2 == EHGalleryRef(gid: 4372585, token: "c62606d2d7", host: nil))
        #expect(ref1?.gid == ref2?.gid && ref1?.token == ref2?.token)
    }

    @Test("LocalArchiveManager round-trips CBZ/ZIP archives cleanly and DurableLibraryStore exports/imports backup")
    func cbzRoundTripAndBackupRestore() async throws {
        let page1 = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x01, 0x02, 0x03])
        let page2 = Data([0x89, 0x50, 0x4E, 0x47, 0x04, 0x05, 0x06, 0x07])
        let cbz = LocalArchiveManager.createCBZArchive(pages: [
            (filename: "002.png", data: page2),
            (filename: "001.jpg", data: page1)
        ])
        let extracted = try LocalArchiveManager.extractImageEntries(from: cbz)
        #expect(extracted.count == 2)
        #expect(extracted[0].filename == "001.jpg")
        #expect(extracted[0].data == page1)
        #expect(extracted[1].filename == "002.png")
        #expect(extracted[1].data == page2)

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("backup-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = DurableLibraryStore(directoryURL: tempDir)
        var settings = AppSettings()
        settings.enableTagTranslation = false
        settings.defaultFavoriteSlot = 3
        try await store.saveSettings(settings)
        let backup = try await store.exportBackupJSON()

        try await store.resetAllData()
        #expect(await store.currentSnapshot().settings.defaultFavoriteSlot == nil)

        let restored = try await store.importBackupJSON(backup)
        #expect(restored.settings.enableTagTranslation == false)
        #expect(restored.settings.defaultFavoriteSlot == 3)
    }

    @Test("Category parsing handles Western hex class cta without misclassifying as Misc, and builds accurate f_cats masks")
    func westernClassAndCategoryFilterMasks() async throws {
        let html = """
        <table class="itg gltc">
          <tr>
            <td class="gl1c glcat"><div class="cn cta" onclick="document.location='https://e-hentai.org/western'">Western</div></td>
            <td class="gl2c"><div class="glthumb"><div><img data-src="https://ehgt.org/w/01/western.webp" /></div></div></td>
            <td class="gl3c glname"><a href="https://e-hentai.org/g/5000001/abcdef0123/"><div class="glink">Western Sample</div></a></td>
          </tr>
          <tr>
            <td class="gl1c glcat"><div class="cn ct1" onclick="document.location='https://e-hentai.org/misc'">Misc</div></td>
            <td class="gl2c"><div class="glthumb"><div><img data-src="https://ehgt.org/w/01/misc.webp" /></div></div></td>
            <td class="gl3c glname"><a href="https://e-hentai.org/g/5000002/abcdef0124/"><div class="glink">Misc Sample</div></a></td>
          </tr>
          <tr>
            <td class="gl1c glcat"><div class="cn ct9" onclick="document.location='https://e-hentai.org/non-h'">Non-H</div></td>
            <td class="gl2c"><div class="glthumb"><div><img data-src="https://ehgt.org/w/01/nonh.webp" /></div></div></td>
            <td class="gl3c glname"><a href="https://e-hentai.org/g/5000003/abcdef0125/"><div class="glink">Non-H Sample</div></a></td>
          </tr>
        </table>
        """

        let parsed = EHHTMLParser.parseCatalog(html: html)
        #expect(parsed.galleries.count == 3)
        #expect(parsed.galleries[0].category == .western)
        #expect(parsed.galleries[1].category == .misc)
        #expect(parsed.galleries[2].category == .nonH)

        let excludeMiscAndNonH = SearchFilter(includedCategories: Set(GalleryCategory.allCases).subtracting([.misc, .nonH]))
        #expect(GalleryCategory.excludedMask(for: excludeMiscAndNonH.includedCategories) == 257)
        #expect(excludeMiscAndNonH.matches(parsed.galleries[0]) == true)
        #expect(excludeMiscAndNonH.matches(parsed.galleries[1]) == false)
        #expect(excludeMiscAndNonH.matches(parsed.galleries[2]) == false)

        let service = EHLiveService(credentialStore: InMemoryCredentialStore())
        let excludeURL = try await service.buildCatalogURL(host: "e-hentai.org", source: .latest, filter: excludeMiscAndNonH, toplistTimeframe: .allTime, cursor: nil)
        #expect(URLComponents(url: excludeURL, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "f_cats" })?.value == "257")

        let onlyMiscURL = try await service.buildCatalogURL(host: "e-hentai.org", source: .latest, filter: SearchFilter(includedCategories: [.misc]), toplistTimeframe: .allTime, cursor: nil)
        #expect(URLComponents(url: onlyMiscURL, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "f_cats" })?.value == "1022")

        let onlyNonHURL = try await service.buildCatalogURL(host: "e-hentai.org", source: .latest, filter: SearchFilter(includedCategories: [.nonH]), toplistTimeframe: .allTime, cursor: nil)
        #expect(URLComponents(url: onlyNonHURL, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "f_cats" })?.value == "767")

        let allCatsURL = try await service.buildCatalogURL(host: "e-hentai.org", source: .latest, filter: SearchFilter(), toplistTimeframe: .allTime, cursor: nil)
        #expect(URLComponents(url: allCatsURL, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "f_cats" })?.value == "0")
    }

    @Test("Security & protocol hardening: cookie host/value boundaries, JSON redaction, path containment, archive #continue, comments, MyTags, and form encoding")
    func fullReviewRegressionSuite() async throws {
        // 1. Cookie host boundary rejects suffix spoofing (`evil-e-hentai.org`) and non-HTTPS
        let creds = EHSessionCredentials(memberID: "12345", passHash: "abc123def456", igneous: "validig", username: "u", host: "e-hentai.org")
        #expect(EHLiveService.isPermittedCookieHost(url: URL(string: "https://e-hentai.org/")!, credentials: creds) == true)
        #expect(EHLiveService.isPermittedCookieHost(url: URL(string: "https://api.e-hentai.org/api.php")!, credentials: creds) == true)
        #expect(EHLiveService.isPermittedCookieHost(url: URL(string: "https://evil-e-hentai.org/")!, credentials: creds) == false)
        #expect(EHLiveService.isPermittedCookieHost(url: URL(string: "http://e-hentai.org/")!, credentials: creds) == false)

        // Cookie injection rejected
        let injected = EHSessionCredentials(memberID: "12345", passHash: "abc; nw=1", username: "u", host: "e-hentai.org")
        #expect(throws: ComicServiceError.self) {
            try injected.validate()
        }

        // 2. JSON & apikey redaction + EHPageCache disk sanitization
        let jsonLog = #"{"apikey":"secret_key_999","ipb_pass_hash":"deadbeef0011","apiuid":424242}"#
        let redacted = LogRedactor.redact(jsonLog)
        #expect(!redacted.contains("secret_key_999"))
        #expect(!redacted.contains("deadbeef0011"))
        #expect(!redacted.contains("424242"))

        let strippedHTML = EHPageCache.stripSensitiveTokens(from: #"var apiuid = 99999; var apikey = "supersecretkey";"#)
        #expect(!strippedHTML.contains("supersecretkey"))
        #expect(!strippedHTML.contains("99999"))

        // 3. Path traversal & legacy snapshot decoding
        #expect(OfflineDownloadEngine.isValidGalleryID("4372585") == true)
        #expect(OfflineDownloadEngine.isValidGalleryID("../escape") == false)
        #expect(OfflineDownloadEngine.isValidGalleryID("foo/bar") == false)
        #expect(OfflineDownloadEngine.isValidGalleryID("..") == false)

        let minimalLegacySnapshot = Data(#"{"schemaVersion":1,"searchHistory":["blue archive"]}"#.utf8)
        let decodedLegacy = try JSONDecoder().decode(PersistedLibrarySnapshot.self, from: minimalLegacySnapshot)
        #expect(decodedLegacy.searchHistory == ["blue archive"])
        #expect(decodedLegacy.favorites.isEmpty)

        // 4. Archive #continue URL appends start=1, detects insufficient funds
        let continueHTML = #"<p id="continue"><a href="https://hath.example.org/archive/1234/abc/test">Click Here To Start Downloading</a></p>"#
        let archURL = EHHTMLParser.parseArchiveDownloadRedirectURL(html: continueHTML)
        #expect(archURL?.absoluteString == "https://hath.example.org/archive/1234/abc/test?start=1")
        let fundsErrHTML = "<p>You do not have enough funds to download this archive.</p>"
        if case .rejected = EHHTMLParser.parseArchivePostResponse(html: fundsErrHTML) {
            // Expected
        } else {
            Issue.record("Expected .rejected for insufficient funds")
        }

        // 5. unext cursor + relative fullimg.php + host-preserving parseGalleryURL + API endpoint
        let unextHTML = #"<a id="unext" href="https://e-hentai.org/?next=555123">Next</a>"#
        #expect(EHHTMLParser.parseCatalog(html: unextHTML).nextCursor == "555123")

        let relFullImgHTML = #"<img id="img" src="https://img.example.org/p.jpg" /><a href="/fullimg.php?gid=1&amp;page=1&amp;key=xyz">Download original</a>"#
        let singleInfo = try EHHTMLParser.parseSinglePageInfo(html: relFullImgHTML, pageURL: URL(string: "https://e-hentai.org/s/abc/1-1"))
        #expect(singleInfo.originalImageURL?.absoluteString == "https://e-hentai.org/fullimg.php?gid=1&page=1&key=xyz")

        let exRef = EHHTMLParser.parseGalleryURL("https://exhentai.org/g/123456/abcdef0123/")
        #expect(exRef?.host == "exhentai.org")
        #expect(EHHTMLParser.parseGalleryURL("junk https://e-hentai.org/g/123456/abcdef0123/ trailing") == nil)
        #expect(EHLiveService.apiEndpointURL(for: "e-hentai.org")?.absoluteString == "https://api.e-hentai.org/api.php")
        #expect(EHLiveService.apiEndpointURL(for: "exhentai.org")?.absoluteString == "https://exhentai.org/api.php")

        // 6. Comment with `by:`, nested <div>, Edit link, downvote check & MyTags skipping usertag_0
        let nestedCommentHTML = """
        <h1 id="gn">Test Gallery</h1>
        <div class="c1">
          <div class="c2">
            <div class="c3">Posted on 02 December 2026, 10:00 by: <a href="#">alice_reviewer</a></div>
            <div class="c4"><a href="#" onclick="return edit_comment(888)">Edit</a> <a id="comment_vote_up_888" href="#">+</a> <a id="comment_vote_down_888" style="color:blue" href="#">-</a></div>
            <div class="c5"><span id="comment_score_888">-2</span></div>
          </div>
          <div class="c6" id="comment_888"><div class="inner">First paragraph</div><div>Second paragraph</div></div>
          <div class="c7">Last edited</div>
        </div>
        """
        let parsedNested = EHHTMLParser.parseDetailPage(html: nestedCommentHTML, galleryID: "123")
        #expect(parsedNested.comments.count == 1)
        #expect(parsedNested.comments[0].author == "alice_reviewer")
        #expect(parsedNested.comments[0].isEditable == true)
        #expect(parsedNested.comments[0].voteState == -1)
        #expect(parsedNested.comments[0].body.contains("Second paragraph"))

        let myTagsHTML = """
        <div id="usertag_0"><div title="template:ignore"></div></div>
        <div id="usertag_42"><div title="female:glasses"></div><input checked id="tagwatch_42" /><input id="taghide_42" /><input value="25" id="tagweight_42" /></div>
        """
        let parsedMyTags = EHHTMLParser.parseMyTagsPage(html: myTagsHTML)
        #expect(parsedMyTags.entries.count == 1)
        #expect(parsedMyTags.entries[0].tagID == 42)
        #expect(parsedMyTags.entries[0].isWatched == true)
        #expect(parsedMyTags.entries[0].weight == 25)

        // 7. Form encoding preserves literal `+` & raster validation rejects HTML
        let formStr = String(decoding: EHLiveService.encodeFormBody([("favnote", "a+b c")]), as: UTF8.self)
        #expect(formStr == "favnote=a%2Bb+c")
        #expect(EHLiveService.isValidRasterImageData(Data("<html><body>200 error</body></html>".utf8)) == false)
        #expect(EHLiveService.isValidRasterImageData(Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D])) == true)
    }

    @Test("Opt-in read-only live Non-H catalog -> detail -> page image smoke check (EH_LIVE_SMOKE=1)")
    func liveNonHReadOnlySmoke() async throws {
        guard ProcessInfo.processInfo.environment["EH_LIVE_SMOKE"] == "1" else {
            return
        }
        let service = EHLiveService(credentialStore: InMemoryCredentialStore())
        let page = try await service.fetchGalleries(
            source: .latest,
            filter: SearchFilter(includedCategories: [.nonH]),
            toplistTimeframe: .allTime,
            cursor: nil,
            pageSize: 10,
            blockRules: []
        )
        #expect(!page.items.isEmpty)
        let first = try #require(page.items.first)
        #expect(first.coverURL != nil)
        #expect(first.pageCount >= 1)

        let detail = try await service.fetchDetail(galleryID: first.id)
        #expect(!detail.previewPageIndices.isEmpty)

        let asset = try await service.fetchPageAsset(galleryID: first.id, pageIndex: 0)
        #expect(asset.byteCount > 1024)
    }

    @Test("Watched feed syncs sk cookie from uconfig.php (ignoring nw=1) and parses href-before-id next links")
    func watchedFeedSyncsSettingsKeyCookie() async throws {
        // Verify href-before-id next cursor parsing
        let reversedNextHTML = #"<a href="https://e-hentai.org/watched?f_cats=0&amp;next=777123" id="unext">Next</a>"#
        #expect(EHHTMLParser.parseCatalog(html: reversedNextHTML).nextCursor == "777123")

        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.protocolClasses = [WatchedSettingsKeyFixtureURLProtocol.self]
        let session = URLSession(configuration: config)

        let cacheDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("watched-sk-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: cacheDir) }

        let service = EHLiveService(
            credentialStore: InMemoryCredentialStore(),
            session: session,
            pageCache: EHPageCache(directoryURL: cacheDir)
        )
        try await service.saveSession(
            EHSessionCredentials(memberID: "42", passHash: "validhash", username: "tester", host: "e-hentai.org")
        )

        let page = try await service.fetchGalleries(
            source: .watched,
            filter: SearchFilter(),
            toplistTimeframe: .allTime,
            cursor: nil,
            pageSize: 10,
            blockRules: []
        )
        #expect(page.hasNoWatchedTags == false)
        #expect(page.items.count == 1)
        #expect(page.items.first?.id == "501")
    }
}

private final class WatchedSettingsKeyFixtureURLProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, url.host == "e-hentai.org" else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let cookie = request.value(forHTTPHeaderField: "Cookie") ?? ""
        // Never allow nw=1 to be captured or forwarded
        guard !cookie.contains("nw=1") else {
            client?.urlProtocol(self, didFailWithError: URLError(.userAuthenticationRequired))
            return
        }

        var headers: [String: String] = ["Content-Type": "text/html"]
        let html: String
        switch url.path {
        case "/uconfig.php":
            headers["Set-Cookie"] = "sk=abcd1234efgh5678; path=/; domain=.e-hentai.org; secure, nw=1; path=/; domain=.e-hentai.org"
            html = "<h1>Settings</h1>"
        case "/watched":
            if cookie.contains("sk=abcd1234efgh5678") {
                html = """
                <table class="itg gltc"><tr>
                  <td><div class="cn ct2">Doujinshi</div></td>
                  <td><img data-src="https://ehgt.org/w/01/watched.webp" /></td>
                  <td><a href="https://e-hentai.org/g/501/abcdef0123/"><div class="glink">Watched Gallery</div></a></td>
                </tr></table>
                """
            } else {
                html = """
                <div class="searchwarn"><p>You do not have any watched tags. <a href="/mytags">My Tags</a></p></div>
                <p>No hits found</p>
                """
            }
        default:
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }

        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(html.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class AccountFixtureURLProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard request.httpMethod == "GET", let url = request.url, url.host == "e-hentai.org",
              request.value(forHTTPHeaderField: "Cookie")?.contains("ipb_member_id=1") == true else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }

        let html: String
        switch (url.path, url.query()) {
        case ("/home.php", nil):
            html = request.value(forHTTPHeaderField: "Cookie")?.contains("ipb_pass_hash=valid") == true
                ? """
                <div class="homebox">
                  <h2>Image Limits</h2>
                  <p>Unlock account quota for <strong>20,000</strong> GP.</p>
                  <form><p><input name="reset_imagelimit" value="Unlock Quota"></p></form>
                </div>
                """
                : "<p>This page requires you to log on.</p>"
        case ("/mytags", "tagset=1"):
            html = request.value(forHTTPHeaderField: "Cookie")?.contains("ipb_pass_hash=valid") == true
                ? "<h1>My Tags</h1>"
                : "<p>This page requires you to log on.</p>"
        case ("/watched", "f_cats=0"):
            html = """
            <div class="searchwarn"><p>You do not have any watched tags. <a href="/mytags">My Tags</a></p></div>
            <p>No hits found</p>
            """
        case ("/watched", "f_cats=0&next=100"):
            html = """
            <a id="unext" href="https://e-hentai.org/watched?f_cats=0&amp;next=99">Next</a>
            <p>No unfiltered results in this page range.</p>
            """
        case ("/watched", "f_cats=0&next=99"):
            html = """
            <table class="itg gltc"><tr>
              <td><div class="cn ct9">Non-H</div></td>
              <td><img data-src="https://ehgt.org/sample.webp" /></td>
              <td><a href="https://e-hentai.org/g/98/abcdef0123/"><div class="glink">Sample gallery</div></a></td>
            </tr></table>
            """
        default:
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }

        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "text/html"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(html.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class CatalogRepairFixtureURLProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let host = url.host() else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }

        let status: Int
        let body: Data
        var contentType = "text/html"
        switch (request.httpMethod, host, url.path, url.query()) {
        case ("GET", "e-hentai.org", "/favorites.php", nil):
            status = 200
            body = Data(#"<a id="unext" href="https://e-hentai.org/favorites.php?next=100">Next</a><p>No hits found</p>"#.utf8)
        case ("GET", "e-hentai.org", "/favorites.php", "next=100"),
             ("GET", "e-hentai.org", "/", "f_cats=0"),
             ("GET", "exhentai.org", "/", "f_cats=0"):
            status = 200
            body = Data(Self.catalogHTML(host: host).utf8)
        case ("POST", "e-hentai.org", "/gallerypopups.php", _):
            let gid = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "gid" }?.value
            switch gid {
            case "1":
                status = 500
                body = Data("<h1>Internal server error</h1>".utf8)
            case "2":
                status = 200
                body = Data(#"<p class="br">Favorite category is full.</p>"#.utf8)
            default:
                status = 200
                body = Data("<p>Changes applied.</p>".utf8)
            }
        case ("POST", "api.e-hentai.org", "/api.php", nil),
             ("POST", "exhentai.org", "/api.php", nil):
            if host == "exhentai.org", request.value(forHTTPHeaderField: "Cookie")?.contains("igneous=example") != true {
                client?.urlProtocol(self, didFailWithError: URLError(.badURL))
                return
            }
            status = 200
            contentType = "application/json"
            body = Data("""
            {"gmetadata":[
              {"gid":1,"token":"abcdef0123","title":"First","category":"Non-H","uploader":"BlockedUploader","tags":[]},
              {"gid":2,"token":"abcdef0123","title":"Second","category":"Non-H","uploader":"Uploader","tags":["language:english","artist:blocked"]},
              {"gid":3,"token":"abcdef0123","title":"Third","category":"Non-H","uploader":"Uploader","tags":[]}
            ]}
            """.utf8)
        case ("GET", "e-hentai.org", "/g/1/abcdef0123", nil):
            status = 200
            body = Data("""
            <h1 id="gn">First</h1><div id="gdd"><table><tr><td>Length:</td><td class="gdt2">40 pages</td></tr></table></div>
            <a href="https://e-hentai.org/s/abcdef0123/1-1"><img src="https://ehgt.org/1.webp"></a>
            """.utf8)
        case ("GET", "e-hentai.org", "/g/1/abcdef0123", "p=1"):
            status = 200
            body = Data(#"<a href="https://e-hentai.org/s/abcdef0123/1-21"><img src="https://ehgt.org/21.webp"></a>"#.utf8)
        case ("GET", "e-hentai.org", "/s/abcdef0123/1-21", nil):
            status = 200
            body = Data(#"<img id="img" src="https://ehgt.org/21.png">"#.utf8)
        case ("GET", "ehgt.org", "/21.png", nil):
            status = 200
            contentType = "image/png"
            body = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+XWioAAAAASUVORK5CYII=")!
        default:
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }

        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": contentType])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func catalogHTML(host: String) -> String {
        let rows = (1...3).map { id in
            let partialTags = id == 2 ? #"<div class="gt" title="language:english">english</div>"# : ""
            return """
            <tr><td><div class="cn ct9">Non-H</div></td><td><img src="https://ehgt.org/sample.webp"></td>
            <td><a href="https://\(host)/g/\(id)/abcdef0123/"><div class="glink">Gallery \(id)</div>\(partialTags)</a></td></tr>
            """
        }.joined()
        return #"<table class="itg gltc">"# + rows + "</table>"
    }
}
