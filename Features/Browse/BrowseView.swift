import ComicCore
#if os(iOS)
import ImageIO
#endif
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Browse View (Clean Editorial iOS Grid, Segmented Feed Bar, Bilingual Tag Autocomplete & Image Search)

public struct BrowseView: View {
    @Bindable var store: AppStore
    let heroNamespace: Namespace.ID
    let isSplitMode: Bool

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var searchText: String
    @State private var isSearchPresented: Bool = false
    @State private var isDismissingAfterSubmit: Bool = false
    @State private var suppressSuggestionsForText: String = ""
    @State private var showFilterSheet = false
    @State private var showQuickSearchSheet = false
    @State private var imageSearchPresentation: ImageSearchPresentation?
    @State private var showFeedOrderSheet = false
    @State private var showWebSignInSheet = false
    #if os(iOS)
    @State private var showAccountSettingsSheet = false
    #endif
    @State private var isSavingSession = false
    @State private var isSwitchingHost = false
    @State private var showOpenURLAlert = false
    @State private var openURLInput = ""
    @State private var showImagePhotoPicker = false
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var imageSearchLoadTask: Task<Void, Never>?
    @State private var imageSearchRequestID = UUID()
    @State private var imageSearchError: String?
    @State private var imageSearchOptions = ImageSearchOptions()
    #if os(macOS)
    @State private var showImageFileImporter = false
    #endif

    private struct ImageSearchPresentation: Identifiable {
        let id = UUID()
    }

    public init(store: AppStore, heroNamespace: Namespace.ID, isSplitMode: Bool) {
        self.store = store
        self.heroNamespace = heroNamespace
        self.isSplitMode = isSplitMode
        self._searchText = State(initialValue: store.searchFilter.keyword)
    }

    private var gridColumns: [GridItem] {
        #if os(macOS)
        return [GridItem(.adaptive(minimum: 185, maximum: 235), spacing: 16)]
        #else
        if horizontalSizeClass == .regular && !isSplitMode {
            return [GridItem(.adaptive(minimum: 170), spacing: 16)]
        }
        if isSplitMode {
            return [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
        }
        return [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]
        #endif
    }

    private var showsInlineFeedHeader: Bool {
        #if os(macOS)
        return false
        #else
        return !isSplitMode
        #endif
    }

    private var searchPlacement: SearchFieldPlacement {
        #if os(iOS)
        .navigationBarDrawer(displayMode: .automatic)
        #else
        .toolbar
        #endif
    }

    @ViewBuilder
    private var titledContent: some View {
        let content = ZStack {
            contentBody
        }
        .navigationTitle(
            ComicPlatform.isMacOS
                ? store.l10n.feedTitle(store.feedSource)
                : store.l10n.tabTitle(.browse)
        )

        #if os(iOS)
        if isSplitMode {
            content.comicInlineNavigationTitle()
        } else {
            content.comicLargeNavigationTitle()
        }
        #else
        content
        #endif
    }

    public var body: some View {
        titledContent
        .searchable(
            text: $searchText,
            isPresented: $isSearchPresented,
            placement: searchPlacement,
            prompt: store.l10n.searchPrompt
        )
        .searchSuggestions {
            searchSuggestionsContent
        }
        .onSubmit(of: .search) {
            triggerSearch(searchText)
        }
        .onChange(of: store.isAppLocked) { _, locked in
            guard locked else { return }
            isSearchPresented = false
            showFilterSheet = false
            showQuickSearchSheet = false
            showFeedOrderSheet = false
            showWebSignInSheet = false
            #if os(iOS)
            showAccountSettingsSheet = false
            #endif
            showOpenURLAlert = false
            openURLInput = ""
            closeImageSearchSheet()
        }
        .onChange(of: isSearchPresented) { _, presented in
            if presented {
                isDismissingAfterSubmit = false
                suppressSuggestionsForText = ""
                if searchText.isEmpty && !store.searchFilter.keyword.isEmpty {
                    searchText = store.searchFilter.keyword
                }
            }
        }
        .onChange(of: searchText) { _, newValue in
            if isDismissingAfterSubmit {
                if !store.isAppLocked && newValue.isEmpty && !store.searchFilter.keyword.isEmpty {
                    searchText = store.searchFilter.keyword
                }
                return
            }
            if newValue != suppressSuggestionsForText {
                suppressSuggestionsForText = ""
            }
            if newValue.isEmpty && !store.searchFilter.keyword.isEmpty {
                Task { await store.submitSearchQuery("") }
            }
        }
        .onChange(of: store.searchFilter.keyword) { _, newKeyword in
            if searchText != newKeyword {
                searchText = newKeyword
            }
            suppressSuggestionsForText = newKeyword
        }
        .onAppear {
            if searchText != store.searchFilter.keyword {
                searchText = store.searchFilter.keyword
            }
            if !store.searchFilter.keyword.isEmpty {
                suppressSuggestionsForText = store.searchFilter.keyword
            }
        }
            .toolbar {
                ToolbarItem(placement: .comicTopBarLeading) {
                    accountMenu
                }

                ToolbarItemGroup(placement: .comicTopBarTrailing) {
                    Menu {
                        Picker(
                            store.l10n.t(en: "Layout Density", zhHans: "布局样式", zhHant: "版面樣式", ja: "レイアウト"),
                            selection: Binding(
                                get: { store.settings.browseDensity },
                                set: { density in
                                    ComicHaptics.selection()
                                    Task { await store.updateSettings { $0.browseDensity = density } }
                                }
                            )
                        ) {
                            ForEach(BrowseDensity.allCases) { mode in
                                Label(store.l10n.browseDensityTitle(mode), systemImage: mode.systemImage).tag(mode)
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
                                guard !store.isAppLocked else { return }
                                resetImageSearchSelection()
                                imageSearchPresentation = ImageSearchPresentation()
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
                        Label(
                            store.l10n.t(en: "Display Mode", zhHans: "显示与工具", zhHant: "顯示與工具", ja: "表示とツール"),
                            systemImage: store.settings.browseDensity.systemImage
                        )
                    }

                    Button {
                        showQuickSearchSheet = true
                    } label: {
                        Label(
                            store.l10n.t(en: "Saved Searches", zhHans: "快捷搜索", zhHant: "快捷搜尋", ja: "クイック検索"),
                            systemImage: store.quickSearches.isEmpty ? "bookmark" : "bookmark.fill"
                        )
                    }

                    Button {
                        if searchText != store.searchFilter.keyword {
                            store.searchFilter.keyword = searchText
                        }
                        showFilterSheet = true
                    } label: {
                        Label(
                            store.l10n.t(en: "Filters", zhHans: "筛选", zhHant: "篩選", ja: "フィルター"),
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
                    #if os(iOS)
                    .presentationDetents([.medium, .large])
                    .presentationCornerRadius(28)
                    #endif
            }
            #if os(iOS)
            .sheet(isPresented: $showAccountSettingsSheet) {
                ComicSheetContainer(title: store.l10n.tabTitle(.account)) {
                    AccountView(store: store)
                } trailingFooter: {
                    Button(store.l10n.done) { showAccountSettingsSheet = false }
                        .fontWeight(.semibold)
                }
            }
            #endif
            .sheet(isPresented: $showWebSignInSheet) {
                AccountWebSignInSheet(initialTargetHost: store.activeLiveHost, l10n: store.l10n) { memberID, passHash, igneous, host in
                    guard showWebSignInSheet, !store.isAppLocked, !isSavingSession else { return }
                    isSavingSession = true
                    Task {
                        defer { isSavingSession = false }
                        guard !store.isAppLocked else { return }
                        let error = await store.saveLiveEHSession(
                            memberID: memberID,
                            passHash: passHash,
                            igneous: igneous,
                            username: "",
                            host: host
                        )
                        if let error, !store.isAppLocked {
                            store.showToast(LogRedactor.redact(error))
                        }
                    }
                }
            }
            .sheet(item: $imageSearchPresentation) { presentation in
                imageSearchSheet(presentationID: presentation.id)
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
                        guard !store.isAppLocked else { return }
                        let result = await store.openGalleryByInput(input)
                        guard !store.isAppLocked else { return }
                        switch result {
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

    private var signInTitle: String {
        store.l10n.t(en: "Sign In", zhHans: "登录", zhHant: "登入", ja: "サインイン")
    }

    @ViewBuilder
    private var accountMenu: some View {
        Group {
            if case .authorized = store.sessionStatus {
                Menu {
                    Section(store.l10n.t(en: "Active Site", zhHans: "当前站点", zhHant: "目前站點", ja: "利用サイト")) {
                        siteButton("E-Hentai", host: "e-hentai.org")
                        siteButton("ExHentai", host: "exhentai.org")
                    }
                    accountDestinationButton(
                        store.l10n.t(en: "Account…", zhHans: "账号…", zhHant: "帳號…", ja: "アカウント…")
                    )
                } label: {
                    Label(store.activeLiveHostLabel, systemImage: "person.crop.circle")
                }
            } else {
                Menu {
                    Button(signInTitle, systemImage: "safari", action: presentWebSignIn)
                    accountDestinationButton(
                        store.l10n.t(en: "Account Settings…", zhHans: "账号设置…", zhHant: "帳號設定…", ja: "アカウント設定…")
                    )
                } label: {
                    Label(signInTitle, systemImage: "person.crop.circle.badge.plus")
                        .fontWeight(.semibold)
                } primaryAction: {
                    presentWebSignIn()
                }
                .tint(.accentColor)
            }
        }
        .labelStyle(.titleAndIcon)
        .disabled(store.isAppLocked || isSavingSession || isSwitchingHost)
    }

    private func accountDestinationButton(_ title: String) -> some View {
        Button(title, systemImage: "person.crop.circle") {
            guard !store.isAppLocked else { return }
            #if os(iOS)
            if !isSplitMode {
                showAccountSettingsSheet = true
                return
            }
            #endif
            store.selectedDestination = .account
        }
    }

    private func siteButton(_ title: String, host: String) -> some View {
        Button(title, systemImage: store.activeLiveHost == host ? "checkmark" : "globe") {
            guard !store.isAppLocked, !isSwitchingHost, store.activeLiveHost != host else { return }
            ComicHaptics.selection()
            isSwitchingHost = true
            Task {
                defer { isSwitchingHost = false }
                guard !store.isAppLocked else { return }
                _ = await store.switchLiveHost(host)
            }
        }
    }

    private func presentWebSignIn() {
        guard !store.isAppLocked, !isSavingSession else { return }
        ComicHaptics.selection()
        showWebSignInSheet = true
    }

    @ViewBuilder
    private var contentBody: some View {
        switch store.browseState {
        case .idle, .loading:
            VStack(spacing: 12) {
                if showsInlineFeedHeader {
                    feedHeaderBars
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                }
                Spacer()
                ProgressView()
                Text(
                    store.l10n.t(
                        en: "Loading \(store.l10n.feedTitle(store.feedSource).lowercased()) catalog…",
                        zhHans: "正在加载「\(store.l10n.feedTitle(store.feedSource))」列表…",
                        zhHant: "正在載入「\(store.l10n.feedTitle(store.feedSource))」清單…",
                        ja: "\(store.l10n.feedTitle(store.feedSource))を読み込み中…"
                    )
                )
                .font(.subheadline)
                .foregroundStyle(.secondary)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .empty(let message):
            VStack(spacing: 0) {
                if showsInlineFeedHeader {
                    feedHeaderBars
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                } else if store.feedSource == .toplist {
                    toplistTimeframeBar
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                }
                Spacer(minLength: 0)
                ContentUnavailableView {
                    Label(
                        store.l10n.t(en: "No Galleries Found", zhHans: "未找到画廊", zhHant: "找不到畫廊", ja: "ギャラリーが見つかりません"),
                        systemImage: "magnifyingglass"
                    )
                } description: {
                    if store.nextCursor != nil || store.activeImageSearchNextURL != nil {
                        Text(
                            store.l10n.t(
                                en: "\(message) More server pages are available — tap Load Next Page to keep searching.",
                                zhHans: "\(message) 后续页面仍有更多结果，可点击「加载下一页」继续查找。",
                                zhHant: "\(message) 後續頁面仍有更多結果，可點擊「載入下一頁」繼續尋找。",
                                ja: "\(message) 次のページに一致する結果がある場合があります。"
                            )
                        )
                    } else {
                        Text(message)
                    }
                } actions: {
                    if store.nextCursor != nil || store.activeImageSearchNextURL != nil {
                        Button(
                            store.l10n.t(en: "Load Next Page", zhHans: "加载下一页", zhHant: "載入下一頁", ja: "次のページを読み込む")
                        ) {
                            Task { await store.loadBrowse(reset: false) }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    if store.feedSource == .watched {
                        Button(
                            store.l10n.t(en: "Open Account & My Tags", zhHans: "前往账号与我的标签", zhHant: "前往帳號與我的標籤", ja: "アカウントとマイタグを開く")
                        ) {
                            #if os(macOS)
                            store.selectedDestination = .account
                            #else
                            if horizontalSizeClass == .compact {
                                showAccountSettingsSheet = true
                            } else {
                                store.selectedDestination = .account
                            }
                            #endif
                        }
                        .buttonStyle(.bordered)
                    }
                    if !store.searchFilter.isDefault && (store.feedSource == .popular || store.feedSource == .toplist) {
                        Button(
                            store.l10n.t(
                                en: "Search All in \(store.l10n.feedTitle(.latest))",
                                zhHans: "在「\(store.l10n.feedTitle(.latest))」中全站搜索",
                                zhHant: "在「\(store.l10n.feedTitle(.latest))」中全站搜尋",
                                ja: "「\(store.l10n.feedTitle(.latest))」で全サイト検索"
                            )
                        ) {
                            store.feedSource = .latest
                            Task { await store.loadBrowse(reset: true) }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    if !store.searchFilter.isDefault {
                        Button(store.l10n.resetFilters) {
                            store.searchFilter = SearchFilter()
                            searchText = ""
                            Task { await store.loadBrowse(reset: true) }
                        }
                        .buttonStyle(.bordered)
                    }
                    Button(store.l10n.refresh) {
                        Task { await store.loadBrowse(reset: true) }
                    }
                    .buttonStyle(.bordered)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .failed(let error):
            VStack(spacing: 0) {
                if showsInlineFeedHeader {
                    feedHeaderBars
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                } else if store.feedSource == .toplist {
                    toplistTimeframeBar
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                }
                Spacer(minLength: 0)
                ContentUnavailableView {
                    Label(
                        store.l10n.t(en: "Could Not Load Catalog", zhHans: "目录加载失败", zhHant: "目錄載入失敗", ja: "カタログを読み込めません"),
                        systemImage: "exclamationmark.triangle"
                    )
                } description: {
                    Text(store.l10n.serviceErrorMessage(error))
                } actions: {
                    if error == .unauthorized || error == .sessionExpired {
                        Button {
                            presentWebSignIn()
                        } label: {
                            Label(
                                store.l10n.t(en: "Sign In", zhHans: "登录账号", zhHant: "登入帳號", ja: "サインイン"),
                                systemImage: "person.crop.circle.badge.plus"
                            )
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    Button(store.l10n.retry) {
                        Task { await store.loadBrowse(reset: true) }
                    }
                    .buttonStyle(.bordered)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .loaded(let items):
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if showsInlineFeedHeader {
                        feedHeaderBars
                    } else if store.feedSource == .toplist {
                        toplistTimeframeBar
                    }

                    if !store.searchFilter.isDefault || store.isImageSearchActive {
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
    private var feedHeaderBars: some View {
        VStack(alignment: .leading, spacing: 8) {
            feedPickerBar
            if !store.settings.visibleFeedOrder.contains(store.feedSource) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption2)
                    Text(
                        store.l10n.t(
                            en: "Showing temporary full-catalog results (\(store.l10n.feedTitle(store.feedSource)))",
                            zhHans: "当前为临时全站搜索视图（\(store.l10n.feedTitle(store.feedSource))）",
                            zhHant: "目前為臨時全站搜尋檢視（\(store.l10n.feedTitle(store.feedSource))）",
                            ja: "全カタログ検索結果を表示中（\(store.l10n.feedTitle(store.feedSource))）"
                        )
                    )
                    .font(.caption)
                    Spacer()
                    Button(store.l10n.t(en: "Back", zhHans: "返回", zhHant: "返回", ja: "戻る")) {
                        store.feedSource = store.settings.defaultStartupFeed
                        Task { await store.loadBrowse(reset: true) }
                    }
                    .font(.caption.weight(.semibold))
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.comicSecondarySystemGroupedBackground, in: RoundedRectangle(cornerRadius: 8))
            }
            if store.feedSource == .toplist {
                toplistTimeframeBar
            }
        }
    }

    @ViewBuilder
    private var feedPickerBar: some View {
        let visibleFeeds = store.settings.visibleFeedOrder
        if visibleFeeds.count > 1 {
            Picker(store.l10n.t(en: "Feed Source", zhHans: "频道切换", zhHant: "頻道切換", ja: "フィード"), selection: Binding(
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
            .labelsHidden()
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
                            .background(selected ? Color.accentColor : Color.comicSecondarySystemFill, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var activeCategorySummary: String? {
        let included = store.searchFilter.includedCategories
        let total = GalleryCategory.allCases.count
        guard included.count < total else { return nil }
        let sep = store.l10n.t(en: ", ", zhHans: "、", zhHant: "、", ja: "・")
        let includedOrdered = GalleryCategory.allCases.filter { included.contains($0) }
        let excludedOrdered = GalleryCategory.allCases.filter { !included.contains($0) }
        if includedOrdered.count <= 2 {
            let names = includedOrdered.map { store.l10n.categoryTitle($0) }.joined(separator: sep)
            return store.l10n.t(
                en: "Only: \(names)",
                zhHans: "仅看：\(names)",
                zhHant: "僅看：\(names)",
                ja: "表示：\(names)"
            )
        }
        if excludedOrdered.count <= 2 {
            let names = excludedOrdered.map { store.l10n.categoryTitle($0) }.joined(separator: sep)
            return store.l10n.t(
                en: "Excluded: \(names)",
                zhHans: "已排除：\(names)",
                zhHant: "已排除：\(names)",
                ja: "除外：\(names)"
            )
        }
        return store.l10n.t(
            en: "\(included.count)/\(total) categories",
            zhHans: "已选 \(included.count)/\(total) 分类",
            zhHant: "已選 \(included.count)/\(total) 分類",
            ja: "\(included.count)/\(total) カテゴリ"
        )
    }

    private var activeFilterStrip: some View {
        let trimmedKeyword = store.searchFilter.keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        let countText = store.l10n.t(
            en: "\(store.totalResultCount) results",
            zhHans: "共 \(store.totalResultCount) 条结果",
            zhHant: "共 \(store.totalResultCount) 筆結果",
            ja: "\(store.totalResultCount) 件の結果"
        )
        var segments: [String] = []
        if !trimmedKeyword.isEmpty {
            segments.append("「\(trimmedKeyword)」")
        }
        if let catSummary = activeCategorySummary {
            segments.append(catSummary)
        }
        segments.append(countText)
        let labelText = segments.joined(separator: " · ")

        return HStack(spacing: 8) {
            Button {
                showFilterSheet = true
            } label: {
                Label(labelText, systemImage: trimmedKeyword.isEmpty ? "line.3.horizontal.decrease.circle.fill" : "magnifyingglass")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .buttonStyle(.plain)
            Spacer()
            Button(store.l10n.clearFilters) {
                store.searchFilter = SearchFilter()
                searchText = ""
                suppressSuggestionsForText = ""
                Task { await store.loadBrowse(reset: true) }
            }
            .font(.caption.weight(.semibold))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.comicSecondarySystemGroupedBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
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
            Button(
                savedPage.map { store.l10n.resumePage($0 + 1) } ?? store.l10n.startReading,
                systemImage: "book.pages"
            ) {
                store.openReader(for: item)
            }

            Menu(
                store.l10n.t(en: "Favorite (Local)", zhHans: "本地收藏", zhHant: "本地收藏", ja: "ローカルお気に入り"),
                systemImage: store.favorites[item.id] != nil ? "heart.fill" : "heart"
            ) {
                if store.favorites[item.id] != nil {
                    Button(
                        store.l10n.t(en: "Remove Favorite", zhHans: "取消收藏", zhHant: "取消收藏", ja: "お気に入り解除"),
                        role: .destructive
                    ) {
                        Task { await store.toggleFavorite(gallery: item) }
                    }
                }
                ForEach(store.favoriteCategories) { cat in
                    Button(store.l10n.favoriteCategoryDisplayName(cat)) {
                        Task { await store.setFavorite(gallery: item, categoryIndex: cat.index) }
                    }
                }
            }

            if taskStatus == .completed {
                Button(
                    store.l10n.t(en: "Remove Offline Copy", zhHans: "删除离线副本", zhHant: "刪除離線副本", ja: "オフラインデータを削除"),
                    systemImage: "trash",
                    role: .destructive
                ) {
                    Task { await store.deleteOfflineDownload(galleryID: item.id) }
                }
            } else {
                Button(
                    store.l10n.t(en: "Save Offline", zhHans: "离线保存", zhHant: "離線儲存", ja: "オフライン保存"),
                    systemImage: "arrow.down.circle"
                ) {
                    Task { await store.startOfflineDownload(gallery: item) }
                }
            }

            let categoryLabel = store.l10n.categoryTitle(item.category)
            Button(
                store.l10n.t(
                    en: "Only \(categoryLabel)",
                    zhHans: "仅看「\(categoryLabel)」",
                    zhHant: "僅看「\(categoryLabel)」",
                    ja: "「\(categoryLabel)」のみ表示"
                ),
                systemImage: "line.3.horizontal.decrease"
            ) {
                store.searchFilter.includedCategories = [item.category]
                Task { await store.loadBrowse(reset: true) }
            }
            if store.searchFilter.includedCategories.count > 1 && store.searchFilter.includedCategories.contains(item.category) {
                Button(
                    store.l10n.t(
                        en: "Exclude \(categoryLabel)",
                        zhHans: "排除「\(categoryLabel)」",
                        zhHant: "排除「\(categoryLabel)」",
                        ja: "「\(categoryLabel)」を除外"
                    ),
                    systemImage: "minus.circle"
                ) {
                    store.searchFilter.includedCategories.remove(item.category)
                    Task { await store.loadBrowse(reset: true) }
                }
            }
        } preview: {
            GalleryContextMenuPreview(gallery: item, progress: store.readingProgress[item.id])
        }
    }

    @ViewBuilder
    private var paginationFooter: some View {
        if store.nextCursor != nil || store.activeImageSearchNextURL != nil {
            HStack {
                Spacer()
                if store.isLoadingMore {
                    ProgressView(store.l10n.t(en: "Loading more…", zhHans: "正在加载更多…", zhHant: "正在載入更多…", ja: "読み込み中…"))
                } else {
                    Button {
                        Task { await store.loadBrowse(reset: false) }
                    } label: {
                        Label(store.l10n.loadMore, systemImage: "arrow.down.circle")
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

    private var isSuggestionsSuppressed: Bool {
        !suppressSuggestionsForText.isEmpty && searchText == suppressSuggestionsForText
    }

    private func imageSearchSheet(presentationID: UUID) -> some View {
        ComicSheetContainer(
            title: store.l10n.t(en: "Search by Image", zhHans: "以图搜图", zhHant: "以圖搜圖", ja: "画像検索"),
            minWidth: 460,
            idealWidth: 540,
            minHeight: 340,
            idealHeight: 400
        ) {
            Form {
                Section(store.l10n.t(en: "Image Search Options", zhHans: "以图搜图选项", zhHant: "以圖搜圖選項", ja: "画像検索オプション")) {
                    Toggle(store.l10n.t(en: "Use Similarity Scan", zhHans: "相似图搜索 (fs_similar)", zhHant: "相似圖搜尋", ja: "類似画像検索"), isOn: $imageSearchOptions.similarSearch)
                    Toggle(store.l10n.t(en: "Only Search Covers", zhHans: "仅搜索封面 (fs_covers)", zhHant: "僅搜尋封面", ja: "表紙のみ検索"), isOn: $imageSearchOptions.coversOnly)
                    Toggle(store.l10n.t(en: "Include Expunged", zhHans: "包含已删除画廊", zhHant: "包含已刪除畫廊", ja: "削除済みを含める"), isOn: $imageSearchOptions.includeExpunged)
                }
                Section {
                    Button {
                        guard !store.isAppLocked else { return }
                        resetImageSearchSelection()
                        showImagePhotoPicker = true
                    } label: {
                        Label(
                            store.l10n.t(en: "Choose Image from Photos", zhHans: "从相册选择图片并搜索", zhHant: "從相簿選擇圖片並搜尋", ja: "写真から画像を選択して検索"),
                            systemImage: "photo.on.rectangle.angled"
                        )
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)

                    #if os(macOS)
                    Button {
                        guard !store.isAppLocked else { return }
                        resetImageSearchSelection()
                        showImageFileImporter = true
                    } label: {
                        Label(
                            store.l10n.t(en: "Choose Image File…", zhHans: "选择图片文件…", zhHant: "選擇圖片檔案…", ja: "画像ファイルを選択…"),
                            systemImage: "folder"
                        )
                    }
                    .buttonStyle(.bordered)
                    #endif

                    if let imageSearchError {
                        Label(imageSearchError, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
            }
            .comicGroupedFormStyle()
        } trailingFooter: {
            Button(store.l10n.done) { closeImageSearchSheet() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.cancelAction)
        }
        #if os(iOS)
        .presentationDetents([.medium])
        #endif
        .photosPicker(
            isPresented: $showImagePhotoPicker,
            selection: Binding(
                get: { selectedPhotoItem },
                set: { item in
                    guard imageSearchPresentation?.id == presentationID, !store.isAppLocked else { return }
                    selectedPhotoItem = item
                }
            ),
            matching: .images,
            photoLibrary: .shared()
        )
        .onChange(of: selectedPhotoItem) { _, item in
            guard let item, imageSearchPresentation?.id == presentationID else { return }
            selectedPhotoItem = nil
            loadImageSearchSelection(presentationID: presentationID) {
                guard let data = try await item.loadTransferable(type: Data.self) else {
                    throw ComicImageSearchEncodingError.unsupportedImageFormat
                }
                return data
            }
        }
        #if os(macOS)
        .fileImporter(isPresented: $showImageFileImporter, allowedContentTypes: [.image]) { result in
            loadImageSearchSelection(presentationID: presentationID) {
                let url = try result.get()
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }

                let maxInputBytes = 25 * 1024 * 1024
                let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize
                if let size, size > maxInputBytes {
                    throw ComicImageSearchEncodingError.inputTooLarge(maxBytes: maxInputBytes)
                }

                try Task.checkCancellation()
                let file = try FileHandle(forReadingFrom: url)
                defer { try? file.close() }
                return try file.read(upToCount: maxInputBytes + 1) ?? Data()
            }
        }
        #endif
        .onDisappear {
            if let current = imageSearchPresentation, current.id != presentationID { return }
            resetImageSearchSelection()
        }
    }

    private func loadImageSearchSelection(
        presentationID: UUID,
        load: @escaping @Sendable () async throws -> Data
    ) {
        guard imageSearchPresentation?.id == presentationID, !store.isAppLocked else { return }
        imageSearchLoadTask?.cancel()
        let requestID = UUID()
        imageSearchRequestID = requestID
        imageSearchError = nil
        let options = imageSearchOptions

        imageSearchLoadTask = Task {
            defer {
                if imageSearchRequestID == requestID {
                    imageSearchLoadTask = nil
                }
            }

            let worker = Task.detached(priority: .userInitiated) {
                try Task.checkCancellation()
                let rawData = try await load()
                try Task.checkCancellation()
                let jpegData = try ComicPlatform.prepareImageSearchJPEGData(from: rawData)
                #if os(iOS)
                // The iOS helper can return the input bytes if re-encoding fails.
                if jpegData == rawData {
                    guard let source = CGImageSourceCreateWithData(jpegData as CFData, nil),
                          CGImageSourceGetType(source) as String? == UTType.jpeg.identifier,
                          CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else {
                        throw ComicImageSearchEncodingError.encodingFailed
                    }
                }
                #endif
                return jpegData
            }

            do {
                let jpegData = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: {
                    worker.cancel()
                }
                guard !Task.isCancelled, imageSearchRequestID == requestID,
                      imageSearchPresentation?.id == presentationID, !store.isAppLocked else { return }

                imageSearchLoadTask = nil
                closeImageSearchSheet()
                await store.searchByImage(data: jpegData, filename: "lookup.jpg", options: options)
            } catch {
                guard !Task.isCancelled, imageSearchRequestID == requestID,
                      imageSearchPresentation?.id == presentationID, !store.isAppLocked else { return }
                imageSearchError = store.l10n.localizedErrorMessage(error)
            }
        }
    }

    private func closeImageSearchSheet() {
        imageSearchPresentation = nil
        resetImageSearchSelection()
    }

    private func resetImageSearchSelection() {
        imageSearchLoadTask?.cancel()
        imageSearchLoadTask = nil
        imageSearchRequestID = UUID()
        showImagePhotoPicker = false
        selectedPhotoItem = nil
        imageSearchError = nil
        #if os(macOS)
        showImageFileImporter = false
        #endif
    }

    private func triggerSearch(_ query: String) {
        let cleaned = query.trimmingCharacters(in: .whitespacesAndNewlines)
        isDismissingAfterSubmit = true
        suppressSuggestionsForText = cleaned
        store.searchFilter.keyword = cleaned
        searchText = cleaned
        isSearchPresented = false
        ComicPlatform.dismissKeyboard()
        Task {
            await store.submitSearchQuery(cleaned)
            try? await Task.sleep(for: .milliseconds(250))
            if !isSearchPresented && searchText != store.searchFilter.keyword {
                searchText = store.searchFilter.keyword
            }
            isDismissingAfterSubmit = false
        }
    }

    @ViewBuilder
    private var searchSuggestionsContent: some View {
        let _ = store.tagTranslationStatus.totalTags
        if !isSuggestionsSuppressed {
            let trimmedInput = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedInput.isEmpty {
                Button {
                    triggerSearch(trimmedInput)
                } label: {
                    Label(
                        store.l10n.t(
                            en: "Search \"\(trimmedInput)\"",
                            zhHans: "搜索「\(trimmedInput)」",
                            zhHant: "搜尋「\(trimmedInput)」",
                            ja: "「\(trimmedInput)」を検索"
                        ),
                        systemImage: "magnifyingglass"
                    )
                    .font(.subheadline.weight(.semibold))
                }
            }

            let liveSuggestions = store.tagTranslator.suggestTags(query: searchText, limit: 12)
            if !liveSuggestions.isEmpty {
                Section(store.l10n.t(en: "Tag Suggestions", zhHans: "标签智能补全（中/英）", zhHant: "標籤智慧補全（中/英）", ja: "タグ候補")) {
                    ForEach(liveSuggestions) { suggestion in
                        Button {
                            let newQuery = appendTagToken(suggestion.queryToken, to: searchText)
                            triggerSearch(newQuery)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(suggestion.chineseName ?? suggestion.name)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(.primary)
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
                    }
                }
            }

            if !store.searchHistory.isEmpty {
                Section(store.l10n.t(en: "Recent Searches", zhHans: "最近搜索", zhHant: "最近搜尋", ja: "最近の検索")) {
                    ForEach(store.searchHistory.prefix(6), id: \.self) { query in
                        Button {
                            triggerSearch(query)
                        } label: {
                            Label(query, systemImage: "clock.arrow.circlepath")
                                .foregroundStyle(.primary)
                        }
                    }
                }
            }
        }
    }

    private func appendTagToken(_ token: String, to existing: String) -> String {
        TagTranslationService.replacingActiveFragment(in: existing, with: token)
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
        ComicSheetContainer(
            title: l10n.t(en: "Home Feeds", zhHans: "首页频道与默认页", zhHant: "首頁頻道與預設頁", ja: "ホームフィード")
        ) {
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
                                        .background(Color.comicSecondarySystemFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                }
                                .buttonStyle(.plain)
                                .disabled(index == 0)

                                Button {
                                    moveFeed(at: index, direction: 1)
                                } label: {
                                    Image(systemName: "chevron.down")
                                        .font(.caption.weight(.semibold))
                                        .frame(width: 28, height: 28)
                                        .background(Color.comicSecondarySystemFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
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
                                        .background(Color.comicSecondarySystemFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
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
            #if os(iOS)
            .environment(\.editMode, .constant(.active))
            #endif
        } trailingFooter: {
            Button(l10n.done) { dismiss() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
        }
        .onAppear {
            orderedFeeds = store.settings.normalizedFeedOrder
            hiddenFeeds = Set(store.settings.hiddenFeedSources)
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
        guard !store.isAppLocked else { return }
        let newOrder = orderedFeeds
        let newHidden = orderedFeeds.filter { hiddenFeeds.contains($0) }
        Task {
            guard !store.isAppLocked else { return }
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
