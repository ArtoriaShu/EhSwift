import ComicCore
import SwiftUI

// MARK: - Reusable Gallery Cards (Strict Aspect Framing for Real & Mock Covers)

public struct GalleryCardContent: View {
    @Environment(\.appL10n) private var l10n
    let gallery: GallerySummary
    let density: BrowseDensity
    let showSubtitle: Bool
    let enableTagTranslation: Bool
    let tagTranslationRevision: Int
    let isFavorited: Bool
    let progress: ReadingProgress?
    let downloadStatus: OfflineTaskStatus?
    let showRankBadge: Bool
    let languageLabel: String?
    let heroNamespace: Namespace.ID
    let attachHeroSource: Bool

    public init(
        gallery: GallerySummary,
        density: BrowseDensity,
        showSubtitle: Bool,
        enableTagTranslation: Bool = true,
        tagTranslationRevision: Int = 0,
        isFavorited: Bool,
        progress: ReadingProgress?,
        downloadStatus: OfflineTaskStatus?,
        showRankBadge: Bool = false,
        languageLabel: String? = nil,
        heroNamespace: Namespace.ID,
        attachHeroSource: Bool
    ) {
        self.gallery = gallery
        self.density = density
        self.showSubtitle = showSubtitle
        self.enableTagTranslation = enableTagTranslation
        self.tagTranslationRevision = tagTranslationRevision
        self.isFavorited = isFavorited
        self.progress = progress
        self.downloadStatus = downloadStatus
        self.showRankBadge = showRankBadge
        self.languageLabel = languageLabel
        self.heroNamespace = heroNamespace
        self.attachHeroSource = attachHeroSource
    }

    public var body: some View {
        switch density {
        case .detailedList:
            detailedListRow
        case .compactGrid:
            compactGridCard
        case .waterfall:
            waterfallCard
        }
    }

    private var detailedListRow: some View {
        HStack(alignment: .top, spacing: 12) {
            fixedCoverFrame(width: 86, height: 122, cornerRadius: 10)

            VStack(alignment: .leading, spacing: 6) {
                Text(gallery.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                if showSubtitle, !gallery.subtitle.isEmpty {
                    Text(gallery.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                HStack(spacing: 8) {
                    Text(l10n.categoryTitle(gallery.category))
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .foregroundStyle(Color.categoryAccent(for: gallery.category))
                        .background(Color.categoryAccent(for: gallery.category).opacity(0.14), in: Capsule())

                    Text(gallery.uploader)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                if !gallery.tags.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(gallery.tags.prefix(4)) { tag in
                            Text(TagTranslationService.shared.displayLabel(for: tag, enabled: enableTagTranslation))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
                                .lineLimit(1)
                        }
                    }
                }

                Spacer(minLength: 2)

                HStack(spacing: 10) {
                    Label(String(format: "%.1f", gallery.rating), systemImage: "star.fill")
                        .foregroundStyle(.orange)
                    Text("\(gallery.pageCount) P")
                        .monospacedDigit()
                    Text(languageLabel ?? gallery.language)
                        .lineLimit(1)
                    Spacer()
                    statusIcons
                }
                .font(.caption)
                .foregroundStyle(.secondary)

                if let progress, progress.currentPageIndex > 0 {
                    ProgressView(value: progress.fractionCompleted)
                        .tint(.accentColor)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(gallery.title), \(gallery.category.displayName), \(gallery.pageCount) pages, rated \(String(format: "%.1f", gallery.rating))")
    }

    private var compactGridCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                aspectCoverFrame(ratio: 0.71, cornerRadius: 12)
                VStack {
                    HStack(alignment: .top) {
                        rankBadgeOverlay
                        Spacer(minLength: 4)
                        statusBadgeOverlay
                    }
                    Spacer()
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(gallery.title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: 34, alignment: .topLeading)

                HStack(spacing: 4) {
                    Text(languageLabel ?? gallery.language)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Image(systemName: "star.fill")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                    Text(String(format: "%.1f", gallery.rating))
                        .monospacedDigit()
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 2)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(gallery.title), \(gallery.pageCount) pages, rated \(String(format: "%.1f", gallery.rating))")
    }

    private var waterfallCard: some View {
        let clampedAspect = min(max(gallery.coverAspectRatio, 0.62), 1.25)
        return VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topTrailing) {
                aspectCoverFrame(ratio: clampedAspect, cornerRadius: 12)
                statusBadgeOverlay
            }

            Text(gallery.title)
                .font(.footnote.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack {
                Text(l10n.categoryTitle(gallery.category))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.categoryAccent(for: gallery.category))
                Spacer()
                Text("\(gallery.pageCount) P")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(gallery.title), \(l10n.categoryTitle(gallery.category))")
    }

    @ViewBuilder
    private func aspectCoverFrame(ratio: CGFloat, cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let framed = Color.clear
            .aspectRatio(ratio, contentMode: .fit)
            .overlay {
                SyntheticCoverArtwork(gallery: gallery)
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))

        if attachHeroSource {
            framed.matchedTransitionSource(id: gallery.id, in: heroNamespace)
        } else {
            framed
        }
    }

    @ViewBuilder
    private func fixedCoverFrame(width: CGFloat, height: CGFloat, cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let framed = Color.clear
            .frame(width: width, height: height)
            .overlay {
                SyntheticCoverArtwork(gallery: gallery)
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))

        if attachHeroSource {
            framed.matchedTransitionSource(id: gallery.id, in: heroNamespace)
        } else {
            framed
        }
    }

    @ViewBuilder
    private var rankBadgeOverlay: some View {
        if showRankBadge, let rank = gallery.rankPosition {
            let tint: Color = switch rank {
            case 1: Color(red: 0.96, green: 0.74, blue: 0.14)
            case 2: Color(red: 0.74, green: 0.77, blue: 0.82)
            case 3: Color(red: 0.82, green: 0.50, blue: 0.28)
            default: Color.black.opacity(0.68)
            }
            Text("#\(rank)")
                .font(.caption2.monospacedDigit().weight(.bold))
                .foregroundStyle(rank <= 3 ? .black : .white)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(tint, in: Capsule())
                .padding(6)
        }
    }

    @ViewBuilder
    private var statusBadgeOverlay: some View {
        HStack(spacing: 4) {
            if isFavorited {
                Image(systemName: "heart.fill")
                    .font(.caption2)
                    .foregroundStyle(.pink)
                    .padding(5)
                    .background(.ultraThinMaterial, in: Circle())
            }
            if downloadStatus == .completed {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.caption2)
                    .foregroundStyle(.green)
                    .padding(5)
                    .background(.ultraThinMaterial, in: Circle())
            }
        }
        .padding(6)
    }

    @ViewBuilder
    private var statusIcons: some View {
        HStack(spacing: 6) {
            if isFavorited {
                Image(systemName: "heart.fill").foregroundStyle(.pink)
            }
            if downloadStatus == .completed {
                Image(systemName: "arrow.down.circle.fill").foregroundStyle(.green)
            } else if downloadStatus == .downloading {
                Image(systemName: "arrow.down.circle").foregroundStyle(.blue)
            }
        }
    }
}

public struct GalleryContextMenuPreview: View {
    @Environment(\.appL10n) private var l10n
    let gallery: GallerySummary
    let progress: ReadingProgress?

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Color.clear
                .frame(width: 240, height: 338)
                .overlay {
                    SyntheticCoverArtwork(gallery: gallery)
                }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

            Text(gallery.title)
                .font(.headline)
                .lineLimit(3)
                .frame(width: 240, alignment: .leading)

            HStack {
                Text(l10n.categoryTitle(gallery.category))
                Spacer()
                if let progress, progress.currentPageIndex > 0 {
                    Text(
                        l10n.t(
                            en: "Resume p. \(progress.currentPageIndex + 1)/\(gallery.pageCount)",
                            zhHans: "继续第 \(progress.currentPageIndex + 1)/\(gallery.pageCount) 页",
                            zhHant: "繼續第 \(progress.currentPageIndex + 1)/\(gallery.pageCount) 頁",
                            ja: "\(progress.currentPageIndex + 1)/\(gallery.pageCount) ページから再開"
                        )
                    )
                    .foregroundStyle(.tint)
                } else {
                    Text(
                        l10n.t(
                            en: "\(gallery.pageCount) pages",
                            zhHans: "共 \(gallery.pageCount) 页",
                            zhHant: "共 \(gallery.pageCount) 頁",
                            ja: "\(gallery.pageCount) ページ"
                        )
                    )
                }
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .frame(width: 240)
        }
        .padding(14)
    }
}
