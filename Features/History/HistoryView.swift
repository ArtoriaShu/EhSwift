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

    private var l10n: L10n { store.l10n }

    public var body: some View {
        Group {
            if store.history.isEmpty {
                ContentUnavailableView(
                    l10n.t(en: "No Reading History", zhHans: "暂无阅读历史", zhHant: "暫無閱讀歷史", ja: "閲覧履歴はありません"),
                    systemImage: "clock.arrow.circlepath",
                    description: Text(
                        l10n.t(
                            en: "Galleries you open or read appear here with durable page progress that survives cache cleanup.",
                            zhHans: "您打开或阅读过的画廊会显示在这里，阅读进度独立持久保存，清理缓存也不会丢失。",
                            zhHant: "您開啟或閱讀過的畫廊會顯示在這裡，閱讀進度獨立持久保存，清理快取也不會遺失。",
                            ja: "閲覧したギャラリーがここに表示されます。キャッシュを消去してもページ進捗は保持されます。"
                        )
                    )
                )
            } else {
                List {
                    ForEach(store.history) { entry in
                        let isSelected = isSplitMode && store.selectedGallery?.id == entry.gallery.id
                        historyRow(entry)
                            .padding(.vertical, 4)
                            .listRowBackground(isSelected ? Color.accentColor.opacity(0.12) : nil)
                            .swipeActions {
                                Button(role: .destructive) {
                                    Task { await store.removeHistory(galleryID: entry.gallery.id) }
                                } label: {
                                    Label(l10n.delete, systemImage: "trash")
                                }
                            }
                            .contextMenu {
                                Button {
                                    store.openReader(for: entry.gallery, startPage: entry.progress.currentPageIndex)
                                } label: {
                                    Label(
                                        l10n.resumePage(entry.progress.currentPageIndex + 1),
                                        systemImage: "play.circle"
                                    )
                                }
                                Divider()
                                Button(role: .destructive) {
                                    Task { await store.removeHistory(galleryID: entry.gallery.id) }
                                } label: {
                                    Label(l10n.delete, systemImage: "trash")
                                }
                            }
                    }
                }
                .comicInsetGroupedListStyle()
            }
        }
        .navigationTitle(l10n.tabTitle(.history))
        .toolbar {
            if !store.history.isEmpty {
                ToolbarItem(placement: .comicTopBarTrailing) {
                    Button(l10n.clear, role: .destructive) {
                        showClearConfirm = true
                    }
                }
            }
        }
        .onChange(of: store.isAppLocked) { _, locked in
            if locked { showClearConfirm = false }
        }
        .confirmationDialog(
            l10n.t(en: "Clear Reading History", zhHans: "清空阅读历史", zhHant: "清空閱讀歷史", ja: "閲覧履歴を消去"),
            isPresented: $showClearConfirm
        ) {
            Button(
                l10n.t(en: "Clear History List Only", zhHans: "仅清空历史列表", zhHant: "僅清空歷史清單", ja: "履歴リストのみ消去"),
                role: .destructive
            ) {
                Task { await store.clearHistory(resetProgress: false) }
            }
            Button(
                l10n.t(en: "Clear History & Reset Page Progress", zhHans: "清空历史并重置阅读进度", zhHant: "清空歷史並重設閱讀進度", ja: "履歴とページ進捗をすべて消去"),
                role: .destructive
            ) {
                Task { await store.clearHistory(resetProgress: true) }
            }
            Button(l10n.cancel, role: .cancel) {}
        } message: {
            Text(
                l10n.t(
                    en: "Choose whether to keep saved page positions for your favorites and downloads.",
                    zhHans: "可选择是否为收藏与离线下载保留已记录的阅读页码进度。",
                    zhHant: "可選擇是否為收藏與離線下載保留已記錄的閱讀頁碼進度。",
                    ja: "お気に入りやダウンロード済み作品のページ位置を保持するか選択してください。"
                )
            )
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
                    Text(
                        l10n.t(
                            en: "Page \(entry.progress.currentPageIndex + 1) of \(entry.progress.totalPages)",
                            zhHans: "第 \(entry.progress.currentPageIndex + 1) / \(entry.progress.totalPages) 页",
                            zhHant: "第 \(entry.progress.currentPageIndex + 1) / \(entry.progress.totalPages) 頁",
                            ja: "\(entry.progress.currentPageIndex + 1) / \(entry.progress.totalPages) ページ"
                        )
                    )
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

        let resumeLabel = l10n.t(
            en: "Resume reading \(entry.gallery.title) at page \(entry.progress.currentPageIndex + 1)",
            zhHans: "继续阅读 \(entry.gallery.title) 第 \(entry.progress.currentPageIndex + 1) 页",
            zhHant: "繼續閱讀 \(entry.gallery.title) 第 \(entry.progress.currentPageIndex + 1) 頁",
            ja: "\(entry.gallery.title) の \(entry.progress.currentPageIndex + 1) ページから再開"
        )

        let resumeButton = Button {
            store.openReader(for: entry.gallery, startPage: entry.progress.currentPageIndex)
        } label: {
            Image(systemName: "play.circle.fill")
                .font(.title2)
                .frame(minWidth: 44, minHeight: 44)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.tint)
        .accessibilityLabel(resumeLabel)
        #if os(macOS)
        .help(resumeLabel)
        #endif

        HStack(spacing: 8) {
            if isSplitMode {
                Button {
                    ComicHaptics.selection()
                    store.selectedGallery = entry.gallery
                } label: {
                    infoContent
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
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
