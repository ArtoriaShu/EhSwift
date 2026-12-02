import ComicCore
import SwiftUI

// MARK: - Reading History View (Durable Progress Decoupled from Image Cache)

public struct HistoryView: View {
    @Bindable var store: AppStore
    let heroNamespace: Namespace.ID
    let isSplitMode: Bool

    @State private var showClearConfirm = false

    public init(store: AppStore, heroNamespace: Namespace.ID, isSplitMode: Bool) {
        self.store = store
        self.heroNamespace = heroNamespace
        self.isSplitMode = isSplitMode
    }

    public var body: some View {
        Group {
            if store.history.isEmpty {
                ContentUnavailableView(
                    "No Reading History",
                    systemImage: "clock.arrow.circlepath",
                    description: Text("Galleries you open or read appear here with durable page progress that survives cache cleanup.")
                )
            } else {
                List {
                    ForEach(store.history) { entry in
                        historyRow(entry)
                            .swipeActions {
                                Button(role: .destructive) {
                                    Task { await store.removeHistory(galleryID: entry.gallery.id) }
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                    }
                }
                .listStyle(.insetGrouped)
            }
        }
        .navigationTitle(store.l10n.tabTitle(.history))
        .toolbar {
            if !store.history.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Clear", role: .destructive) {
                        showClearConfirm = true
                    }
                }
            }
        }
        .confirmationDialog("Clear Reading History", isPresented: $showClearConfirm) {
            Button("Clear History List Only", role: .destructive) {
                Task { await store.clearHistory(resetProgress: false) }
            }
            Button("Clear History & Reset Page Progress", role: .destructive) {
                Task { await store.clearHistory(resetProgress: true) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Choose whether to keep saved page positions for your favorites and downloads.")
        }
    }

    @ViewBuilder
    private func historyRow(_ entry: HistoryEntry) -> some View {
        let infoContent = HStack(spacing: 12) {
            SyntheticCoverArtwork(gallery: entry.gallery)
                .frame(width: 56, height: 80)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 6) {
                Text(entry.gallery.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)

                HStack {
                    Text("Page \(entry.progress.currentPageIndex + 1) of \(entry.progress.totalPages)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(entry.lastOpenedAt, style: .relative)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }

                ProgressView(value: entry.progress.fractionCompleted)
                    .tint(.accentColor)
            }
        }

        let resumeButton = Button {
            store.openReader(for: entry.gallery, startPage: entry.progress.currentPageIndex)
        } label: {
            Image(systemName: "play.circle.fill")
                .font(.title2)
                .frame(minWidth: 44, minHeight: 44)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.tint)
        .accessibilityLabel("Resume reading \(entry.gallery.title) at page \(entry.progress.currentPageIndex + 1)")

        HStack(spacing: 8) {
            if isSplitMode {
                Button {
                    store.selectedGallery = entry.gallery
                } label: {
                    infoContent
                }
                .buttonStyle(.plain)
            } else {
                NavigationLink(value: entry.gallery) {
                    infoContent
                }
            }

            resumeButton
        }
    }
}
