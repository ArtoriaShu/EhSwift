import ComicCore
import SwiftUI

// MARK: - Gallery Detail View (Dynamic Type XXXL, Tag Search/Block, Comments, Preview Grid)

public struct DetailView: View {
    @Bindable var store: AppStore
    let gallery: GallerySummary
    let heroNamespace: Namespace.ID

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var showInspectorSheet = false
    @State private var showAllCommentsSheet = false
    @State private var showArchiveSheet = false
    @State private var showTorrentsSheet = false
    @State private var showStatsSheet = false
    @State private var showRatingSheet = false
    @State private var showAllPreviewsSheet = false
    @State private var showCellularDownloadConfirm = false
    @State private var loadedPreviewBatches: Set<Int> = [0]
    @State private var inflightPreviewBatches: Set<Int> = []
    @State private var pushedVersionGallery: GallerySummary?
    @State private var showFavoriteNoteAlert = false
    @State private var favoriteNoteDraft = ""
    @State private var selectedFavoriteSlot = 0
    @State private var liveComments: [GalleryComment] = []

    public init(store: AppStore, gallery: GallerySummary, heroNamespace: Namespace.ID) {
        self.store = store
        self.gallery = gallery
        self.heroNamespace = heroNamespace
    }

    private var displayGallery: GallerySummary {
        if case .loaded(let detail) = store.detailByID[gallery.id] {
            return detail.summary
        }
        return gallery
    }

    private var previewBatchSize: Int {
        if case .loaded(let detail) = store.detailByID[gallery.id] {
            return max(1, detail.pagesPerPreviewBatch)
        }
        return 20
    }

    private var previewThumbnails: [Int: GalleryPreviewThumbnail] {
        if case .loaded(let detail) = store.detailByID[gallery.id] {
            return detail.previewThumbnails
        }
        return [:]
    }

    private var versionLinks: [GalleryVersionLink] {
        if case .loaded(let detail) = store.detailByID[gallery.id] {
            return detail.versionLinks
        }
        return []
    }

    private var currentProgress: ReadingProgress? {
        store.readingProgress[gallery.id]
    }

    private var favoriteRecord: FavoriteRecord? {
        store.favorites[gallery.id]
    }

    private var offlineTask: OfflineDownloadTask? {
        store.offlineTasks.first(where: { $0.id == gallery.id })
    }

    private var effectiveComments: [GalleryComment] {
        if !liveComments.isEmpty { return liveComments }
        if case .loaded(let detail) = store.detailByID[gallery.id], !detail.summary.comments.isEmpty {
            return detail.summary.comments
        }
        return gallery.comments
    }

    private var visibleComments: [GalleryComment] {
        effectiveComments.filter { $0.score >= store.settings.commentScoreThreshold }
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if case .failed(let error) = store.detailByID[gallery.id] {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(store.l10n.serviceErrorMessage(error))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(store.l10n.retry) {
                            Task { await store.loadDetail(for: gallery, forceRefresh: true) }
                        }
                        .font(.caption.weight(.semibold))
                    }
                    .padding(10)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                headerSection
                primaryActionStrip
                metadataSummaryCard
                if !versionLinks.isEmpty {
                    versionLinksSection
                }
                tagsSection
                commentsSection
                previewsSection
            }
            .padding(16)
        }
        .navigationTitle(store.l10n.categoryTitle(gallery.category))
        .comicInlineNavigationTitle()
        .toolbar {
            ToolbarItemGroup(placement: .comicTopBarTrailing) {
                Button {
                    showInspectorSheet = true
                } label: {
                    Label(store.l10n.t(en: "Gallery Info", zhHans: "画廊信息", zhHant: "畫廊資訊", ja: "ギャラリー情報"), systemImage: "info.circle")
                }

                ShareLink(
                    item: "ios-comic-client://gallery/\(gallery.id)/\(gallery.token)",
                    subject: Text(gallery.title)
                ) {
                    Label(store.l10n.t(en: "Share", zhHans: "分享", zhHant: "分享", ja: "共有"), systemImage: "square.and.arrow.up")
                }

                Menu {
                    Button(store.l10n.t(en: "Rate Gallery", zhHans: "给画廊评分", zhHant: "給畫廊評分", ja: "ギャラリーを評価"), systemImage: "star") {
                        showRatingSheet = true
                    }
                    Button(store.l10n.archiveDownload, systemImage: "archivebox") {
                        showArchiveSheet = true
                    }
                    Button(store.l10n.t(en: "Torrents", zhHans: "BT 种子列表", zhHant: "BT 種子清單", ja: "トレント"), systemImage: "arrow.down.doc") {
                        showTorrentsSheet = true
                    }
                    Button(store.l10n.t(en: "Gallery Stats", zhHans: "画廊统计", zhHant: "畫廊統計", ja: "ギャラリー統計"), systemImage: "chart.bar.xaxis") {
                        showStatsSheet = true
                    }
                    Button(store.l10n.refresh, systemImage: "arrow.clockwise") {
                        Task { await store.loadDetail(for: gallery, forceRefresh: true) }
                    }
                    Button(
                        store.l10n.t(
                            en: "Block Uploader \"\(displayGallery.uploader)\"",
                            zhHans: "屏蔽上传者「\(displayGallery.uploader)」",
                            zhHant: "封鎖上傳者「\(displayGallery.uploader)」",
                            ja: "投稿者「\(displayGallery.uploader)」をブロック"
                        ),
                        systemImage: "hand.raised",
                        role: .destructive
                    ) {
                        Task { await store.addBlockRule(kind: .uploaderExact, pattern: displayGallery.uploader) }
                    }
                } label: {
                    Label(store.l10n.t(en: "More Actions", zhHans: "更多操作", zhHant: "更多操作", ja: "その他"), systemImage: "ellipsis.circle")
                }
            }
        }
        .task(id: gallery.id) {
            await store.loadDetail(for: gallery)
            if case .loaded(let detail) = store.detailByID[gallery.id], !detail.summary.comments.isEmpty {
                liveComments = detail.summary.comments
            }
        }
        .onChange(of: store.isAppLocked) { _, locked in
            guard locked else { return }
            showInspectorSheet = false
            showArchiveSheet = false
            showTorrentsSheet = false
            showStatsSheet = false
            showRatingSheet = false
            showAllCommentsSheet = false
            showAllPreviewsSheet = false
            showCellularDownloadConfirm = false
            showFavoriteNoteAlert = false
        }
        .sheet(isPresented: $showInspectorSheet) {
            GalleryInspectorSheet(gallery: displayGallery, l10n: store.l10n)
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showArchiveSheet) {
            ArchiveDownloadSheetView(store: store, gallery: displayGallery)
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showTorrentsSheet) {
            GalleryTorrentsSheetView(store: store, gallery: displayGallery)
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showStatsSheet) {
            GalleryStatsSheetView(store: store, gallery: displayGallery)
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showRatingSheet) {
            GalleryRatingSheetView(store: store, gallery: displayGallery) {
                Task { await store.loadDetail(for: gallery, forceRefresh: true) }
            }
            .presentationDetents([.height(300)])
        }
        .sheet(isPresented: $showAllCommentsSheet) {
            GalleryCommentsSheetView(
                store: store,
                gallery: displayGallery,
                comments: Binding(
                    get: { effectiveComments },
                    set: { liveComments = $0 }
                )
            )
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showAllPreviewsSheet) {
            ComicSheetContainer(
                title: "\(store.l10n.t(en: "All Previews", zhHans: "全部预览", zhHant: "全部預覽", ja: "全プレビュー")) (\(displayGallery.pageCount))",
                minWidth: 640,
                idealWidth: 760,
                minHeight: 520,
                idealHeight: 680
            ) {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 94), spacing: 8)], spacing: 10) {
                        ForEach(0..<displayGallery.pageCount, id: \.self) { index in
                            previewThumbnailButton(pageIndex: index) {
                                showAllPreviewsSheet = false
                                store.openReader(for: displayGallery, startPage: index)
                            }
                            .onAppear {
                                let batchIndex = index / previewBatchSize
                                if batchIndex > 0 && !loadedPreviewBatches.contains(batchIndex) && !inflightPreviewBatches.contains(batchIndex) {
                                    inflightPreviewBatches.insert(batchIndex)
                                    Task {
                                        let loaded = await store.loadPreviewThumbnails(for: displayGallery, previewPage: batchIndex)
                                        inflightPreviewBatches.remove(batchIndex)
                                        if loaded[index] != nil || !loaded.isEmpty {
                                            loadedPreviewBatches.insert(batchIndex)
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .padding(16)
                }
            } trailingFooter: {
                Button(store.l10n.done) { showAllPreviewsSheet = false }
                    #if os(macOS)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.cancelAction)
                    #endif
            }
            .presentationDetents([.large])
        }
        .navigationDestination(item: $pushedVersionGallery) { target in
            DetailView(store: store, gallery: target, heroNamespace: heroNamespace)
                .comicHideTabBar()
        }
        .alert(
            store.l10n.t(en: "Cellular Network Warning", zhHans: "正在使用蜂窝网络", zhHant: "正在使用行動網路", ja: "モバイル通信の確認"),
            isPresented: $showCellularDownloadConfirm
        ) {
            Button(store.l10n.cancel, role: .cancel) {}
            Button(store.l10n.t(en: "Download Anyway", zhHans: "继续离线下载", zhHant: "繼續離線下載", ja: "このままダウンロード")) {
                Task { await store.startOfflineDownload(gallery: displayGallery, bypassCellularWarning: true) }
            }
        } message: {
            Text(store.l10n.t(en: "You are on cellular data. Starting an offline download may consume significant mobile data.", zhHans: "当前处于 4G/5G 蜂窝网络，下载整本画廊可能消耗较多流量，是否继续？", zhHant: "目前處於行動網路，下載整本畫廊可能消耗較多流量，是否繼續？", ja: "モバイルデータ通信中です。ダウンロードすると通信量を消費します。"))
        }
        .alert(
            store.l10n.t(en: "Favorite Note", zhHans: "收藏备注", zhHant: "收藏備註", ja: "お気に入りメモ"),
            isPresented: $showFavoriteNoteAlert
        ) {
            TextField(store.l10n.t(en: "Optional note", zhHans: "可选备注", zhHant: "選填備註", ja: "メモ（任意）"), text: $favoriteNoteDraft)
            Button(store.l10n.cancel, role: .cancel) {}
            Button(store.l10n.save) {
                let slot = selectedFavoriteSlot
                let note = favoriteNoteDraft
                Task { await store.setFavorite(gallery: gallery, categoryIndex: slot, note: note) }
            }
        } message: {
            Text(
                store.l10n.t(
                    en: "Save to \(store.favoriteCategoryName(for: selectedFavoriteSlot)) (stored locally).",
                    zhHans: "保存到「\(store.favoriteCategoryName(for: selectedFavoriteSlot))」（本地收藏）。",
                    zhHant: "儲存到「\(store.favoriteCategoryName(for: selectedFavoriteSlot))」（本機收藏）。",
                    ja: "「\(store.favoriteCategoryName(for: selectedFavoriteSlot))」に保存します（ローカル）。"
                )
            )
        }
    }

    // MARK: - Responsive Header (Portrait Left Cover + Right Metadata; Stacks Only at Accessibility Sizes)

    @ViewBuilder
    private var headerSection: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 12) {
                coverArtView
                    .frame(width: 170, height: 240)
                headerTextColumn
            }
        } else {
            HStack(alignment: .top, spacing: 14) {
                coverArtView
                    .frame(width: 124, height: 176)
                headerTextColumn
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var coverArtView: some View {
        SyntheticCoverArtwork(gallery: gallery)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .accessibilityLabel("Cover artwork for \(gallery.title)")
    }

    private var headerTextColumn: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(displayGallery.title)
                .font(.title3.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)

            if store.settings.showJapaneseSubtitle, !displayGallery.subtitle.isEmpty {
                Text(displayGallery.subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button {
                Task { await store.submitSearchQuery("uploader:\(displayGallery.uploader)", navigateToBrowse: true) }
            } label: {
                Label(displayGallery.uploader, systemImage: "person.crop.circle")
                    .font(.footnote.weight(.medium))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.tint)

            HStack(spacing: 10) {
                Text(store.l10n.categoryTitle(displayGallery.category))
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .foregroundStyle(Color.categoryAccent(for: displayGallery.category))
                    .background(Color.categoryAccent(for: displayGallery.category).opacity(0.15), in: Capsule())

                Button {
                    showRatingSheet = true
                } label: {
                    Label(
                        displayGallery.ratingCount > 0
                            ? String(format: "%.2f (%d)", displayGallery.rating, displayGallery.ratingCount)
                            : String(format: "%.1f", displayGallery.rating),
                        systemImage: "star.fill"
                    )
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.orange)
                }
                .buttonStyle(.plain)
            }

            if let fav = favoriteRecord {
                let localSuffix = store.l10n.t(en: " · Local", zhHans: " · 本地", zhHant: " · 本機", ja: " · ローカル")
                Label(
                    "\(store.favoriteCategoryName(for: fav.categoryIndex))\(fav.isSyncedWithRemote ? "" : localSuffix)",
                    systemImage: "heart.fill"
                )
                .font(.caption)
                .foregroundStyle(.pink)
            }
        }
    }

    // MARK: - Action Strip (Read / Resume, Favorite 10-Slot Menu, User-Initiated Offline Save)

    private var primaryActionStrip: some View {
        HStack(spacing: 10) {
            Button {
                store.openReader(for: displayGallery)
            } label: {
                let label: String = if let p = currentProgress, p.currentPageIndex > 0 {
                    store.l10n.resumePage(p.currentPageIndex + 1)
                } else {
                    store.l10n.startReading
                }
                Label(label, systemImage: "book.pages")
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)

            favoriteActionControl

            offlineActionButton
        }
    }

    @ViewBuilder
    private var favoriteActionControl: some View {
        if let defaultSlot = store.settings.defaultFavoriteSlot {
            Menu {
                favoriteMenuItems
            } label: {
                Image(systemName: favoriteRecord != nil ? "heart.fill" : "heart")
                    .frame(width: 24, height: 24)
            } primaryAction: {
                ComicHaptics.selection()
                Task {
                    if case .authorized = store.sessionStatus {
                        _ = await store.setCloudFavorite(gallery: displayGallery, categoryIndex: defaultSlot)
                    } else {
                        await store.setFavorite(gallery: displayGallery, categoryIndex: defaultSlot)
                    }
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .tint(favoriteRecord != nil ? .pink : .accentColor)
            .accessibilityLabel("One-tap save to default favorite slot, hold for all slots")
        } else {
            Menu {
                favoriteMenuItems
            } label: {
                Image(systemName: favoriteRecord != nil ? "heart.fill" : "heart")
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .tint(favoriteRecord != nil ? .pink : .accentColor)
            .accessibilityLabel(favoriteRecord != nil ? "Manage Favorite" : "Add to Favorites")
        }
    }

    @ViewBuilder
    private var favoriteMenuItems: some View {
        if case .authorized = store.sessionStatus {
            Section(store.l10n.cloudScope) {
                ForEach(store.cloudFavoriteCategories.isEmpty ? store.favoriteCategories : store.cloudFavoriteCategories) { cat in
                    Button {
                        Task { _ = await store.setCloudFavorite(gallery: displayGallery, categoryIndex: cat.index) }
                    } label: {
                        Label(store.l10n.favoriteCategoryDisplayName(cat), systemImage: "icloud.and.arrow.up")
                    }
                }
                Button(store.l10n.t(en: "Remove from Cloud", zhHans: "从云端移除收藏", zhHant: "從雲端移除收藏", ja: "クラウドから削除"), role: .destructive) {
                    Task { _ = await store.setCloudFavorite(gallery: displayGallery, categoryIndex: nil) }
                }
            }
        }

        Section(store.l10n.localScope) {
            if favoriteRecord != nil {
                Button(
                    store.l10n.t(en: "Remove Local Favorite", zhHans: "移除本地收藏", zhHant: "移除本機收藏", ja: "ローカルお気に入り解除"),
                    systemImage: "heart.slash",
                    role: .destructive
                ) {
                    Task { await store.toggleFavorite(gallery: displayGallery) }
                }
            }
            ForEach(store.favoriteCategories) { cat in
                Button {
                    Task { await store.setFavorite(gallery: displayGallery, categoryIndex: cat.index) }
                } label: {
                    Label(store.l10n.favoriteCategoryDisplayName(cat), systemImage: favoriteRecord?.categoryIndex == cat.index ? "checkmark" : "heart")
                }
            }
            Button(
                store.l10n.t(en: "Add with Note…", zhHans: "添加并填写备注…", zhHant: "加入並填寫備註…", ja: "メモ付きで追加…"),
                systemImage: "square.and.pencil"
            ) {
                selectedFavoriteSlot = favoriteRecord?.categoryIndex ?? 0
                favoriteNoteDraft = favoriteRecord?.note ?? ""
                showFavoriteNoteAlert = true
            }
        }
    }

    @ViewBuilder
    private var offlineActionButton: some View {
        if let task = offlineTask {
            switch task.status {
            case .completed:
                Button {
                    store.openReader(for: displayGallery)
                } label: {
                    Image(systemName: "checkmark.circle.fill")
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .tint(.green)
                .accessibilityLabel("Saved Offline, Tap to Read")
            case .downloading, .queued:
                Button {
                    Task { await store.pauseOfflineDownload(galleryID: gallery.id) }
                } label: {
                    ProgressView()
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .accessibilityLabel("Downloading Offline, Tap to Pause")
            case .paused, .failed, .cancelled:
                Button {
                    Task { await store.resumeOfflineDownload(galleryID: gallery.id) }
                } label: {
                    Image(systemName: "arrow.clockwise.circle")
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .tint(.orange)
                .accessibilityLabel("Resume Offline Download")
            }
        } else {
            Button {
                if store.settings.warnOnCellularDownload && store.isOnCellularNetwork {
                    showCellularDownloadConfirm = true
                } else {
                    Task { await store.startOfflineDownload(gallery: displayGallery) }
                }
            } label: {
                Image(systemName: "arrow.down.circle")
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .accessibilityLabel("Save Offline")
        }
    }

    // MARK: - Metadata Strip

    private var metadataSummaryCard: some View {
        Button {
            showInspectorSheet = true
        } label: {
            HStack(spacing: 12) {
                metaPill(
                    title: store.l10n.t(en: "Pages", zhHans: "页数", zhHant: "頁數", ja: "ページ数"),
                    value: "\(displayGallery.pageCount)"
                )
                Divider().frame(height: 28)
                metaPill(
                    title: store.l10n.t(en: "Size", zhHans: "大小", zhHant: "大小", ja: "サイズ"),
                    value: displayGallery.fileSizeBytes > 0
                        ? ByteCountFormatter.string(fromByteCount: displayGallery.fileSizeBytes, countStyle: .file)
                        : "—"
                )
                Divider().frame(height: 28)
                metaPill(
                    title: store.l10n.t(en: "Language", zhHans: "语言", zhHant: "語言", ja: "言語"),
                    value: store.l10n.galleryLanguageTitle(displayGallery.language)
                )
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .padding(12)
            .background(Color.comicSecondarySystemGroupedBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens full gallery metadata inspector")
    }

    private func metaPill(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.subheadline.weight(.medium).monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
    }

    // MARK: - Parent / Newer Versions

    private var versionLinksSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(store.l10n.t(en: "Related Versions", zhHans: "关联版本（父画廊 / 更新版）", zhHant: "關聯版本（父畫廊 / 更新版）", ja: "関連バージョン"))
                .font(.headline)

            ForEach(versionLinks) { link in
                Button {
                    Task {
                        switch await store.openGalleryByInput("\(link.galleryID)/\(link.token)") {
                        case .success(let target):
                            if horizontalSizeClass == .regular {
                                store.selectedGallery = target
                            } else {
                                pushedVersionGallery = target
                            }
                        case .failure(let err):
                            store.showToast(store.l10n.serviceErrorMessage(err))
                        }
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: link.isParent ? "arrow.turn.left.up" : "sparkles")
                            .foregroundStyle(link.isParent ? Color.secondary : Color.accentColor)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(link.isParent
                                 ? store.l10n.t(en: "Parent Gallery #\(link.galleryID)", zhHans: "父画廊 #\(link.galleryID)", zhHant: "父畫廊 #\(link.galleryID)", ja: "親ギャラリー #\(link.galleryID)")
                                 : link.title)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                            if !link.addedDate.isEmpty {
                                Text(link.addedDate)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(10)
                    .background(Color.comicSecondarySystemGroupedBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Grouped Tags (Bilingual Chinese/English, Tap to Search, Long-Press to Vote/Copy/Block)

    private var tagsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(store.l10n.t(en: "Tags", zhHans: "标签", zhHant: "標籤", ja: "タグ"))
                .font(.headline)

            ForEach(displayGallery.tagsByNamespace, id: \.namespace) { group in
                VStack(alignment: .leading, spacing: 6) {
                    Text(store.displayNamespace(group.namespace))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    ComicFlowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                        ForEach(group.tags) { tag in
                            Button {
                                ComicHaptics.selection()
                                Task { await store.applyTagSearch(tag) }
                            } label: {
                                Text(store.displayTag(tag))
                                    .font(.caption.weight(.medium))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(Color.comicTertiarySystemFill, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button(store.l10n.t(en: "Search Tag (\(tag.id))", zhHans: "搜索标签（\(tag.id)）", zhHant: "搜尋標籤（\(tag.id)）", ja: "タグ検索（\(tag.id)）"), systemImage: "magnifyingglass") {
                                    Task { await store.applyTagSearch(tag) }
                                }
                                Button(store.l10n.t(en: "Vote Up (+1)", zhHans: "赞成标签 (+1)", zhHant: "贊成標籤 (+1)", ja: "タグ賛成 (+1)"), systemImage: "hand.thumbsup") {
                                    Task { _ = await store.voteTag(gallery: displayGallery, tag: tag, vote: 1) }
                                }
                                Button(store.l10n.t(en: "Vote Down (-1)", zhHans: "反对标签 (-1)", zhHant: "反對標籤 (-1)", ja: "タグ反対 (-1)"), systemImage: "hand.thumbsdown") {
                                    Task { _ = await store.voteTag(gallery: displayGallery, tag: tag, vote: -1) }
                                }
                                Button(store.l10n.t(en: "Copy Tag", zhHans: "复制标签", zhHant: "複製標籤", ja: "タグをコピー"), systemImage: "doc.on.doc") {
                                    ComicPlatform.copyToPasteboard(tag.id)
                                    store.showToast(
                                        store.l10n.t(
                                            en: "Copied \(tag.id)",
                                            zhHans: "已复制 \(tag.id)",
                                            zhHant: "已複製 \(tag.id)",
                                            ja: "\(tag.id) をコピーしました"
                                        )
                                    )
                                }
                                Button(store.l10n.t(en: "Block Tag Locally", zhHans: "本地屏蔽此标签", zhHant: "本地封鎖此標籤", ja: "このタグをブロック"), systemImage: "hand.raised", role: .destructive) {
                                    Task { await store.addBlockRule(kind: .tagExact, pattern: tag.id) }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Comments Section

    private var commentsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("\(store.l10n.commentsTitle) (\(visibleComments.count))")
                    .font(.headline)
                Spacer()
                Button(store.l10n.t(en: "All & Post", zhHans: "查看全部 / 评论", zhHant: "查看全部 / 評論", ja: "全て見る / 投稿")) {
                    showAllCommentsSheet = true
                }
                .font(.subheadline)
            }

            if visibleComments.isEmpty {
                Text(
                    store.l10n.t(
                        en: "No comments above score threshold (\(store.settings.commentScoreThreshold)).",
                        zhHans: "暂无高于评分阈值（\(store.settings.commentScoreThreshold)）的评论。",
                        zhHant: "暫無高於評分門檻（\(store.settings.commentScoreThreshold)）的評論。",
                        ja: "スコアしきい値（\(store.settings.commentScoreThreshold)）以上のコメントはありません。"
                    )
                )
                .font(.footnote)
                .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 10) {
                    ForEach(visibleComments.prefix(2)) { comment in
                        commentRow(comment)
                            .padding(12)
                            .background(Color.comicSecondarySystemGroupedBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
            }
        }
    }

    private func commentRow(_ comment: GalleryComment) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(comment.author)
                    .font(.caption.weight(.semibold))
                Spacer()
                Text(store.l10n.t(
                    en: "Score \(comment.score >= 0 ? "+\(comment.score)" : "\(comment.score)")",
                    zhHans: "评分 \(comment.score >= 0 ? "+\(comment.score)" : "\(comment.score)")",
                    zhHant: "評分 \(comment.score >= 0 ? "+\(comment.score)" : "\(comment.score)")",
                    ja: "評価 \(comment.score >= 0 ? "+\(comment.score)" : "\(comment.score)")"
                ))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Text(comment.body)
                .font(.subheadline)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Real Preview Thumbnails Grid

    private var previewsSection: some View {
        let previewLimit = min(displayGallery.pageCount, 20)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(store.l10n.t(en: "Previews", zhHans: "缩略图预览", zhHant: "縮圖預覽", ja: "プレビュー"))
                    .font(.headline)
                Spacer()
                if displayGallery.pageCount > previewLimit {
                    Button(store.l10n.t(en: "All \(displayGallery.pageCount) Pages", zhHans: "全部 \(displayGallery.pageCount) 页", zhHant: "全部 \(displayGallery.pageCount) 頁", ja: "全 \(displayGallery.pageCount) ページ")) {
                        showAllPreviewsSheet = true
                    }
                    .font(.subheadline)
                }
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 8)], spacing: 10) {
                ForEach(0..<previewLimit, id: \.self) { index in
                    previewThumbnailButton(pageIndex: index) {
                        store.openReader(for: displayGallery, startPage: index)
                    }
                }
            }
        }
    }

    private func previewThumbnailButton(pageIndex: Int, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                EHPreviewThumbnailView(
                    gallery: displayGallery,
                    pageIndex: pageIndex,
                    thumbnail: previewThumbnails[pageIndex]
                )
                .frame(height: 126)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                Text("\(pageIndex + 1)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Jump to page \(pageIndex + 1) of \(displayGallery.pageCount)")
    }
}
