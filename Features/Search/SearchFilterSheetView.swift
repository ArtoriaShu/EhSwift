import ComicCore
import SwiftUI

// MARK: - Advanced Search & 10-Category Filter Sheet

public struct SearchFilterSheetView: View {
    private enum FilterScope: String, CaseIterable, Identifiable {
        case currentFeed
        case fullCatalog
        var id: String { rawValue }
    }

    @Bindable var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var draftFilter: SearchFilter
    @State private var minPagesText: String
    @State private var maxPagesText: String
    @State private var useDateSeek: Bool
    @State private var seekDate: Date
    @State private var filterScope: FilterScope
    @State private var quickSearchName: String = ""
    @State private var showSavePrompt = false

    private let languages = [
        "Any", "Chinese", "English", "Japanese", "Korean",
        "French", "German", "Spanish", "Russian", "Speechless"
    ]

    public init(store: AppStore) {
        self.store = store
        self._draftFilter = State(initialValue: store.searchFilter)
        self._minPagesText = State(initialValue: store.searchFilter.minPages.map(String.init) ?? "")
        self._maxPagesText = State(initialValue: store.searchFilter.maxPages.map(String.init) ?? "")
        self._useDateSeek = State(initialValue: store.searchFilter.seekBeforeDate != nil)
        self._seekDate = State(initialValue: store.searchFilter.seekBeforeDate ?? Date())
        self._filterScope = State(initialValue: .currentFeed)
    }

    private var l10n: L10n { store.l10n }

    private var isFixedFeedSource: Bool {
        store.feedSource == .popular || store.feedSource == .toplist
    }

    private var computedFilter: SearchFilter {
        var copy = draftFilter
        copy.keyword = draftFilter.keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        let minTrimmed = minPagesText.trimmingCharacters(in: .whitespacesAndNewlines)
        let maxTrimmed = maxPagesText.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.minPages = minTrimmed.isEmpty ? nil : Int(minTrimmed)
        copy.maxPages = maxTrimmed.isEmpty ? nil : Int(maxTrimmed)
        if useDateSeek {
            let startOfNextDay = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: seekDate))
            copy.seekBeforeDate = startOfNextDay?.addingTimeInterval(-1) ?? seekDate
        } else {
            copy.seekBeforeDate = nil
        }
        return copy
    }

    private var validationError: String? {
        let minTrimmed = minPagesText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !minTrimmed.isEmpty && Int(minTrimmed) == nil {
            return l10n.t(
                en: "Minimum pages must be a whole number.",
                zhHans: "最少页数必须为整数。",
                zhHant: "最少頁數必須為整數。",
                ja: "最小ページ数は整数で入力してください。"
            )
        }
        let maxTrimmed = maxPagesText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !maxTrimmed.isEmpty && Int(maxTrimmed) == nil {
            return l10n.t(
                en: "Maximum pages must be a whole number.",
                zhHans: "最多页数必须为整数。",
                zhHant: "最多頁數必須為整數。",
                ja: "最大ページ数は整数で入力してください。"
            )
        }
        return l10n.filterValidationError(computedFilter)
    }

    private var categorySelectionSummary: String {
        let included = draftFilter.includedCategories
        let total = GalleryCategory.allCases.count
        if included.count == total {
            return l10n.t(
                en: "All \(total) categories included",
                zhHans: "已选全部 \(total) 个分类",
                zhHant: "已選全部 \(total) 個分類",
                ja: "全 \(total) カテゴリを表示"
            )
        }
        if included.isEmpty {
            return l10n.t(
                en: "None selected (select at least 1)",
                zhHans: "未选择分类（请至少保留 1 个）",
                zhHant: "未選擇分類（請至少保留 1 個）",
                ja: "未選択（1つ以上選択してください）"
            )
        }
        let excluded = GalleryCategory.allCases.filter { !included.contains($0) }
        let includedOrdered = GalleryCategory.allCases.filter { included.contains($0) }
        let sep = l10n.t(en: ", ", zhHans: "、", zhHant: "、", ja: "・")
        if includedOrdered.count <= 3 {
            let names = includedOrdered.map { l10n.categoryTitle($0) }.joined(separator: sep)
            return l10n.t(
                en: "Only: \(names) (\(included.count)/\(total))",
                zhHans: "仅显示：\(names)（\(included.count)/\(total)）",
                zhHant: "僅顯示：\(names)（\(included.count)/\(total)）",
                ja: "表示中：\(names)（\(included.count)/\(total)）"
            )
        }
        if excluded.count <= 3 {
            let names = excluded.map { l10n.categoryTitle($0) }.joined(separator: sep)
            return l10n.t(
                en: "Excluded: \(names) (\(included.count)/\(total))",
                zhHans: "已排除：\(names)（保留 \(included.count)/\(total)）",
                zhHant: "已排除：\(names)（保留 \(included.count)/\(total)）",
                ja: "除外：\(names)（\(included.count)/\(total)）"
            )
        }
        return l10n.t(
            en: "\(included.count) of \(total) categories selected",
            zhHans: "已选 \(included.count)/\(total) 个分类",
            zhHant: "已選 \(included.count)/\(total) 個分類",
            ja: "\(included.count)/\(total) カテゴリを選択中"
        )
    }

    private func syncDraftFromStore() {
        draftFilter = store.searchFilter
        minPagesText = store.searchFilter.minPages.map(String.init) ?? ""
        maxPagesText = store.searchFilter.maxPages.map(String.init) ?? ""
        useDateSeek = store.searchFilter.seekBeforeDate != nil
        seekDate = store.searchFilter.seekBeforeDate ?? Date()
    }

    private func resetFilters() {
        ComicHaptics.selection()
        draftFilter = SearchFilter()
        minPagesText = ""
        maxPagesText = ""
        useDateSeek = false
    }

    private func applyFilters() {
        let finalFilter = computedFilter
        let requiresServerSearch = finalFilter.includeExpunged || finalFilter.onlyWithTorrents
        store.searchFilter = finalFilter
        if isFixedFeedSource && (filterScope == .fullCatalog || requiresServerSearch) {
            store.feedSource = .latest
        }
        dismiss()
        Task { await store.loadBrowse(reset: true) }
    }

    private var categoryColumns: [GridItem] {
        [
            GridItem(.flexible(), spacing: 10),
            GridItem(.flexible(), spacing: 10)
        ]
    }

    public var body: some View {
        ComicSheetContainer(
            title: l10n.t(en: "Search & Filters", zhHans: "搜索与筛选", zhHant: "搜尋與篩選", ja: "検索とフィルター"),
            minWidth: 560,
            idealWidth: 640,
            minHeight: 560,
            idealHeight: 720
        ) {
            Form {
                if let error = validationError {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                            .font(.footnote)
                    }
                }

                if isFixedFeedSource {
                    Section {
                        Picker(
                            l10n.t(en: "Filter Scope", zhHans: "筛选范围", zhHant: "篩選範圍", ja: "フィルター範囲"),
                            selection: $filterScope
                        ) {
                            Text(
                                l10n.t(
                                    en: "Current (\(l10n.feedTitle(store.feedSource)))",
                                    zhHans: "当前频道（\(l10n.feedTitle(store.feedSource))）",
                                    zhHant: "目前頻道（\(l10n.feedTitle(store.feedSource))）",
                                    ja: "現在のフィード（\(l10n.feedTitle(store.feedSource))）"
                                )
                            ).tag(FilterScope.currentFeed)
                            Text(
                                l10n.t(
                                    en: "All Galleries (\(l10n.feedTitle(.latest)))",
                                    zhHans: "全站筛选（\(l10n.feedTitle(.latest))）",
                                    zhHant: "全站篩選（\(l10n.feedTitle(.latest))）",
                                    ja: "全ギャラリー（\(l10n.feedTitle(.latest))）"
                                )
                            ).tag(FilterScope.fullCatalog)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    } header: {
                        Text(l10n.t(en: "Filter Scope", zhHans: "筛选范围", zhHant: "篩選範圍", ja: "フィルター範囲"))
                    } footer: {
                        Text(
                            filterScope == .currentFeed
                                ? l10n.t(
                                    en: "Filters items in the current \(l10n.feedTitle(store.feedSource)) list locally. Switch to All Galleries for full server-side search.",
                                    zhHans: "将在当前「\(l10n.feedTitle(store.feedSource))」榜单内进行本地筛选；如需搜索全站请切换到「全站筛选」。",
                                    zhHant: "將在目前「\(l10n.feedTitle(store.feedSource))」榜單內進行本地篩選；如需搜尋全站請切換到「全站篩選」。",
                                    ja: "現在のフィード内をローカルで絞り込みます。全サイト検索には「全ギャラリー」を選択してください。"
                                )
                                : l10n.t(
                                    en: "Switches to \(l10n.feedTitle(.latest)) and runs a full server-side search across the entire catalog.",
                                    zhHans: "应用后将切换到「\(l10n.feedTitle(.latest))」并执行全站服务端筛选。",
                                    zhHant: "套用後將切換到「\(l10n.feedTitle(.latest))」並執行全站伺服器端篩選。",
                                    ja: "「\(l10n.feedTitle(.latest))」へ切り替えて全ギャラリーを検索します。"
                                )
                        )
                    }
                }

                Section(l10n.t(en: "Keyword & Tags", zhHans: "关键词与标签", zhHant: "關鍵字與標籤", ja: "キーワード・タグ")) {
                    HStack(spacing: 8) {
                        TextField("", text: $draftFilter.keyword, prompt: Text(l10n.searchPrompt))
                            .labelsHidden()
                            .comicDisableAutocapitalization()
                            .autocorrectionDisabled()
                            #if os(macOS)
                            .textFieldStyle(.roundedBorder)
                            #endif
                        if !draftFilter.keyword.isEmpty {
                            Button {
                                draftFilter.keyword = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(l10n.clear)
                        }
                    }
                }

                Section {
                    LazyVGrid(columns: categoryColumns, spacing: 10) {
                        ForEach(GalleryCategory.allCases) { category in
                            let isIncluded = draftFilter.includedCategories.contains(category)
                            let accent = Color.categoryAccent(for: category)
                            let title = l10n.categoryTitle(category)
                            Button {
                                ComicHaptics.selection()
                                if isIncluded {
                                    draftFilter.includedCategories.remove(category)
                                } else {
                                    draftFilter.includedCategories.insert(category)
                                }
                            } label: {
                                HStack(spacing: 7) {
                                    Image(systemName: isIncluded ? "checkmark.circle.fill" : "circle")
                                        .font(.subheadline.weight(.semibold))
                                    Text(title)
                                        .font(.subheadline.weight(.semibold))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.85)
                                    Spacer(minLength: 0)
                                }
                                .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                                .padding(.horizontal, 12)
                                .foregroundStyle(isIncluded ? accent : .secondary)
                                .background(
                                    isIncluded ? accent.opacity(0.18) : Color.comicTertiarySystemFill,
                                    in: Capsule()
                                )
                                .overlay(
                                    Capsule().strokeBorder(
                                        isIncluded ? accent.opacity(0.65) : Color.comicSeparator.opacity(0.45),
                                        lineWidth: isIncluded ? 1.25 : 1
                                    )
                                )
                                .opacity(isIncluded ? 1.0 : 0.78)
                                .contentShape(Capsule())
                            }
                            .buttonStyle(.borderless)
                            .contextMenu {
                                Button {
                                    ComicHaptics.lightImpact()
                                    draftFilter.includedCategories = [category]
                                } label: {
                                    Label(
                                        l10n.t(
                                            en: "Only \(title)",
                                            zhHans: "仅看「\(title)」",
                                            zhHant: "僅看「\(title)」",
                                            ja: "「\(title)」のみ表示"
                                        ),
                                        systemImage: "line.3.horizontal.decrease.circle"
                                    )
                                }
                                Button {
                                    ComicHaptics.lightImpact()
                                    draftFilter.includedCategories = Set(GalleryCategory.allCases).subtracting([category])
                                } label: {
                                    Label(
                                        l10n.t(
                                            en: "Exclude Only \(title)",
                                            zhHans: "仅排除「\(title)」",
                                            zhHant: "僅排除「\(title)」",
                                            ja: "「\(title)」のみ除外"
                                        ),
                                        systemImage: "minus.circle"
                                    )
                                }
                                Button {
                                    ComicHaptics.selection()
                                    draftFilter.includedCategories = Set(GalleryCategory.allCases)
                                } label: {
                                    Label(
                                        l10n.t(en: "Select All Categories", zhHans: "全选所有分类", zhHant: "全選所有分類", ja: "すべてのカテゴリを選択"),
                                        systemImage: "checkmark.circle"
                                    )
                                }
                            }
                            .accessibilityAddTraits(isIncluded ? [.isSelected] : [])
                            .accessibilityHint(
                                l10n.t(
                                    en: "Tap to include or exclude; press and hold for solo or exclude-only actions.",
                                    zhHans: "轻点切换包含或排除；长按可仅看或仅排除此分类。",
                                    zhHant: "輕點切換包含或排除；長按可僅看或僅排除此分類。",
                                    ja: "タップで表示/除外を切替、長押しで単独表示メニューを開きます。"
                                )
                            )
                            .accessibilityAction(named: Text(l10n.t(en: "Solo \(title)", zhHans: "仅看 \(title)", zhHant: "僅看 \(title)", ja: "\(title)のみ"))) {
                                draftFilter.includedCategories = [category]
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)

                    Text(categorySelectionSummary)
                        .font(.caption)
                        .foregroundStyle(draftFilter.includedCategories.isEmpty ? .red : .secondary)

                    HStack(spacing: 8) {
                        Button(l10n.t(en: "Select All", zhHans: "全选", zhHant: "全選", ja: "すべて選択")) {
                            ComicHaptics.selection()
                            draftFilter.includedCategories = Set(GalleryCategory.allCases)
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .controlSize(.small)

                        Button(l10n.t(en: "Invert", zhHans: "反选", zhHant: "反選", ja: "選択を反転")) {
                            ComicHaptics.selection()
                            let inverted = Set(GalleryCategory.allCases).subtracting(draftFilter.includedCategories)
                            draftFilter.includedCategories = inverted
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .controlSize(.small)

                        Spacer(minLength: 8)

                        Text("f_cats=\(GalleryCategory.excludedMask(for: draftFilter.includedCategories))")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.comicTertiarySystemFill, in: Capsule())
                    }
                } header: {
                    Text(l10n.t(en: "Categories (Tap to Toggle · Hold for Solo)", zhHans: "分类筛选（轻点开关 · 长按仅看）", zhHant: "分類篩選（輕點開關 · 長按僅看）", ja: "カテゴリ（タップで切替・長押しで単独）"))
                }

                Section(l10n.t(en: "Sort & Language", zhHans: "排序与语言", zhHant: "排序與語言", ja: "並び替えと言語")) {
                    Picker(l10n.t(en: "Sort By", zhHans: "排序方式", zhHant: "排序方式", ja: "並び替え"), selection: $draftFilter.sortOption) {
                        ForEach(BrowseSortOption.allCases) { option in
                            Text(l10n.sortOptionTitle(option)).tag(option)
                        }
                    }

                    Picker(
                        l10n.t(en: "Language", zhHans: "语言", zhHant: "語言", ja: "言語"),
                        selection: Binding(
                            get: { draftFilter.language ?? "Any" },
                            set: { draftFilter.language = $0 == "Any" ? nil : $0 }
                        )
                    ) {
                        ForEach(languages, id: \.self) { lang in
                            Text(l10n.galleryLanguageTitle(lang)).tag(lang)
                        }
                    }
                }

                Section(l10n.t(en: "Rating & Page Count", zhHans: "评分与页数", zhHant: "評分與頁數", ja: "評価とページ数")) {
                    Stepper(value: $draftFilter.minRating, in: 1...5) {
                        LabeledContent(
                            l10n.t(en: "Minimum Rating", zhHans: "最低评分", zhHant: "最低評分", ja: "最低評価"),
                            value: "\(draftFilter.minRating)+ ★"
                        )
                    }

                    #if os(macOS)
                    LabeledContent(l10n.t(en: "Page Count", zhHans: "页数范围", zhHant: "頁數範圍", ja: "ページ数")) {
                        HStack(spacing: 8) {
                            TextField(
                                "",
                                text: $minPagesText,
                                prompt: Text(l10n.t(en: "Min Pages", zhHans: "最少页数", zhHant: "最少頁數", ja: "最小"))
                            )
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 96)

                            Text(l10n.t(en: "to", zhHans: "至", zhHant: "至", ja: "〜"))
                                .font(.caption)
                                .foregroundStyle(.secondary)

                            TextField(
                                "",
                                text: $maxPagesText,
                                prompt: Text(l10n.t(en: "Max Pages", zhHans: "最多页数", zhHant: "最多頁數", ja: "最大"))
                            )
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 96)
                        }
                    }
                    #else
                    HStack(spacing: 10) {
                        TextField(l10n.t(en: "Min Pages", zhHans: "最少页数", zhHant: "最少頁數", ja: "最小ページ"), text: $minPagesText)
                            .comicKeyboardTypeNumbers()
                            .frame(maxWidth: .infinity)
                        Text(l10n.t(en: "to", zhHans: "至", zhHant: "至", ja: "〜"))
                            .foregroundStyle(.secondary)
                        TextField(l10n.t(en: "Max Pages", zhHans: "最多页数", zhHant: "最多頁數", ja: "最大ページ"), text: $maxPagesText)
                            .comicKeyboardTypeNumbers()
                            .frame(maxWidth: .infinity)
                    }
                    #endif
                }

                Section(l10n.t(en: "Jump by Published Date", zhHans: "按发布日期跳转", zhHant: "按發布日期跳轉", ja: "投稿日で絞り込み")) {
                    Toggle(
                        l10n.t(en: "Published On or Before Date", zhHans: "发布于指定日期及之前", zhHant: "發布於指定日期及之前", ja: "指定日以前に投稿"),
                        isOn: $useDateSeek
                    )
                    if useDateSeek {
                        DatePicker(
                            l10n.t(en: "Seek Date", zhHans: "截止日期", zhHant: "截止日期", ja: "基準日"),
                            selection: $seekDate,
                            in: ...Date(),
                            displayedComponents: .date
                        )
                    }
                }

                Section {
                    if !isFixedFeedSource || filterScope == .fullCatalog {
                        Toggle(
                            l10n.t(en: "Show Expunged Galleries (f_sh)", zhHans: "显示已删除画廊 (f_sh)", zhHant: "顯示已刪除畫廊 (f_sh)", ja: "削除済みギャラリーを表示 (f_sh)"),
                            isOn: $draftFilter.includeExpunged
                        )
                        Toggle(
                            l10n.t(en: "Only Galleries with Torrents (f_sto)", zhHans: "仅显示含种子画廊 (f_sto)", zhHant: "僅顯示含種子畫廊 (f_sto)", ja: "トレントありのみ表示 (f_sto)"),
                            isOn: $draftFilter.onlyWithTorrents
                        )
                    }
                    Toggle(
                        l10n.t(en: "Search Gallery Names", zhHans: "搜索画廊标题", zhHant: "搜尋畫廊標題", ja: "ギャラリー名を検索"),
                        isOn: $draftFilter.searchName
                    )
                    Toggle(
                        l10n.t(en: "Search Gallery Tags", zhHans: "搜索画廊标签", zhHant: "搜尋畫廊標籤", ja: "タグを検索"),
                        isOn: $draftFilter.searchTags
                    )
                    if !isFixedFeedSource || filterScope == .fullCatalog {
                        Toggle(
                            l10n.t(en: "Search Gallery Description", zhHans: "搜索画廊简介", zhHant: "搜尋畫廊簡介", ja: "説明文を検索"),
                            isOn: $draftFilter.searchDescription
                        )
                    }
                } header: {
                    Text(
                        l10n.t(
                            en: "Advanced Search Options",
                            zhHans: "高级搜索选项",
                            zhHant: "進階搜尋選項",
                            ja: "詳細検索オプション"
                        )
                    )
                } footer: {
                    if isFixedFeedSource && filterScope == .currentFeed {
                        Text(
                            l10n.t(
                                en: "Switch Filter Scope to All Galleries to use server-side Expunged, Torrent, and Description filters.",
                                zhHans: "切换到「全站筛选」后可使用服务端已删除、种子及简介筛选选项。",
                                zhHant: "切換到「全站篩選」後可使用伺服器端已刪除、種子及簡介篩選選項。",
                                ja: "「全ギャラリー」に切り替えると削除済み・トレント・説明文フィルターが利用できます。"
                            )
                        )
                    }
                }

                #if os(iOS)
                Section {
                    Button {
                        showSavePrompt = true
                    } label: {
                        Label(
                            l10n.t(en: "Save as Quick Search", zhHans: "保存为快捷搜索", zhHant: "儲存為快捷搜尋", ja: "クイック検索に保存"),
                            systemImage: "bookmark.fill"
                        )
                    }
                    .disabled(validationError != nil)

                    Button(l10n.t(en: "Reset to Defaults", zhHans: "恢复默认设置", zhHant: "恢復預設設定", ja: "デフォルトに戻す"), role: .destructive) {
                        resetFilters()
                    }
                }
                #endif
            }
            .comicGroupedFormStyle()
        } leadingFooter: {
            #if os(macOS)
            HStack(spacing: 8) {
                Button(l10n.t(en: "Reset", zhHans: "重置", zhHant: "重設", ja: "リセット"), role: .destructive) {
                    resetFilters()
                }

                Button {
                    showSavePrompt = true
                } label: {
                    Label(
                        l10n.t(en: "Save as Quick Search", zhHans: "保存为快捷搜索", zhHant: "儲存為快捷搜尋", ja: "クイック検索に保存"),
                        systemImage: "bookmark.fill"
                    )
                }
                .disabled(validationError != nil)
            }
            #else
            Button(l10n.cancel) { dismiss() }
            #endif
        } trailingFooter: {
            #if os(macOS)
            HStack(spacing: 8) {
                Button(l10n.cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)

                Button(l10n.apply) {
                    applyFilters()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(validationError != nil)
            }
            #else
            Button(l10n.apply) {
                applyFilters()
            }
            .fontWeight(.semibold)
            .disabled(validationError != nil)
            #endif
        }
        .onAppear {
            syncDraftFromStore()
        }
        .onChange(of: store.isAppLocked) { _, locked in
            guard locked else { return }
            showSavePrompt = false
            dismiss()
        }
        .onChange(of: draftFilter.includeExpunged) { _, newValue in
            if newValue && isFixedFeedSource { filterScope = .fullCatalog }
        }
        .onChange(of: draftFilter.onlyWithTorrents) { _, newValue in
            if newValue && isFixedFeedSource { filterScope = .fullCatalog }
        }
        .alert(
            l10n.t(en: "Save Quick Search", zhHans: "保存快捷搜索", zhHant: "儲存快捷搜尋", ja: "クイック検索を保存"),
            isPresented: $showSavePrompt
        ) {
            TextField(l10n.t(en: "Preset name", zhHans: "预设名称", zhHant: "預設名稱", ja: "プリセット名"), text: $quickSearchName)
            Button(l10n.cancel, role: .cancel) {}
            Button(l10n.save) {
                let filterToSave = computedFilter
                let presetName = quickSearchName
                let targetScope: FeedSource = (isFixedFeedSource && filterScope == .fullCatalog) ? .latest : store.feedSource
                quickSearchName = ""
                Task {
                    await store.saveCurrentAsQuickSearch(name: presetName, filter: filterToSave, feedSource: targetScope)
                }
            }
        } message: {
            Text(
                l10n.t(
                    en: "Save the active keyword, category mask, rating, and page bounds for one-tap reuse.",
                    zhHans: "保存当前的关键词、分类、评分与页数筛选条件，方便一键复用。",
                    zhHant: "儲存目前的關鍵字、分類、評分與頁數篩選條件，方便一鍵重複使用。",
                    ja: "現在のキーワード・カテゴリ・評価・ページ条件を保存してワンタップで再利用できます。"
                )
            )
        }
    }
}
