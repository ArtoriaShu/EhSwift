import ComicCore
import SwiftUI

// MARK: - Saved Quick Searches & Search History Sheet

public struct QuickSearchSheetView: View {
    @Bindable var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var newPresetName = ""

    public init(store: AppStore) {
        self.store = store
    }

    private var l10n: L10n { store.l10n }

    public var body: some View {
        ComicSheetContainer(
            title: l10n.t(en: "Quick Searches", zhHans: "快捷搜索", zhHant: "快捷搜尋", ja: "クイック検索"),
            minWidth: 480,
            idealWidth: 560,
            minHeight: 420,
            idealHeight: 560
        ) {
            List {
                Section(l10n.t(en: "Save Active Query", zhHans: "保存当前搜索与筛选", zhHant: "儲存目前搜尋與篩選", ja: "現在の検索条件を保存")) {
                    HStack(spacing: 10) {
                        TextField(
                            l10n.t(en: "Quick search name", zhHans: "快捷搜索名称", zhHant: "快捷搜尋名稱", ja: "クイック検索名"),
                            text: $newPresetName
                        )
                        #if os(macOS)
                        .textFieldStyle(.roundedBorder)
                        #endif
                        .onSubmit {
                            saveNewPreset()
                        }

                        Button(l10n.save) {
                            saveNewPreset()
                        }
                        #if os(macOS)
                        .buttonStyle(.borderedProminent)
                        #else
                        .buttonStyle(.bordered)
                        #endif
                        .disabled(newPresetName.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }

                Section(
                    l10n.t(
                        en: "Saved Quick Searches (\(store.quickSearches.count))",
                        zhHans: "已保存的快捷搜索 (\(store.quickSearches.count))",
                        zhHant: "已儲存的快捷搜尋 (\(store.quickSearches.count))",
                        ja: "保存済みクイック検索 (\(store.quickSearches.count))"
                    )
                ) {
                    if store.quickSearches.isEmpty {
                        Text(l10n.t(en: "No saved quick searches yet.", zhHans: "暂无已保存的快捷搜索。", zhHant: "暫無已儲存的快捷搜尋。", ja: "保存済みのクイック検索はありません。"))
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(store.quickSearches) { item in
                            Button {
                                ComicHaptics.selection()
                                Task { await store.applyQuickSearch(item) }
                                dismiss()
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.name)
                                        .font(.headline)
                                        .foregroundStyle(.primary)
                                    Text(summaryLine(for: item.filter))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 2)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .swipeActions {
                                Button(role: .destructive) {
                                    Task { await store.deleteQuickSearch(id: item.id) }
                                } label: {
                                    Label(l10n.delete, systemImage: "trash")
                                }
                            }
                            .contextMenu {
                                Button(role: .destructive) {
                                    Task { await store.deleteQuickSearch(id: item.id) }
                                } label: {
                                    Label(l10n.delete, systemImage: "trash")
                                }
                            }
                        }
                    }
                }

                Section {
                    if store.searchHistory.isEmpty {
                        Text(l10n.t(en: "No recent search queries.", zhHans: "暂无最近搜索记录。", zhHant: "暫無最近搜尋紀錄。", ja: "最近の検索履歴はありません。"))
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(store.searchHistory, id: \.self) { query in
                            Button {
                                Task { await store.submitSearchQuery(query) }
                                dismiss()
                            } label: {
                                Label(query, systemImage: "clock.arrow.circlepath")
                                    .foregroundStyle(.primary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.vertical, 2)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .swipeActions {
                                Button(role: .destructive) {
                                    Task { await store.removeSearchHistoryEntry(query) }
                                } label: {
                                    Label(l10n.delete, systemImage: "trash")
                                }
                            }
                            .contextMenu {
                                Button(role: .destructive) {
                                    Task { await store.removeSearchHistoryEntry(query) }
                                } label: {
                                    Label(l10n.delete, systemImage: "trash")
                                }
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text(l10n.t(en: "Search History", zhHans: "搜索历史", zhHant: "搜尋歷史", ja: "検索履歴"))
                        Spacer()
                        if !store.searchHistory.isEmpty {
                            Button(l10n.clear) {
                                Task { await store.clearSearchHistory() }
                            }
                            .font(.caption)
                            .buttonStyle(.borderless)
                        }
                    }
                }
            }
            .comicInsetGroupedListStyle()
        } trailingFooter: {
            Button(l10n.done) { dismiss() }
                #if os(macOS)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.cancelAction)
                #endif
        }
        .onChange(of: store.isAppLocked) { _, locked in
            if locked { dismiss() }
        }
    }

    private func saveNewPreset() {
        let trimmed = newPresetName.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        let name = newPresetName
        newPresetName = ""
        Task { await store.saveCurrentAsQuickSearch(name: name) }
    }

    private func summaryLine(for filter: SearchFilter) -> String {
        var parts: [String] = []
        if !filter.keyword.isEmpty { parts.append("\"\(filter.keyword)\"") }
        if filter.includedCategories.count < GalleryCategory.allCases.count {
            parts.append(
                l10n.t(
                    en: "\(filter.includedCategories.count) categories",
                    zhHans: "\(filter.includedCategories.count) 个分类",
                    zhHant: "\(filter.includedCategories.count) 個分類",
                    ja: "\(filter.includedCategories.count) カテゴリ"
                )
            )
        }
        if let lang = filter.language, !lang.isEmpty {
            parts.append(l10n.galleryLanguageTitle(lang))
        }
        if filter.minRating > 1 { parts.append("\(filter.minRating)+★") }
        if let minP = filter.minPages { parts.append("≥\(minP)P") }
        if let maxP = filter.maxPages { parts.append("≤\(maxP)P") }
        if filter.sortOption != .newest {
            parts.append(l10n.sortOptionTitle(filter.sortOption))
        }
        return parts.isEmpty
            ? l10n.t(
                en: "All Galleries · \(l10n.sortOptionTitle(filter.sortOption))",
                zhHans: "全部画廊 · \(l10n.sortOptionTitle(filter.sortOption))",
                zhHant: "全部畫廊 · \(l10n.sortOptionTitle(filter.sortOption))",
                ja: "全ギャラリー · \(l10n.sortOptionTitle(filter.sortOption))"
            )
            : parts.joined(separator: " · ")
    }
}
