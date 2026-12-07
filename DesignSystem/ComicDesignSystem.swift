import ComicCore
import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

// MARK: - Semantic Motion Tokens (Zero Magic Numbers Across Features)

public enum ComicMotion {
    public static func press(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.08) : .easeOut(duration: 0.10)
    }

    public static func selection(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.12) : .smooth(duration: 0.18)
    }

    public static func toolbar(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.16) : .snappy(duration: 0.22, extraBounce: 0.0)
    }

    public static func navigation(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.20) : .smooth(duration: 0.32)
    }

    public static func hero(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.22) : .spring(duration: 0.38, bounce: 0.08)
    }

    public static func feedback(reduceMotion: Bool) -> Animation {
        reduceMotion ? .linear(duration: 0.12) : .snappy(duration: 0.20, extraBounce: 0.04)
    }

    public static func chromeTransition(edge: Edge, reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .opacity : .move(edge: edge).combined(with: .opacity)
    }
}

// MARK: - Discrete Haptics (UX-06: Only Meaningful Discrete Events)

public enum ComicHaptics {
    @MainActor
    public static func selection() {
        #if os(iOS)
        let generator = UISelectionFeedbackGenerator()
        generator.selectionChanged()
        #elseif os(macOS)
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
        #endif
    }

    @MainActor
    public static func success() {
        #if os(iOS)
        let generator = UINotificationFeedbackGenerator()
        generator.notificationOccurred(.success)
        #elseif os(macOS)
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .default)
        #endif
    }

    @MainActor
    public static func warning() {
        #if os(iOS)
        let generator = UINotificationFeedbackGenerator()
        generator.notificationOccurred(.warning)
        #elseif os(macOS)
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .default)
        #endif
    }

    @MainActor
    public static func lightImpact() {
        #if os(iOS)
        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.impactOccurred()
        #elseif os(macOS)
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .default)
        #endif
    }
}

// MARK: - Restraint-First Liquid Glass Chrome (UX-01: Floating Controls Only)

public struct ComicGlassChromeModifier<S: InsettableShape>: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let shape: S
    let interactive: Bool

    public func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(Color.comicSecondarySystemGroupedBackground.opacity(0.97), in: shape)
                .overlay(shape.strokeBorder(Color.comicSeparator, lineWidth: 0.75))
        } else if #available(iOS 26.0, macOS 26.0, *) {
            content
                .glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        } else {
            content
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5))
        }
    }
}

public extension View {
    func comicGlassChrome<S: InsettableShape>(
        in shape: S = Capsule(),
        interactive: Bool = false
    ) -> some View {
        modifier(ComicGlassChromeModifier(shape: shape, interactive: interactive))
    }

    @ViewBuilder
    func comicTabBarMinimizeOnScroll() -> some View {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            self.tabBarMinimizeBehavior(.onScrollDown)
        } else {
            self
        }
        #else
        self
        #endif
    }

    @ViewBuilder
    func comicAdaptiveZoomTransition(
        sourceID: String,
        in namespace: Namespace.ID,
        isEnabled: Bool
    ) -> some View {
        #if os(iOS)
        if isEnabled {
            self.navigationTransition(.zoom(sourceID: sourceID, in: namespace))
        } else {
            self
        }
        #else
        self
        #endif
    }
}

// MARK: - Responsive Flow Layout (Tags & Dynamic Type XXXL Safe)

public struct ComicFlowLayout: Layout {
    public var horizontalSpacing: CGFloat
    public var verticalSpacing: CGFloat

    public init(horizontalSpacing: CGFloat = 8, verticalSpacing: CGFloat = 8) {
        self.horizontalSpacing = horizontalSpacing
        self.verticalSpacing = verticalSpacing
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let constrainedProposal = ProposedViewSize(width: maxWidth.isFinite ? maxWidth : nil, height: nil)
            let size = subview.sizeThatFits(constrainedProposal)
            if x + size.width > maxWidth, x > 0 {
                x = 0
                y += rowHeight + verticalSpacing
                rowHeight = 0
            }
            rowHeight = max(rowHeight, size.height)
            x += size.width + horizontalSpacing
        }
        return CGSize(width: maxWidth.isFinite ? maxWidth : x, height: y + rowHeight)
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let constrainedProposal = ProposedViewSize(width: bounds.width, height: nil)
            let size = subview.sizeThatFits(constrainedProposal)
            if x + size.width > bounds.maxX, x > bounds.minX {
                x = bounds.minX
                y += rowHeight + verticalSpacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: min(size.width, bounds.width), height: size.height))
            rowHeight = max(rowHeight, size.height)
            x += size.width + horizontalSpacing
        }
    }
}

// MARK: - Color Palette Helpers & Non-Explicit Procedural Artwork

public extension Color {
    init(hexString: String) {
        let cleaned = hexString.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0x1B3B6F
        Scanner(string: cleaned).scanHexInt64(&value)
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }

    static func categoryAccent(for category: GalleryCategory) -> Color {
        switch category {
        case .doujinshi: .red
        case .manga: .orange
        case .artistCG: .yellow
        case .gameCG: .green
        case .western: .teal
        case .nonH: .blue
        case .imageSet: .indigo
        case .cosplay: .purple
        case .asianPorn: .pink
        case .misc: .gray
        }
    }

    static func favoriteSlotColor(_ token: String) -> Color {
        switch token {
        case "blue": .blue
        case "indigo": .indigo
        case "teal": .teal
        case "orange": .orange
        case "green": .green
        case "purple": .purple
        case "pink": .pink
        case "red": .red
        case "yellow": .yellow
        default: .gray
        }
    }
}

public struct SyntheticCoverArtwork: View {
    @Environment(\.appL10n) private var l10n
    let gallery: GallerySummary
    let badgeText: String?
    let showsOverlayLabels: Bool

    public init(gallery: GallerySummary, badgeText: String? = nil, showsOverlayLabels: Bool = true) {
        self.gallery = gallery
        self.badgeText = badgeText
        self.showsOverlayLabels = showsOverlayLabels
    }

    private var primaryColor: Color {
        Color(hexString: gallery.coverPalette.first ?? "#1B3B6F")
    }

    private var secondaryColor: Color {
        Color(hexString: gallery.coverPalette.dropFirst().first ?? "#4E9AF1")
    }

    private var accentColor: Color {
        Color(hexString: gallery.coverPalette.dropFirst(2).first ?? "#F2C14E")
    }

    public var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .bottomLeading) {
                syntheticCanvas
                    .frame(width: proxy.size.width, height: proxy.size.height)

                if let coverURL = gallery.coverURL {
                    AsyncImage(url: coverURL) { phase in
                        if case .success(let image) = phase {
                            image
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                                .frame(width: proxy.size.width, height: proxy.size.height)
                                .clipped()
                        }
                    }
                    .allowsHitTesting(false)
                }

                if showsOverlayLabels {
                    LinearGradient(
                        colors: [.clear, .clear, .black.opacity(gallery.coverURL != nil ? 0.72 : 0.42)],
                        startPoint: .top,
                        endPoint: .bottom
                    )

                    HStack(alignment: .bottom) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(l10n.categoryTitle(gallery.category).uppercased())
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.92))
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                            Text(badgeText ?? "\(gallery.pageCount) P")
                                .font(.caption.monospacedDigit().weight(.bold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 8)
                    .accessibilityHidden(true)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
    }

    private var syntheticCanvas: some View {
        ZStack {
            LinearGradient(
                colors: [primaryColor, secondaryColor],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            GeometryReader { proxy in
                let w = proxy.size.width
                let h = proxy.size.height
                ZStack {
                    Path { p in
                        p.move(to: CGPoint(x: 0, y: h * 0.65))
                        p.addLine(to: CGPoint(x: w, y: h * 0.35))
                        p.addLine(to: CGPoint(x: w, y: h))
                        p.addLine(to: CGPoint(x: 0, y: h))
                        p.closeSubpath()
                    }
                    .fill(.white.opacity(0.09))

                    Circle()
                        .stroke(accentColor.opacity(0.32), lineWidth: 2)
                        .frame(width: min(w, h) * 0.65)
                        .offset(x: w * 0.22, y: -h * 0.16)
                }
            }
        }
    }
}

// MARK: - Real E-Hentai Page Preview Thumbnail View (Supports Standalone WebP & CSS Sprite Cropping)

private actor PreviewSpriteSheetLoader {
    static let shared = PreviewSpriteSheetLoader()

    private struct CachedSheet {
        let image: CGImage
        let byteCost: Int
        var lastAccess: UInt64
    }

    private let maxMemoryBytes: Int = 48 * 1024 * 1024
    private var currentMemoryBytes: Int = 0
    private var accessClock: UInt64 = 0
    private var imageCache: [URL: CachedSheet] = [:]
    private var inFlight: [URL: Task<CGImage?, Never>] = [:]

    init() {
        #if os(iOS)
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { _ in
            Task { await PreviewSpriteSheetLoader.shared.clearAll() }
        }
        #endif
    }

    func clearAll() {
        imageCache.removeAll()
        currentMemoryBytes = 0
    }

    func cgImage(for url: URL) async -> CGImage? {
        if var hit = imageCache[url] {
            accessClock &+= 1
            hit.lastAccess = accessClock
            imageCache[url] = hit
            return hit.image
        }
        if let existing = inFlight[url] { return await existing.value }

        let task = Task<CGImage?, Never> {
            var request = URLRequest(url: url)
            request.setValue("ios-comic-client/1.0", forHTTPHeaderField: "User-Agent")
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  let cg = ComicPlatform.decodeCGImage(from: data) else {
                return nil
            }
            return cg
        }
        inFlight[url] = task
        let result = await task.value
        inFlight.removeValue(forKey: url)
        if let result {
            let cost = max(1, result.bytesPerRow * result.height)
            if cost <= maxMemoryBytes {
                accessClock &+= 1
                if let old = imageCache[url] {
                    currentMemoryBytes = max(0, currentMemoryBytes - old.byteCost)
                }
                imageCache[url] = CachedSheet(image: result, byteCost: cost, lastAccess: accessClock)
                currentMemoryBytes += cost
                while currentMemoryBytes > maxMemoryBytes, !imageCache.isEmpty {
                    guard let lru = imageCache.min(by: { $0.value.lastAccess < $1.value.lastAccess })?.key,
                          let removed = imageCache.removeValue(forKey: lru) else { break }
                    currentMemoryBytes = max(0, currentMemoryBytes - removed.byteCost)
                }
            }
        }
        return result
    }
}

public struct EHPreviewThumbnailView: View {
    let gallery: GallerySummary
    let pageIndex: Int
    let thumbnail: GalleryPreviewThumbnail?

    @State private var renderedImage: CGImage?

    public init(
        gallery: GallerySummary,
        pageIndex: Int,
        thumbnail: GalleryPreviewThumbnail?
    ) {
        self.gallery = gallery
        self.pageIndex = pageIndex
        self.thumbnail = thumbnail
    }

    public var body: some View {
        GeometryReader { proxy in
            ZStack {
                if let renderedImage {
                    Image(decorative: renderedImage, scale: 1.0)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                } else {
                    SyntheticCoverArtwork(gallery: gallery, badgeText: "P\(pageIndex + 1)")
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
        .task(id: thumbnail) {
            renderedImage = nil
            guard let thumbnail else { return }
            guard let cg = await PreviewSpriteSheetLoader.shared.cgImage(for: thumbnail.imageURL) else {
                if !Task.isCancelled { renderedImage = nil }
                return
            }
            guard !Task.isCancelled else { return }
            if thumbnail.isSprite && thumbnail.spriteWidth > 0 && thumbnail.spriteHeight > 0 {
                let rect = CGRect(
                    x: max(0, min(thumbnail.spriteOffsetX, max(0, cg.width - 1))),
                    y: max(0, min(thumbnail.spriteOffsetY, max(0, cg.height - 1))),
                    width: min(thumbnail.spriteWidth, max(1, cg.width - thumbnail.spriteOffsetX)),
                    height: min(thumbnail.spriteHeight, max(1, cg.height - thumbnail.spriteOffsetY))
                )
                if let cropped = cg.cropping(to: rect) {
                    guard !Task.isCancelled else { return }
                    renderedImage = cropped
                    return
                }
            }
            renderedImage = cg
        }
    }
}
