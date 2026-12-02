import ComicCore
import PhotosUI
import SwiftUI

// MARK: - Browse View (Clean Editorial iOS Grid, Segmented Feed Bar, Bilingual Tag Autocomplete & Image Search)

public struct BrowseView: View {
    @Bindable var store: AppStore
    let heroNamespace: Namespace.ID
    let isSplitMode: Bool

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var searchText: String
    @State private var showFilterSheet = false
    @State private var showQuickSearchSheet = false
    @State private var showImageSearchSheet = false
    @State private var showFeedOrderSheet = false
    @State private var showOpenURLAlert = false
    @State private var openURLInput = ""
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var imageSearchOptions = ImageSearchOptions()

    public init(store: AppStore, heroNamespace: Namespace.ID, isSplitMode: Bool) {
        self.store = store
        self.heroNamespace = heroNamespace
        self.isSplitMode = isSplitMode
        self._searchText = State(initialValue: store.searchFilter.keyword)
    }

    private var gridColumns: [GridItem] {
        if horizontalSizeClass == .regular && !isSplitMode {
            return [GridItem(.adaptive(minimum: 170), spacing: 16)]
        }
        if isSplitMode {
            return [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
        }
        return [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]
    }

    public var body: some View {
        contentBody
            .navigationTitle(store.l10n.tabTitle(.browse))
            .navigationBarTitleDisplayMode(isSplitMode ? .inline : .large)
            .searchable(text: $searchText, prompt: store.l10n.searchPrompt)
            .searchSuggestions {
                searchSuggestionsContent
            }
            .onSubmit(of: .search) {
                Task { await store.submitSearchQuery(searchText) }
            }
            .onChange(of: searchText) { _, newValue in
                if newValue.isEmpty && !store.searchFilter.keyword.isEmpty {
                    Task { await store.submitSearchQuery("") }
                }
            }
            .onChange(of: store.searchFilter.keyword) { _, newKeyword in
                if searchText != newKeyword {
                    searchText = newKeyword
                }
            }
            .onAppear {
                if searchText != store.searchFilter.keyword {
                    searchText = store.searchFilter.keyword
                }
            }
            .toolbar {
                if !isSplitMode {
                    ToolbarItem(placement: .topBarLeading) {
                        serviceModeMenu
                    }
                }

                ToolbarItemGroup(placement: .topBarTrailing) {
                    Menu {
                        Picker("Layout Density", selection: Binding(
                            get: { store.settings.browseDensity },
                            set: { density in
                                ComicHaptics.selection()
                                Task { await store.updateSettings { $0.browseDensity = density } }
                            }
                        )) {
                            ForEach(BrowseDensity.allCases) { mode in
                                Label(mode.displayName, systemImage: mode.systemImage).tag(mode)
                            }
                        }

                        if isSplitMode {
                            Section("Data Source") {
                                Picker("Mode", selection: Binding(
                                    get: { store.settings.serviceMode },
                                    set: { newMode in
                                        ComicHaptics.selection()
                                        Task { await store.updateSettings { $0.serviceMode = newMode } }
                                    }
                                )) {
                                    ForEach(ServiceMode.allCases) { mode in
                                        Text(mode.displayName).tag(mode)
                                    }
                                }
                            }
                        }

                        Section(store.l10n.t(en: "Tools", zhHans: "快捷工具", zhHant: "快捷工具", ja: "ツール")) {
                            Button {
                                showFeedOrderSheet = true
                            } label: {
                                Label(
                                    store.l10n.t(en: "Customize Home Feeds", zhHans: "首页频道排序与默认页", zhHant: "首頁頻道排序與預設頁", ja: "ホームフィードの並び替え"),
                                    systemImage: "arrow.up.arrow.down"
                                )
                            }

                            Button {
                                showImageSearchSheet = true
                            } label: {
                                Label(
                                    store.l10n.t(en: "Search by Image", zhHans: "以图搜图", zhHant: "以圖搜圖", ja: "画像検索"),
                                    systemImage: "photo.badge.magnifyingglass"
                                )
                            }

                            Button {
                                openURLInput = ""
                                showOpenURLAlert = true
                            } label: {
                                Label(
                                    store.l10n.t(en: "Open Gallery URL / GID", zhHans: "输入链接或 GID 打开", zhHant: "輸入連結或 GID 開啟", ja: "URL / GID で開く"),
                                    systemImage: "link"
                                )
                            }
                        }
                    } label: {
                        Label("Display Mode", systemImage: store.settings.browseDensity.systemImage)
                    }

                    Button {
                        showQuickSearchSheet = true
                    } label: {
                        Label("Saved Searches", systemImage: store.quickSearches.isEmpty ? "bookmark" : "bookmark.fill")
                    }

                    Button {
                        showFilterSheet = true
                    } label: {
                        Label(
                            "Filters",
                            systemImage: store.searchFilter.activeFilterCount > 0
                                ? "line.3.horizontal.decrease.circle.fill"
                                : "line.3.horizontal.decrease.circle"
                        )
                    }
                }
            }
            .sheet(isPresented: $showFilterSheet) {
                SearchFilterSheetView(store: store)
                    .presentationDetents([.medium, .large])
                    .presentationCornerRadius(28)
            }
            .sheet(isPresented: $showQuickSearchSheet) {
                QuickSearchSheetView(store: store)
                    .presentationDetents([.medium, .large])
                    .presentationCornerRadius(28)
            }
            .sheet(isPresented: $showFeedOrderSheet) {
                BrowseFeedOrderSheetView(store: store)
                    .presentationDetents([.medium, .large])
                    .presentationCornerRadius(28)
            }
            .sheet(isPresented: $showImageSearchSheet) {
                NavigationStack {
                    Form {
                        Section(store.l10n.t(en: "Image Search Options", zhHans: "以图搜图选项", zhHant: "以圖搜圖選項", ja: "画像検索オプション")) {
                            Toggle(store.l10n.t(en: "Use Similarity Scan", zhHans: "相似图搜索 (fs_similar)", zhHant: "相似圖搜尋", ja: "類似画像検索"), isOn: $imageSearchOptions.similarSearch)
                            Toggle(store.l10n.t(en: "Only Search Covers", zhHans: "仅搜索封面 (fs_covers)", zhHant: "僅搜尋封面", ja: "表紙のみ検索"), isOn: $imageSearchOptions.coversOnly)
                            Toggle(store.l10n.t(en: "Include Expunged", zhHans: "包含已删除画廊", zhHant: "包含已刪除畫廊", ja: "削除済みを含める"), isOn: $imageSearchOptions.includeExpunged)
                        }
                        Section {
                            let chooseImageLabel = store.l10n.t(en: "Choose Image from Photos", zhHans: "从相册选择图片并搜索", zhHant: "從相簿選擇圖片並搜尋", ja: "写真から画像を選択して検索")
                            PhotosPicker(
                                selection: $selectedPhotoItem,
                                matching: .images,
                                photoLibrary: .shared()
                            ) {
                                Label(chooseImageLabel, systemImage: "photo.on.rectangle.angled")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                    .navigationTitle(store.l10n.t(en: "Search by Image", zhHans: "以图搜图", zhHant: "以圖搜圖", ja: "画像検索"))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(store.l10n.done) { showImageSearchSheet = false }
                        }
                    }
                }
                .presentationDetents([.medium])
            }
            .onChange(of: selectedPhotoItem) { _, item in
                guard let item else { return }
                let opts = imageSearchOptions
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self) {
                        showImageSearchSheet = false
                        selectedPhotoItem = nil
                        await store.searchByImage(data: data, filename: "lookup.jpg", options: opts)
                    }
                }
            }
            .alert(
                store.l10n.t(en: "Open Gallery by URL or GID", zhHans: "输入画廊链接或 GID/Token", zhHant: "輸入畫廊連結或 GID/Token", ja: "ギャラリーURL / GID を開く"),
                isPresented: $showOpenURLAlert
            ) {
                TextField("https://e-hentai.org/g/12345/abcdef/", text: $openURLInput)
                    .autocorrectionDisabled()
                Button(store.l10n.cancel, role: .cancel) {}
                Button(store.l10n.t(en: "Open", zhHans: "打开", zhHant: "開啟", ja: "開く")) {
                    let input = openURLInput
                    Task {
                        switch await store.openGalleryByInput(input) {
                        case .success(let summary):
                            if isSplitMode {
                                store.selectedGallery = summary
                            } else {
                                store.browseNavigationPath.append(summary)
                            }
                        case .failure(let err):
                            store.showToast(err.localizedDescription)
                        }
                    }
                }
            } message: {
                Text(store.l10n.t(en: "Paste a gallery link or gid/token to open it directly.", zhHans: "粘贴画廊网址或 gid/token 直接进入详情页。", zhHant: "貼上畫廊網址或 gid/token 直接進入詳情頁。", ja: "URL または gid/token を貼り付けて直接開きます。"))
            }
    }

    private var serviceModeMenu: some View {
        Menu {
            Picker("Data Source", selection: Binding(
                get: { store.settings.serviceMode },
                set: { newMode in
                    ComicHaptics.selection()
                    Task { await store.updateSettings { $0.serviceMode = newMode } }
                }
            )) {
                ForEach(ServiceMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }

            if store.settings.serviceMode == .authorizedProduction,
               case .authorized = store.sessionStatus {
                Section("Site") {
                    Button {
                        Task { _ = await store.switchLiveHost("e-hentai.org") }
                    } label: {
                        Label("E-Hentai (表站)", systemImage: store.activeLiveHost == "e-hentai.org" ? "checkmark" : "globe")
                    }
                    Button {
                        Task { _ = await store.switchLiveHost("exhentai.org") }
                    } label: {
                        Label("ExHentai (里站)", systemImage: store.activeLiveHost == "exhentai.org" ? "checkmark" : "lock.shield")
                    }
                }
            }
        } label: {
            Label(
                store.activeLiveHostLabel,
                systemImage: store.settings.serviceMode == .mockSanitized
                    ? "checkmark.shield"
                    : (store.activeLiveHost == "exhentai.org" ? "lock.shield" : "globe")
            )
            .font(.subheadline.weight(.medium))
        }
    }

    @ViewBuilder
    private var contentBody: some View {
        switch store.browseState {
        case .idle, .loading:
            VStack(spacing: 12) {
                if !isSplitMode {
                    feedPickerBar
                        .padding(.horizontal, 16)
                        .padding(.top, 4)
                }
                Spacer()
                ProgressView()
                Text("Loading \(store.feedSource.displayName.lowercased()) catalog…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .empty(let message):
            VStack(spacing: 0) {
                if !isSplitMode {
                    feedPickerBar
                        .padding(.horizontal, 16)
                        .padding(.top, 4)
                }
                ContentUnavailableView {
                    Label("No Galleries Found", systemImage: "magnifyingglass")
                } description: {
                    Text(message)
                } actions: {
                    if !store.searchFilter.isDefault {
                        Button("Reset Filters") {
                            store.searchFilter = SearchFilter()
                            searchText = ""
                            Task { await store.loadBrowse(reset: true) }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    Button("Refresh") {
                        Task { await store.loadBrowse(reset: true) }
                    }
                    .buttonStyle(.bordered)
                }
            }

        case .failed(let error):
            VStack(spacing: 0) {
                if !isSplitMode {
                    feedPickerBar
                        .padding(.horizontal, 16)
                        .padding(.top, 4)
                }
                ContentUnavailableView {
                    Label("Could Not Load Catalog", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(error.localizedDescription)
                } actions: {
                    Button("Retry") {
                        Task { await store.loadBrowse(reset: true) }
                    }
                    .buttonStyle(.borderedProminent)

                    if store.settings.serviceMode == .authorizedProduction {
                        Button("Switch to Mock Mode") {
                            Task { await store.updateSettings { $0.serviceMode = .mockSanitized } }
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }

        case .loaded(let items):
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !isSplitMode {
                        feedPickerBar
                    }

                    if store.feedSource == .toplist {
                        toplistTimeframeBar
                    }

                    if !store.searchFilter.isDefault {
                        activeFilterStrip
                    }

                    galleryCollection(items: items)

                    paginationFooter
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 24)
            }
            .refreshable {
                await store.loadBrowse(reset: true, bypassCache: true)
            }
        }
    }

    @ViewBuilder
    private var feedPickerBar: some View {
        let visibleFeeds = store.settings.visibleFeedOrder
        if visibleFeeds.count > 1 {
            Picker("Feed Source", selection: Binding(
                get: { visibleFeeds.contains(store.feedSource) ? store.feedSource : (visibleFeeds.first ?? .latest) },
                set: { newSource in
                    ComicHaptics.selection()
                    store.feedSource = newSource
                    Task { await store.loadBrowse(reset: true) }
                }
            )) {
                ForEach(visibleFeeds) { source in
                    Text(store.l10n.feedTitle(source)).tag(source)
                }
            }
            .pickerStyle(.segmented)
        }
    }

    private var toplistTimeframeBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ToplistTimeframe.allCases) { tf in
                    let selected = store.toplistTimeframe == tf
                    Button {
                        ComicHaptics.selection()
                        store.toplistTimeframe = tf
                        Task { await store.loadBrowse(reset: true) }
                    } label: {
                        Text(store.l10n.timeframeTitle(tf))
                            .font(.caption.weight(selected ? .semibold : .regular))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .foregroundStyle(selected ? .white : .primary)
                            .background(selected ? Color.accentColor : Color(uiColor: .secondarySystemFill), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var activeFilterStrip: some View {
        HStack(spacing: 8) {
            Label("\(store.totalResultCount) results", systemImage: "line.3.horizontal.decrease.circle.fill")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            Spacer()
            Button("Clear Filters") {
                store.searchFilter = SearchFilter()
                searchText = ""
                Task { await store.loadBrowse(reset: true) }
            }
            .font(.caption.weight(.semibold))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    @ViewBuilder
    private func galleryCollection(items: [GallerySummary]) -> some View {
        switch store.settings.browseDensity {
        case .detailedList:
            LazyVStack(spacing: 12) {
                ForEach(items) { item in
                    interactiveGalleryCell(item: item)
                }
            }
        case .compactGrid:
            LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 16) {
                ForEach(items) { item in
                    interactiveGalleryCell(item: item)
                }
            }
        case .waterfall:
            let leftItems = items.enumerated().filter { $0.offset.isMultiple(of: 2) }.map(\.element)
            let rightItems = items.enumerated().filter { !$0.offset.isMultiple(of: 2) }.map(\.element)
            HStack(alignment: .top, spacing: 12) {
                LazyVStack(spacing: 14) {
                    ForEach(leftItems) { item in
                        interactiveGalleryCell(item: item)
                    }
                }
                .frame(maxWidth: .infinity)
                LazyVStack(spacing: 14) {
                    ForEach(rightItems) { item in
                        interactiveGalleryCell(item: item)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func interactiveGalleryCell(item: GallerySummary) -> some View {
        let taskStatus = store.offlineTasks.first(where: { $0.id == item.id })?.status
        let card = GalleryCardContent(
            gallery: item,
            density: store.settings.browseDensity,
            showSubtitle: store.settings.showJapaneseSubtitle,
            enableTagTranslation: store.settings.enableTagTranslation,
            tagTranslationRevision: store.tagTranslationStatus.totalTags,
            isFavorited: store.favorites[item.id] != nil,
            progress: store.readingProgress[item.id],
            downloadStatus: taskStatus,
            showRankBadge: store.feedSource == .toplist,
            languageLabel: store.l10n.galleryLanguageTitle(item.language),
            heroNamespace: heroNamespace,
            attachHeroSource: !isSplitMode
        )

        return Group {
            if isSplitMode {
                Button {
                    ComicHaptics.selection()
                    store.selectedGallery = item
                } label: {
                    card
                        .padding(store.selectedGallery?.id == item.id ? 4 : 0)
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(store.selectedGallery?.id == item.id ? Color.accentColor : .clear, lineWidth: 2)
                        )
                }
                .buttonStyle(.plain)
            } else {
                NavigationLink(value: item) {
                    card
                }
                .buttonStyle(.plain)
            }
        }
        .onScrollVisibilityChange(threshold: 0.25) { isVisible in
            if isVisible {
                store.visibleBrowseGalleryIDs.insert(item.id)
            } else {
                store.visibleBrowseGalleryIDs.remove(item.id)
            }
        }
        .contextMenu {
            let savedPage = store.readingProgress[item.id]?.currentPageIndex
            Button(savedPage.map { "Continue Page \($0 + 1)" } ?? "Read Now", systemImage: "book.pages") {
                store.openReader(for: item)
            }

            Menu("Favorite (Local)", systemImage: store.favorites[item.id] != nil ? "heart.fill" : "heart") {
                if store.favorites[item.id] != nil {
                    Button("Remove Favorite", role: .destructive) {
                        Task { await store.toggleFavorite(gallery: item) }
                    }
                }
                ForEach(store.favoriteCategories) { cat in
                    Button(cat.name) {
                        Task { await store.setFavorite(gallery: item, categoryIndex: cat.index) }
                    }
                }
            }

            if taskStatus == .completed {
                Button("Remove Offline Copy", systemImage: "trash", role: .destructive) {
                    Task { await store.deleteOfflineDownload(galleryID: item.id) }
                }
            } else {
                Button("Save Offline", systemImage: "arrow.down.circle") {
                    Task { await store.startOfflineDownload(gallery: item) }
                }
            }

            Button("Only \(item.category.displayName)", systemImage: "line.3.horizontal.decrease") {
                store.searchFilter.includedCategories = [item.category]
                Task { await store.loadBrowse(reset: true) }
            }
        } preview: {
            GalleryContextMenuPreview(gallery: item, progress: store.readingProgress[item.id])
        }
    }

    @ViewBuilder
    private var paginationFooter: some View {
        if store.nextCursor != nil {
            HStack {
                Spacer()
                if store.isLoadingMore {
                    ProgressView("Loading more…")
                } else {
                    Button {
                        Task { await store.loadBrowse(reset: false) }
                    } label: {
                        Label("Load More", systemImage: "arrow.down.circle")
                            .padding(.horizontal, 16)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.bordered)
                }
                Spacer()
            }
            .padding(.top, 8)
        }
    }

    @ViewBuilder
    private var searchSuggestionsContent: some View {
        let liveSuggestions = store.tagTranslator.suggestTags(query: searchText, limit: 12)
        if !liveSuggestions.isEmpty {
            Section(store.l10n.t(en: "Tag Suggestions", zhHans: "标签智能补全（中/英）", zhHant: "標籤智慧補全（中/英）", ja: "タグ候補")) {
                ForEach(liveSuggestions) { suggestion in
                    Button {
                        let newQuery = appendTagToken(suggestion.queryToken, to: searchText)
                        searchText = newQuery
                        Task { await store.submitSearchQuery(newQuery) }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(suggestion.chineseName ?? suggestion.name)
                                    .font(.subheadline.weight(.medium))
                                Text("\(store.displayNamespace(suggestion.namespace)) · \(suggestion.id)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "arrow.up.left")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .searchCompletion(appendTagToken(suggestion.queryToken, to: searchText))
                }
            }
        }

        if !store.searchHistory.isEmpty {
            Section(store.l10n.t(en: "Recent Searches", zhHans: "最近搜索", zhHant: "最近搜尋", ja: "最近の検索")) {
                ForEach(store.searchHistory.prefix(6), id: \.self) { query in
                    Button {
                        searchText = query
                        Task { await store.submitSearchQuery(query) }
                    } label: {
                        Label(query, systemImage: "clock.arrow.circlepath")
                    }
                    .searchCompletion(query)
                }
            }
        }
    }

    private func appendTagToken(_ token: String, to existing: String) -> String {
        let trimmed = existing.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let lastSpace = trimmed.lastIndex(of: " ") else {
            return token
        }
        let prefix = String(trimmed[..<lastSpace]).trimmingCharacters(in: .whitespaces)
        return prefix.isEmpty ? token : "\(prefix) \(token)"
    }
}

// MARK: - Home Feed Order & Startup Default Customizer

public struct BrowseFeedOrderSheetView: View {
    @Bindable var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var orderedFeeds: [FeedSource] = []
    @State private var hiddenFeeds: Set<FeedSource> = []

    public init(store: AppStore) {
        self.store = store
    }

    private var l10n: L10n { store.l10n }

    private var firstVisibleFeed: FeedSource? {
        orderedFeeds.first(where: { !hiddenFeeds.contains($0) })
    }

    public var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(Array(orderedFeeds.enumerated()), id: \.element.id) { index, source in
                        let isHidden = hiddenFeeds.contains(source)
                        let isDefault = (source == firstVisibleFeed)
                        HStack(spacing: 12) {
                            Image(systemName: source.systemImage)
                                .foregroundStyle(isHidden ? Color.secondary : Color.accentColor)
                                .frame(width: 22)

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(l10n.feedTitle(source))
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(isHidden ? .secondary : .primary)
                                    if isDefault {
                                        Text(l10n.t(en: "Startup", zhHans: "启动默认", zhHant: "啟動預設", ja: "起動デフォルト"))
                                            .font(.caption2.weight(.semibold))
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .foregroundStyle(Color.accentColor)
                                            .background(Color.accentColor.opacity(0.14), in: Capsule())
                                    }
                                }
                                Text(feedSubtitle(source))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }

                            Spacer()

                            HStack(spacing: 4) {
                                Button {
                                    moveFeed(at: index, direction: -1)
                                } label: {
                                    Image(systemName: "chevron.up")
                                        .font(.caption.weight(.semibold))
                                        .frame(width: 28, height: 28)
                                        .background(Color(uiColor: .secondarySystemFill), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                }
                                .buttonStyle(.plain)
                                .disabled(index == 0)

                                Button {
                                    moveFeed(at: index, direction: 1)
                                } label: {
                                    Image(systemName: "chevron.down")
                                        .font(.caption.weight(.semibold))
                                        .frame(width: 28, height: 28)
                                        .background(Color(uiColor: .secondarySystemFill), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                }
                                .buttonStyle(.plain)
                                .disabled(index == orderedFeeds.count - 1)

                                Button {
                                    toggleVisibility(source)
                                } label: {
                                    Image(systemName: isHidden ? "eye.slash" : "eye")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(isHidden ? Color.secondary : Color.accentColor)
                                        .frame(width: 28, height: 28)
                                        .background(Color(uiColor: .secondarySystemFill), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                }
                                .buttonStyle(.plain)
                                .disabled(!isHidden && orderedFeeds.filter { !hiddenFeeds.contains($0) }.count <= 1)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .onMove { indices, newOffset in
                        orderedFeeds.move(fromOffsets: indices, toOffset: newOffset)
                        persistChanges()
                    }
                } header: {
                    Text(l10n.t(en: "Feed Order", zhHans: "首页频道顺序", zhHant: "首頁頻道順序", ja: "フィードの表示順"))
                } footer: {
                    Text(l10n.t(
                        en: "Drag rows or tap arrows to reorder. The first visible feed opens automatically when the app launches. At least one feed must remain visible.",
                        zhHans: "拖动行或点击上下箭头调整顺序，排在第一位的可见频道将作为 App 启动时的默认首页。至少需保留 1 个可见频道。",
                        zhHant: "拖動列或點擊上下箭頭調整順序，排在第一位的顯示頻道將作為 App 啟動時的預設首頁。至少需保留 1 個顯示頻道。",
                        ja: "ドラッグまたは矢印で並び替えます。先頭の表示フィードが起動時のデフォルト画面になります。"
                    ))
                }

                Section {
                    Button(role: .destructive) {
                        ComicHaptics.selection()
                        orderedFeeds = FeedSource.allCases
                        hiddenFeeds = []
                        persistChanges()
                    } label: {
                        Label(
                            l10n.t(en: "Reset to Default Order", zhHans: "恢复默认顺序", zhHant: "恢復預設順序", ja: "デフォルト順に戻す"),
                            systemImage: "arrow.counterclockwise"
                        )
                    }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle(l10n.t(en: "Home Feeds", zhHans: "首页频道与默认页", zhHant: "首頁頻道與預設頁", ja: "ホームフィード"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(l10n.done) { dismiss() }
                }
            }
            .onAppear {
                orderedFeeds = store.settings.normalizedFeedOrder
                hiddenFeeds = Set(store.settings.hiddenFeedSources)
            }
        }
    }

    private func moveFeed(at index: Int, direction: Int) {
        let target = index + direction
        guard target >= 0 && target < orderedFeeds.count else { return }
        ComicHaptics.selection()
        orderedFeeds.swapAt(index, target)
        persistChanges()
    }

    private func toggleVisibility(_ source: FeedSource) {
        let visibleCount = orderedFeeds.filter { !hiddenFeeds.contains($0) }.count
        if hiddenFeeds.contains(source) {
            hiddenFeeds.remove(source)
        } else if visibleCount > 1 {
            hiddenFeeds.insert(source)
        }
        ComicHaptics.selection()
        persistChanges()
    }

    private func persistChanges() {
        let newOrder = orderedFeeds
        let newHidden = orderedFeeds.filter { hiddenFeeds.contains($0) }
        Task {
            await store.updateSettings {
                $0.browseFeedOrder = newOrder
                $0.hiddenFeedSources = newHidden
            }
        }
    }

    private func feedSubtitle(_ source: FeedSource) -> String {
        switch source {
        case .latest: l10n.t(en: "All latest galleries", zhHans: "全站最新上传画廊", zhHant: "全站最新上傳畫廊", ja: "新着ギャラリー一覧")
        case .popular: l10n.t(en: "Currently popular galleries", zhHans: "近期高热度人气画廊", zhHant: "近期高熱度人氣畫廊", ja: "現在人気のギャラリー")
        case .toplist: l10n.t(en: "Yesterday / Month / Year / All Time", zhHans: "昨日 / 近一月 / 近一年 / 总榜", zhHant: "昨日 / 近一月 / 近一年 / 總榜", ja: "昨日・月間・年間・総合ランキング")
        case .watched: l10n.t(en: "Subscribed tags & artists", zhHans: "已订阅标签与画师动态", zhHant: "已訂閱標籤與畫師動態", ja: "ウォッチ中のタグ・作家")
        }
    }
}
