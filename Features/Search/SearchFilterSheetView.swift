import ComicCore
import SwiftUI

// MARK: - Advanced Search & 10-Category Filter Sheet

public struct SearchFilterSheetView: View {
    @Bindable var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var draftFilter: SearchFilter
    @State private var minPagesText: String
    @State private var maxPagesText: String
    @State private var useDateSeek: Bool
    @State private var seekDate: Date
    @State private var quickSearchName: String = ""
    @State private var showSavePrompt = false

    private let languages = ["Any", "English", "Japanese", "Chinese", "French"]

    public init(store: AppStore) {
        self.store = store
        self._draftFilter = State(initialValue: store.searchFilter)
        self._minPagesText = State(initialValue: store.searchFilter.minPages.map(String.init) ?? "")
        self._maxPagesText = State(initialValue: store.searchFilter.maxPages.map(String.init) ?? "")
        self._useDateSeek = State(initialValue: store.searchFilter.seekBeforeDate != nil)
        self._seekDate = State(initialValue: store.searchFilter.seekBeforeDate ?? Date())
    }

    private var computedFilter: SearchFilter {
        var copy = draftFilter
        copy.minPages = Int(minPagesText.trimmingCharacters(in: .whitespaces))
        copy.maxPages = Int(maxPagesText.trimmingCharacters(in: .whitespaces))
        copy.seekBeforeDate = useDateSeek ? seekDate : nil
        return copy
    }

    private var validationError: String? {
        if !minPagesText.trimmingCharacters(in: .whitespaces).isEmpty && Int(minPagesText.trimmingCharacters(in: .whitespaces)) == nil {
            return "Minimum pages must be a whole number."
        }
        if !maxPagesText.trimmingCharacters(in: .whitespaces).isEmpty && Int(maxPagesText.trimmingCharacters(in: .whitespaces)) == nil {
            return "Maximum pages must be a whole number."
        }
        return computedFilter.validationError()
    }

    public var body: some View {
        NavigationStack {
            Form {
                if let error = validationError {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                            .font(.footnote)
                    }
                }

                Section {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 102), spacing: 8)], spacing: 8) {
                        ForEach(GalleryCategory.allCases) { category in
                            let isIncluded = draftFilter.includedCategories.contains(category)
                            let accent = Color.categoryAccent(for: category)
                            Text(category.displayName)
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .padding(.horizontal, 6)
                                .foregroundStyle(isIncluded ? accent : .secondary)
                                .background(isIncluded ? accent.opacity(0.18) : Color(uiColor: .tertiarySystemFill), in: Capsule())
                                .overlay(
                                    Capsule().strokeBorder(isIncluded ? accent.opacity(0.45) : .clear, lineWidth: 1)
                                )
                                .onTapGesture {
                                    ComicHaptics.selection()
                                    if isIncluded {
                                        draftFilter.includedCategories.remove(category)
                                    } else {
                                        draftFilter.includedCategories.insert(category)
                                    }
                                }
                                .onLongPressGesture {
                                    ComicHaptics.lightImpact()
                                    if draftFilter.includedCategories == [category] {
                                        draftFilter.includedCategories = Set(GalleryCategory.allCases)
                                    } else {
                                        draftFilter.includedCategories = [category]
                                    }
                                }
                                .accessibilityAddTraits(isIncluded ? [.isButton, .isSelected] : [.isButton])
                                .accessibilityHint("Tap to toggle; long press or use custom action to solo this category.")
                                .accessibilityAction(named: Text("Solo \(category.displayName)")) {
                                    draftFilter.includedCategories = [category]
                                }
                        }
                    }
                    .padding(.vertical, 4)

                    HStack {
                        Button("Select All") {
                            draftFilter.includedCategories = Set(GalleryCategory.allCases)
                        }
                        Spacer()
                        Text("Mask: 0x\(String(GalleryCategory.excludedMask(for: draftFilter.includedCategories), radix: 16, uppercase: true))")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Categories (Long-Press to Solo)")
                }

                Section("Sort & Language") {
                    Picker("Sort By", selection: $draftFilter.sortOption) {
                        ForEach(BrowseSortOption.allCases) { option in
                            Text(option.displayName).tag(option)
                        }
                    }

                    Picker("Language", selection: Binding(
                        get: { draftFilter.language ?? "Any" },
                        set: { draftFilter.language = $0 == "Any" ? nil : $0 }
                    )) {
                        ForEach(languages, id: \.self) { lang in
                            Text(lang).tag(lang)
                        }
                    }
                }

                Section("Rating & Page Count") {
                    Stepper("Minimum Rating: \(draftFilter.minRating)+ ★", value: $draftFilter.minRating, in: 1...5)

                    HStack {
                        TextField("Min Pages", text: $minPagesText)
                            .keyboardType(.numberPad)
                        Text("to")
                            .foregroundStyle(.secondary)
                        TextField("Max Pages", text: $maxPagesText)
                            .keyboardType(.numberPad)
                    }
                }

                Section("Jump by Published Date") {
                    Toggle("Published On or Before Date", isOn: $useDateSeek)
                    if useDateSeek {
                        DatePicker("Seek Date", selection: $seekDate, in: ...Date(), displayedComponents: .date)
                    }
                }

                Section(
                    store.l10n.t(
                        en: "Advanced E-Hentai Options",
                        zhHans: "高级搜索选项",
                        zhHant: "進階搜尋選項",
                        ja: "詳細検索オプション"
                    )
                ) {
                    Toggle(
                        store.l10n.t(en: "Include Expunged Galleries (f_sh)", zhHans: "包含已删除画廊 (f_sh)", zhHant: "包含已刪除畫廊 (f_sh)", ja: "削除済みギャラリーを含める"),
                        isOn: $draftFilter.includeExpunged
                    )
                    Toggle(
                        store.l10n.t(en: "Only Galleries with Torrents (f_sto)", zhHans: "仅显示含种子画廊 (f_sto)", zhHant: "僅顯示含種子畫廊 (f_sto)", ja: "トレントありのみ表示"),
                        isOn: $draftFilter.onlyWithTorrents
                    )
                    Toggle(
                        store.l10n.t(en: "Search Gallery Names", zhHans: "搜索画廊标题", zhHant: "搜尋畫廊標題", ja: "ギャラリー名を検索"),
                        isOn: $draftFilter.searchName
                    )
                    Toggle(
                        store.l10n.t(en: "Search Gallery Tags", zhHans: "搜索画廊标签", zhHant: "搜尋畫廊標籤", ja: "タグを検索"),
                        isOn: $draftFilter.searchTags
                    )
                    Toggle(
                        store.l10n.t(en: "Search Gallery Description", zhHans: "搜索画廊简介", zhHant: "搜尋畫廊簡介", ja: "説明文を検索"),
                        isOn: $draftFilter.searchDescription
                    )
                    Toggle(
                        store.l10n.t(en: "Search Torrent Filenames", zhHans: "搜索种子文件名", zhHant: "搜尋種子檔名", ja: "トレントファイル名を検索"),
                        isOn: $draftFilter.searchTorrents
                    )
                }

                Section {
                    Button {
                        showSavePrompt = true
                    } label: {
                        Label("Save as Quick Search", systemImage: "bookmark.fill")
                    }
                    .disabled(validationError != nil)

                    Button("Reset to Defaults", role: .destructive) {
                        draftFilter = SearchFilter()
                        minPagesText = ""
                        maxPagesText = ""
                        useDateSeek = false
                    }
                }
            }
            .navigationTitle("Search & Filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        store.searchFilter = computedFilter
                        Task { await store.loadBrowse(reset: true) }
                        dismiss()
                    }
                    .disabled(validationError != nil)
                }
            }
            .alert("Save Quick Search", isPresented: $showSavePrompt) {
                TextField("Preset name", text: $quickSearchName)
                Button("Cancel", role: .cancel) {}
                Button("Save") {
                    let filterToSave = computedFilter
                    let presetName = quickSearchName
                    quickSearchName = ""
                    Task {
                        await store.saveCurrentAsQuickSearch(name: presetName, filter: filterToSave)
                    }
                }
            } message: {
                Text("Save the active keyword, category mask, rating, and page bounds for one-tap reuse.")
            }
        }
    }
}
