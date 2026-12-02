import ComicCore
import SwiftUI

// MARK: - Favorites View (10-Folder Picker Drawer + Album Bookshelf + Grid/Compact/List Layouts)

public struct FavoritesView: View {
    private enum FavoritesScope: String, CaseIterable, Identifiable {
        case cloud = "Cloud"
        case local = "Local"
        var id: String { rawValue }
    }

    @Bindable var store: AppStore
    let heroNamespace: Namespace.ID
    let isSplitMode: Bool

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var scope: FavoritesScope = .cloud
    @State private var selectedCategoryIndex: Int? = nil // nil = All
    @State private var searchText: String = ""
    @State private var isSelecting = false
    @State private var selectedIDs: Set<String> = []
    @State private var showMoveSheet = false
    @State private var showWebSignIn = false
    @State private var showFolderPickerSheet = false
    @State private var isInsideBookshelfFolder = false

    public init(store: AppStore, heroNamespace: Namespace.ID, isSplitMode: Bool) {
        self.store = store
        self.heroNamespace = heroNamespace
        self.isSplitMode = isSplitMode
    }

    private var l10n: L10n { store.l10n }

    private var isLiveMode: Bool {
        store.settings.serviceMode == .authorizedProduction
    }

    private var isSignedIn: Bool {
        if case .authorized = store.sessionStatus { return true }
        return false
    }

    private var effectiveScope: FavoritesScope {
        isLiveMode ? scope : .local
    }

    private var activeCategories: [FavoriteCategory] {
        if effectiveScope == .cloud, !store.cloudFavoriteCategories.isEmpty {
            return store.cloudFavoriteCategories
        }
        return store.favoriteCategories
    }

    private var allLocalFavoritesInMode: [FavoriteRecord] {
        store.favorites.values
            .filter { record in
                if isLiveMode && record.gallery.token.hasPrefix("mocktok") { return false }
                if !isLiveMode && !record.gallery.token.hasPrefix("mocktok") { return false }
                return true
            }
            .sorted { $0.favoritedAt > $1.favoritedAt }
    }

    private var localFavoritesForActiveMode: [FavoriteRecord] {
        allLocalFavoritesInMode.filter { record in
            if let slot = selectedCategoryIndex, record.categoryIndex != slot {
                return false
            }
            let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !q.isEmpty {
                let matchTitle = record.gallery.title.localizedCaseInsensitiveContains(q)
                let matchSubtitle = record.gallery.subtitle.localizedCaseInsensitiveContains(q)
                let matchUploader = record.gallery.uploader.localizedCaseInsensitiveContains(q)
                let matchNote = record.note.localizedCaseInsensitiveContains(q)
                let matchTag = record.gallery.tags.contains { tag in
                    tag.name.localizedCaseInsensitiveContains(q)
                        || tag.id.localizedCaseInsensitiveContains(q)
                        || store.displayTag(tag).localizedCaseInsensitiveContains(q)
                }
                return matchTitle || matchSubtitle || matchUploader || matchNote || matchTag
            }
            return true
        }
    }

    private var totalFavoriteCount: Int {
        if effectiveScope == .cloud {
            let sum = store.cloudFavoriteCounts.values.reduce(0, +)
            if sum > 0 { return sum }
            return store.cloudFavoritesState.value?.count ?? 0
        }
        return allLocalFavoritesInMode.count
    }

    private func folderCount(for categoryIndex: Int) -> Int {
        if effectiveScope == .cloud {
            return store.cloudFavoriteCounts[categoryIndex] ?? 0
        }
        return allLocalFavoritesInMode.filter { $0.categoryIndex == categoryIndex }.count
    }

    private func categoryColor(for index: Int?) -> Color {
        guard let index, let cat = activeCategories.first(where: { $0.index == index }) else {
            return .pink
        }
        return Color.favoriteSlotColor(cat.colorToken)
    }

    private func categoryDisplayName(for index: Int?) -> String {
        guard let index else {
            return l10n.t(en: "All Favorites", zhHans: "全部收藏", zhHant: "全部收藏", ja: "すべてのお気に入り")
        }
        if let cat = activeCategories.first(where: { $0.index == index }) {
            return l10n.favoriteCategoryDisplayName(cat)
        }
        return store.favoriteCategoryName(for: index)
    }

    private var showsAlbumBookshelfRoot: Bool {
        store.settings.favoritesViewStyle == .albumBookshelf && !isInsideBookshelfFolder
    }

    private var gridColumnsForLayout: [GridItem] {
        switch store.settings.favoritesLayout {
        case .grid2:
            if horizontalSizeClass == .regular && !isSplitMode {
                return [GridItem(.adaptive(minimum: 170), spacing: 14)]
            }
            return [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
        case .grid3:
            if horizontalSizeClass == .regular && !isSplitMode {
                return [GridItem(.adaptive(minimum: 120), spacing: 10)]
            }
            return [
                GridItem(.flexible(), spacing: 8),
                GridItem(.flexible(), spacing: 8),
                GridItem(.flexible(), spacing: 8)
            ]
        case .detailedList:
            return [GridItem(.flexible())]
        }
    }

    public var body: some View {
        VStack(spacing: 0) {
            if isLiveMode {
                Picker(l10n.t(en: "Favorites Source", zhHans: "收藏来源", zhHant: "收藏來源", ja: "お気に入りソース"), selection: $scope) {
                    Text(l10n.cloudScope).tag(FavoritesScope.cloud)
                    Text(l10n.localScope).tag(FavoritesScope.local)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 4)
            }

            if showsAlbumBookshelfRoot {
                if effectiveScope == .cloud && !isSignedIn {
                    cloudSignInPlaceholder
                } else {
                    albumBookshelfContent
                }
            } else {
                compactControlsHeader

                if effectiveScope == .cloud {
                    cloudFavoritesContent
                } else {
                    localFavoritesContent
                }
            }

            if isSelecting && !selectedIDs.isEmpty {
                batchActionBar
            }
        }
        .navigationTitle(
            isInsideBookshelfFolder && store.settings.favoritesViewStyle == .albumBookshelf
                ? categoryDisplayName(for: selectedCategoryIndex)
                : l10n.tabTitle(.favorites)
        )
        .searchable(
            text: $searchText,
            prompt: effectiveScope == .cloud
                ? l10n.t(en: "Search cloud favorites", zhHans: "搜索云端收藏", zhHant: "搜尋雲端收藏", ja: "クラウドお気に入りを検索")
                : l10n.t(en: "Search favorites or notes", zhHans: "搜索收藏标题、标签或备注", zhHant: "搜尋收藏標題、標籤或備註", ja: "タイトル・タグ・メモを検索")
        )
        .onSubmit(of: .search) {
            if effectiveScope == .cloud {
                if showsAlbumBookshelfRoot { isInsideBookshelfFolder = true }
                Task { await store.loadCloudFavorites(categoryIndex: selectedCategoryIndex, query: searchText, reset: true) }
            } else if !searchText.isEmpty && showsAlbumBookshelfRoot {
                isInsideBookshelfFolder = true
            }
        }
        .onChange(of: searchText) { _, newValue in
            if !newValue.isEmpty && effectiveScope == .local && showsAlbumBookshelfRoot {
                isInsideBookshelfFolder = true
            }
            if newValue.isEmpty && effectiveScope == .cloud && isSignedIn {
                Task { await store.loadCloudFavorites(categoryIndex: selectedCategoryIndex, query: "", reset: true) }
            }
        }
        .onChange(of: selectedCategoryIndex) { _, newSlot in
            selectedIDs.removeAll()
            isSelecting = false
            if effectiveScope == .cloud && isSignedIn {
                Task { await store.loadCloudFavorites(categoryIndex: newSlot, query: searchText, reset: true) }
            }
        }
        .onChange(of: store.sessionStatus) { _, _ in
            selectedIDs.removeAll()
            isSelecting = false
            if effectiveScope == .cloud && isSignedIn {
                Task { await store.loadCloudFavorites(categoryIndex: selectedCategoryIndex, query: searchText, reset: true) }
            }
        }
        .onChange(of: scope) { _, newScope in
            isSelecting = false
            selectedIDs.removeAll()
            if newScope == .cloud && isLiveMode && isSignedIn {
                Task { await store.loadCloudFavorites(categoryIndex: selectedCategoryIndex, query: searchText, reset: true) }
            }
        }
        .onChange(of: store.settings.serviceMode) { _, _ in
            selectedCategoryIndex = nil
            isInsideBookshelfFolder = false
            if isLiveMode && isSignedIn && scope == .cloud {
                Task { await store.loadCloudFavorites(categoryIndex: nil, query: searchText, reset: true) }
            }
        }
        .onChange(of: store.settings.favoritesViewStyle) { _, newStyle in
            if newStyle == .folderDrawer {
                isInsideBookshelfFolder = false
            }
        }
        .task {
            if isLiveMode && isSignedIn && scope == .cloud {
                if case .idle = store.cloudFavoritesState {
                    await store.loadCloudFavorites(categoryIndex: selectedCategoryIndex, query: searchText, reset: true)
                }
            }
        }
        .toolbar {
            if isInsideBookshelfFolder && store.settings.favoritesViewStyle == .albumBookshelf {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        ComicHaptics.selection()
                        isSelecting = false
                        selectedIDs.removeAll()
                        isInsideBookshelfFolder = false
                    } label: {
                        Label(
                            l10n.t(en: "Folders", zhHans: "收藏夹", zhHant: "收藏夾", ja: "フォルダー"),
                            systemImage: "chevron.left"
                        )
                    }
                }
            }

            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    Section(l10n.t(en: "Browse Style", zhHans: "收藏夹呈现方式", zhHant: "收藏夾呈現方式", ja: "表示スタイル")) {
                        Picker(
                            l10n.t(en: "View Style", zhHans: "呈现方式", zhHant: "呈現方式", ja: "スタイル"),
                            selection: Binding(
                                get: { store.settings.favoritesViewStyle },
                                set: { style in
                                    ComicHaptics.selection()
                                    Task { await store.updateSettings { $0.favoritesViewStyle = style } }
                                }
                            )
                        ) {
                            ForEach(FavoritesViewStyle.allCases) { style in
                                Label(l10n.favoritesViewStyleTitle(style), systemImage: style.systemImage).tag(style)
                            }
                        }
                    }

                    Section(l10n.t(en: "Card Layout", zhHans: "排列样式", zhHant: "排列樣式", ja: "レイアウト")) {
                        Picker(
                            l10n.t(en: "Layout", zhHans: "排列样式", zhHant: "排列樣式", ja: "レイアウト"),
                            selection: Binding(
                                get: { store.settings.favoritesLayout },
                                set: { layout in
                                    ComicHaptics.selection()
                                    Task { await store.updateSettings { $0.favoritesLayout = layout } }
                                }
                            )
                        ) {
                            ForEach(FavoritesLayout.allCases) { layout in
                                Label(l10n.favoritesLayoutTitle(layout), systemImage: layout.systemImage).tag(layout)
                            }
                        }
                    }

                    if effectiveScope == .cloud && isSignedIn {
                        Section(l10n.t(en: "Cloud Sort & Sync", zhHans: "云端排序与刷新", zhHant: "雲端排序與重新整理", ja: "クラウド並び替え")) {
                            Picker(
                                l10n.t(en: "Sort Order", zhHans: "排序方式", zhHant: "排序方式", ja: "並び替え"),
                                selection: Binding(
                                    get: { store.cloudFavoriteSortOrder },
                                    set: { newOrder in
                                        store.cloudFavoriteSortOrder = newOrder
                                        Task { await store.loadCloudFavorites(categoryIndex: selectedCategoryIndex, query: searchText, reset: true) }
                                    }
                                )
                            ) {
                                Text(l10n.t(en: "Favorited Time", zhHans: "按收藏时间", zhHant: "按收藏時間", ja: "お気に入り日時")).tag(CloudFavoriteSortOrder.favoritedTime)
                                Text(l10n.t(en: "Published Time", zhHans: "按发布时间", zhHant: "按發布時間", ja: "投稿日時")).tag(CloudFavoriteSortOrder.publishedTime)
                            }
                            Button {
                                Task { await store.loadCloudFavorites(categoryIndex: selectedCategoryIndex, query: searchText, reset: true) }
                            } label: {
                                Label(l10n.refresh, systemImage: "arrow.clockwise")
                            }
                        }
                    }
                } label: {
                    Label(
                        l10n.t(en: "Display Options", zhHans: "视图与排序", zhHant: "檢視與排序", ja: "表示設定"),
                        systemImage: store.settings.favoritesLayout.systemImage
                    )
                }

                if !showsAlbumBookshelfRoot {
                    Button(isSelecting ? l10n.done : l10n.t(en: "Select", zhHans: "多选", zhHant: "多選", ja: "選択")) {
                        isSelecting.toggle()
                        if !isSelecting { selectedIDs.removeAll() }
                    }
                    .disabled(effectiveScope == .cloud ? !isSignedIn : (localFavoritesForActiveMode.isEmpty && !isSelecting))
                }
            }
        }
        .sheet(isPresented: $showFolderPickerSheet) {
            folderPickerDrawerSheet
                .presentationDetents([.medium, .large])
                .presentationCornerRadius(28)
        }
        .sheet(isPresented: $showWebSignIn) {
            AccountWebSignInSheet(initialTargetHost: store.activeLiveHost, l10n: l10n) { memberID, passHash, igneous, chosenHost in
                Task {
                    _ = await store.saveLiveEHSession(
                        memberID: memberID,
                        passHash: passHash,
                        igneous: igneous,
                        username: "Member \(memberID)",
                        host: chosenHost
                    )
                    await store.loadCloudFavorites(categoryIndex: selectedCategoryIndex, query: searchText, reset: true)
                }
            }
        }
        .confirmationDialog(
            l10n.t(
                en: "Move \(selectedIDs.count) Favorite(s)",
                zhHans: "移动 \(selectedIDs.count) 项收藏到分组",
                zhHant: "移動 \(selectedIDs.count) 項收藏到分組",
                ja: "\(selectedIDs.count) 件を移動"
            ),
            isPresented: $showMoveSheet
        ) {
            ForEach(activeCategories) { cat in
                Button(l10n.favoriteCategoryDisplayName(cat)) {
                    let ids = selectedIDs
                    let isCloud = effectiveScope == .cloud
                    let activeCat = selectedCategoryIndex
                    let activeQ = searchText
                    Task {
                        if isCloud {
                            let err = await store.batchModifyCloudFavorites(
                                ids: ids,
                                action: "fav\(cat.index)",
                                activeCategoryIndex: activeCat,
                                activeQuery: activeQ
                            )
                            if err == nil {
                                selectedIDs.removeAll()
                                isSelecting = false
                                await store.loadCloudFavorites(categoryIndex: activeCat, query: activeQ, reset: true)
                            }
                        } else {
                            selectedIDs.removeAll()
                            isSelecting = false
                            await store.moveFavorites(ids: ids, toCategory: cat.index)
                        }
                    }
                }
            }
            Button(l10n.cancel, role: .cancel) {}
        }
    }

    // MARK: - Compact Controls Bar (Folder Picker Pill + 3-State Layout Switcher)

    private var compactControlsHeader: some View {
        HStack(spacing: 10) {
            Button {
                ComicHaptics.selection()
                showFolderPickerSheet = true
            } label: {
                HStack(spacing: 8) {
                    Circle()
                        .fill(categoryColor(for: selectedCategoryIndex))
                        .frame(width: 9, height: 9)

                    Text(categoryDisplayName(for: selectedCategoryIndex))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    let count = selectedCategoryIndex.map(folderCount(for:)) ?? totalFavoriteCount
                    Text("(\(count))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)

                    Spacer(minLength: 4)

                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12)
                .frame(height: 36)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                )
            }
            .buttonStyle(.plain)

            inlineLayoutSwitcher
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private var inlineLayoutSwitcher: some View {
        HStack(spacing: 2) {
            ForEach(FavoritesLayout.allCases) { layout in
                let active = store.settings.favoritesLayout == layout
                Button {
                    ComicHaptics.selection()
                    Task { await store.updateSettings { $0.favoritesLayout = layout } }
                } label: {
                    Image(systemName: layout.systemImage)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(active ? Color.accentColor : Color.secondary)
                        .frame(width: 32, height: 30)
                        .background(
                            active ? Color(uiColor: .secondarySystemGroupedBackground) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(l10n.favoritesLayoutTitle(layout))
            }
        }
        .padding(3)
        .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: - 10-Folder Quick Picker Drawer Sheet (Scheme A)

    private var folderPickerDrawerSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Button {
                        ComicHaptics.selection()
                        selectedCategoryIndex = nil
                        showFolderPickerSheet = false
                    } label: {
                        HStack(spacing: 10) {
                            Circle()
                                .fill(Color.pink)
                                .frame(width: 10, height: 10)
                            Text(l10n.t(en: "All Favorites", zhHans: "全部收藏", zhHant: "全部收藏", ja: "すべてのお気に入り"))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            Spacer()
                            Text("\(totalFavoriteCount)")
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(.secondary)
                            if selectedCategoryIndex == nil {
                                Image(systemName: "checkmark")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .background(
                            selectedCategoryIndex == nil
                                ? Color.accentColor.opacity(0.12)
                                : Color(uiColor: .secondarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .strokeBorder(selectedCategoryIndex == nil ? Color.accentColor : Color.primary.opacity(0.08), lineWidth: selectedCategoryIndex == nil ? 1.2 : 0.5)
                        )
                    }
                    .buttonStyle(.plain)

                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        ForEach(activeCategories) { cat in
                            let selected = selectedCategoryIndex == cat.index
                            let count = folderCount(for: cat.index)
                            Button {
                                ComicHaptics.selection()
                                selectedCategoryIndex = cat.index
                                showFolderPickerSheet = false
                            } label: {
                                HStack(spacing: 9) {
                                    Circle()
                                        .fill(Color.favoriteSlotColor(cat.colorToken))
                                        .frame(width: 10, height: 10)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(l10n.favoriteCategoryDisplayName(cat))
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Text(l10n.t(en: "\(count) items", zhHans: "\(count) 本", zhHant: "\(count) 本", ja: "\(count) 件"))
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 2)
                                    if selected {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.caption)
                                            .foregroundStyle(Color.accentColor)
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(
                                    selected
                                        ? Color.accentColor.opacity(0.12)
                                        : Color(uiColor: .secondarySystemGroupedBackground),
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.08), lineWidth: selected ? 1.2 : 0.5)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(16)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle(l10n.t(en: "Favorite Folders", zhHans: "选择收藏夹（共 \(activeCategories.count) 组）", zhHant: "選擇收藏夾（共 \(activeCategories.count) 組）", ja: "お気に入りフォルダー"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(l10n.done) { showFolderPickerSheet = false }
                }
            }
        }
    }

    // MARK: - Album Bookshelf Root View (Scheme B)

    private var albumBookshelfContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Button {
                    ComicHaptics.selection()
                    selectedCategoryIndex = nil
                    isInsideBookshelfFolder = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "heart.fill")
                            .font(.headline)
                            .foregroundStyle(.pink)
                            .frame(width: 40, height: 40)
                            .background(Color.pink.opacity(0.14), in: RoundedRectangle(cornerRadius: 11, style: .continuous))

                        VStack(alignment: .leading, spacing: 2) {
                            Text(l10n.t(en: "All Favorites", zhHans: "全部收藏", zhHant: "全部收藏", ja: "すべてのお気に入り"))
                                .font(.headline)
                                .foregroundStyle(.primary)
                            Text(l10n.t(
                                en: "\(totalFavoriteCount) galleries across \(activeCategories.count) folders",
                                zhHans: "共 \(totalFavoriteCount) 部作品 · 分布在 \(activeCategories.count) 个收藏夹",
                                zhHant: "共 \(totalFavoriteCount) 部作品 · 分布在 \(activeCategories.count) 個收藏夾",
                                ja: "全 \(totalFavoriteCount) 件（\(activeCategories.count) フォルダー）"
                            ))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }

                        Spacer()

                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(14)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5)
                    )
                }
                .buttonStyle(.plain)

                LazyVGrid(
                    columns: horizontalSizeClass == .regular && !isSplitMode
                        ? [GridItem(.adaptive(minimum: 180), spacing: 14)]
                        : [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                    spacing: 12
                ) {
                    ForEach(activeCategories) { cat in
                        albumFolderCard(cat)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .refreshable {
            if effectiveScope == .cloud && isSignedIn {
                await store.loadCloudFavorites(categoryIndex: nil, query: searchText, reset: true)
            }
        }
    }

    private func albumFolderCard(_ cat: FavoriteCategory) -> some View {
        let count = folderCount(for: cat.index)
        let color = Color.favoriteSlotColor(cat.colorToken)
        let sampleGalleries: [GallerySummary] = if effectiveScope == .local {
            allLocalFavoritesInMode.filter { $0.categoryIndex == cat.index }.prefix(4).map(\.gallery)
        } else {
            (store.cloudFavoritesState.value ?? [])
                .filter { $0.initialFavoriteCategory == cat.index }
                .prefix(4)
                .map { $0 }
        }

        return Button {
            ComicHaptics.selection()
            selectedCategoryIndex = cat.index
            isInsideBookshelfFolder = true
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                folderCollagePreview(galleries: sampleGalleries, accentColor: color)
                    .aspectRatio(1.22, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                HStack(spacing: 6) {
                    Circle()
                        .fill(color)
                        .frame(width: 8, height: 8)
                    Text(l10n.favoriteCategoryDisplayName(cat))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text("\(count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 2)
            }
            .padding(9)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func folderCollagePreview(galleries: [GallerySummary], accentColor: Color) -> some View {
        if galleries.isEmpty {
            ZStack {
                LinearGradient(
                    colors: [accentColor.opacity(0.24), accentColor.opacity(0.10)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Image(systemName: "folder.fill")
                    .font(.title2)
                    .foregroundStyle(accentColor.opacity(0.65))
            }
        } else {
            let cells = Array(galleries.prefix(4))
            GeometryReader { proxy in
                let halfW = max(1, (proxy.size.width - 3) / 2)
                let halfH = max(1, (proxy.size.height - 3) / 2)
                VStack(spacing: 3) {
                    HStack(spacing: 3) {
                        collageTile(gallery: cells.indices.contains(0) ? cells[0] : nil, accent: accentColor)
                            .frame(width: halfW, height: halfH)
                        collageTile(gallery: cells.indices.contains(1) ? cells[1] : nil, accent: accentColor)
                            .frame(width: halfW, height: halfH)
                    }
                    HStack(spacing: 3) {
                        collageTile(gallery: cells.indices.contains(2) ? cells[2] : nil, accent: accentColor)
                            .frame(width: halfW, height: halfH)
                        collageTile(gallery: cells.indices.contains(3) ? cells[3] : nil, accent: accentColor)
                            .frame(width: halfW, height: halfH)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func collageTile(gallery: GallerySummary?, accent: Color) -> some View {
        if let gallery {
            SyntheticCoverArtwork(gallery: gallery, showsOverlayLabels: false)
                .clipped()
        } else {
            accent.opacity(0.14)
        }
    }

    // MARK: - Cloud Favorites Content

    private var cloudSignInPlaceholder: some View {
        ContentUnavailableView {
            Label(
                l10n.t(en: "Sign In for Cloud Favorites", zhHans: "登录后同步云端收藏", zhHant: "登入後同步雲端收藏", ja: "クラウドお気に入りにサインイン"),
                systemImage: "person.crop.circle.badge.exclamationmark"
            )
        } description: {
            Text(l10n.t(
                en: "Sign in with your account to load your 10 cloud favorite categories from favorites.php, or switch to Local Favorites above.",
                zhHans: "登录后即可同步 10 个云端收藏夹，或在上方切换到本地收藏。",
                zhHant: "登入後即可同步 10 個雲端收藏夾，或在上方切換到本地收藏。",
                ja: "サインインしてクラウドお気に入りを読み込むか、上の「ローカル」に切り替えてください。"
            ))
        } actions: {
            Button(l10n.t(en: "Sign In via Web", zhHans: "网页登录", zhHant: "網頁登入", ja: "Web でサインイン")) {
                showWebSignIn = true
            }
            .buttonStyle(.borderedProminent)

            Button(l10n.t(en: "View Local Favorites", zhHans: "查看本地收藏", zhHant: "查看本地收藏", ja: "ローカルを見る")) {
                scope = .local
            }
            .buttonStyle(.bordered)
        }
    }

    @ViewBuilder
    private var cloudFavoritesContent: some View {
        if !isSignedIn {
            cloudSignInPlaceholder
        } else {
            switch store.cloudFavoritesState {
            case .idle, .loading:
                VStack(spacing: 12) {
                    ProgressView()
                    Text(l10n.t(en: "Loading cloud favorites…", zhHans: "正在加载云端收藏…", zhHant: "正在載入雲端收藏…", ja: "お気に入りを読み込み中…"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            case .empty(let message):
                ContentUnavailableView {
                    Label(l10n.t(en: "No Cloud Favorites", zhHans: "暂无云端收藏", zhHant: "暫無雲端收藏", ja: "お気に入りなし"), systemImage: "heart")
                } description: {
                    Text(message)
                } actions: {
                    if store.cloudFavoritesNextCursor != nil {
                        cloudFavoritesLoadMoreButton
                    }
                    Button(l10n.refresh) {
                        Task { await store.loadCloudFavorites(categoryIndex: selectedCategoryIndex, query: searchText, reset: true) }
                    }
                    .buttonStyle(.bordered)
                }

            case .failed(let error):
                ContentUnavailableView {
                    Label(l10n.t(en: "Could Not Load Cloud Favorites", zhHans: "云端收藏加载失败", zhHant: "雲端收藏載入失敗", ja: "読み込みに失敗"), systemImage: "exclamationmark.triangle")
                } description: {
                    Text(l10n.serviceErrorMessage(error))
                } actions: {
                    Button(l10n.retry) {
                        Task { await store.loadCloudFavorites(categoryIndex: selectedCategoryIndex, query: searchText, reset: true) }
                    }
                    .buttonStyle(.borderedProminent)

                    if error == .unauthorized || error == .sessionExpired {
                        Button(l10n.t(en: "Sign In Again", zhHans: "重新登录", zhHant: "重新登入", ja: "再サインイン")) {
                            showWebSignIn = true
                        }
                        .buttonStyle(.bordered)
                    }
                }

            case .loaded(let items):
                favoritesCollectionScroll(
                    items: items.map { ($0, selectedCategoryIndex, "") },
                    isCloud: true
                )
            }
        }
    }

    @ViewBuilder
    private var cloudFavoritesLoadMoreButton: some View {
        if store.isLoadingMoreCloudFavorites {
            ProgressView(l10n.t(en: "Loading more…", zhHans: "加载更多…", zhHant: "載入更多…", ja: "読み込み中…"))
        } else {
            Button(l10n.loadMore) {
                Task { await store.loadCloudFavorites(categoryIndex: selectedCategoryIndex, query: searchText, reset: false) }
            }
            .buttonStyle(.bordered)
        }
    }

    // MARK: - Local Favorites Content

    @ViewBuilder
    private var localFavoritesContent: some View {
        if localFavoritesForActiveMode.isEmpty {
            ContentUnavailableView(
                l10n.t(en: "No Local Favorites", zhHans: "暂无本地收藏", zhHant: "暫無本地收藏", ja: "ローカルお気に入りなし"),
                systemImage: "heart",
                description: Text(selectedCategoryIndex == nil
                    ? l10n.t(
                        en: "Tap the heart button on any gallery to save it locally on this device.",
                        zhHans: "在任意画廊详情页点击爱心按钮即可保存到本地收藏。",
                        zhHant: "在任意畫廊詳情頁點擊愛心按鈕即可儲存到本地收藏。",
                        ja: "ギャラリーのハートをタップするとローカルに保存されます。"
                    )
                    : l10n.t(
                        en: "No local galleries saved in \(categoryDisplayName(for: selectedCategoryIndex)).",
                        zhHans: "「\(categoryDisplayName(for: selectedCategoryIndex))」分组下暂无收藏。",
                        zhHant: "「\(categoryDisplayName(for: selectedCategoryIndex))」分組下暫無收藏。",
                        ja: "「\(categoryDisplayName(for: selectedCategoryIndex))」には項目がありません。"
                    ))
            )
        } else {
            favoritesCollectionScroll(
                items: localFavoritesForActiveMode.map { ($0.gallery, $0.categoryIndex, $0.note) },
                isCloud: false
            )
        }
    }

    // MARK: - Unified Grid / 3-Col Compact / Detailed List Renderer

    private func favoritesCollectionScroll(
        items: [(gallery: GallerySummary, slotIndex: Int?, note: String)],
        isCloud: Bool
    ) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                switch store.settings.favoritesLayout {
                case .grid2, .grid3:
                    let spacing: CGFloat = store.settings.favoritesLayout == .grid3 ? 10 : 14
                    LazyVGrid(columns: gridColumnsForLayout, alignment: .leading, spacing: spacing) {
                        ForEach(items, id: \.gallery.id) { entry in
                            favoriteGridCell(
                                gallery: entry.gallery,
                                slotIndex: entry.slotIndex,
                                isCompact3Col: store.settings.favoritesLayout == .grid3,
                                isCloud: isCloud
                            )
                        }
                    }

                case .detailedList:
                    LazyVStack(spacing: 10) {
                        ForEach(items, id: \.gallery.id) { entry in
                            favoriteListCell(
                                gallery: entry.gallery,
                                slotIndex: entry.slotIndex,
                                note: entry.note,
                                isCloud: isCloud
                            )
                        }
                    }
                }

                if isCloud, store.cloudFavoritesNextCursor != nil {
                    HStack {
                        Spacer()
                        cloudFavoritesLoadMoreButton
                        Spacer()
                    }
                    .padding(.vertical, 8)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 24)
        }
        .refreshable {
            if isCloud && isSignedIn {
                await store.loadCloudFavorites(categoryIndex: selectedCategoryIndex, query: searchText, reset: true)
            }
        }
    }

    @ViewBuilder
    private func favoriteGridCell(
        gallery: GallerySummary,
        slotIndex: Int?,
        isCompact3Col: Bool,
        isCloud: Bool
    ) -> some View {
        let isPicked = selectedIDs.contains(gallery.id)
        let corner: CGFloat = isCompact3Col ? 9 : 12

        let cardBody = VStack(alignment: .leading, spacing: isCompact3Col ? 5 : 7) {
            ZStack {
                Color.clear
                    .aspectRatio(0.71, contentMode: .fit)
                    .overlay {
                        SyntheticCoverArtwork(gallery: gallery, showsOverlayLabels: !isCompact3Col)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: corner, style: .continuous)
                            .strokeBorder(isPicked ? Color.accentColor : Color.primary.opacity(0.08), lineWidth: isPicked ? 2.5 : 0.5)
                    )

                VStack {
                    HStack(alignment: .top) {
                        if isSelecting {
                            Image(systemName: isPicked ? "checkmark.circle.fill" : "circle")
                                .font(isCompact3Col ? .subheadline : .headline)
                                .foregroundStyle(isPicked ? Color.accentColor : .white)
                                .padding(4)
                                .background(.ultraThinMaterial, in: Circle())
                        }
                        Spacer(minLength: 2)
                        if selectedCategoryIndex == nil, let slotIndex {
                            Circle()
                                .fill(categoryColor(for: slotIndex))
                                .frame(width: isCompact3Col ? 9 : 11, height: isCompact3Col ? 9 : 11)
                                .overlay(Circle().stroke(.white.opacity(0.9), lineWidth: 1.5))
                                .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                        }
                    }
                    .padding(6)

                    Spacer()

                    if isCompact3Col {
                        HStack {
                            Spacer()
                            Text("\(gallery.pageCount) P")
                                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                .foregroundStyle(.white)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(.black.opacity(0.62), in: Capsule())
                        }
                        .padding(5)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(gallery.title)
                    .font(isCompact3Col ? .caption2.weight(.medium) : .footnote.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(isCompact3Col ? 1 : 2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: isCompact3Col ? 14 : 34, alignment: .topLeading)

                if !isCompact3Col {
                    HStack(spacing: 4) {
                        Text(l10n.galleryLanguageTitle(gallery.language))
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
            }
            .padding(.horizontal, 2)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)

        interactiveFavoriteWrapper(gallery: gallery, isCloud: isCloud) {
            cardBody
        }
    }

    @ViewBuilder
    private func favoriteListCell(
        gallery: GallerySummary,
        slotIndex: Int?,
        note: String,
        isCloud: Bool
    ) -> some View {
        let isPicked = selectedIDs.contains(gallery.id)
        let rowBody = HStack(spacing: 12) {
            if isSelecting {
                Image(systemName: isPicked ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isPicked ? Color.accentColor : .secondary)
                    .font(.title3)
            }

            Color.clear
                .frame(width: 60, height: 84)
                .overlay {
                    SyntheticCoverArtwork(gallery: gallery, showsOverlayLabels: false)
                }
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                )

            VStack(alignment: .leading, spacing: 5) {
                Text(gallery.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                HStack(spacing: 6) {
                    if let slotIndex {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(categoryColor(for: slotIndex))
                                .frame(width: 7, height: 7)
                            Text(categoryDisplayName(for: slotIndex))
                                .lineLimit(1)
                        }
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
                        .foregroundStyle(.primary)
                    } else {
                        Text(l10n.categoryTitle(gallery.category))
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .foregroundStyle(Color.categoryAccent(for: gallery.category))
                            .background(Color.categoryAccent(for: gallery.category).opacity(0.14), in: Capsule())
                    }

                    Text("\(gallery.pageCount) P")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)

                    Label(String(format: "%.1f", gallery.rating), systemImage: "star.fill")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.orange)
                }

                if !note.isEmpty {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    Text("\(gallery.uploader) · \(l10n.galleryLanguageTitle(gallery.language))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            if !isSelecting {
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(11)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(isPicked ? Color.accentColor : Color.primary.opacity(0.06), lineWidth: isPicked ? 1.5 : 0.5)
        )

        interactiveFavoriteWrapper(gallery: gallery, isCloud: isCloud) {
            rowBody
        }
    }

    @ViewBuilder
    private func interactiveFavoriteWrapper<Content: View>(
        gallery: GallerySummary,
        isCloud: Bool,
        @ViewBuilder content: () -> Content
    ) -> some View {
        Group {
            if isSelecting {
                Button {
                    ComicHaptics.selection()
                    if selectedIDs.contains(gallery.id) {
                        selectedIDs.remove(gallery.id)
                    } else {
                        selectedIDs.insert(gallery.id)
                    }
                } label: {
                    content()
                }
                .buttonStyle(.plain)
            } else if isSplitMode {
                Button {
                    ComicHaptics.selection()
                    store.selectedGallery = gallery
                } label: {
                    content()
                }
                .buttonStyle(.plain)
            } else {
                NavigationLink(value: gallery) {
                    content()
                }
                .buttonStyle(.plain)
            }
        }
        .contextMenu {
            Button(l10n.startReading, systemImage: "book.pages") {
                store.openReader(for: gallery)
            }

            Menu(l10n.t(en: "Move to Folder", zhHans: "移动到收藏夹", zhHant: "移動到收藏夾", ja: "フォルダーへ移動"), systemImage: "folder") {
                ForEach(activeCategories) { cat in
                    Button(l10n.favoriteCategoryDisplayName(cat)) {
                        Task {
                            if isCloud {
                                _ = await store.batchModifyCloudFavorites(ids: [gallery.id], action: "fav\(cat.index)")
                                await store.loadCloudFavorites(categoryIndex: selectedCategoryIndex, query: searchText, reset: true)
                            } else {
                                await store.moveFavorites(ids: [gallery.id], toCategory: cat.index)
                            }
                        }
                    }
                }
            }

            Button(l10n.t(en: "Remove Favorite", zhHans: "取消收藏", zhHant: "取消收藏", ja: "お気に入り解除"), systemImage: "heart.slash", role: .destructive) {
                Task {
                    if isCloud {
                        _ = await store.batchModifyCloudFavorites(ids: [gallery.id], action: "delete")
                        await store.loadCloudFavorites(categoryIndex: selectedCategoryIndex, query: searchText, reset: true)
                    } else {
                        await store.toggleFavorite(gallery: gallery)
                    }
                }
            }
        }
    }

    // MARK: - Batch Action Bar

    private var batchActionBar: some View {
        HStack {
            Button(l10n.t(en: "Move (\(selectedIDs.count))", zhHans: "移动分组 (\(selectedIDs.count))", zhHant: "移動分組 (\(selectedIDs.count))", ja: "移動 (\(selectedIDs.count))")) {
                showMoveSheet = true
            }
            .buttonStyle(.borderedProminent)

            Spacer()

            Button(l10n.t(en: "Remove (\(selectedIDs.count))", zhHans: "移除 (\(selectedIDs.count))", zhHant: "移除 (\(selectedIDs.count))", ja: "削除 (\(selectedIDs.count))"), role: .destructive) {
                let ids = selectedIDs
                let isCloud = effectiveScope == .cloud
                let activeCat = selectedCategoryIndex
                let activeQ = searchText
                Task {
                    if isCloud {
                        let err = await store.batchModifyCloudFavorites(
                            ids: ids,
                            action: "delete",
                            activeCategoryIndex: activeCat,
                            activeQuery: activeQ
                        )
                        if err == nil {
                            selectedIDs.removeAll()
                            isSelecting = false
                            await store.loadCloudFavorites(categoryIndex: activeCat, query: activeQ, reset: true)
                        }
                    } else {
                        selectedIDs.removeAll()
                        isSelecting = false
                        await store.removeFavorites(ids: ids)
                    }
                }
            }
            .buttonStyle(.bordered)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }
}
