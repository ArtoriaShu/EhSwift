import Foundation

// MARK: - Clean-Room E-Hentai HTML & Official gdata JSON Parser (Zero Third-Party Dependencies)

public struct EHGalleryRef: Hashable, Sendable {
    public let gid: Int64
    public let token: String
    public let host: String?

    public var idString: String { String(gid) }

    public init(gid: Int64, token: String, host: String? = nil) {
        self.gid = gid
        self.token = token
        self.host = host
    }
}

public struct EHCatalogParseResult: Sendable, Equatable {
    public let refs: [EHGalleryRef]
    public let galleries: [GallerySummary]
    public let nextCursor: String?
    public let nextPageURL: URL?
    public let totalCountEstimate: Int?

    public init(
        refs: [EHGalleryRef],
        galleries: [GallerySummary] = [],
        nextCursor: String?,
        nextPageURL: URL? = nil,
        totalCountEstimate: Int?
    ) {
        self.refs = refs
        self.galleries = galleries
        self.nextCursor = nextCursor
        self.nextPageURL = nextPageURL
        self.totalCountEstimate = totalCountEstimate
    }
}

public struct EHFavoritesParseResult: Sendable, Equatable {
    public let catalog: EHCatalogParseResult
    public let categories: [FavoriteCategory]
    public let countsBySlot: [Int: Int]

    public init(catalog: EHCatalogParseResult, categories: [FavoriteCategory], countsBySlot: [Int: Int]) {
        self.catalog = catalog
        self.categories = categories
        self.countsBySlot = countsBySlot
    }
}

public struct EHSinglePageParseResult: Sendable, Equatable {
    public let imageURL: URL
    public let reloadKey: String?
    public let originalImageURL: URL?

    public init(imageURL: URL, reloadKey: String? = nil, originalImageURL: URL? = nil) {
        self.imageURL = imageURL
        self.reloadKey = reloadKey
        self.originalImageURL = originalImageURL
    }
}

public struct EHDetailHTMLParseResult: Sendable, Equatable {
    public let pageLinks: [Int: URL] // 0-based pageIndex -> /s/<ptoken>/<gid>-<pageNum>
    public let previewThumbnails: [Int: GalleryPreviewThumbnail]
    public let pagesPerPreviewBatch: Int
    public let comments: [GalleryComment]
    public let hasContentWarning: Bool
    public let archiverURL: URL?
    public let title: String?
    public let japaneseTitle: String?
    public let category: GalleryCategory?
    public let uploader: String?
    public let pageCount: Int?
    public let fileSizeBytes: Int64?
    public let rating: Double?
    public let ratingCount: Int?
    public let tags: [ComicTag]
    public let versionLinks: [GalleryVersionLink]
    public let apiUID: Int64?
    public let apiKey: String?
    public let coverURL: URL?
    public let publishedAt: Date?
    public let language: String?
    public let hasValidDetailStructure: Bool

    public init(
        pageLinks: [Int: URL],
        previewThumbnails: [Int: GalleryPreviewThumbnail] = [:],
        pagesPerPreviewBatch: Int,
        comments: [GalleryComment],
        hasContentWarning: Bool,
        archiverURL: URL? = nil,
        title: String? = nil,
        japaneseTitle: String? = nil,
        category: GalleryCategory? = nil,
        uploader: String? = nil,
        pageCount: Int? = nil,
        fileSizeBytes: Int64? = nil,
        rating: Double? = nil,
        ratingCount: Int? = nil,
        tags: [ComicTag] = [],
        versionLinks: [GalleryVersionLink] = [],
        apiUID: Int64? = nil,
        apiKey: String? = nil,
        coverURL: URL? = nil,
        publishedAt: Date? = nil,
        language: String? = nil,
        hasValidDetailStructure: Bool = true
    ) {
        self.pageLinks = pageLinks
        self.previewThumbnails = previewThumbnails
        self.pagesPerPreviewBatch = pagesPerPreviewBatch
        self.comments = comments
        self.hasContentWarning = hasContentWarning
        self.archiverURL = archiverURL
        self.title = title
        self.japaneseTitle = japaneseTitle
        self.category = category
        self.uploader = uploader
        self.pageCount = pageCount
        self.fileSizeBytes = fileSizeBytes
        self.rating = rating
        self.ratingCount = ratingCount
        self.tags = tags
        self.versionLinks = versionLinks
        self.apiUID = apiUID
        self.apiKey = apiKey
        self.coverURL = coverURL
        self.publishedAt = publishedAt
        self.language = language
        self.hasValidDetailStructure = hasValidDetailStructure
    }
}

public struct EHGDataItem: Decodable, Sendable {
    public let gid: Int64
    public let token: String
    public let title: String
    public let title_jpn: String?
    public let category: String
    public let thumb: String?
    public let uploader: String?
    public let posted: String?
    public let filecount: String?
    public let filesize: Int64?
    public let rating: String?
    public let tags: [String]?
    public let error: String?
}

public struct EHGDataEnvelope: Decodable, Sendable {
    public let gmetadata: [EHGDataItem]
}

public enum EHHTMLParser {

    // MARK: - Anti-Bot / Rate-Limit / Access-Control Detection (Never Bypass)

    public static func detectBlockedOrChallenge(html: String, statusCode: Int) -> ComicServiceError? {
        if statusCode == 404 {
            return .notFound("Gallery or resource not found (HTTP 404).")
        }
        if statusCode == 509 {
            return .quotaExceeded
        }
        if statusCode == 403 || statusCode == 503 {
            if html.localizedCaseInsensitiveContains("cloudflare") || html.contains("Just a moment") {
                return .serviceBlocked(reason: "Server returned an anti-bot challenge (HTTP \(statusCode)). Automated bypass is disabled.")
            }
            return .serviceBlocked(reason: "Remote host returned HTTP \(statusCode).")
        }
        if statusCode == 429 {
            return .rateLimited(retryAfterSeconds: 10)
        }
        if html.contains("Your IP address has been temporarily banned") {
            return .rateLimited(retryAfterSeconds: 60)
        }
        if statusCode == 401 || html.contains("This page requires you to log on") {
            return .unauthorized
        }
        if html.contains("Gallery not found") || html.contains("This gallery has been removed or is unavailable") {
            return .notFound("This gallery has been removed or is unavailable.")
        }
        if html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .unauthorized
        }
        return nil
    }

    // MARK: - Catalog Page Parsing (Direct HTML Metadata Extraction — Zero gdata Needed)

    static func hasNoWatchedTags(html: String) -> Bool {
        html.range(
            of: #"(?is)<div\b[^>]*class="[^"]*\bsearchwarn\b[^"]*"[^>]*>\s*<p\b[^>]*>\s*You do not have any watched tags\b"#,
            options: .regularExpression
        ) != nil
    }

    public static func parseCatalog(
        html: String,
        currentToplistPage: Int? = nil,
        isPopular: Bool = false,
        isWatched: Bool = false,
        isToplist: Bool = false
    ) -> EHCatalogParseResult {
        var refs: [EHGalleryRef] = []
        var galleries: [GallerySummary] = []
        var seen: Set<Int64> = []

        // Split HTML into per-gallery blocks:
        // - Thumbnail mode uses `<div class="gl1t">` cards inside `<div class="itg gld">`
        // - Extended (`glte`), Compact (`gltc`), Minimal (`gltm`), Toplist, and Favorites use `<tr>...</tr>` rows
        let blocks: [String]
        if html.contains("class=\"gl1t\"") {
            blocks = splitBlocks(html: html, separator: "<div class=\"gl1t\"")
        } else {
            blocks = extractTableRows(html: html)
        }

        let rankStartOffset = (currentToplistPage ?? 0) * 50
        let linkRegex = try? NSRegularExpression(pattern: #"https://(?:e-hentai|exhentai)\.org/g/(\d+)/([0-9a-fA-F]+)/"#)

        for block in blocks {
            guard let linkRegex,
                  let match = linkRegex.firstMatch(in: block, range: NSRange(block.startIndex..., in: block)),
                  let gidRange = Range(match.range(at: 1), in: block),
                  let tokenRange = Range(match.range(at: 2), in: block),
                  let gid = Int64(block[gidRange]) else { continue }
            guard seen.insert(gid).inserted else { continue }

            let token = String(block[tokenRange])
            let ref = EHGalleryRef(gid: gid, token: token)
            refs.append(ref)

            let effectiveIsToplist = isToplist || currentToplistPage != nil
            let fallbackRank = effectiveIsToplist ? (rankStartOffset + refs.count) : nil
            if let summary = parseGalleryBlock(
                block: block,
                ref: ref,
                fallbackRank: fallbackRank,
                isPopular: isPopular,
                isWatched: isWatched,
                isToplist: effectiveIsToplist
            ) {
                galleries.append(summary)
            }
        }

        // Fallback link scan if a custom HTML snippet didn't wrap links in <tr> or .gl1t
        if refs.isEmpty, let linkRegex {
            let range = NSRange(html.startIndex..., in: html)
            for match in linkRegex.matches(in: html, range: range) {
                guard let gidRange = Range(match.range(at: 1), in: html),
                      let tokenRange = Range(match.range(at: 2), in: html),
                      let gid = Int64(html[gidRange]) else { continue }
                if seen.insert(gid).inserted {
                    refs.append(EHGalleryRef(gid: gid, token: String(html[tokenRange])))
                }
            }
        }

        // Next cursor from id="dnext" OR id="unext" (normal/search/favorites/image-search) OR numeric p=<n> table (toplist.php)
        var nextCursor: String?
        var nextPageURL: URL?
        if let dnextRegex = try? NSRegularExpression(pattern: #"id="(?:dnext|unext)"[^>]*href="([^"]+)""#),
           let match = dnextRegex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
           let hrefRange = Range(match.range(at: 1), in: html) {
            let decodedHref = decodeHTMLEntities(String(html[hrefRange]))
            if let parsedURL = URL(string: decodedHref), parsedURL.scheme?.lowercased() == "https" {
                nextPageURL = parsedURL
            }
            if let comps = URLComponents(string: decodedHref),
               let nextVal = comps.queryItems?.first(where: { $0.name == "next" })?.value {
                nextCursor = nextVal
            } else if let comps = URLComponents(string: decodedHref),
                      let pageVal = comps.queryItems?.first(where: { $0.name == "p" })?.value {
                nextCursor = "p:\(pageVal)"
            }
        } else if let currentPage = currentToplistPage {
            let targetNextPage = currentPage + 1
            let pttPattern = #"toplist\.php\?[^"]*?(?:&amp;|&)p=\#(targetNextPage)(?:["'&])"#
            if let regex = try? NSRegularExpression(pattern: pttPattern),
               regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)) != nil {
                nextCursor = "p:\(targetNextPage)"
            }
        }

        // Estimate total results if shown ("Found X results", "Found about X results", "Found 1 result", "Showing 1 - 25 of X")
        var totalEstimate: Int?
        if let countRegex = try? NSRegularExpression(pattern: #"Found\s+(?:about\s+)?([\d,]+)\+?\s+results?"#, options: [.caseInsensitive]),
           let match = countRegex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
           let numRange = Range(match.range(at: 1), in: html) {
            let digits = html[numRange].replacingOccurrences(of: ",", with: "")
            totalEstimate = Int(digits)
        } else if let showingRegex = try? NSRegularExpression(pattern: #"Showing\s+[\d,]+\s*-\s*[\d,]+\s+of\s+([\d,]+)"#, options: [.caseInsensitive]),
                  let match = showingRegex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
                  let numRange = Range(match.range(at: 1), in: html) {
            let digits = html[numRange].replacingOccurrences(of: ",", with: "")
            totalEstimate = Int(digits)
        }

        return EHCatalogParseResult(
            refs: refs,
            galleries: galleries,
            nextCursor: nextCursor,
            nextPageURL: nextPageURL,
            totalCountEstimate: totalEstimate
        )
    }

    private static func extractTableRows(html: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"(?s)<tr[^>]*>.*?</tr>"#) else { return [] }
        let matches = regex.matches(in: html, range: NSRange(html.startIndex..., in: html))
        return matches.compactMap { match in
            guard let range = Range(match.range(at: 0), in: html) else { return nil }
            let row = String(html[range])
            return row.contains("/g/") ? row : nil
        }
    }

    private static func splitBlocks(html: String, separator: String) -> [String] {
        let parts = html.components(separatedBy: separator)
        guard parts.count > 1 else { return [] }
        return parts.dropFirst().map { separator + $0 }
    }

    private static func parseGalleryBlock(
        block: String,
        ref: EHGalleryRef,
        fallbackRank: Int?,
        isPopular: Bool,
        isWatched: Bool,
        isToplist: Bool
    ) -> GallerySummary? {
        // 1. Title (<div class="glink">...</div> or <span class="glink">...</span> or fallback inside gallery <a>)
        var title = firstCapture(in: block, pattern: #"(?s)<(?:div|span)[^>]*class="[^"]*\bglink\b[^"]*"[^>]*>(.*?)</(?:div|span)>"#)
            .map(stripHTMLTags)
        if title == nil || title?.isEmpty == true {
            title = firstCapture(in: block, pattern: #"(?s)href="https://(?:e-hentai|exhentai)\.org/g/\d+/[0-9a-fA-F]+/"[^>]*>([^<]+)</a>"#)
                .map { decodeHTMLEntities($0).trimmingCharacters(in: .whitespacesAndNewlines) }
        }
        guard let cleanTitle = title, !cleanTitle.isEmpty else { return nil }

        // 2. Cover URL (prefer data-src for lazy-loaded rows, then src; ignore UI icons like td.png/t.png)
        var coverURL: URL?
        var coverAspectRatio: Double = 0.71
        if let imgRegex = try? NSRegularExpression(pattern: #"<img\b[^>]+>"#) {
            for match in imgRegex.matches(in: block, range: NSRange(block.startIndex..., in: block)) {
                guard let imgRange = Range(match.range(at: 0), in: block) else { continue }
                let imgTag = String(block[imgRange])
                let candidateRaw = firstCapture(in: imgTag, pattern: #"data-src="(https://[^"]+)""#)
                    ?? firstCapture(in: imgTag, pattern: #"(?<![a-zA-Z0-9_-])src="(https://[^"]+)""#)
                guard let rawURL = candidateRaw.map(decodeHTMLEntities) else { continue }
                if rawURL.contains("/g/t.png") || rawURL.contains("/g/td.png")
                    || rawURL.contains("blank.gif") || rawURL.contains("509.gif") {
                    continue
                }
                if let parsed = URL(string: rawURL), parsed.scheme?.lowercased() == "https" {
                    coverURL = parsed
                    if let hStr = firstCapture(in: imgTag, pattern: #"height\s*:\s*(\d+)px"#),
                       let wStr = firstCapture(in: imgTag, pattern: #"width\s*:\s*(\d+)px"#),
                       let h = Double(hStr), let w = Double(wStr), h > 0 {
                        coverAspectRatio = min(max(w / h, 0.55), 1.45)
                    }
                    break
                }
            }
        }

        // Require coverURL for a block to be considered fully hydrated without gdata fallback
        guard let validCoverURL = coverURL else { return nil }

        // 3. Category (<div class="cn ct..."> or <div class="cs ct...">; note Western uses hex `cta`)
        let category = parseBlockCategory(from: block)

        // 4. Rank (for Toplist rows: <p>#1</p>)
        var rankPosition: Int? = isToplist ? fallbackRank : nil
        if isToplist, let rankStr = firstCapture(in: block, pattern: #"<p>#(\d+)</p>"#), let parsedRank = Int(rankStr) {
            rankPosition = parsedRank
        }

        // 5. Posted Date (2026-12-01 23:24 UTC)
        var publishedAt = Date()
        if let dateStr = firstCapture(in: block, pattern: #"id="posted(?:pop)?_\d+"[^>]*>(\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2})<"#)
            ?? firstCapture(in: block, pattern: #">(\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2})<"#) {
            let df = DateFormatter()
            df.locale = Locale(identifier: "en_US_POSIX")
            df.timeZone = TimeZone(secondsFromGMT: 0)
            df.dateFormat = "yyyy-MM-dd HH:mm"
            if let parsedDate = df.date(from: dateStr) {
                publishedAt = parsedDate
            }
        }

        // 6. Rating from E-Hentai star sprite background-position
        var rating = 0.0
        if let irRegex = try? NSRegularExpression(pattern: #"class="ir"[^>]*style="[^"]*background-position:\s*(-?\d+)px\s+(-?\d+)px"#),
           let irMatch = irRegex.firstMatch(in: block, range: NSRange(block.startIndex..., in: block)),
           let xRange = Range(irMatch.range(at: 1), in: block),
           let yRange = Range(irMatch.range(at: 2), in: block),
           let x = Double(block[xRange]), let y = Double(block[yRange]) {
            let halfPenalty = y < -10 ? 0.5 : 0.0
            rating = min(max(5.0 + (x / 16.0) - halfPenalty, 0.0), 5.0)
        }

        // 7. Page count ("20 pages" or "1 page")
        let pageCount = firstCapture(in: block, pattern: #">(\d+)\s+pages?<"#)
            .flatMap { Int($0) }
            .map { max(1, $0) } ?? 1

        // 8. Uploader
        let uploader = firstCapture(in: block, pattern: #"href="https://(?:e-hentai|exhentai)\.org/uploader/[^"]*"[^>]*>([^<]+)</a>"#)
            .map { decodeHTMLEntities($0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? "unknown"

        // 9. Tags (<div class="gt" title="namespace:name">)
        var tags: [ComicTag] = []
        var seenTags: Set<String> = []
        if let tagRegex = try? NSRegularExpression(pattern: #"class="gt[lw]?"[^>]*title="([^"]+)""#) {
            for tMatch in tagRegex.matches(in: block, range: NSRange(block.startIndex..., in: block)) {
                guard let tRange = Range(tMatch.range(at: 1), in: block) else { continue }
                let rawTag = decodeHTMLEntities(String(block[tRange])).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !rawTag.isEmpty, seenTags.insert(rawTag).inserted else { continue }
                let parts = rawTag.split(separator: ":", maxSplits: 1).map(String.init)
                if parts.count == 2 {
                    tags.append(ComicTag(namespace: parts[0], name: parts[1]))
                } else {
                    tags.append(ComicTag(namespace: "misc", name: rawTag))
                }
            }
        }

        let language = tags
            .first(where: { $0.namespace == "language" && $0.name != "translated" && $0.name != "rewrite" })?
            .name.capitalized ?? "Japanese"

        return GallerySummary(
            id: ref.idString,
            token: ref.token,
            title: cleanTitle,
            subtitle: "",
            category: category,
            uploader: uploader,
            publishedAt: publishedAt,
            pageCount: pageCount,
            fileSizeBytes: 0,
            language: language,
            rating: rating,
            ratingCount: 0,
            coverAspectRatio: coverAspectRatio,
            coverPalette: palette(for: category),
            coverStyle: "live_thumbnail",
            coverURL: validCoverURL,
            isPopular: isPopular,
            rankPosition: rankPosition,
            isWatched: isWatched,
            initialFavoriteCategory: nil,
            tags: tags,
            comments: []
        )
    }

    private static func firstCapture(in text: String, pattern: String, group: Int = 1) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > group,
              let range = Range(match.range(at: group), in: text) else {
            return nil
        }
        return String(text[range])
    }

    // MARK: - Cloud Favorites Page Parsing (favorites.php)

    public static func parseFavoritesPage(html: String) -> EHFavoritesParseResult {
        let catalog = parseCatalog(html: html)
        let colorTokens = ["gray", "red", "orange", "yellow", "green", "teal", "blue", "indigo", "purple", "pink"]

        // Match standard E-Hentai favorites.php category blocks:
        // <div class="fp" ...><div>COUNT</div><div class="i" ...></div><div>NAME</div></div>
        var parsedCategories: [FavoriteCategory] = []
        var countsBySlot: [Int: Int] = [:]

        let fpPattern = #"(?s)<div class="fp"[^>]*favcat=(\d)[^>]*>.*?<div>(\d+)</div>.*?<div>([^<]+)</div>\s*</div>"#
        if let regex = try? NSRegularExpression(pattern: fpPattern) {
            let matches = regex.matches(in: html, range: NSRange(html.startIndex..., in: html))
            for match in matches {
                guard let slotRange = Range(match.range(at: 1), in: html),
                      let countRange = Range(match.range(at: 2), in: html),
                      let nameRange = Range(match.range(at: 3), in: html),
                      let slot = Int(html[slotRange]), (0...9).contains(slot),
                      let count = Int(html[countRange]) else { continue }
                let cleanName = decodeHTMLEntities(String(html[nameRange])).trimmingCharacters(in: .whitespacesAndNewlines)
                countsBySlot[slot] = count
                parsedCategories.append(
                    FavoriteCategory(
                        index: slot,
                        name: cleanName.isEmpty ? "Favorites \(slot)" : cleanName,
                        colorToken: colorTokens[slot % colorTokens.count]
                    )
                )
            }
        }

        // Fallback: if server omits favcat= in onclick, parse the first 10 .fp divs in order
        if parsedCategories.isEmpty {
            let orderedPattern = #"(?s)<div class="fp"[^>]*>.*?<div>(\d+)</div>.*?<div>([^<]+)</div>\s*</div>"#
            if let regex = try? NSRegularExpression(pattern: orderedPattern) {
                let matches = regex.matches(in: html, range: NSRange(html.startIndex..., in: html))
                for (slot, match) in matches.prefix(10).enumerated() {
                    guard let countRange = Range(match.range(at: 1), in: html),
                          let nameRange = Range(match.range(at: 2), in: html),
                          let count = Int(html[countRange]) else { continue }
                    let cleanName = decodeHTMLEntities(String(html[nameRange])).trimmingCharacters(in: .whitespacesAndNewlines)
                    countsBySlot[slot] = count
                    parsedCategories.append(
                        FavoriteCategory(
                            index: slot,
                            name: cleanName.isEmpty ? "Favorites \(slot)" : cleanName,
                            colorToken: colorTokens[slot % colorTokens.count]
                        )
                    )
                }
            }
        }

        if parsedCategories.count < 10 {
            let existingBySlot = Dictionary(uniqueKeysWithValues: parsedCategories.map { ($0.index, $0) })
            parsedCategories = (0..<10).map { slot in
                existingBySlot[slot] ?? FavoriteCategory(index: slot, name: "Favorites \(slot)", colorToken: colorTokens[slot])
            }
        } else {
            parsedCategories.sort { $0.index < $1.index }
        }

        return EHFavoritesParseResult(catalog: catalog, categories: parsedCategories, countsBySlot: countsBySlot)
    }

    // MARK: - Detail Page Parsing (/g/<gid>/<token>/)

    public static func parseDetailPage(html: String, galleryID: String) -> EHDetailHTMLParseResult {
        if html.contains("Content Warning") && html.contains("Never Warn Me Again") {
            return EHDetailHTMLParseResult(pageLinks: [:], pagesPerPreviewBatch: 20, comments: [], hasContentWarning: true)
        }

        var pageLinks: [Int: URL] = [:]
        let escapedGID = NSRegularExpression.escapedPattern(for: galleryID)
        let sPattern = #"https://(?:e-hentai|exhentai)\.org/s/([0-9a-fA-F]+)/"# + escapedGID + #"-(\d+)"#
        if let regex = try? NSRegularExpression(pattern: sPattern) {
            let range = NSRange(html.startIndex..., in: html)
            for match in regex.matches(in: html, range: range) {
                guard let fullRange = Range(match.range(at: 0), in: html),
                      let pageNumRange = Range(match.range(at: 2), in: html),
                      let pageOneBased = Int(html[pageNumRange]),
                      pageOneBased >= 1,
                      let url = URL(string: String(html[fullRange])) else { continue }
                pageLinks[pageOneBased - 1] = url
            }
        }

        // Extract archiver.php popup URL if present
        var archiverURL: URL?
        if let archRegex = try? NSRegularExpression(pattern: #"https://(?:e-hentai|exhentai)\.org/archiver\.php\?[^'"\s)]+"#),
           let match = archRegex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
           let urlRange = Range(match.range(at: 0), in: html) {
            let decoded = decodeHTMLEntities(String(html[urlRange]))
            archiverURL = URL(string: decoded)
        }

        // Parse ALL visible comments structurally by splitting on `<div class="c1">` so nested tags in bodies never truncate
        var comments: [GalleryComment] = []
        let c1Blocks = splitBlocks(html: html, separator: "<div class=\"c1\"")
        for (idx, block) in c1Blocks.enumerated() {
            guard let idRegex = try? NSRegularExpression(pattern: #"<div[^>]*class="c6"[^>]*id="comment_(\d+)"[^>]*>"#),
                  let idMatch = idRegex.firstMatch(in: block, range: NSRange(block.startIndex..., in: block)),
                  let idRange = Range(idMatch.range(at: 1), in: block),
                  let openEnd = Range(idMatch.range(at: 0), in: block)?.upperBound else { continue }
            let headerHTML = String(block[..<openEnd])
            let commentID = String(block[idRange])

            // Extract body up to the comment footer (.c7 / .c8) or closing container before next comment
            let tail = String(block[openEnd...])
            let bodyEnd: String.Index
            if let footerRange = tail.range(of: #"<div\s+class="c[78]""#, options: .regularExpression) {
                bodyEnd = footerRange.lowerBound
            } else if let lastClose = tail.range(of: "</div>", options: .backwards) {
                bodyEnd = lastClose.lowerBound
            } else {
                bodyEnd = tail.endIndex
            }
            let plainBody = stripHTMLTags(String(tail[..<bodyEnd]))
            guard !plainBody.isEmpty else { continue }

            var author = "Reader #\(idx + 1)"
            if let authorMatch = firstCapture(in: headerHTML, pattern: #"by(?::|\s|&nbsp;)*<a[^>]*>([^<]+)</a>"#) {
                let clean = decodeHTMLEntities(authorMatch).trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty { author = clean }
            }

            var score = 0
            if let scoreStr = firstCapture(in: headerHTML, pattern: #"id="comment_score_\#(commentID)"[^>]*>([^<]+)<"#) {
                score = Int(scoreStr.replacingOccurrences(of: "+", with: "").trimmingCharacters(in: .whitespaces)) ?? 0
            }

            var postedAt = Date()
            if let dateStr = firstCapture(in: headerHTML, pattern: #"Posted on\s+(\d{1,2}\s+[A-Za-z]+\s+\d{4},\s+\d{2}:\d{2})"#) {
                let df = DateFormatter()
                df.locale = Locale(identifier: "en_US_POSIX")
                df.timeZone = TimeZone(secondsFromGMT: 0)
                df.dateFormat = "dd MMMM yyyy, HH:mm"
                if let parsedDate = df.date(from: dateStr) {
                    postedAt = parsedDate
                }
            }

            let isEditable = headerHTML.contains("edit_comment(\(commentID))")
                || headerHTML.localizedCaseInsensitiveContains(">Edit</a>")

            // Check vote indicator strictly on each specific vote anchor tag
            var voteState = 0
            if let upTag = firstCapture(in: headerHTML, pattern: #"(<a[^>]*id="comment_vote_up_\#(commentID)"[^>]*>)"#),
               upTag.localizedCaseInsensitiveContains("color:blue") {
                voteState = 1
            } else if let downTag = firstCapture(in: headerHTML, pattern: #"(<a[^>]*id="comment_vote_down_\#(commentID)"[^>]*>)"#),
                      downTag.localizedCaseInsensitiveContains("color:blue") {
                voteState = -1
            }

            comments.append(
                GalleryComment(
                    id: commentID,
                    author: author,
                    postedAt: postedAt,
                    score: score,
                    body: plainBody,
                    isEditable: isEditable,
                    voteState: voteState
                )
            )
        }

        // Fallback if comment layout omits .c1 wrapper
        if comments.isEmpty {
            let commentPattern = #"(?s)id="comment_(\d+)"[^>]*>(.*?)</div>"#
            if let regex = try? NSRegularExpression(pattern: commentPattern) {
                let range = NSRange(html.startIndex..., in: html)
                for (idx, match) in regex.matches(in: html, range: range).enumerated() {
                    guard let idRange = Range(match.range(at: 1), in: html),
                          let bodyRange = Range(match.range(at: 2), in: html) else { continue }
                    let commentID = String(html[idRange])
                    let plainBody = stripHTMLTags(String(html[bodyRange]))
                    guard !plainBody.isEmpty else { continue }
                    var score = 0
                    if let scoreRegex = try? NSRegularExpression(pattern: #"id="comment_score_\#(commentID)"[^>]*>([^<]+)<"#),
                       let scoreMatch = scoreRegex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
                       let sRange = Range(scoreMatch.range(at: 1), in: html) {
                        score = Int(html[sRange].replacingOccurrences(of: "+", with: "").trimmingCharacters(in: .whitespaces)) ?? 0
                    }
                    comments.append(GalleryComment(id: commentID, author: "Reader #\(idx + 1)", postedAt: Date(), score: score, body: plainBody))
                }
            }
        }

        let batchSize = max(pageLinks.count, 20)

        // Parse real preview thumbnails from #gdt (supports BOTH CSS sprite sheets & direct standalone WebP/JPG thumbs)
        var previewThumbnails: [Int: GalleryPreviewThumbnail] = [:]
        let thumbBlockPattern = #"(?s)<a\s+href="https://(?:e-hentai|exhentai)\.org/s/[0-9a-fA-F]+/\#(escapedGID)-(\d+)"[^>]*>(.*?)</a>"#
        if let thumbRegex = try? NSRegularExpression(pattern: thumbBlockPattern) {
            for match in thumbRegex.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
                guard let pageNumRange = Range(match.range(at: 1), in: html),
                      let innerRange = Range(match.range(at: 2), in: html),
                      let pageOneBased = Int(html[pageNumRange]),
                      pageOneBased >= 1 else { continue }
                let pageIdx = pageOneBased - 1
                let innerHTML = String(html[innerRange])

                // Case A: CSS background sprite or standalone div (`background:transparent url(https://...) -100px 0 no-repeat; width:100px; height:145px`)
                if let bgURLRaw = firstCapture(in: innerHTML, pattern: #"url\((?:['"]?)(https://[^)'"]+)(?:['"]?)\)"#),
                   let bgURL = URL(string: decodeHTMLEntities(bgURLRaw)),
                   bgURL.scheme?.lowercased() == "https" {
                    let w = firstCapture(in: innerHTML, pattern: #"width\s*:\s*(\d+)px"#).flatMap(Int.init) ?? 100
                    let h = firstCapture(in: innerHTML, pattern: #"height\s*:\s*(\d+)px"#).flatMap(Int.init) ?? 145
                    var offsetX = 0
                    var offsetY = 0
                    if let posRegex = try? NSRegularExpression(pattern: #"url\([^)]+\)\s*(-?\d+)(?:px)?\s+(-?\d+)(?:px)?"#),
                       let posMatch = posRegex.firstMatch(in: innerHTML, range: NSRange(innerHTML.startIndex..., in: innerHTML)),
                       let xRange = Range(posMatch.range(at: 1), in: innerHTML),
                       let yRange = Range(posMatch.range(at: 2), in: innerHTML) {
                        offsetX = abs(Int(innerHTML[xRange]) ?? 0)
                        offsetY = abs(Int(innerHTML[yRange]) ?? 0)
                    }
                    // E-Hentai sprite sheets have width > single thumb or non-zero offset (or path `/m/` / `/t/` sprites)
                    let isSprite = offsetX != 0 || offsetY != 0 || bgURLRaw.contains("/m/")
                    previewThumbnails[pageIdx] = GalleryPreviewThumbnail(
                        pageIndex: pageIdx,
                        imageURL: bgURL,
                        isSprite: isSprite,
                        spriteOffsetX: offsetX,
                        spriteOffsetY: offsetY,
                        spriteWidth: w,
                        spriteHeight: h
                    )
                } else if let imgRaw = firstCapture(in: innerHTML, pattern: #"<img[^>]*src="(https://[^"]+)""#),
                          let imgURL = URL(string: decodeHTMLEntities(imgRaw)),
                          imgURL.scheme?.lowercased() == "https" {
                    previewThumbnails[pageIdx] = GalleryPreviewThumbnail(
                        pageIndex: pageIdx,
                        imageURL: imgURL,
                        isSprite: false
                    )
                }
            }
        }

        // Parse apiuid & apikey for official rating / comment vote / tag vote JSON APIs
        let apiUID = firstCapture(in: html, pattern: #"var\s+apiuid\s*=\s*(\d+)"#).flatMap { Int64($0) }
        let apiKey = firstCapture(in: html, pattern: #"var\s+apikey\s*=\s*"([^"]+)""#)

        // Parse cover URL from #gd1 for direct-URL opened galleries
        let coverURL = firstCapture(in: html, pattern: #"(?s)id="gd1"[^>]*>.*?url\((?:['"]?)(https://[^)'"]+)(?:['"]?)\)"#)
            .flatMap { URL(string: decodeHTMLEntities($0)) }

        // Parse Parent & Newer Versions (#gdd Parent: and #gnd)
        var versionLinks: [GalleryVersionLink] = []
        if let parentBlock = firstCapture(in: html, pattern: #"(?s)Parent:</td>\s*<td class="gdt2">(.*?)</td>"#),
           let parentRegex = try? NSRegularExpression(pattern: #"href="https://(?:e-hentai|exhentai)\.org/g/(\d+)/([0-9a-fA-F]+)/"[^>]*>([^<]+)</a>"#),
           let pMatch = parentRegex.firstMatch(in: parentBlock, range: NSRange(parentBlock.startIndex..., in: parentBlock)),
           let gidR = Range(pMatch.range(at: 1), in: parentBlock),
           let tokR = Range(pMatch.range(at: 2), in: parentBlock),
           let titleR = Range(pMatch.range(at: 3), in: parentBlock) {
            versionLinks.append(
                GalleryVersionLink(
                    galleryID: String(parentBlock[gidR]),
                    token: String(parentBlock[tokR]),
                    title: decodeHTMLEntities(String(parentBlock[titleR])),
                    addedDate: "",
                    isParent: true
                )
            )
        }
        if let gndBlock = firstCapture(in: html, pattern: #"(?s)<div id="gnd"[^>]*>(.*?)</div>"#),
           let newerRegex = try? NSRegularExpression(pattern: #"href="https://(?:e-hentai|exhentai)\.org/g/(\d+)/([0-9a-fA-F]+)/"[^>]*>([^<]+)</a>(?:,\s*added\s*([^<\n]+))?"#) {
            for nMatch in newerRegex.matches(in: gndBlock, range: NSRange(gndBlock.startIndex..., in: gndBlock)) {
                guard let gidR = Range(nMatch.range(at: 1), in: gndBlock),
                      let tokR = Range(nMatch.range(at: 2), in: gndBlock),
                      let titleR = Range(nMatch.range(at: 3), in: gndBlock) else { continue }
                let added = Range(nMatch.range(at: 4), in: gndBlock)
                    .map { decodeHTMLEntities(String(gndBlock[$0])).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
                versionLinks.append(
                    GalleryVersionLink(
                        galleryID: String(gndBlock[gidR]),
                        token: String(gndBlock[tokR]),
                        title: decodeHTMLEntities(String(gndBlock[titleR])),
                        addedDate: added,
                        isParent: false
                    )
                )
            }
        }

        // Parse rich detail metadata directly from /g/ HTML (zero gdata needed)
        let title = firstCapture(in: html, pattern: #"(?s)<h1 id="gn"[^>]*>(.*?)</h1>"#).map(stripHTMLTags)
        let japaneseTitle = firstCapture(in: html, pattern: #"(?s)<h1 id="gj"[^>]*>(.*?)</h1>"#).map(stripHTMLTags)
        let category = firstCapture(in: html, pattern: #"<div id="gdc"[^>]*>.*?<div[^>]*>([^<]+)</div>"#)
            .map { mapCategory(decodeHTMLEntities($0).trimmingCharacters(in: .whitespacesAndNewlines)) }
        let uploader = firstCapture(in: html, pattern: #"<div id="gdn"[^>]*>.*?<a[^>]*>([^<]+)</a>"#)
            .map { decodeHTMLEntities($0).trimmingCharacters(in: .whitespacesAndNewlines) }
        let pageCount = firstCapture(in: html, pattern: #"Length:</td>\s*<td class="gdt2">([\d,]+)\s+pages?"#)
            .flatMap { Int($0.replacingOccurrences(of: ",", with: "")) }
        var publishedAt: Date?
        if let postedStr = firstCapture(in: html, pattern: #"Posted:</td>\s*<td class="gdt2">(\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2})"#) {
            let df = DateFormatter()
            df.locale = Locale(identifier: "en_US_POSIX")
            df.timeZone = TimeZone(secondsFromGMT: 0)
            df.dateFormat = "yyyy-MM-dd HH:mm"
            publishedAt = df.date(from: postedStr)
        }
        let detailLanguage = firstCapture(in: html, pattern: #"Language:</td>\s*<td class="gdt2">\s*([A-Za-z]+)"#)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let rating = firstCapture(in: html, pattern: #"id="rating_label"[^>]*>Average:\s*([\d.]+)"#)
            .flatMap { Double($0) }
        let ratingCount = firstCapture(in: html, pattern: #"id="rating_count"[^>]*>([\d,]+)<"#)
            .flatMap { Int($0.replacingOccurrences(of: ",", with: "")) }

        var fileSizeBytes: Int64?
        if let sizeRegex = try? NSRegularExpression(pattern: #"File Size:</td>\s*<td class="gdt2">([\d.]+)\s*(B|KB|KiB|MB|MiB|GB|GiB)"#),
           let sMatch = sizeRegex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
           let numRange = Range(sMatch.range(at: 1), in: html),
           let unitRange = Range(sMatch.range(at: 2), in: html),
           let num = Double(html[numRange]) {
            let unit = String(html[unitRange]).uppercased()
            let mult: Double = switch unit {
            case "GB", "GIB": 1_073_741_824
            case "MB", "MIB": 1_048_576
            case "KB", "KIB": 1_024
            default: 1
            }
            fileSizeBytes = Int64((num * mult).rounded())
        }

        var detailTags: [ComicTag] = []
        var seenTagIDs: Set<String> = []
        if let tagRegex = try? NSRegularExpression(pattern: #"id="td_([^"]+)""#) {
            for tMatch in tagRegex.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
                guard let idRange = Range(tMatch.range(at: 1), in: html) else { continue }
                let raw = decodeHTMLEntities(String(html[idRange])).replacingOccurrences(of: "_", with: " ")
                let parts = raw.split(separator: ":", maxSplits: 1).map(String.init)
                let tag: ComicTag = parts.count == 2
                    ? ComicTag(namespace: parts[0], name: parts[1])
                    : ComicTag(namespace: "misc", name: raw)
                if seenTagIDs.insert(tag.id).inserted {
                    detailTags.append(tag)
                }
            }
        }

        let hasValidStructure = (title?.isEmpty == false)
            || !pageLinks.isEmpty
            || html.contains("id=\"gd1\"")
            || html.contains("id=\"gdd\"")
            || !comments.isEmpty

        return EHDetailHTMLParseResult(
            pageLinks: pageLinks,
            previewThumbnails: previewThumbnails,
            pagesPerPreviewBatch: batchSize,
            comments: comments,
            hasContentWarning: false,
            archiverURL: archiverURL,
            title: title?.isEmpty == true ? nil : title,
            japaneseTitle: japaneseTitle?.isEmpty == true ? nil : japaneseTitle,
            category: category,
            uploader: uploader?.isEmpty == true ? nil : uploader,
            pageCount: pageCount,
            fileSizeBytes: fileSizeBytes,
            rating: rating,
            ratingCount: ratingCount,
            tags: detailTags,
            versionLinks: versionLinks,
            apiUID: apiUID,
            apiKey: apiKey,
            coverURL: coverURL,
            publishedAt: publishedAt,
            language: detailLanguage,
            hasValidDetailStructure: hasValidStructure
        )
    }

    // MARK: - Archive Options Parsing (archiver.php — Read-Only Cost Inspection)

    public enum EHArchivePostResult: Sendable, Equatable {
        case ready(URL)
        case preparing(URL?)
        case rejected(String)
    }

    public static func parseArchiveInfo(html: String, galleryID: String, archiverURL: URL?) -> GalleryArchiveInfo {
        var options: [ArchiveOption] = []
        var seenResolutions: Set<ArchiveResolution> = []

        // Parse each resolution form/container independently so Original & Resample never cross-match
        let resolutions: [ArchiveResolution] = [.original, .resample]
        for res in resolutions {
            let inputPattern = #"name="dltype"\s+value="\#(res.rawValue)""#
            guard let inputRegex = try? NSRegularExpression(pattern: inputPattern, options: [.caseInsensitive]),
                  let inputMatch = inputRegex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
                  let inputRange = Range(inputMatch.range(at: 0), in: html) else {
                continue
            }

            // Look inside a bounded local window around the resolution's dltype input (preceding ~600 chars to following ~400 chars)
            let windowStart = html.index(inputRange.lowerBound, offsetBy: -600, limitedBy: html.startIndex) ?? html.startIndex
            let windowEnd = html.index(inputRange.upperBound, offsetBy: 400, limitedBy: html.endIndex) ?? html.endIndex
            let segment = String(html[windowStart..<windowEnd])

            // Trim segment to the nearest enclosing section for this resolution (avoiding bleed from the other dltype)
            let otherRes = res == .original ? "res" : "org"
            var scoped = segment
            if let otherRange = scoped.range(of: "value=\"\(otherRes)\"") {
                if otherRange.lowerBound < scoped.range(of: "value=\"\(res.rawValue)\"")?.lowerBound ?? scoped.endIndex {
                    scoped = String(scoped[otherRange.upperBound...])
                } else {
                    scoped = String(scoped[..<otherRange.lowerBound])
                }
            }

            let cost = firstCapture(in: scoped, pattern: #"<strong>(Free!|[\d,]+\s*(?:GP|Credits))</strong>"#)
                ?? firstCapture(in: scoped, pattern: #"(Free!|[\d,]+\s*(?:GP|Credits))"#)
            let size = firstCapture(in: scoped, pattern: #"<strong>([\d.]+\s*(?:KiB|MiB|GiB|KB|MB|GB|B))</strong>"#)
                ?? firstCapture(in: scoped, pattern: #"([\d.]+\s*(?:KiB|MiB|GiB|KB|MB|GB|B))"#)

            if let cost, let size, seenResolutions.insert(res).inserted {
                let cleanCost = cost.trimmingCharacters(in: .whitespacesAndNewlines)
                let cleanSize = size.trimmingCharacters(in: .whitespacesAndNewlines)
                let title = res == .original ? "Original Archive" : "Resample Archive"
                options.append(
                    ArchiveOption(
                        resolution: res,
                        title: title,
                        costDescription: cleanCost,
                        fileSizeDescription: cleanSize,
                        isFree: cleanCost.localizedCaseInsensitiveContains("free")
                    )
                )
            }
        }

        // Preserve document order (or stable Original -> Resample if fixture had Resample first)
        if options.count == 2 {
            let resPos = html.range(of: #"value="res""#)?.lowerBound
            let orgPos = html.range(of: #"value="org""#)?.lowerBound
            if let r = resPos, let o = orgPos, r < o {
                options.sort { $0.resolution == .resample && $1.resolution == .original }
            }
        }

        var currentGP: String?
        var currentCredits: String?
        if let fundsRegex = try? NSRegularExpression(pattern: #"([\d,]+)\s+GP\b[^<]*?([\d,]+)\s+Credits"#),
           let match = fundsRegex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
           let gpRange = Range(match.range(at: 1), in: html),
           let crRange = Range(match.range(at: 2), in: html) {
            currentGP = "\(html[gpRange]) GP"
            currentCredits = "\(html[crRange]) Credits"
        }

        return GalleryArchiveInfo(
            galleryID: galleryID,
            archiverURL: archiverURL,
            options: options,
            currentGP: currentGP,
            currentCredits: currentCredits
        )
    }

    public static func parseArchivePostResponse(html: String, baseURL: URL? = nil) -> EHArchivePostResult {
        if html.localizedCaseInsensitiveContains("You do not have enough funds")
            || html.localizedCaseInsensitiveContains("Insufficient funds") {
            return .rejected("You do not have enough GP/Credits to download this archive.")
        }
        if html.localizedCaseInsensitiveContains("You must have a H@H client") {
            return .rejected("A H@H client is required for that archive option.")
        }
        if html.localizedCaseInsensitiveContains("invalid") && html.localizedCaseInsensitiveContains("archive") {
            return .rejected("Archive request was rejected by the server.")
        }

        // 1. Primary reference pattern: <p id="continue"><a href="..."> (matches EhViewer & JHenTai)
        if let href = firstCapture(in: html, pattern: #"(?is)id="continue"[^>]*>.*?href="([^"]+)""#)
            ?? firstCapture(in: html, pattern: #"(?is)href="(https://[^"]+/archive/[^"]+)""#) {
            let decoded = decodeHTMLEntities(href).trimmingCharacters(in: .whitespacesAndNewlines)
            if let resolved = resolveArchiveContinuationURL(decoded, baseURL: baseURL) {
                return .ready(resolved)
            }
        }

        if html.localizedCaseInsensitiveContains("preparing") || html.localizedCaseInsensitiveContains("please wait") {
            return .preparing(nil)
        }
        return .rejected("Archive link was not returned by the server.")
    }

    private static func resolveArchiveContinuationURL(_ raw: String, baseURL: URL?) -> URL? {
        guard let url = URL(string: raw, relativeTo: baseURL)?.absoluteURL,
              url.scheme?.lowercased() == "https" else {
            return nil
        }
        guard var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url
        }
        var items = comps.queryItems ?? []
        if !items.contains(where: { $0.name == "start" }) {
            items.append(URLQueryItem(name: "start", value: "1"))
            comps.queryItems = items
        }
        return comps.url ?? url
    }

    public static func parseArchiveDownloadRedirectURL(html: String, baseURL: URL? = nil) -> URL? {
        if case .ready(let url) = parseArchivePostResponse(html: html, baseURL: baseURL) {
            return url
        }
        return nil
    }

    // MARK: - Image Viewing Limits & Funds Parsing (home.php — Read-Only)

    public static func parseImageLimits(html: String) -> ImageLimitsInfo? {
        let quotaBox = firstCapture(in: html, pattern: #"(?is)<div\b[^>]*class=["'][^"']*\bhomebox\b[^"']*["'][^>]*>(.*?)</div>"#)
        let quotaHTML = quotaBox ?? html
        let quotaText = stripHTMLTags(quotaHTML.replacingOccurrences(
            of: #"(?i)</(?:p|h[1-6])>"#,
            with: " ",
            options: .regularExpression
        ))
        let quotaAction = firstCapture(
            in: quotaHTML,
            pattern: #"(?i)<input\b[^>]*\bvalue\s*=\s*["']((?:Reset|Unlock) Quota)["']"#
        )?.lowercased()
        // The account quota box displays usage, limit and reset cost as three bold numbers.
        let accountValues = quotaBox != nil && quotaAction == "reset quota" ? accountQuotaValues(in: quotaHTML) : []
        let patterns = [
            #"(?i)\b([\d,]+)\s+towards\s+a\s+limit\s+of\s+([\d,]+)"#,
            #"(?is)\bImage Limits\b[^0-9]*?([\d,]+)\s*/\s*([\d,]+)"#
        ]
        var parsedUsed: Int?
        var parsedLimit: Int?
        for pattern in patterns {
            if let used = firstCapture(in: quotaText, pattern: pattern).flatMap(parseQuotaNumber),
               let limit = firstCapture(in: quotaText, pattern: pattern, group: 2).flatMap(parseQuotaNumber) {
                parsedUsed = used
                parsedLimit = limit
                break
            }
        }
        if parsedLimit == nil, accountValues.count == 3 {
            parsedUsed = accountValues[0]
            parsedLimit = accountValues[1]
        }

        let ipStatus: ImageLimitsInfo.IPStatus?
        let resetCost: Int?
        if parsedLimit != nil {
            ipStatus = nil
            resetCost = firstCapture(in: quotaText, pattern: #"(?i)\bReset\s+Cost:\s*([\d,]+)\s*GP\b"#)
                .flatMap(parseQuotaNumber)
                ?? firstCapture(in: quotaText, pattern: #"(?i)\b([\d,]+)\s*GP\s+to\s+reset\b"#)
                .flatMap(parseQuotaNumber)
                ?? (accountValues.count == 3 ? accountValues[2] : nil)
        } else {
            let reducedResolution = quotaText.localizedCaseInsensitiveContains("your IP is currently restricted to lower-resolution images")
            guard quotaBox != nil, reducedResolution || quotaAction == "unlock quota" else { return nil }
            ipStatus = reducedResolution ? .reducedResolution : .normal
            resetCost = nil
        }

        // Parse funds strictly from Credits/GP funds block (avoid confusing Reset Cost GP with user's GP balance)
        var currentGP: String?
        var currentCredits: String?
        if let fundsRegex = try? NSRegularExpression(pattern: #"([\d,]+)\s*Credits\s*.*?([\d,]+)\s*GP"#, options: [.caseInsensitive, .dotMatchesLineSeparators]),
           let match = fundsRegex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
           let crRange = Range(match.range(at: 1), in: html),
           let gpRange = Range(match.range(at: 2), in: html) {
            currentCredits = "\(html[crRange]) Credits"
            currentGP = "\(html[gpRange]) GP"
        } else if let fundsRegex = try? NSRegularExpression(pattern: #"Current Funds[^<]*?([\d,]+)\s*GP[^<]*?([\d,]+)\s*Credits"#, options: [.caseInsensitive]),
                  let match = fundsRegex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
                  let gpRange = Range(match.range(at: 1), in: html),
                  let crRange = Range(match.range(at: 2), in: html) {
            currentGP = "\(html[gpRange]) GP"
            currentCredits = "\(html[crRange]) Credits"
        } else {
            currentCredits = firstCapture(in: html, pattern: #"([\d,]+)\s*Credits"#).map { "\($0) Credits" }
            if let gpBalance = firstCapture(in: html, pattern: #"([\d,]+)\s*GP\s*\["#) {
                currentGP = "\(gpBalance) GP"
            }
        }

        return ImageLimitsInfo(
            currentUsage: parsedUsed,
            maxLimit: parsedLimit,
            resetCostGP: resetCost,
            ipStatus: ipStatus,
            currentGP: currentGP,
            currentCredits: currentCredits
        )
    }

    private static func parseQuotaNumber(_ text: String) -> Int? {
        Int(text.replacingOccurrences(of: ",", with: ""))
    }

    private static func accountQuotaValues(in html: String) -> [Int] {
        guard let regex = try? NSRegularExpression(pattern: #"(?i)<strong\b[^>]*>\s*([\d,]+)\s*</strong>"#) else {
            return []
        }
        return regex.matches(in: html, range: NSRange(html.startIndex..., in: html)).compactMap { match in
            Range(match.range(at: 1), in: html).flatMap { parseQuotaNumber(String(html[$0])) }
        }
    }

    /// Detects explicit server-side rejection banner (`<p class="br">...</p>`) in POST responses (comments, MyTags, limits).
    public static func extractServerRejectionMessage(from html: String) -> String? {
        if let br = firstCapture(in: html, pattern: #"(?is)<p[^>]*class="br"[^>]*>(.*?)</p>"#).map(stripHTMLTags),
           !br.isEmpty {
            return br
        }
        let knownErrors = [
            "Your comment is too short",
            "Please wait before posting",
            "You cannot post comments",
            "You do not have enough GP",
            "Insufficient GP",
            "is not a valid tag",
            "Cannot add tag"
        ]
        for needle in knownErrors {
            if html.localizedCaseInsensitiveContains(needle) {
                return needle
            }
        }
        return nil
    }

    // MARK: - Single Page Image URL + nl Reload Key + Original Image Parsing (/s/<ptoken>/<gid>-<page>)

    public static func parseImageSourceURL(html: String) throws -> URL {
        try parseSinglePageInfo(html: html).imageURL
    }

    public static func parseSinglePageInfo(html: String, pageURL: URL? = nil) throws -> EHSinglePageParseResult {
        if html.localizedCaseInsensitiveContains("exceeded your image viewing limits")
            || html.localizedCaseInsensitiveContains("temporarily reached the limit for how many images") {
            throw ComicServiceError.quotaExceeded
        }
        let pattern = #"id="img"[^>]*src="([^"]+)""#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
              let srcRange = Range(match.range(at: 1), in: html) else {
            throw ComicServiceError.notFound("Image element not found in page HTML")
        }
        let rawSrc = decodeHTMLEntities(String(html[srcRange]))
        if rawSrc.contains("/509.gif") || rawSrc.hasSuffix("509.gif")
            || rawSrc.contains("/509s.gif") || rawSrc.hasSuffix("509s.gif") {
            throw ComicServiceError.quotaExceeded
        }
        guard let url = URL(string: rawSrc), url.scheme?.lowercased() == "https" else {
            throw ComicServiceError.serviceBlocked(reason: "Non-HTTPS or invalid image URL rejected by transport policy.")
        }

        let reloadKey = firstCapture(in: html, pattern: #"return\s+nl\('([^']+)'\)"#)
        // Support both absolute and relative `fullimg.php` links resolved against the show page URL
        let rawOriginalHref = firstCapture(in: html, pattern: #"href="((?:https://(?:e-hentai|exhentai)\.org)?/?fullimg\.php[^"]+)""#)
        let originalURL: URL? = rawOriginalHref.flatMap { raw in
            let decoded = decodeHTMLEntities(raw)
            let resolved = URL(string: decoded, relativeTo: pageURL)?.absoluteURL
            guard let resolved, resolved.scheme?.lowercased() == "https" else { return nil }
            return resolved
        }

        return EHSinglePageParseResult(imageURL: url, reloadKey: reloadKey, originalImageURL: originalURL)
    }

    // MARK: - Torrents Parsing (gallerytorrents.php)

    public static func parseTorrents(html: String) -> [GalleryTorrent] {
        var results: [GalleryTorrent] = []
        guard let formRegex = try? NSRegularExpression(pattern: #"(?s)<form[^>]*method="post"[^>]*>.*?<table[^>]*>(.*?)</table>.*?</form>"#) else {
            return []
        }
        for (idx, match) in formRegex.matches(in: html, range: NSRange(html.startIndex..., in: html)).enumerated() {
            guard let tableRange = Range(match.range(at: 1), in: html) else { continue }
            let block = String(html[tableRange])

            // Prefer the actual torrent download anchor over unrelated links (e.g. uploader)
            let torrentURLStr = firstCapture(in: block, pattern: #"href="(https://[^"]+\.torrent)""#)
                ?? firstCapture(in: block, pattern: #"onclick="document\.location='(https://[^']+\.torrent)'""#)
            let torrentAnchorTitle = firstCapture(in: block, pattern: #"<a[^>]*href="https://[^"]+\.torrent"[^>]*>([^<]+)</a>"#)
                ?? firstCapture(in: block, pattern: #"<a[^>]*onclick="[^"]*\.torrent[^"]*"[^>]*>([^<]+)</a>"#)
                ?? firstCapture(in: block, pattern: #"<a[^>]*>([^<]+)</a>"#)
            guard let name = torrentAnchorTitle.map({ decodeHTMLEntities($0).trimmingCharacters(in: .whitespacesAndNewlines) }),
                  !name.isEmpty else { continue }

            let posted = firstCapture(in: block, pattern: #"Posted:(?:</span>)?\s*([^<]+)"#)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let size = firstCapture(in: block, pattern: #"Size:(?:</span>)?\s*([^<]+)"#)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "—"
            let seeds = firstCapture(in: block, pattern: #"Seeds:(?:</span>)?\s*([\d,]+)"#)
                .flatMap { Int($0.replacingOccurrences(of: ",", with: "")) } ?? 0
            let peers = firstCapture(in: block, pattern: #"Peers:(?:</span>)?\s*([\d,]+)"#)
                .flatMap { Int($0.replacingOccurrences(of: ",", with: "")) } ?? 0
            let downloads = firstCapture(in: block, pattern: #"Downloads:(?:</span>)?\s*([\d,]+)"#)
                .flatMap { Int($0.replacingOccurrences(of: ",", with: "")) } ?? 0
            let uploader = firstCapture(in: block, pattern: #"Uploader:(?:</span>)?\s*(?:<a[^>]*>)?([^<]+)"#)
                .map { decodeHTMLEntities($0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? "unknown"

            let torrentURL = torrentURLStr.flatMap { URL(string: decodeHTMLEntities($0)) }
            let hash = torrentURLStr.flatMap { firstCapture(in: $0, pattern: #"/([0-9a-fA-F]{40})\.torrent"#) }
            let magnet = hash.map { "magnet:?xt=urn:btih:\($0)" }

            results.append(
                GalleryTorrent(
                    id: hash ?? "torrent-\(idx)",
                    name: name,
                    sizeDescription: size,
                    seeds: seeds,
                    peers: peers,
                    downloads: downloads,
                    postedAt: posted,
                    uploader: uploader,
                    downloadURL: torrentURL,
                    magnetURI: magnet
                )
            )
        }
        return results
    }

    // MARK: - Gallery Stats Parsing (stats.php)

    public static func parseGalleryStats(html: String) -> GalleryStatsInfo {
        let rankAll = firstCapture(in: html, pattern: #"All-Time:.*?#(\d+)"#).map { "#\($0)" }
        let rankYear = firstCapture(in: html, pattern: #"Past Year:.*?#(\d+)"#).map { "#\($0)" }
        let rankMonth = firstCapture(in: html, pattern: #"Past Month:.*?#(\d+)"#).map { "#\($0)" }
        let rankDay = firstCapture(in: html, pattern: #"Yesterday:.*?#(\d+)"#).map { "#\($0)" }

        // Prefer labeled period visit totals when present; fall back to sequential `.stdv` cells for compact fixtures
        let labeledAll = firstCapture(in: html, pattern: #"(?is)All-Time\s*(?:Visits)?[^<]*</t[hd]>\s*<td[^>]*class="stdv"[^>]*>([^<]+)</td>"#)
        let labeledYear = firstCapture(in: html, pattern: #"(?is)(?:Past Year|Yearly Stats)[^<]*</(?:t[hd]|h\d|div)>\s*(?:<[^>]+>\s*)*<td[^>]*class="stdv"[^>]*>([^<]+)</td>"#)
        let labeledMonth = firstCapture(in: html, pattern: #"(?is)(?:Past Month|Monthly Stats)[^<]*</(?:t[hd]|h\d|div)>\s*(?:<[^>]+>\s*)*<td[^>]*class="stdv"[^>]*>([^<]+)</td>"#)
        let labeledDay = firstCapture(in: html, pattern: #"(?is)(?:Yesterday|Daily Stats)[^<]*</(?:t[hd]|h\d|div)>\s*(?:<[^>]+>\s*)*<td[^>]*class="stdv"[^>]*>([^<]+)</td>"#)

        let allNumbers: [String] = {
            guard let regex = try? NSRegularExpression(pattern: #"<td class="stdv">([^<]+)</td>"#) else { return [] }
            return regex.matches(in: html, range: NSRange(html.startIndex..., in: html)).compactMap { m in
                Range(m.range(at: 1), in: html).map { decodeHTMLEntities(String(html[$0])).trimmingCharacters(in: .whitespacesAndNewlines) }
            }
        }()

        let favCount = firstCapture(in: html, pattern: #"Favorited:\s*<strong>([^<]+)</strong>"#)

        return GalleryStatsInfo(
            visitsAllTime: labeledAll ?? (allNumbers.indices.contains(0) ? allNumbers[0] : "—"),
            visitsPastYear: labeledYear ?? (allNumbers.indices.contains(1) ? allNumbers[1] : "—"),
            visitsPastMonth: labeledMonth ?? (allNumbers.indices.contains(2) ? allNumbers[2] : "—"),
            visitsYesterday: labeledDay ?? (allNumbers.indices.contains(3) ? allNumbers[3] : "—"),
            rankAllTime: rankAll,
            rankPastYear: rankYear,
            rankPastMonth: rankMonth,
            rankYesterday: rankDay,
            favoritesCount: favCount
        )
    }

    // MARK: - My Tags Page Parsing (mytags)

    public static func parseMyTagsPage(html: String) -> MyTagsPageData {
        var tagSets: [MyTagSetSummary] = []
        var activeSet = 1
        if let selectBody = firstCapture(in: html, pattern: #"(?s)<select[^>]*onchange="[^"]*tagset[^"]*"[^>]*>(.*?)</select>"#),
           let optRegex = try? NSRegularExpression(pattern: #"<option\s+value="(\d+)"([^>]*)>([^<]+)</option>"#) {
            for match in optRegex.matches(in: selectBody, range: NSRange(selectBody.startIndex..., in: selectBody)) {
                guard let numR = Range(match.range(at: 1), in: selectBody),
                      let attrsR = Range(match.range(at: 2), in: selectBody),
                      let nameR = Range(match.range(at: 3), in: selectBody),
                      let num = Int(selectBody[numR]) else { continue }
                let attrs = String(selectBody[attrsR])
                let name = decodeHTMLEntities(String(selectBody[nameR])).trimmingCharacters(in: .whitespacesAndNewlines)
                if attrs.contains("selected") {
                    activeSet = num
                }
                tagSets.append(MyTagSetSummary(number: num, name: name))
            }
        }
        if tagSets.isEmpty {
            tagSets = [MyTagSetSummary(number: 1, name: "Default")]
        }

        var entries: [MyTagEntry] = []
        let rowBlocks = splitBlocks(html: html, separator: "<div id=\"usertag_")
        for block in rowBlocks {
            guard let idStr = firstCapture(in: block, pattern: #"^<div id="usertag_(\d+)""#),
                  let tagID = Int(idStr),
                  tagID > 0 else { continue } // Skip template row `usertag_0`
            guard let tagName = firstCapture(in: block, pattern: #"title="([^"]+)""#)
                .map({ decodeHTMLEntities($0).trimmingCharacters(in: .whitespacesAndNewlines) }),
                  !tagName.isEmpty else { continue }

            let watchInput = firstCapture(in: block, pattern: #"(<input[^>]*id="tagwatch_\#(tagID)"[^>]*>)"#) ?? ""
            let hideInput = firstCapture(in: block, pattern: #"(<input[^>]*id="taghide_\#(tagID)"[^>]*>)"#) ?? ""
            let isWatched = watchInput.localizedCaseInsensitiveContains("checked")
            let isHidden = hideInput.localizedCaseInsensitiveContains("checked")
            let weight = firstCapture(in: block, pattern: #"id="tagweight_\#(tagID)"[^>]*value="(-?\d+)""#).flatMap(Int.init)
                ?? firstCapture(in: block, pattern: #"value="(-?\d+)"[^>]*id="tagweight_\#(tagID)""#).flatMap(Int.init)
                ?? 10
            let color = firstCapture(in: block, pattern: #"id="tagcolor_\#(tagID)"[^>]*value="(#[0-9a-fA-F]{6})""#)
                ?? firstCapture(in: block, pattern: #"value="(#[0-9a-fA-F]{6})"[^>]*id="tagcolor_\#(tagID)""#)
            entries.append(
                MyTagEntry(
                    tagID: tagID,
                    tag: tagName,
                    isWatched: isWatched,
                    isHidden: isHidden,
                    weight: weight,
                    colorHex: color
                )
            )
        }

        return MyTagsPageData(activeTagSetNo: activeSet, tagSets: tagSets, entries: entries)
    }

    // MARK: - Gallery URL / GID-Token Parser (Strict Whole-Input Validation + Host Preservation)

    public static func parseGalleryURL(_ raw: String) -> EHGalleryRef? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let regex = try? NSRegularExpression(pattern: #"^(?:https://(e-hentai|exhentai)\.org)?/?g/(\d+)/([0-9a-fA-F]{6,16})/?(?:\?[^#\s]*)?(?:#\S*)?$"#, options: [.caseInsensitive]),
           let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
           let gidR = Range(match.range(at: 2), in: trimmed),
           let tokR = Range(match.range(at: 3), in: trimmed),
           let gid = Int64(trimmed[gidR]) {
            let parsedHost: String? = Range(match.range(at: 1), in: trimmed).map { "\(trimmed[$0].lowercased()).org" }
            return EHGalleryRef(gid: gid, token: String(trimmed[tokR]), host: parsedHost)
        }
        if let regex = try? NSRegularExpression(pattern: #"^(\d+)[/\s:_-]+([0-9a-fA-F]{6,16})$"#),
           let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
           let gidR = Range(match.range(at: 1), in: trimmed),
           let tokR = Range(match.range(at: 2), in: trimmed),
           let gid = Int64(trimmed[gidR]) {
            return EHGalleryRef(gid: gid, token: String(trimmed[tokR]), host: nil)
        }
        return nil
    }

    // MARK: - Official gdata JSON -> GallerySummary Mapping

    public static func mapGDataItem(_ item: EHGDataItem, rankPosition: Int? = nil, isPopular: Bool = false, isWatched: Bool = false) -> GallerySummary {
        let parsedTags: [ComicTag] = (item.tags ?? []).map { raw in
            let parts = raw.split(separator: ":", maxSplits: 1).map(String.init)
            if parts.count == 2 {
                return ComicTag(namespace: parts[0], name: parts[1])
            }
            return ComicTag(namespace: "misc", name: raw)
        }

        let language = parsedTags
            .first(where: { $0.namespace == "language" && $0.name != "translated" && $0.name != "rewrite" })?
            .name.capitalized ?? "Japanese"

        let category = mapCategory(item.category)
        let postedSec = Double(item.posted ?? "") ?? Date().timeIntervalSince1970
        let pageCount = max(1, Int(item.filecount ?? "") ?? 1)
        let rating = Double(item.rating ?? "") ?? 0.0
        let coverURL = item.thumb.flatMap { raw -> URL? in
            guard let url = URL(string: raw), url.scheme?.lowercased() == "https" else { return nil }
            return url
        }

        return GallerySummary(
            id: String(item.gid),
            token: item.token,
            title: decodeHTMLEntities(item.title),
            subtitle: decodeHTMLEntities(item.title_jpn ?? ""),
            category: category,
            uploader: decodeHTMLEntities(item.uploader ?? "unknown"),
            publishedAt: Date(timeIntervalSince1970: postedSec),
            pageCount: pageCount,
            fileSizeBytes: item.filesize ?? 0,
            language: language,
            rating: rating,
            ratingCount: 0,
            coverAspectRatio: 0.71,
            coverPalette: palette(for: category),
            coverStyle: "live_thumbnail",
            coverURL: coverURL,
            isPopular: isPopular,
            rankPosition: rankPosition,
            isWatched: isWatched,
            initialFavoriteCategory: nil,
            tags: parsedTags,
            comments: []
        )
    }

    private static func parseBlockCategory(from block: String) -> GalleryCategory {
        let pattern = #"<div[^>]*class="[^"]*\b(?:cn|cs)\s+ct([0-9a-zA-Z]+)\b[^"]*"[^>]*>([^<]*)</div>"#
        if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
           let match = regex.firstMatch(in: block, range: NSRange(block.startIndex..., in: block)) {
            if let textRange = Range(match.range(at: 2), in: block) {
                let rawText = decodeHTMLEntities(String(block[textRange])).trimmingCharacters(in: .whitespacesAndNewlines)
                if !rawText.isEmpty, let mapped = mapCategoryExact(rawText) {
                    return mapped
                }
            }
            if let codeRange = Range(match.range(at: 1), in: block),
               let byClass = mapCategoryClassCode(String(block[codeRange])) {
                return byClass
            }
        }
        return .misc
    }

    private static func mapCategoryClassCode(_ code: String) -> GalleryCategory? {
        switch code.lowercased() {
        case "1": .misc
        case "2": .doujinshi
        case "3": .manga
        case "4": .artistCG
        case "5": .gameCG
        case "6": .imageSet
        case "7": .cosplay
        case "8": .asianPorn
        case "9": .nonH
        case "a", "10": .western
        default: nil
        }
    }

    private static func mapCategoryExact(_ raw: String) -> GalleryCategory? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "doujinshi": .doujinshi
        case "manga": .manga
        case "artist cg", "artist cg sets": .artistCG
        case "game cg", "game cg sets": .gameCG
        case "western": .western
        case "non-h", "nonh": .nonH
        case "image set", "image sets": .imageSet
        case "cosplay": .cosplay
        case "asian porn": .asianPorn
        case "misc": .misc
        default: nil
        }
    }

    public static func mapCategory(_ raw: String) -> GalleryCategory {
        mapCategoryExact(raw) ?? .misc
    }

    private static func palette(for category: GalleryCategory) -> [String] {
        switch category {
        case .doujinshi: ["#6A040F", "#D00000", "#FFBA08"]
        case .manga: ["#9A3412", "#EA580C", "#FED7AA"]
        case .artistCG: ["#713F12", "#CA8A04", "#FEF08A"]
        case .gameCG: ["#14532D", "#16A34A", "#BBF7D0"]
        case .western: ["#134E4A", "#0D9488", "#99F6E4"]
        case .nonH: ["#1E3A8A", "#2563EB", "#BFDBFE"]
        case .imageSet: ["#312E81", "#4F46E5", "#C7D2FE"]
        case .cosplay: ["#581C87", "#9333EA", "#E9D5FF"]
        case .asianPorn: ["#831843", "#DB2777", "#FBCFE8"]
        case .misc: ["#1F2937", "#4B5563", "#D1D5DB"]
        }
    }

    public static func decodeHTMLEntities(_ text: String) -> String {
        var result = text
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#039;", with: "'")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: " ")

        if let regex = try? NSRegularExpression(pattern: #"&#(\d+);"#) {
            let matches = regex.matches(in: result, range: NSRange(result.startIndex..., in: result)).reversed()
            for match in matches {
                if let fullRange = Range(match.range(at: 0), in: result),
                   let codeRange = Range(match.range(at: 1), in: result),
                   let code = UInt32(result[codeRange]),
                   let scalar = UnicodeScalar(code) {
                    result.replaceSubrange(fullRange, with: String(Character(scalar)))
                }
            }
        }
        return result
    }

    public static func stripHTMLTags(_ html: String) -> String {
        let withNewlines = html
            .replacingOccurrences(of: "<br />", with: "\n")
            .replacingOccurrences(of: "<br/>", with: "\n")
            .replacingOccurrences(of: "<br>", with: "\n")
        let stripped = withNewlines.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        return decodeHTMLEntities(stripped).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
