#if os(iOS)
import ComicCore
import ImageIO
import SwiftUI
import UIKit

// MARK: - Bounded Rendered UIImage Cache & Off-Main-Thread ImageIO / Synthetic Page Decoder

@MainActor
final class ReaderRenderedImageCache {
    static let shared = ReaderRenderedImageCache()

    /// Maximum pixel dimension for downsampled raster pages to prevent OOM on ultra-high-resolution scans.
    nonisolated static let defaultMaxPixelSize: Int = 2400

    private let cache = NSCache<NSString, UIImage>()

    private init() {
        cache.countLimit = 24
        cache.totalCostLimit = 96 * 1024 * 1024
    }

    func cacheKey(galleryID: String, pageIndex: Int, isOffline: Bool, preferOriginal: Bool = false) -> String {
        "\(galleryID)-p\(pageIndex)-\(isOffline ? "offline" : "net")-\(preferOriginal ? "orig" : "std")"
    }

    func image(galleryID: String, pageIndex: Int, isOffline: Bool, preferOriginal: Bool = false) -> UIImage? {
        cache.object(forKey: cacheKey(galleryID: galleryID, pageIndex: pageIndex, isOffline: isOffline, preferOriginal: preferOriginal) as NSString)
    }

    func anyCachedImage(galleryID: String, pageIndex: Int) -> UIImage? {
        if let img = image(galleryID: galleryID, pageIndex: pageIndex, isOffline: true, preferOriginal: true) { return img }
        if let img = image(galleryID: galleryID, pageIndex: pageIndex, isOffline: true, preferOriginal: false) { return img }
        if let img = image(galleryID: galleryID, pageIndex: pageIndex, isOffline: false, preferOriginal: true) { return img }
        if let img = image(galleryID: galleryID, pageIndex: pageIndex, isOffline: false, preferOriginal: false) { return img }
        return nil
    }

    func store(_ image: UIImage, galleryID: String, pageIndex: Int, isOffline: Bool, preferOriginal: Bool = false) {
        let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
        cache.setObject(
            image,
            forKey: cacheKey(galleryID: galleryID, pageIndex: pageIndex, isOffline: isOffline, preferOriginal: preferOriginal) as NSString,
            cost: max(1, cost)
        )
    }

    func invalidate(galleryID: String, pageIndex: Int) {
        for offline in [false, true] {
            for orig in [false, true] {
                cache.removeObject(forKey: cacheKey(galleryID: galleryID, pageIndex: pageIndex, isOffline: offline, preferOriginal: orig) as NSString)
            }
        }
    }

    func removeAll() {
        cache.removeAllObjects()
    }

    /// Downsampled off-main-thread raster decoding via ImageIO for real JPEG/PNG/WebP/GIF artwork.
    /// Returns `nil` for non-raster payloads (e.g., Mock Mode synthetic SVG/UTF-8 data).
    nonisolated static func decodeRasterImage(
        from data: Data,
        maxPixelSize: Int = defaultMaxPixelSize
    ) -> UIImage? {
        guard !data.isEmpty,
              let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil
        }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }

    /// Attempts real raster decoding first (Live E-Hentai or offline raster downloads).
    /// Only falls back to the procedural synthetic comic renderer when `allowSyntheticFallback` is true (Mock Mode).
    /// Live or local archive decode failures return `nil` so the reader surfaces the Retry UI instead of synthetic art.
    nonisolated static func decodeOrRenderPage(
        asset: ComicPageAsset,
        galleryTitle: String,
        categoryLabel: String,
        languageLabel: String,
        paletteHexes: [String],
        totalPages: Int,
        aspectRatio: Double,
        maxPixelSize: Int = defaultMaxPixelSize,
        allowSyntheticFallback: Bool = false
    ) -> UIImage? {
        if let rasterImage = decodeRasterImage(from: asset.data, maxPixelSize: maxPixelSize) {
            return rasterImage
        }
        guard allowSyntheticFallback else {
            return nil
        }
        return renderSyntheticPage(
            galleryTitle: galleryTitle,
            categoryLabel: categoryLabel,
            languageLabel: languageLabel,
            paletteHexes: paletteHexes,
            pageIndex: asset.pageIndex,
            totalPages: totalPages,
            aspectRatio: aspectRatio,
            assetByteCount: asset.byteCount,
            isOfflineLocal: asset.isOfflineLocal
        )
    }

    nonisolated static func renderSyntheticPage(
        galleryTitle: String,
        categoryLabel: String,
        languageLabel: String,
        paletteHexes: [String],
        pageIndex: Int,
        totalPages: Int,
        aspectRatio: Double,
        assetByteCount: Int,
        isOfflineLocal: Bool
    ) -> UIImage {
        let clampedRatio = max(0.55, min(aspectRatio, 1.45))
        let width: CGFloat = 960
        let height: CGFloat = (width / CGFloat(clampedRatio)).rounded()
        let size = CGSize(width: width, height: height)

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true

        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { ctx in
            let cg = ctx.cgContext
            let primary = comicUIColor(hex: paletteHexes.indices.contains(0) ? paletteHexes[0] : "#1B3B6F")
            let secondary = comicUIColor(hex: paletteHexes.indices.contains(1) ? paletteHexes[1] : "#4E9AF1")
            let accent = comicUIColor(hex: paletteHexes.indices.contains(2) ? paletteHexes[2] : "#F2C14E")

            // Archival paper sheet backdrop
            UIColor(red: 0.968, green: 0.964, blue: 0.946, alpha: 1.0).setFill()
            cg.fill(CGRect(origin: .zero, size: size))

            // Outer comic trim border
            let margin: CGFloat = 46
            let contentRect = CGRect(
                x: margin,
                y: margin + 12,
                width: width - margin * 2,
                height: height - margin * 2 - 22
            )
            primary.withAlphaComponent(0.16).setStroke()
            cg.setLineWidth(3)
            cg.stroke(contentRect)

            // Procedural multi-panel comic composition deterministic by pageIndex
            let gutter: CGFloat = 18
            let topFraction: CGFloat = switch pageIndex % 3 {
            case 0: 0.39
            case 1: 0.31
            default: 0.35
            }
            let midFraction: CGFloat = 0.30
            let topH = contentRect.height * topFraction
            let midH = contentRect.height * midFraction
            let botH = contentRect.height - topH - midH - gutter * 2
            let splitRatio: CGFloat = (pageIndex % 2 == 0) ? 0.56 : 0.44
            let innerW = contentRect.width - gutter * 3

            let panels: [CGRect] = [
                CGRect(
                    x: contentRect.minX + gutter,
                    y: contentRect.minY + gutter,
                    width: contentRect.width - gutter * 2,
                    height: max(100, topH - gutter)
                ),
                CGRect(
                    x: contentRect.minX + gutter,
                    y: contentRect.minY + topH + gutter,
                    width: innerW * splitRatio,
                    height: max(100, midH - gutter)
                ),
                CGRect(
                    x: contentRect.minX + gutter * 2 + innerW * splitRatio,
                    y: contentRect.minY + topH + gutter,
                    width: innerW * (1.0 - splitRatio),
                    height: max(100, midH - gutter)
                ),
                CGRect(
                    x: contentRect.minX + gutter,
                    y: contentRect.minY + topH + midH + gutter,
                    width: contentRect.width - gutter * 2,
                    height: max(100, botH - gutter)
                )
            ]

            for (idx, rect) in panels.enumerated() {
                let paletteIndex = (idx + pageIndex) % 3
                let tintColor = paletteIndex == 0 ? primary : (paletteIndex == 1 ? secondary : accent)

                tintColor.withAlphaComponent(0.14).setFill()
                cg.fill(rect)

                // Architectural/perspective blueprint gridlines to verify crisp 4x zoom
                tintColor.withAlphaComponent(0.24).setStroke()
                cg.setLineWidth(1.5)
                let hSteps = 4
                for s in 1..<hSteps {
                    let y = rect.minY + rect.height * CGFloat(s) / CGFloat(hSteps)
                    cg.move(to: CGPoint(x: rect.minX, y: y))
                    cg.addLine(to: CGPoint(x: rect.maxX, y: y))
                }
                let vSteps = 3
                for s in 1..<vSteps {
                    let x = rect.minX + rect.width * CGFloat(s) / CGFloat(vSteps)
                    cg.move(to: CGPoint(x: x, y: rect.minY))
                    cg.addLine(to: CGPoint(x: x, y: rect.maxY))
                }
                cg.strokePath()

                // Geometric focal motif inside each panel
                cg.saveGState()
                cg.clip(to: rect)
                let motifRadius = min(rect.width, rect.height) * 0.28
                let motifCenter = CGPoint(
                    x: rect.midX + CGFloat((idx % 2 == 0) ? 1 : -1) * rect.width * 0.14,
                    y: rect.midY + CGFloat((pageIndex % 2 == 0) ? -1 : 1) * rect.height * 0.06
                )
                let circleRect = CGRect(
                    x: motifCenter.x - motifRadius,
                    y: motifCenter.y - motifRadius,
                    width: motifRadius * 2,
                    height: motifRadius * 2
                )
                accent.withAlphaComponent(0.22).setFill()
                cg.fillEllipse(in: circleRect)
                primary.withAlphaComponent(0.32).setStroke()
                cg.setLineWidth(2)
                cg.strokeEllipse(in: circleRect)
                cg.restoreGState()

                // Crisp ink panel border
                UIColor(white: 0.14, alpha: 0.94).setStroke()
                cg.setLineWidth(4)
                cg.stroke(rect)

                // Panel index label
                let callout = "PANEL \(pageIndex + 1).\(idx + 1)" as NSString
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.monospacedSystemFont(ofSize: 20, weight: .bold),
                    .foregroundColor: primary
                ]
                callout.draw(at: CGPoint(x: rect.minX + 16, y: rect.minY + 14), withAttributes: attrs)
            }

            // Header title strip
            let titleSnippet = String(galleryTitle.prefix(46)) as NSString
            let titleAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 20, weight: .semibold),
                .foregroundColor: UIColor(white: 0.26, alpha: 1.0)
            ]
            titleSnippet.draw(at: CGPoint(x: margin + 4, y: 18), withAttributes: titleAttrs)

            // Offline local badge when served directly from OfflineDownloadEngine
            if isOfflineLocal {
                let badgeText = "OFFLINE LOCAL" as NSString
                let badgeAttrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.monospacedSystemFont(ofSize: 16, weight: .bold),
                    .foregroundColor: UIColor.white
                ]
                let textSize = badgeText.size(withAttributes: badgeAttrs)
                let pillRect = CGRect(
                    x: width - margin - textSize.width - 28,
                    y: 14,
                    width: textSize.width + 24,
                    height: textSize.height + 10
                )
                let pillPath = UIBezierPath(roundedRect: pillRect, cornerRadius: pillRect.height / 2)
                UIColor(red: 0.10, green: 0.56, blue: 0.36, alpha: 1.0).setFill()
                pillPath.fill()
                badgeText.draw(
                    at: CGPoint(x: pillRect.minX + 12, y: pillRect.minY + 5),
                    withAttributes: badgeAttrs
                )
            }

            // Crisp page folio footer with byte metadata
            let kbText = String(format: "%.1f KB", Double(assetByteCount) / 1024.0)
            let sourceLabel = isOfflineLocal ? "LOCAL" : "CACHED"
            let folio = "\(categoryLabel.uppercased()) · \(languageLabel.uppercased()) · PAGE \(pageIndex + 1)/\(totalPages) · \(kbText) [\(sourceLabel)]" as NSString
            let folioAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedSystemFont(ofSize: 19, weight: .semibold),
                .foregroundColor: UIColor(white: 0.24, alpha: 1.0)
            ]
            folio.draw(at: CGPoint(x: margin + 4, y: height - margin + 6), withAttributes: folioAttrs)
        }
    }

    nonisolated private static func comicUIColor(hex: String) -> UIColor {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0x1B3B6F
        Scanner(string: cleaned).scanHexInt64(&value)
        let r = CGFloat((value >> 16) & 0xFF) / 255.0
        let g = CGFloat((value >> 8) & 0xFF) / 255.0
        let b = CGFloat(value & 0xFF) / 255.0
        return UIColor(red: r, green: g, blue: b, alpha: 1.0)
    }
}

// MARK: - Embedded UIScrollView Pinch + Focal Double-Tap Reader Cell

@MainActor
final class ReaderPageCell: UICollectionViewCell, UIScrollViewDelegate {
    static let reuseIdentifier = "ReaderPageCell"

    let innerScrollView = UIScrollView()
    private let pageContentContainer = UIView()
    private let pageStackView = UIStackView()
    private let primaryImageView = UIImageView()
    private let secondaryImageView = UIImageView()
    private let activityIndicator = UIActivityIndicatorView(style: .medium)

    // Per-page error overlay with explicit Retry button
    private let errorContainer = UIStackView()
    private let errorIconView = UIImageView()
    private let errorMessageLabel = UILabel()
    let retryButton = UIButton(type: .system)

    let doubleTapRecognizer = UITapGestureRecognizer()
    var hasRegisteredSingleTapDependency = false

    var onZoomStateChanged: ((Bool, CGFloat) -> Void)?
    var onOfflineResolved: ((Bool) -> Void)?
    var onWebtoonImageSized: ((Int, CGSize) -> Void)?
    var onAccessibilityStepPage: ((Int) -> Void)?
    var onAccessibilityToggleHUD: (() -> Void)?
    var onAccessibilityClose: (() -> Void)?

    private var loadTask: Task<Void, Never>?
    private var currentGallery: GallerySummary?
    private var currentSlot: ReaderPageSlot?
    private var currentDirection: ReadingDirection = .rightToLeft
    private var currentPreloadAhead: Int = 4
    private var currentPageFitMode: ReaderPageFitMode = .fitScreen
    private var currentPreferOriginal: Bool = false
    private var currentIsOfflineLocal: Bool = false
    private var currentErrorMessage: String?
    private var currentL10n: L10n = L10n(language: .system)

    private var currentPageCache: BoundedPageCache?
    private var currentDownloadEngine: OfflineDownloadEngine?
    private var currentService: (any ComicServiceProtocol)?
    private var currentFetchPageWithOptions: (@Sendable (Int, Bool, Bool) async throws -> ComicPageAsset)?

    private var contentWidthConstraint: NSLayoutConstraint!
    private var contentHeightConstraint: NSLayoutConstraint!

    var isZoomed: Bool {
        innerScrollView.zoomScale > 1.02
    }

    var isOfflineLocal: Bool {
        currentIsOfflineLocal
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupHierarchy()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupHierarchy() {
        backgroundColor = .clear
        contentView.backgroundColor = .clear

        innerScrollView.delegate = self
        innerScrollView.minimumZoomScale = 1.0
        innerScrollView.maximumZoomScale = 4.0
        innerScrollView.bouncesZoom = true
        innerScrollView.showsHorizontalScrollIndicator = false
        innerScrollView.showsVerticalScrollIndicator = false
        innerScrollView.contentInsetAdjustmentBehavior = .never
        innerScrollView.decelerationRate = .fast
        innerScrollView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(innerScrollView)

        pageContentContainer.translatesAutoresizingMaskIntoConstraints = false
        innerScrollView.addSubview(pageContentContainer)

        pageStackView.axis = .horizontal
        pageStackView.distribution = .fillEqually
        pageStackView.alignment = .fill
        pageStackView.spacing = 4
        pageStackView.translatesAutoresizingMaskIntoConstraints = false
        pageContentContainer.addSubview(pageStackView)

        for imageView in [primaryImageView, secondaryImageView] {
            imageView.contentMode = .scaleAspectFit
            imageView.clipsToBounds = true
            pageStackView.addArrangedSubview(imageView)
        }
        secondaryImageView.isHidden = true

        activityIndicator.hidesWhenStopped = true
        activityIndicator.color = .secondaryLabel
        activityIndicator.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(activityIndicator)

        // Error & Retry state overlay
        errorContainer.axis = .vertical
        errorContainer.alignment = .center
        errorContainer.spacing = 12
        errorContainer.isHidden = true
        errorContainer.translatesAutoresizingMaskIntoConstraints = false

        errorIconView.image = UIImage(systemName: "exclamationmark.triangle.fill")
        errorIconView.tintColor = .systemOrange
        errorIconView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 32, weight: .semibold)

        errorMessageLabel.font = .preferredFont(forTextStyle: .subheadline)
        errorMessageLabel.textColor = .secondaryLabel
        errorMessageLabel.textAlignment = .center
        errorMessageLabel.numberOfLines = 4
        errorMessageLabel.adjustsFontForContentSizeCategory = true

        var retryConfig = UIButton.Configuration.borderedProminent()
        retryConfig.title = "Retry Page"
        retryConfig.image = UIImage(systemName: "arrow.clockwise")
        retryConfig.imagePadding = 6
        retryConfig.cornerStyle = .capsule
        retryButton.configuration = retryConfig
        retryButton.addTarget(self, action: #selector(handleRetryTapped), for: .touchUpInside)

        errorContainer.addArrangedSubview(errorIconView)
        errorContainer.addArrangedSubview(errorMessageLabel)
        errorContainer.addArrangedSubview(retryButton)
        contentView.addSubview(errorContainer)

        contentWidthConstraint = pageContentContainer.widthAnchor.constraint(equalToConstant: 1)
        contentHeightConstraint = pageContentContainer.heightAnchor.constraint(equalToConstant: 1)

        NSLayoutConstraint.activate([
            innerScrollView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            innerScrollView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            innerScrollView.topAnchor.constraint(equalTo: contentView.topAnchor),
            innerScrollView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            pageContentContainer.leadingAnchor.constraint(equalTo: innerScrollView.contentLayoutGuide.leadingAnchor),
            pageContentContainer.trailingAnchor.constraint(equalTo: innerScrollView.contentLayoutGuide.trailingAnchor),
            pageContentContainer.topAnchor.constraint(equalTo: innerScrollView.contentLayoutGuide.topAnchor),
            pageContentContainer.bottomAnchor.constraint(equalTo: innerScrollView.contentLayoutGuide.bottomAnchor),
            contentWidthConstraint,
            contentHeightConstraint,

            pageStackView.leadingAnchor.constraint(equalTo: pageContentContainer.leadingAnchor),
            pageStackView.trailingAnchor.constraint(equalTo: pageContentContainer.trailingAnchor),
            pageStackView.topAnchor.constraint(equalTo: pageContentContainer.topAnchor),
            pageStackView.bottomAnchor.constraint(equalTo: pageContentContainer.bottomAnchor),

            activityIndicator.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            activityIndicator.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),

            errorContainer.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            errorContainer.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            errorContainer.leadingAnchor.constraint(greaterThanOrEqualTo: contentView.leadingAnchor, constant: 28),
            errorContainer.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor, constant: -28)
        ])

        doubleTapRecognizer.numberOfTapsRequired = 2
        doubleTapRecognizer.addTarget(self, action: #selector(handleFocalDoubleTap(_:)))
        innerScrollView.addGestureRecognizer(doubleTapRecognizer)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updatePageFitConstraints()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        loadTask?.cancel()
        loadTask = nil
        innerScrollView.setZoomScale(1.0, animated: false)
        innerScrollView.contentOffset = .zero
        primaryImageView.image = nil
        secondaryImageView.image = nil
        secondaryImageView.isHidden = true
        errorContainer.isHidden = true
        currentErrorMessage = nil
        currentIsOfflineLocal = false
        activityIndicator.stopAnimating()
    }

    func resetZoom(animated: Bool) {
        let shouldAnimate = animated && !UIAccessibility.isReduceMotionEnabled
        innerScrollView.setZoomScale(1.0, animated: shouldAnimate)
        innerScrollView.panGestureRecognizer.isEnabled = !currentDirection.isVertical
        onZoomStateChanged?(false, 1.0)
        updateAccessibilityMetadata()
    }

    func applyPageFitMode(_ mode: ReaderPageFitMode) {
        guard currentPageFitMode != mode else { return }
        currentPageFitMode = mode
        innerScrollView.setZoomScale(1.0, animated: false)
        innerScrollView.contentOffset = .zero
        updatePageFitConstraints()
    }

    private func updatePageFitConstraints() {
        let viewport = innerScrollView.bounds.size
        guard viewport.width > 1, viewport.height > 1 else { return }
        guard innerScrollView.zoomScale <= 1.02 else { return }

        let targetW: CGFloat
        let targetH: CGFloat

        if currentDirection.isVertical {
            targetW = viewport.width
            targetH = viewport.height
        } else {
            let compositeAspect: CGFloat
            if !secondaryImageView.isHidden,
               let imgL = primaryImageView.image,
               let imgR = secondaryImageView.image,
               imgL.size.height > 0, imgR.size.height > 0 {
                compositeAspect = (imgL.size.width / imgL.size.height) + (imgR.size.width / imgR.size.height)
            } else if let img = primaryImageView.image, img.size.height > 0 {
                compositeAspect = img.size.width / img.size.height
            } else {
                let base = CGFloat(max(0.55, min(currentGallery?.coverAspectRatio ?? 0.71, 1.45)))
                compositeAspect = secondaryImageView.isHidden ? base : (base * 2.0)
            }
            let clampedAspect = max(0.25, min(compositeAspect, 4.0))

            switch currentPageFitMode {
            case .fitScreen:
                targetW = viewport.width
                targetH = viewport.height
            case .fitWidth:
                targetW = viewport.width
                let fittedH = (viewport.width / clampedAspect).rounded()
                targetH = max(viewport.height, fittedH)
            case .fitHeight:
                targetH = viewport.height
                let fittedW = (viewport.height * clampedAspect).rounded()
                targetW = max(viewport.width, fittedW)
            }
        }

        if abs(contentWidthConstraint.constant - targetW) > 0.5 || abs(contentHeightConstraint.constant - targetH) > 0.5 {
            contentWidthConstraint.constant = targetW
            contentHeightConstraint.constant = targetH
            pageContentContainer.setNeedsLayout()
        }
    }

    func configure(
        gallery: GallerySummary,
        slot: ReaderPageSlot,
        direction: ReadingDirection,
        preloadAhead: Int,
        pageFitMode: ReaderPageFitMode,
        preferOriginal: Bool,
        pageCache: BoundedPageCache,
        downloadEngine: OfflineDownloadEngine,
        service: any ComicServiceProtocol,
        fetchPageWithOptions: (@Sendable (Int, Bool, Bool) async throws -> ComicPageAsset)?,
        l10n: L10n = L10n(language: .system)
    ) {
        currentGallery = gallery
        currentSlot = slot
        currentDirection = direction
        currentPreloadAhead = preloadAhead
        currentPageFitMode = pageFitMode
        currentPreferOriginal = preferOriginal
        currentPageCache = pageCache
        currentDownloadEngine = downloadEngine
        currentService = service
        currentFetchPageWithOptions = fetchPageWithOptions
        currentL10n = l10n

        if var retryConfig = retryButton.configuration {
            retryConfig.title = l10n.t(en: "Retry Page", zhHans: "重试加载此页", zhHant: "重試載入此頁", ja: "ページを再読み込み")
            retryButton.configuration = retryConfig
        }

        innerScrollView.setZoomScale(1.0, animated: false)
        innerScrollView.contentOffset = .zero
        innerScrollView.bounces = !direction.isVertical
        innerScrollView.alwaysBounceHorizontal = false
        innerScrollView.alwaysBounceVertical = false
        innerScrollView.isDirectionalLockEnabled = true
        innerScrollView.panGestureRecognizer.isEnabled = !direction.isVertical
        updatePageFitConstraints()
        startLoadingSlot(invalidateFirst: false, reloadWithAlternateNode: false)
    }

    override func preferredLayoutAttributesFitting(_ layoutAttributes: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
        guard !currentDirection.isVertical else { return layoutAttributes }
        return super.preferredLayoutAttributesFitting(layoutAttributes)
    }

    func forceReloadCurrentSlot(switchAlternateNode: Bool = true) {
        startLoadingSlot(invalidateFirst: true, reloadWithAlternateNode: switchAlternateNode)
    }

    private func startLoadingSlot(invalidateFirst: Bool, reloadWithAlternateNode: Bool) {
        guard let gallery = currentGallery,
              let slot = currentSlot,
              let pageCache = currentPageCache,
              let downloadEngine = currentDownloadEngine,
              let service = currentService else {
            return
        }

        loadTask?.cancel()
        errorContainer.isHidden = true
        currentErrorMessage = nil

        // In RTL dual-page spreads, place the earlier page on the right and later page on the left
        let isRTLSpread = currentDirection.isRTL && slot.secondaryPageIndex != nil
        let leftIndex = isRTLSpread ? slot.secondaryPageIndex : slot.primaryPageIndex
        let rightIndex = isRTLSpread ? slot.primaryPageIndex : slot.secondaryPageIndex

        secondaryImageView.isHidden = (rightIndex == nil)

        let galleryID = gallery.id
        let galleryTitle = gallery.title
        let categoryLabel = gallery.category.displayName
        let languageLabel = gallery.language
        let palette = gallery.coverPalette
        let totalPages = gallery.pageCount
        let aspectRatio = gallery.coverAspectRatio
        let preloadAhead = currentPreloadAhead
        let preferOriginal = currentPreferOriginal
        let maxPixelSize = preferOriginal ? 4096 : ReaderRenderedImageCache.defaultMaxPixelSize
        let optionsFetcher = currentFetchPageWithOptions
        let allowSynthetic = (service.mode == .mockSanitized || gallery.token.hasPrefix("mocktok"))

        // Synchronous RAM cache fast-path: eliminates blank flashes, spinner flicker,
        // and async layout jumps when scrolling back and forth or after prefetching.
        if !invalidateFirst && !reloadWithAlternateNode {
            func lookupSync(_ idx: Int) -> (image: UIImage, isOffline: Bool)? {
                if let offlineImg = ReaderRenderedImageCache.shared.image(
                    galleryID: galleryID,
                    pageIndex: idx,
                    isOffline: true,
                    preferOriginal: preferOriginal
                ) {
                    return (offlineImg, true)
                }
                if let netImg = ReaderRenderedImageCache.shared.image(
                    galleryID: galleryID,
                    pageIndex: idx,
                    isOffline: false,
                    preferOriginal: preferOriginal
                ) {
                    return (netImg, false)
                }
                return nil
            }
            let syncLeft = leftIndex.flatMap(lookupSync)
            let syncRight = rightIndex.flatMap(lookupSync)
            let leftReady = (leftIndex == nil || syncLeft != nil)
            let rightReady = (rightIndex == nil || syncRight != nil)
            if leftReady && rightReady {
                primaryImageView.image = syncLeft?.image
                secondaryImageView.image = syncRight?.image
                let resolvedOffline = (syncLeft?.isOffline ?? false) || (syncRight?.isOffline ?? false)
                currentIsOfflineLocal = resolvedOffline
                activityIndicator.stopAnimating()
                errorContainer.isHidden = true
                currentErrorMessage = nil
                updatePageFitConstraints()
                if currentDirection.isVertical, let pIdx = leftIndex, let imgL = syncLeft?.image {
                    onWebtoonImageSized?(pIdx, imgL.size)
                }
                onOfflineResolved?(resolvedOffline)
                updateAccessibilityMetadata()
                return
            }
        }

        primaryImageView.image = nil
        secondaryImageView.image = nil
        activityIndicator.startAnimating()

        let offlineLookup: @Sendable (String, Int) async -> ComicPageAsset? = { gID, pIdx in
            await downloadEngine.localPageAsset(galleryID: gID, pageIndex: pIdx)
        }

        loadTask = Task { [weak self] in
            if invalidateFirst {
                for idx in slot.pageIndices {
                    await pageCache.invalidatePage(galleryID: galleryID, pageIndex: idx)
                    await MainActor.run {
                        ReaderRenderedImageCache.shared.invalidate(galleryID: galleryID, pageIndex: idx)
                    }
                }
            }

            func resolvePage(_ idx: Int) async throws -> (asset: ComicPageAsset?, cachedImage: UIImage?, isOffline: Bool) {
                // Fast-path cached rendered original image when not explicitly reloading
                if !invalidateFirst && !reloadWithAlternateNode && preferOriginal {
                    if let offlineAsset = await offlineLookup(galleryID, idx) {
                        let cached = await MainActor.run {
                            ReaderRenderedImageCache.shared.image(
                                galleryID: galleryID,
                                pageIndex: idx,
                                isOffline: true,
                                preferOriginal: true
                            )
                        }
                        return (offlineAsset, cached, true)
                    }
                    if let cachedNet = await MainActor.run(body: {
                        ReaderRenderedImageCache.shared.image(
                            galleryID: galleryID,
                            pageIndex: idx,
                            isOffline: false,
                            preferOriginal: true
                        )
                    }) {
                        return (nil, cachedNet, false)
                    }
                }

                let asset: ComicPageAsset
                if reloadWithAlternateNode, let optionsFetcher {
                    asset = try await optionsFetcher(idx, true, preferOriginal)
                } else if preferOriginal, let optionsFetcher {
                    if let offlineAsset = await offlineLookup(galleryID, idx) {
                        asset = offlineAsset
                    } else {
                        asset = try await optionsFetcher(idx, false, true)
                    }
                } else {
                    asset = try await pageCache.page(
                        galleryID: galleryID,
                        pageIndex: idx,
                        totalPages: totalPages,
                        preloadAhead: preloadAhead,
                        service: service,
                        offlineLookup: offlineLookup
                    )
                }

                let cached = await MainActor.run {
                    ReaderRenderedImageCache.shared.image(
                        galleryID: galleryID,
                        pageIndex: asset.pageIndex,
                        isOffline: asset.isOfflineLocal,
                        preferOriginal: preferOriginal
                    )
                }
                return (asset, cached, asset.isOfflineLocal)
            }

            do {
                var leftRes: (asset: ComicPageAsset?, cachedImage: UIImage?, isOffline: Bool) = (nil, nil, false)
                var rightRes: (asset: ComicPageAsset?, cachedImage: UIImage?, isOffline: Bool) = (nil, nil, false)

                if let leftIndex {
                    leftRes = try await resolvePage(leftIndex)
                }
                try Task.checkCancellation()

                if let rightIndex {
                    rightRes = try await resolvePage(rightIndex)
                }
                try Task.checkCancellation()

                let finalLeft: UIImage?
                let finalRight: UIImage?

                if (leftRes.asset == nil || leftRes.cachedImage != nil) && (rightRes.asset == nil || rightRes.cachedImage != nil) {
                    finalLeft = leftRes.cachedImage
                    finalRight = rightRes.cachedImage
                } else {
                    let capturedLeft = leftRes.asset
                    let capturedLeftCached = leftRes.cachedImage
                    let capturedRight = rightRes.asset
                    let capturedRightCached = rightRes.cachedImage
                    let rendered = await Task.detached(priority: .userInitiated) { () -> (UIImage?, UIImage?) in
                        if Task.isCancelled { return (nil, nil) }
                        let imgL: UIImage?
                        if let capturedLeftCached {
                            imgL = capturedLeftCached
                        } else if let asset = capturedLeft {
                            imgL = ReaderRenderedImageCache.decodeOrRenderPage(
                                asset: asset,
                                galleryTitle: galleryTitle,
                                categoryLabel: categoryLabel,
                                languageLabel: languageLabel,
                                paletteHexes: palette,
                                totalPages: totalPages,
                                aspectRatio: aspectRatio,
                                maxPixelSize: maxPixelSize,
                                allowSyntheticFallback: allowSynthetic
                            )
                        } else {
                            imgL = nil
                        }

                        if Task.isCancelled { return (nil, nil) }

                        let imgR: UIImage?
                        if let capturedRightCached {
                            imgR = capturedRightCached
                        } else if let asset = capturedRight {
                            imgR = ReaderRenderedImageCache.decodeOrRenderPage(
                                asset: asset,
                                galleryTitle: galleryTitle,
                                categoryLabel: categoryLabel,
                                languageLabel: languageLabel,
                                paletteHexes: palette,
                                totalPages: totalPages,
                                aspectRatio: aspectRatio,
                                maxPixelSize: maxPixelSize,
                                allowSyntheticFallback: allowSynthetic
                            )
                        } else {
                            imgR = nil
                        }
                        return (imgL, imgR)
                    }.value
                    finalLeft = rendered.0
                    finalRight = rendered.1
                }

                guard let self, !Task.isCancelled else { return }

                if leftIndex != nil && finalLeft == nil {
                    throw ComicServiceError.corruptImage(pageIndex: leftIndex ?? 0)
                }
                if rightIndex != nil && finalRight == nil {
                    throw ComicServiceError.corruptImage(pageIndex: rightIndex ?? 0)
                }

                if let imgL = finalLeft {
                    if let asset = leftRes.asset {
                        ReaderRenderedImageCache.shared.store(
                            imgL,
                            galleryID: galleryID,
                            pageIndex: asset.pageIndex,
                            isOffline: asset.isOfflineLocal,
                            preferOriginal: preferOriginal
                        )
                    }
                    self.primaryImageView.image = imgL
                }
                if let imgR = finalRight {
                    if let asset = rightRes.asset {
                        ReaderRenderedImageCache.shared.store(
                            imgR,
                            galleryID: galleryID,
                            pageIndex: asset.pageIndex,
                            isOffline: asset.isOfflineLocal,
                            preferOriginal: preferOriginal
                        )
                    }
                    self.secondaryImageView.image = imgR
                }

                let resolvedOffline = leftRes.isOffline || rightRes.isOffline
                self.currentIsOfflineLocal = resolvedOffline
                self.activityIndicator.stopAnimating()
                self.errorContainer.isHidden = true
                self.currentErrorMessage = nil
                self.updatePageFitConstraints()
                if self.currentDirection.isVertical, let pIdx = leftIndex, let imgL = finalLeft {
                    self.onWebtoonImageSized?(pIdx, imgL.size)
                }
                self.onOfflineResolved?(resolvedOffline)
                self.updateAccessibilityMetadata()
            } catch is CancellationError {
                return
            } catch {
                guard let self, !Task.isCancelled else { return }
                let safeMessage: String
                if let serviceErr = error as? ComicServiceError {
                    safeMessage = self.currentL10n.serviceErrorMessage(serviceErr)
                } else {
                    safeMessage = LogRedactor.redact(error.localizedDescription)
                }
                self.currentErrorMessage = safeMessage
                self.errorMessageLabel.text = safeMessage
                self.errorContainer.isHidden = false
                self.activityIndicator.stopAnimating()
                self.updateAccessibilityMetadata()
            }
        }
    }

    @objc private func handleRetryTapped() {
        ComicHaptics.lightImpact()
        forceReloadCurrentSlot(switchAlternateNode: true)
    }

    // MARK: - Focal Double-Tap Zoom

    @objc private func handleFocalDoubleTap(_ recognizer: UITapGestureRecognizer) {
        guard errorContainer.isHidden else { return }
        let animated = !UIAccessibility.isReduceMotionEnabled
        if innerScrollView.zoomScale > 1.05 {
            innerScrollView.setZoomScale(1.0, animated: animated)
        } else {
            let targetScale: CGFloat = 2.5
            let tapPoint = recognizer.location(in: pageContentContainer)
            let width = innerScrollView.bounds.width / targetScale
            let height = innerScrollView.bounds.height / targetScale
            let zoomRect = CGRect(
                x: tapPoint.x - width / 2.0,
                y: tapPoint.y - height / 2.0,
                width: width,
                height: height
            )
            innerScrollView.zoom(to: zoomRect, animated: animated)
        }
        innerScrollView.panGestureRecognizer.isEnabled = !currentDirection.isVertical || isZoomed
        onZoomStateChanged?(isZoomed, innerScrollView.zoomScale)
        updateAccessibilityMetadata()
    }

    // MARK: - UIScrollViewDelegate

    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        pageContentContainer
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        scrollView.panGestureRecognizer.isEnabled = !currentDirection.isVertical || isZoomed
        onZoomStateChanged?(isZoomed, scrollView.zoomScale)
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        let zoomed = scale > 1.02
        scrollView.panGestureRecognizer.isEnabled = !currentDirection.isVertical || zoomed
        onZoomStateChanged?(zoomed, scale)
        updateAccessibilityMetadata()
    }

    // MARK: - VoiceOver Accessibility

    private func updateAccessibilityMetadata() {
        isAccessibilityElement = true
        accessibilityTraits = [.image, .allowsDirectInteraction]

        let l10n = currentL10n
        let pageDesc = currentSlot?.displayRangeLabel ?? "1"
        let totalPages = currentGallery?.pageCount ?? 1
        let title = currentGallery?.title ?? l10n.t(en: "Comic", zhHans: "画廊", zhHant: "畫廊", ja: "コミック")
        let dirLabel = l10n.readingDirectionTitle(currentDirection)
        let offlineNote = currentIsOfflineLocal
            ? l10n.t(en: ", offline local copy", zhHans: "，本地离线副本", zhHant: "，本機離線副本", ja: "、オフラインローカルコピー")
            : ""
        let zoomNote = isZoomed
            ? l10n.t(
                en: ", zoomed to \(Int(innerScrollView.zoomScale * 100)) percent",
                zhHans: "，当前缩放 \(Int(innerScrollView.zoomScale * 100))%",
                zhHant: "，目前縮放 \(Int(innerScrollView.zoomScale * 100))%",
                ja: "、\(Int(innerScrollView.zoomScale * 100))% に拡大中"
            )
            : ""
        let errorNote = currentErrorMessage.map {
            l10n.t(en: ", load error: \($0)", zhHans: "，加载失败：\($0)", zhHant: "，載入失敗：\($0)", ja: "、読み込みエラー: \($0)")
        } ?? ""

        accessibilityLabel = l10n.t(
            en: "Page \(pageDesc) of \(totalPages), \(title), \(dirLabel)\(offlineNote)\(zoomNote)\(errorNote)",
            zhHans: "第 \(pageDesc) 页，共 \(totalPages) 页，\(title)，\(dirLabel)\(offlineNote)\(zoomNote)\(errorNote)",
            zhHant: "第 \(pageDesc) 頁，共 \(totalPages) 頁，\(title)，\(dirLabel)\(offlineNote)\(zoomNote)\(errorNote)",
            ja: "\(totalPages) ページ中 \(pageDesc) ページ、\(title)、\(dirLabel)\(offlineNote)\(zoomNote)\(errorNote)"
        )
        accessibilityHint = l10n.t(
            en: "Use rotor actions to turn pages, toggle controls, reset zoom, or close reader.",
            zhHans: "使用转子操作可翻页、切换工具栏、复位缩放或关闭阅读器。",
            zhHant: "使用轉輪操作可翻頁、切換工具列、重設縮放或關閉閱讀器。",
            ja: "ローターアクションでページ送り、操作バー表示切替、ズームリセット、閉じるを実行できます。"
        )

        var actions: [UIAccessibilityCustomAction] = [
            UIAccessibilityCustomAction(name: l10n.t(en: "Next Page", zhHans: "下一页", zhHant: "下一頁", ja: "次のページ")) { [weak self] _ in
                self?.onAccessibilityStepPage?(1)
                return true
            },
            UIAccessibilityCustomAction(name: l10n.t(en: "Previous Page", zhHans: "上一页", zhHant: "上一頁", ja: "前のページ")) { [weak self] _ in
                self?.onAccessibilityStepPage?(-1)
                return true
            },
            UIAccessibilityCustomAction(name: l10n.t(en: "Toggle Controls", zhHans: "切换工具栏", zhHant: "切換工具列", ja: "コントロールを表示切替")) { [weak self] _ in
                self?.onAccessibilityToggleHUD?()
                return true
            },
            UIAccessibilityCustomAction(name: l10n.t(en: "Reset Zoom", zhHans: "复位缩放", zhHant: "重設縮放", ja: "ズームをリセット")) { [weak self] _ in
                self?.resetZoom(animated: !UIAccessibility.isReduceMotionEnabled)
                return true
            },
            UIAccessibilityCustomAction(name: l10n.t(en: "Close Reader", zhHans: "关闭阅读器", zhHant: "關閉閱讀器", ja: "リーダーを閉じる")) { [weak self] _ in
                self?.onAccessibilityClose?()
                return true
            }
        ]

        if currentErrorMessage != nil {
            actions.insert(
                UIAccessibilityCustomAction(name: l10n.t(en: "Retry Page", zhHans: "重试加载此页", zhHant: "重試載入此頁", ja: "ページを再読み込み")) { [weak self] _ in
                    self?.forceReloadCurrentSlot()
                    return true
                },
                at: 0
            )
        }

        accessibilityCustomActions = actions
    }
}

// MARK: - Unified Compositional UICollectionView Reader Controller

@MainActor
public final class CompositionalReaderViewController: UIViewController,
    UICollectionViewDataSource,
    UICollectionViewDelegate,
    UICollectionViewDelegateFlowLayout,
    UICollectionViewDataSourcePrefetching,
    UIGestureRecognizerDelegate
{
    private let gallery: GallerySummary
    private let pageCache: BoundedPageCache
    private let downloadEngine: OfflineDownloadEngine
    private var service: any ComicServiceProtocol
    private var fetchPageWithOptions: (@Sendable (Int, Bool, Bool) async throws -> ComicPageAsset)?

    private var baseReadingDirection: ReadingDirection
    private var separateLandscapeDirection: Bool
    private var landscapeDirection: ReadingDirection
    private var readingDirection: ReadingDirection
    private var firstPageAloneInSpread: Bool
    private var readerBackdrop: ReaderBackdrop
    private var preloadAheadCount: Int
    private var tapZonePreset: ReaderTapZonePreset
    private var pageFitMode: ReaderPageFitMode
    private var webtoonPageSpacing: Int
    private var preferOriginalImage: Bool
    private var l10n: L10n = L10n(language: .system)

    private var slots: [ReaderPageSlot] = []
    private var currentLogicalSlotIndex: Int = 0
    private var hasPerformedInitialScroll = false
    private var isZoomLocked = false
    private var isProgrammaticScrollInFlight = false
    private var lastLayoutSize: CGSize = .zero
    private var knownAspectRatioByPage: [Int: CGFloat] = [:]
    private var prefetchTasksByPage: [Int: Task<Void, Never>] = [:]

    private var collectionView: UICollectionView!
    private let singleTapRecognizer = UITapGestureRecognizer()
    private let dismissPanRecognizer = UIPanGestureRecognizer()
    nonisolated(unsafe) private var memoryWarningObserver: NSObjectProtocol?

    var onPageChanged: ((Int) -> Void)?
    var onToggleHUD: (() -> Void)?
    var onZoomStateChanged: ((Bool, CGFloat) -> Void)?
    var onOfflineStatusChanged: ((Bool) -> Void)?
    var onEffectiveDirectionChanged: ((ReadingDirection) -> Void)?
    var onUserDidDrag: (() -> Void)?
    var onAutoReadReachedEnd: (() -> Void)?
    var onRequestDismiss: (() -> Void)?

    public init(
        gallery: GallerySummary,
        initialPageIndex: Int,
        readingDirection: ReadingDirection,
        separateLandscapeDirection: Bool = false,
        landscapeDirection: ReadingDirection = .dualPageRTL,
        firstPageAloneInSpread: Bool,
        readerBackdrop: ReaderBackdrop,
        preloadAheadCount: Int,
        tapZonePreset: ReaderTapZonePreset = .standard,
        pageFitMode: ReaderPageFitMode = .fitScreen,
        webtoonPageSpacing: Int = 6,
        preferOriginalImage: Bool = false,
        pageCache: BoundedPageCache,
        downloadEngine: OfflineDownloadEngine,
        service: any ComicServiceProtocol,
        fetchPageWithOptions: (@Sendable (Int, Bool, Bool) async throws -> ComicPageAsset)? = nil
    ) {
        self.gallery = gallery
        self.baseReadingDirection = readingDirection
        self.separateLandscapeDirection = separateLandscapeDirection
        self.landscapeDirection = landscapeDirection
        self.readingDirection = readingDirection
        self.firstPageAloneInSpread = firstPageAloneInSpread
        self.readerBackdrop = readerBackdrop
        self.preloadAheadCount = preloadAheadCount
        self.tapZonePreset = tapZonePreset
        self.pageFitMode = pageFitMode
        self.webtoonPageSpacing = webtoonPageSpacing
        self.preferOriginalImage = preferOriginalImage
        self.pageCache = pageCache
        self.downloadEngine = downloadEngine
        self.service = service
        self.fetchPageWithOptions = fetchPageWithOptions
        super.init(nibName: nil, bundle: nil)
        rebuildSlots(preservingPage: initialPageIndex)
    }

    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let observer = memoryWarningObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    private func effectiveDirection(for size: CGSize) -> ReadingDirection {
        if separateLandscapeDirection && size.width > size.height && size.height > 0 {
            return landscapeDirection
        }
        return baseReadingDirection
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        applyBackdrop()

        let initialEffective = effectiveDirection(for: view.bounds.size)
        if initialEffective != readingDirection {
            let preservePage = slots.indices.contains(currentLogicalSlotIndex)
                ? slots[currentLogicalSlotIndex].primaryPageIndex
                : 0
            readingDirection = initialEffective
            rebuildSlots(preservingPage: preservePage)
        }
        onEffectiveDirectionChanged?(readingDirection)

        collectionView = UICollectionView(frame: view.bounds, collectionViewLayout: makeCollectionLayout())
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.backgroundColor = .clear
        collectionView.showsHorizontalScrollIndicator = false
        collectionView.showsVerticalScrollIndicator = readingDirection.isVertical
        collectionView.isPagingEnabled = !readingDirection.isVertical
        collectionView.alwaysBounceVertical = readingDirection.isVertical
        collectionView.alwaysBounceHorizontal = !readingDirection.isVertical
        collectionView.isDirectionalLockEnabled = true
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.prefetchDataSource = self
        collectionView.register(ReaderPageCell.self, forCellWithReuseIdentifier: ReaderPageCell.reuseIdentifier)
        view.addSubview(collectionView)

        // Single-tap navigation & HUD toggle (strictly defers to cell focal double-tap)
        singleTapRecognizer.numberOfTapsRequired = 1
        singleTapRecognizer.delegate = self
        singleTapRecognizer.addTarget(self, action: #selector(handleSingleTap(_:)))
        collectionView.addGestureRecognizer(singleTapRecognizer)

        // Vertical pull-down dismiss (strictly disabled while zoomed or in vertical webtoon mode)
        dismissPanRecognizer.delegate = self
        dismissPanRecognizer.addTarget(self, action: #selector(handleDismissPan(_:)))
        view.addGestureRecognizer(dismissPanRecognizer)

        // Memory pressure observer -> evicts bounded page cache & rendered UIImages cleanly
        let cacheActor = pageCache
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { _ in
            Task { @MainActor in
                ReaderRenderedImageCache.shared.removeAll()
                await cacheActor.handleMemoryPressure()
            }
        }
    }

    private var pendingWebtoonOffsetDeltaY: CGFloat = 0
    private var hasScheduledWebtoonLayoutFlush = false

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let currentSize = view.bounds.size
        if currentSize.width > 0 && currentSize.height > 0 && currentSize != lastLayoutSize {
            let widthChanged = abs(currentSize.width - lastLayoutSize.width) > 0.5
            lastLayoutSize = currentSize
            let targetEffective = effectiveDirection(for: currentSize)
            if targetEffective != readingDirection {
                let preservePage = slots.indices.contains(currentLogicalSlotIndex)
                    ? slots[currentLogicalSlotIndex].primaryPageIndex
                    : 0
                applyDirectionAndLayoutChange(newDirection: targetEffective, preservingPage: preservePage)
            } else if widthChanged && readingDirection.isVertical {
                let context = UICollectionViewFlowLayoutInvalidationContext()
                context.invalidateFlowLayoutDelegateMetrics = true
                context.invalidateFlowLayoutAttributes = true
                collectionView.collectionViewLayout.invalidateLayout(with: context)
            }
        }
        if !hasPerformedInitialScroll, collectionView.bounds.width > 0, !slots.isEmpty {
            hasPerformedInitialScroll = true
            scrollToLogicalSlot(currentLogicalSlotIndex, animated: false)
        }
    }

    public override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        cancelAllPrefetchTasks()
    }

    private func cancelAllPrefetchTasks() {
        for task in prefetchTasksByPage.values {
            task.cancel()
        }
        prefetchTasksByPage.removeAll()
    }

    public override func viewWillTransition(
        to size: CGSize,
        with coordinator: any UIViewControllerTransitionCoordinator
    ) {
        super.viewWillTransition(to: size, with: coordinator)
        let preservedPage = slots.indices.contains(currentLogicalSlotIndex)
            ? slots[currentLogicalSlotIndex].primaryPageIndex
            : 0
        let targetEffective = effectiveDirection(for: size)
        coordinator.animate(alongsideTransition: { [weak self] _ in
            guard let self else { return }
            if targetEffective != self.readingDirection {
                self.applyDirectionAndLayoutChange(newDirection: targetEffective, preservingPage: preservedPage)
            } else {
                self.collectionView.collectionViewLayout.invalidateLayout()
                self.scrollToLogicalSlot(self.currentLogicalSlotIndex, animated: false)
            }
        }, completion: { [weak self] _ in
            guard let self else { return }
            self.scrollToLogicalSlot(self.currentLogicalSlotIndex, animated: false)
        })
    }

    public override func accessibilityPerformEscape() -> Bool {
        onRequestDismiss?()
        return true
    }

    // MARK: - SwiftUI Configuration Sync

    private func applyDirectionAndLayoutChange(newDirection: ReadingDirection, preservingPage page: Int) {
        cancelAllPrefetchTasks()
        pendingWebtoonOffsetDeltaY = 0
        hasScheduledWebtoonLayoutFlush = false
        isProgrammaticScrollInFlight = false
        self.readingDirection = newDirection
        rebuildSlots(preservingPage: page)

        isZoomLocked = false
        collectionView.isScrollEnabled = true
        collectionView.isPagingEnabled = !readingDirection.isVertical
        collectionView.showsVerticalScrollIndicator = readingDirection.isVertical
        collectionView.setCollectionViewLayout(makeCollectionLayout(), animated: false)
        collectionView.alwaysBounceVertical = readingDirection.isVertical
        collectionView.alwaysBounceHorizontal = !readingDirection.isVertical
        collectionView.isDirectionalLockEnabled = true
        collectionView.contentOffset = .zero
        collectionView.reloadData()
        collectionView.layoutIfNeeded()
        scrollToLogicalSlot(currentLogicalSlotIndex, animated: false)
        onZoomStateChanged?(false, 1.0)
        onEffectiveDirectionChanged?(readingDirection)
    }

    func updateConfiguration(
        readingDirection: ReadingDirection,
        separateLandscapeDirection: Bool,
        landscapeDirection: ReadingDirection,
        firstPageAloneInSpread: Bool,
        readerBackdrop: ReaderBackdrop,
        preloadAheadCount: Int,
        tapZonePreset: ReaderTapZonePreset,
        pageFitMode: ReaderPageFitMode,
        webtoonPageSpacing: Int,
        preferOriginalImage: Bool,
        service: any ComicServiceProtocol,
        fetchPageWithOptions: (@Sendable (Int, Bool, Bool) async throws -> ComicPageAsset)?,
        requestedPageIndex: Int
    ) {
        self.service = service
        self.fetchPageWithOptions = fetchPageWithOptions
        self.preloadAheadCount = preloadAheadCount
        self.tapZonePreset = tapZonePreset
        self.baseReadingDirection = readingDirection
        self.separateLandscapeDirection = separateLandscapeDirection
        self.landscapeDirection = landscapeDirection

        if self.readerBackdrop != readerBackdrop {
            self.readerBackdrop = readerBackdrop
            applyBackdrop()
        }

        let targetEffectiveDirection = effectiveDirection(for: view.bounds.size)
        let spacingChanged = (self.webtoonPageSpacing != webtoonPageSpacing)
        self.webtoonPageSpacing = webtoonPageSpacing

        let preferOriginalChanged = (self.preferOriginalImage != preferOriginalImage)
        self.preferOriginalImage = preferOriginalImage

        let fitModeChanged = (self.pageFitMode != pageFitMode)
        self.pageFitMode = pageFitMode

        let layoutChanged = (self.readingDirection != targetEffectiveDirection)
            || (self.firstPageAloneInSpread != firstPageAloneInSpread)
            || (spacingChanged && targetEffectiveDirection.isVertical)

        if layoutChanged {
            let preservePage = slots.indices.contains(currentLogicalSlotIndex)
                ? slots[currentLogicalSlotIndex].primaryPageIndex
                : requestedPageIndex
            self.firstPageAloneInSpread = firstPageAloneInSpread
            applyDirectionAndLayoutChange(newDirection: targetEffectiveDirection, preservingPage: preservePage)
        } else if preferOriginalChanged {
            cancelAllPrefetchTasks()
            collectionView.reloadData()
        } else if fitModeChanged {
            for cell in collectionView.visibleCells {
                (cell as? ReaderPageCell)?.applyPageFitMode(pageFitMode)
            }
        }
    }

    func jumpToPage(_ pageIndex: Int, animated: Bool) {
        guard !slots.isEmpty else { return }
        let targetSlot = ReaderSlotBuilder.slotIndex(containing: pageIndex, in: slots)
        currentLogicalSlotIndex = targetSlot
        isProgrammaticScrollInFlight = animated
        scrollToLogicalSlot(targetSlot, animated: animated)
    }

    func setLocalization(_ l10n: L10n) {
        self.l10n = l10n
    }

    func resetActiveCellZoom() {
        let shouldAnimate = !UIAccessibility.isReduceMotionEnabled
        for cell in collectionView.visibleCells {
            if let pageCell = cell as? ReaderPageCell {
                pageCell.resetZoom(animated: shouldAnimate)
            }
        }
        isZoomLocked = false
        collectionView.isScrollEnabled = true
        onZoomStateChanged?(false, 1.0)
    }

    func reloadCurrentVisiblePage(switchAlternateNode: Bool = true) {
        let displayIdx = displayIndex(forLogicalSlot: currentLogicalSlotIndex)
        let indexPath = IndexPath(item: displayIdx, section: 0)
        if let cell = collectionView.cellForItem(at: indexPath) as? ReaderPageCell {
            cell.forceReloadCurrentSlot(switchAlternateNode: switchAlternateNode)
        } else {
            for cell in collectionView.visibleCells {
                (cell as? ReaderPageCell)?.forceReloadCurrentSlot(switchAlternateNode: switchAlternateNode)
            }
        }
    }

    func advancePageForAutoRead() {
        guard !slots.isEmpty, currentLogicalSlotIndex + 1 < slots.count else {
            onAutoReadReachedEnd?()
            return
        }
        let next = currentLogicalSlotIndex + 1
        let animated = !UIAccessibility.isReduceMotionEnabled
        currentLogicalSlotIndex = next
        isProgrammaticScrollInFlight = animated
        scrollToLogicalSlot(next, animated: animated)
        notifyCurrentPage()
        if next >= slots.count - 1 {
            onAutoReadReachedEnd?()
        }
    }

    // MARK: - Layout & RTL Slot Mapping

    private func backdropUIColor() -> UIColor {
        switch readerBackdrop {
        case .pureBlack:
            .black
        case .charcoal:
            UIColor(red: 0.11, green: 0.11, blue: 0.13, alpha: 1.0)
        case .followSystem:
            .systemBackground
        }
    }

    private func applyBackdrop() {
        view.backgroundColor = backdropUIColor()
    }

    private func rebuildSlots(preservingPage page: Int) {
        slots = ReaderSlotBuilder.buildSlots(
            pageCount: gallery.pageCount,
            direction: readingDirection,
            firstPageAlone: firstPageAloneInSpread
        )
        currentLogicalSlotIndex = ReaderSlotBuilder.slotIndex(containing: page, in: slots)
    }

    private func displayIndex(forLogicalSlot logicalIndex: Int) -> Int {
        guard !slots.isEmpty else { return 0 }
        let clamped = max(0, min(logicalIndex, slots.count - 1))
        return readingDirection.isRTL ? (slots.count - 1 - clamped) : clamped
    }

    private func logicalSlotIndex(forDisplayIndex displayIdx: Int) -> Int {
        guard !slots.isEmpty else { return 0 }
        let clamped = max(0, min(displayIdx, slots.count - 1))
        return readingDirection.isRTL ? (slots.count - 1 - clamped) : clamped
    }

    private func verticalItemHeight(forLogicalSlot logicalIdx: Int, width: CGFloat) -> CGFloat {
        let safeWidth = max(1, width)
        let pageIndex = slots.indices.contains(logicalIdx) ? slots[logicalIdx].primaryPageIndex : logicalIdx
        let aspect: CGFloat
        if let known = knownAspectRatioByPage[pageIndex], known > 0.05 {
            aspect = max(0.08, min(known, 5.0))
        } else {
            aspect = CGFloat(max(0.55, min(gallery.coverAspectRatio, 1.45)))
        }
        return max(200, min((safeWidth / aspect).rounded(), safeWidth * 12))
    }

    private func handleWebtoonImageSized(pageIndex: Int, imageSize: CGSize) {
        guard readingDirection.isVertical, imageSize.width > 0, imageSize.height > 0 else { return }
        let width = max(1, collectionView.bounds.width)
        let newAspect = imageSize.width / imageSize.height
        let logicalIdx = ReaderSlotBuilder.slotIndex(containing: pageIndex, in: slots)
        let oldHeight = verticalItemHeight(forLogicalSlot: logicalIdx, width: width)
        knownAspectRatioByPage[pageIndex] = newAspect
        let newHeight = verticalItemHeight(forLogicalSlot: logicalIdx, width: width)
        let delta = newHeight - oldHeight
        guard abs(delta) >= 1.0 else { return }

        let displayIdx = displayIndex(forLogicalSlot: logicalIdx)
        let indexPath = IndexPath(item: displayIdx, section: 0)
        let shouldCompensateOffset: Bool
        if let attrs = collectionView.layoutAttributesForItem(at: indexPath) {
            shouldCompensateOffset = attrs.frame.minY < collectionView.contentOffset.y - 0.5
        } else {
            shouldCompensateOffset = logicalIdx < currentLogicalSlotIndex
        }
        if shouldCompensateOffset {
            pendingWebtoonOffsetDeltaY += delta
        }

        guard !hasScheduledWebtoonLayoutFlush else { return }
        hasScheduledWebtoonLayoutFlush = true
        DispatchQueue.main.async { [weak self] in
            guard let self, self.readingDirection.isVertical else { return }
            self.hasScheduledWebtoonLayoutFlush = false
            let offsetDelta = self.pendingWebtoonOffsetDeltaY
            self.pendingWebtoonOffsetDeltaY = 0
            let previousOffsetY = self.collectionView.contentOffset.y

            UIView.performWithoutAnimation {
                let context = UICollectionViewFlowLayoutInvalidationContext()
                context.invalidateFlowLayoutDelegateMetrics = true
                context.invalidateFlowLayoutAttributes = true
                self.collectionView.collectionViewLayout.invalidateLayout(with: context)
                if abs(offsetDelta) >= 0.5 {
                    self.collectionView.layoutIfNeeded()
                    let maxOffsetY = max(0, self.collectionView.contentSize.height - self.collectionView.bounds.height)
                    let adjustedY = min(max(0, previousOffsetY + offsetDelta), maxOffsetY)
                    if abs(self.collectionView.contentOffset.y - adjustedY) > 0.5 || abs(self.collectionView.contentOffset.x) > 0.01 {
                        self.collectionView.contentOffset = CGPoint(x: 0, y: adjustedY)
                    }
                }
            }
        }
    }

    private func makeCollectionLayout() -> UICollectionViewLayout {
        if readingDirection.isVertical {
            // Deterministic flow layout (zero Auto Layout self-sizing thrashing) with exact
            // cached per-page aspect heights and scroll-anchored height updates.
            let flow = UICollectionViewFlowLayout()
            flow.scrollDirection = .vertical
            flow.estimatedItemSize = .zero
            flow.minimumInteritemSpacing = 0
            flow.minimumLineSpacing = CGFloat(max(0, webtoonPageSpacing))
            flow.sectionInset = .zero
            return flow
        }

        // Full-viewport horizontal paging (RTL, LTR, Dual-Page RTL, Dual-Page LTR)
        let config = UICollectionViewCompositionalLayoutConfiguration()
        config.scrollDirection = .horizontal
        config.interSectionSpacing = 0

        return UICollectionViewCompositionalLayout(sectionProvider: { _, _ in
            let itemSize = NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1.0),
                heightDimension: .fractionalHeight(1.0)
            )
            let item = NSCollectionLayoutItem(layoutSize: itemSize)
            let group = NSCollectionLayoutGroup.horizontal(layoutSize: itemSize, subitems: [item])
            let section = NSCollectionLayoutSection(group: group)
            section.interGroupSpacing = 0
            return section
        }, configuration: config)
    }

    private func scrollToLogicalSlot(_ logicalIndex: Int, animated: Bool) {
        guard !slots.isEmpty else { return }
        let displayIdx = displayIndex(forLogicalSlot: logicalIndex)
        let indexPath = IndexPath(item: displayIdx, section: 0)
        let position: UICollectionView.ScrollPosition = readingDirection.isVertical ? .top : .centeredHorizontally
        collectionView.scrollToItem(at: indexPath, at: position, animated: animated)
    }

    private func stepLogicalSlot(by delta: Int) {
        let next = max(0, min(currentLogicalSlotIndex + delta, max(0, slots.count - 1)))
        guard next != currentLogicalSlotIndex else { return }
        let animated = !UIAccessibility.isReduceMotionEnabled
        currentLogicalSlotIndex = next
        isProgrammaticScrollInFlight = animated
        scrollToLogicalSlot(next, animated: animated)
        notifyCurrentPage()
    }

    private func notifyCurrentPage() {
        guard slots.indices.contains(currentLogicalSlotIndex) else { return }
        let pageIndex = slots[currentLogicalSlotIndex].primaryPageIndex
        onPageChanged?(pageIndex)

        let displayIdx = displayIndex(forLogicalSlot: currentLogicalSlotIndex)
        if let cell = collectionView.cellForItem(at: IndexPath(item: displayIdx, section: 0)) as? ReaderPageCell {
            onOfflineStatusChanged?(cell.isOfflineLocal)
        }
    }

    // MARK: - Gesture Arbitration

    @objc private func handleSingleTap(_ recognizer: UITapGestureRecognizer) {
        // While zoomed, taps toggle HUD instead of accidentally turning pages
        if isZoomLocked {
            onToggleHUD?()
            return
        }

        let point = recognizer.location(in: view)
        let width = max(1, view.bounds.width)
        let height = max(1, view.bounds.height)
        let nx = point.x / width
        let ny = point.y / height

        switch tapZonePreset {
        case .standard:
            if nx >= 0.25 && nx <= 0.75 {
                onToggleHUD?()
            } else if readingDirection.isVertical {
                stepLogicalSlot(by: nx < 0.25 ? -1 : 1)
            } else if readingDirection.isRTL {
                stepLogicalSlot(by: nx < 0.25 ? 1 : -1)
            } else {
                stepLogicalSlot(by: nx < 0.25 ? -1 : 1)
            }

        case .oneHandedRight:
            if ny > 0.68 || nx > 0.65 {
                stepLogicalSlot(by: 1)
            } else if nx < 0.28 {
                stepLogicalSlot(by: -1)
            } else {
                onToggleHUD?()
            }

        case .oneHandedLeft:
            if ny > 0.68 || nx < 0.35 {
                stepLogicalSlot(by: 1)
            } else if nx > 0.72 {
                stepLogicalSlot(by: -1)
            } else {
                onToggleHUD?()
            }

        case .vertical:
            if ny < 0.30 {
                stepLogicalSlot(by: -1)
            } else if ny > 0.70 {
                stepLogicalSlot(by: 1)
            } else {
                onToggleHUD?()
            }
        }
    }

    @objc private func handleDismissPan(_ recognizer: UIPanGestureRecognizer) {
        let translation = recognizer.translation(in: view)
        let velocity = recognizer.velocity(in: view)

        switch recognizer.state {
        case .changed:
            let downward = max(0, translation.y)
            let progress = min(1.0, downward / 220.0)
            collectionView.transform = CGAffineTransform(translationX: 0, y: downward)
                .scaledBy(x: 1.0 - progress * 0.08, y: 1.0 - progress * 0.08)
            view.backgroundColor = backdropUIColor().withAlphaComponent(max(0.2, 1.0 - progress * 0.75))
        case .ended, .cancelled:
            if translation.y > 120 || velocity.y > 750 {
                onRequestDismiss?()
            } else {
                let duration = UIAccessibility.isReduceMotionEnabled ? 0.12 : 0.24
                UIView.animate(withDuration: duration) {
                    self.collectionView.transform = .identity
                    self.applyBackdrop()
                }
            }
        default:
            break
        }
    }

    private var isAnyVisibleCellZoomed: Bool {
        collectionView.visibleCells.contains { ($0 as? ReaderPageCell)?.isZoomed == true }
    }

    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if gestureRecognizer === singleTapRecognizer, touch.view is UIControl {
            return false
        }
        return true
    }

    public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === dismissPanRecognizer {
            // Strictly disabled when zoomed or in continuous vertical webtoon mode
            guard !readingDirection.isVertical, !isZoomLocked, !isAnyVisibleCellZoomed else {
                return false
            }
            let velocity = dismissPanRecognizer.velocity(in: view)
            return velocity.y > 0 && abs(velocity.y) > abs(velocity.x) * 1.25
        }
        return true
    }

    // MARK: - UICollectionViewDataSource & Delegate

    public func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        slots.count
    }

    public func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        guard let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: ReaderPageCell.reuseIdentifier,
            for: indexPath
        ) as? ReaderPageCell else {
            return UICollectionViewCell()
        }

        let logicalIdx = logicalSlotIndex(forDisplayIndex: indexPath.item)
        let slot = slots[logicalIdx]

        // Wire callbacks before configure so synchronous RAM-cache hits report aspect ratio & offline status cleanly.
        cell.onWebtoonImageSized = { [weak self] pageIndex, imageSize in
            self?.handleWebtoonImageSized(pageIndex: pageIndex, imageSize: imageSize)
        }

        // Single-tap strictly waits for focal double-tap to fail (register once per cell instance)
        if !cell.hasRegisteredSingleTapDependency {
            singleTapRecognizer.require(toFail: cell.doubleTapRecognizer)
            cell.hasRegisteredSingleTapDependency = true
        }

        // Zoomed-pan lock: disables outer collection view scroll whenever zoomed > 1.02
        cell.onZoomStateChanged = { [weak self] zoomed, scale in
            guard let self else { return }
            self.isZoomLocked = zoomed || self.isAnyVisibleCellZoomed
            self.collectionView.isScrollEnabled = !self.isZoomLocked
            self.onZoomStateChanged?(self.isZoomLocked, scale)
        }

        cell.onOfflineResolved = { [weak self] isOffline in
            guard let self else { return }
            if logicalIdx == self.currentLogicalSlotIndex {
                self.onOfflineStatusChanged?(isOffline)
            }
        }

        cell.onAccessibilityStepPage = { [weak self] delta in
            self?.stepLogicalSlot(by: delta)
        }
        cell.onAccessibilityToggleHUD = { [weak self] in
            self?.onToggleHUD?()
        }
        cell.onAccessibilityClose = { [weak self] in
            self?.onRequestDismiss?()
        }

        cell.configure(
            gallery: gallery,
            slot: slot,
            direction: readingDirection,
            preloadAhead: preloadAheadCount,
            pageFitMode: pageFitMode,
            preferOriginal: preferOriginalImage,
            pageCache: pageCache,
            downloadEngine: downloadEngine,
            service: service,
            fetchPageWithOptions: fetchPageWithOptions,
            l10n: l10n
        )

        return cell
    }

    public func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        let width = max(1, collectionView.bounds.width)
        if readingDirection.isVertical {
            let logicalIdx = logicalSlotIndex(forDisplayIndex: indexPath.item)
            return CGSize(width: width, height: verticalItemHeight(forLogicalSlot: logicalIdx, width: width))
        }
        return CGSize(width: width, height: max(1, collectionView.bounds.height))
    }

    // MARK: - Off-Main-Thread Page Prefetching

    public func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        let gallery = self.gallery
        let pageCache = self.pageCache
        let downloadEngine = self.downloadEngine
        let service = self.service
        let fetchPageWithOptions = self.fetchPageWithOptions
        let preloadAhead = self.preloadAheadCount
        let preferOriginal = self.preferOriginalImage
        let maxPixelSize = preferOriginal ? 4096 : ReaderRenderedImageCache.defaultMaxPixelSize
        let allowSynthetic = (service.mode == .mockSanitized || gallery.token.hasPrefix("mocktok"))

        for indexPath in indexPaths {
            let logicalIdx = logicalSlotIndex(forDisplayIndex: indexPath.item)
            guard slots.indices.contains(logicalIdx) else { continue }
            for pageIndex in slots[logicalIdx].pageIndices {
                guard prefetchTasksByPage[pageIndex] == nil else { continue }
                if ReaderRenderedImageCache.shared.image(galleryID: gallery.id, pageIndex: pageIndex, isOffline: true, preferOriginal: preferOriginal) != nil
                    || ReaderRenderedImageCache.shared.image(galleryID: gallery.id, pageIndex: pageIndex, isOffline: false, preferOriginal: preferOriginal) != nil {
                    continue
                }

                let task = Task(priority: .utility) { [weak self] in
                    defer {
                        Task { @MainActor [weak self] in
                            self?.prefetchTasksByPage.removeValue(forKey: pageIndex)
                        }
                    }
                    let offlineLookup: @Sendable (String, Int) async -> ComicPageAsset? = { gID, pIdx in
                        await downloadEngine.localPageAsset(galleryID: gID, pageIndex: pIdx)
                    }
                    do {
                        let asset: ComicPageAsset
                        if preferOriginal, let optionsFetcher = fetchPageWithOptions {
                            if let offline = await offlineLookup(gallery.id, pageIndex) {
                                asset = offline
                            } else {
                                asset = try await optionsFetcher(pageIndex, false, true)
                            }
                        } else {
                            asset = try await pageCache.page(
                                galleryID: gallery.id,
                                pageIndex: pageIndex,
                                totalPages: gallery.pageCount,
                                preloadAhead: preloadAhead,
                                service: service,
                                offlineLookup: offlineLookup
                            )
                        }
                        try Task.checkCancellation()
                        let decoded = await Task.detached(priority: .utility) { () -> UIImage? in
                            if Task.isCancelled { return nil }
                            return ReaderRenderedImageCache.decodeOrRenderPage(
                                asset: asset,
                                galleryTitle: gallery.title,
                                categoryLabel: gallery.category.displayName,
                                languageLabel: gallery.language,
                                paletteHexes: gallery.coverPalette,
                                totalPages: gallery.pageCount,
                                aspectRatio: gallery.coverAspectRatio,
                                maxPixelSize: maxPixelSize,
                                allowSyntheticFallback: allowSynthetic
                            )
                        }.value
                        guard let decoded, !Task.isCancelled else { return }
                        await MainActor.run { [weak self] in
                            ReaderRenderedImageCache.shared.store(
                                decoded,
                                galleryID: gallery.id,
                                pageIndex: asset.pageIndex,
                                isOffline: asset.isOfflineLocal,
                                preferOriginal: preferOriginal
                            )
                            self?.handleWebtoonImageSized(pageIndex: asset.pageIndex, imageSize: decoded.size)
                        }
                    } catch {
                        // Prefetch failures are non-fatal; visible cell load surfaces errors cleanly.
                    }
                }
                prefetchTasksByPage[pageIndex] = task
            }
        }
    }

    public func collectionView(_ collectionView: UICollectionView, cancelPrefetchingForItemsAt indexPaths: [IndexPath]) {
        for indexPath in indexPaths {
            let logicalIdx = logicalSlotIndex(forDisplayIndex: indexPath.item)
            guard slots.indices.contains(logicalIdx) else { continue }
            for pageIndex in slots[logicalIdx].pageIndices {
                prefetchTasksByPage.removeValue(forKey: pageIndex)?.cancel()
            }
        }
    }

    public func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        isProgrammaticScrollInFlight = false
        onUserDidDrag?()
    }

    public func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        isProgrammaticScrollInFlight = false
        syncVisibleSlotFromScrollPosition()
    }

    public func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        isProgrammaticScrollInFlight = false
        syncVisibleSlotFromScrollPosition()
    }

    public func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate {
            syncVisibleSlotFromScrollPosition()
        }
    }

    public func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if readingDirection.isVertical {
            if abs(scrollView.contentOffset.x) > 0.01 {
                scrollView.contentOffset.x = 0
            }
            if !isProgrammaticScrollInFlight {
                syncVisibleSlotFromScrollPosition()
            }
        }
    }

    private func syncVisibleSlotFromScrollPosition() {
        guard !slots.isEmpty else { return }
        let centerPoint = CGPoint(
            x: collectionView.contentOffset.x + collectionView.bounds.width * 0.5,
            y: collectionView.contentOffset.y + collectionView.bounds.height * 0.5
        )
        if let indexPath = collectionView.indexPathForItem(at: centerPoint) {
            let logicalIdx = logicalSlotIndex(forDisplayIndex: indexPath.item)
            if logicalIdx != currentLogicalSlotIndex {
                currentLogicalSlotIndex = logicalIdx
                notifyCurrentPage()
            }
        }
    }
}

// MARK: - SwiftUI Bridge (`UIViewControllerRepresentable`)

public struct CompositionalReaderRepresentable: UIViewControllerRepresentable {
    public let gallery: GallerySummary
    public let readingDirection: ReadingDirection
    public let separateLandscapeDirection: Bool
    public let landscapeDirection: ReadingDirection
    public let firstPageAloneInSpread: Bool
    public let readerBackdrop: ReaderBackdrop
    public let preloadAheadCount: Int
    public let tapZonePreset: ReaderTapZonePreset
    public let pageFitMode: ReaderPageFitMode
    public let webtoonPageSpacing: Int
    public let preferOriginalImage: Bool
    public let pageCache: BoundedPageCache
    public let downloadEngine: OfflineDownloadEngine
    public let service: any ComicServiceProtocol
    public let fetchPageWithOptions: (@Sendable (Int, Bool, Bool) async throws -> ComicPageAsset)?
    @Environment(\.appL10n) private var appL10n

    @Binding public var currentPageIndex: Int
    @Binding public var isHUDVisible: Bool
    @Binding public var activeZoomScale: CGFloat
    @Binding public var isCurrentPageOffline: Bool
    @Binding public var effectiveReadingDirection: ReadingDirection

    public let jumpCommandToken: Int
    public let resetZoomToken: Int
    public let reloadPageToken: Int
    public let autoReadStepToken: Int
    public let onUserDidDrag: () -> Void
    public let onAutoReadReachedEnd: () -> Void
    public let onDismiss: () -> Void

    public func makeUIViewController(context: Context) -> CompositionalReaderViewController {
        let controller = CompositionalReaderViewController(
            gallery: gallery,
            initialPageIndex: currentPageIndex,
            readingDirection: readingDirection,
            separateLandscapeDirection: separateLandscapeDirection,
            landscapeDirection: landscapeDirection,
            firstPageAloneInSpread: firstPageAloneInSpread,
            readerBackdrop: readerBackdrop,
            preloadAheadCount: preloadAheadCount,
            tapZonePreset: tapZonePreset,
            pageFitMode: pageFitMode,
            webtoonPageSpacing: webtoonPageSpacing,
            preferOriginalImage: preferOriginalImage,
            pageCache: pageCache,
            downloadEngine: downloadEngine,
            service: service,
            fetchPageWithOptions: fetchPageWithOptions
        )
        controller.setLocalization(appL10n)
        controller.onPageChanged = { page in
            if currentPageIndex != page {
                currentPageIndex = page
            }
        }
        controller.onToggleHUD = {
            isHUDVisible.toggle()
        }
        controller.onZoomStateChanged = { _, scale in
            activeZoomScale = scale
        }
        controller.onOfflineStatusChanged = { isOffline in
            if isCurrentPageOffline != isOffline {
                isCurrentPageOffline = isOffline
            }
        }
        controller.onEffectiveDirectionChanged = { dir in
            if effectiveReadingDirection != dir {
                effectiveReadingDirection = dir
            }
        }
        controller.onUserDidDrag = onUserDidDrag
        controller.onAutoReadReachedEnd = onAutoReadReachedEnd
        controller.onRequestDismiss = onDismiss
        return controller
    }

    public func updateUIViewController(_ uiViewController: CompositionalReaderViewController, context: Context) {
        uiViewController.setLocalization(appL10n)
        uiViewController.onUserDidDrag = onUserDidDrag
        uiViewController.onAutoReadReachedEnd = onAutoReadReachedEnd
        uiViewController.onRequestDismiss = onDismiss
        uiViewController.updateConfiguration(
            readingDirection: readingDirection,
            separateLandscapeDirection: separateLandscapeDirection,
            landscapeDirection: landscapeDirection,
            firstPageAloneInSpread: firstPageAloneInSpread,
            readerBackdrop: readerBackdrop,
            preloadAheadCount: preloadAheadCount,
            tapZonePreset: tapZonePreset,
            pageFitMode: pageFitMode,
            webtoonPageSpacing: webtoonPageSpacing,
            preferOriginalImage: preferOriginalImage,
            service: service,
            fetchPageWithOptions: fetchPageWithOptions,
            requestedPageIndex: currentPageIndex
        )
        if context.coordinator.lastJumpCommandToken != jumpCommandToken {
            context.coordinator.lastJumpCommandToken = jumpCommandToken
            uiViewController.jumpToPage(currentPageIndex, animated: !UIAccessibility.isReduceMotionEnabled)
        }
        if context.coordinator.lastResetZoomToken != resetZoomToken {
            context.coordinator.lastResetZoomToken = resetZoomToken
            uiViewController.resetActiveCellZoom()
        }
        if context.coordinator.lastReloadPageToken != reloadPageToken {
            context.coordinator.lastReloadPageToken = reloadPageToken
            uiViewController.reloadCurrentVisiblePage(switchAlternateNode: true)
        }
        if context.coordinator.lastAutoReadStepToken != autoReadStepToken {
            context.coordinator.lastAutoReadStepToken = autoReadStepToken
            uiViewController.advancePageForAutoRead()
        }
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(
            lastJumpCommandToken: jumpCommandToken,
            lastResetZoomToken: resetZoomToken,
            lastReloadPageToken: reloadPageToken,
            lastAutoReadStepToken: autoReadStepToken
        )
    }

    public final class Coordinator {
        var lastJumpCommandToken: Int
        var lastResetZoomToken: Int
        var lastReloadPageToken: Int
        var lastAutoReadStepToken: Int

        init(lastJumpCommandToken: Int, lastResetZoomToken: Int, lastReloadPageToken: Int, lastAutoReadStepToken: Int) {
            self.lastJumpCommandToken = lastJumpCommandToken
            self.lastResetZoomToken = lastResetZoomToken
            self.lastReloadPageToken = lastReloadPageToken
            self.lastAutoReadStepToken = lastAutoReadStepToken
        }
    }
}
#endif
