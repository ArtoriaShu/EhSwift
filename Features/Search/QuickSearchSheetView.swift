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

    public var body: some View {
        NavigationStack {
            List {
                Section("Save Active Query") {
                    HStack {
                        TextField("Quick search name", text: $newPresetName)
                        Button("Save") {
                            let name = newPresetName
                            newPresetName = ""
                            Task { await store.saveCurrentAsQuickSearch(name: name) }
                        }
                        .disabled(newPresetName.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }

                Section("Saved Quick Searches (\(store.quickSearches.count))") {
                    if store.quickSearches.isEmpty {
                        Text("No saved quick searches yet.")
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
                                    Text(summaryLine(for: item.filter))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .swipeActions {
                                Button(role: .destructive) {
                                    Task { await store.deleteQuickSearch(id: item.id) }
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                        }
                    }
                }

                Section {
                    if store.searchHistory.isEmpty {
                        Text("No recent search queries.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(store.searchHistory, id: \.self) { query in
                            Button {
                                Task { await store.submitSearchQuery(query) }
                                dismiss()
                            } label: {
                                Label(query, systemImage: "clock.arrow.circlepath")
                            }
                            .swipeActions {
                                Button(role: .destructive) {
                                    Task { await store.removeSearchHistoryEntry(query) }
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text("Search History")
                        Spacer()
                        if !store.searchHistory.isEmpty {
                            Button("Clear") {
                                Task { await store.clearSearchHistory() }
                            }
                            .font(.caption)
                        }
                    }
                }
            }
            .navigationTitle("Quick Searches")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func summaryLine(for filter: SearchFilter) -> String {
        var parts: [String] = []
        if !filter.keyword.isEmpty { parts.append("\"\(filter.keyword)\"") }
        if filter.includedCategories.count < GalleryCategory.allCases.count {
            parts.append("\(filter.includedCategories.count) categories")
        }
        if filter.minRating > 1 { parts.append("\(filter.minRating)+★") }
        if let minP = filter.minPages { parts.append("≥\(minP)p") }
        if let maxP = filter.maxPages { parts.append("≤\(maxP)p") }
        return parts.isEmpty ? "All Galleries · \(filter.sortOption.displayName)" : parts.joined(separator: " · ")
    }
}
