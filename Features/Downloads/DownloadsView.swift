import ComicCore
import SwiftUI
import UniformTypeIdentifiers

private struct ExportedCBZItem: Identifiable {
    let id = UUID()
    let url: URL
}

// MARK: - Filter & Sort Models

private enum DownloadStatusFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case active = "Active"
    case paused = "Paused"
    case completed = "Completed"
    case failed = "Failed"

    var id: String { rawValue }

    func localizedTitle(_ l10n: L10n) -> String {
        switch self {
        case .all:
            l10n.t(en: "All", zhHans: "全部", zhHant: "全部", ja: "すべて")
        case .active:
            l10n.t(en: "Active", zhHans: "进行中", zhHant: "進行中", ja: "進行中")
        case .paused:
            l10n.t(en: "Paused", zhHans: "已暂停", zhHant: "已暫停", ja: "一時停止")
        case .completed:
            l10n.t(en: "Completed", zhHans: "已完成", zhHant: "已完成", ja: "完了")
        case .failed:
            l10n.t(en: "Failed", zhHans: "失败", zhHant: "失敗", ja: "失敗")
        }
    }

    func matches(_ status: OfflineTaskStatus) -> Bool {
        switch self {
        case .all:
            true
        case .active:
            status == .downloading || status == .queued
        case .paused:
            status == .paused
        case .completed:
            status == .completed
        case .failed:
            status == .failed || status == .cancelled
        }
    }
}

private enum DownloadSortOption: String, CaseIterable, Identifiable {
    case newest = "Newest"
    case title = "Title"
    case size = "Size"

    var id: String { rawValue }

    func localizedTitle(_ l10n: L10n) -> String {
        switch self {
        case .newest:
            l10n.t(en: "Newest", zhHans: "最新添加", zhHant: "最新新增", ja: "新着順")
        case .title:
            l10n.t(en: "Title", zhHans: "标题", zhHant: "標題", ja: "タイトル")
        case .size:
            l10n.t(en: "Size", zhHans: "体积", zhHant: "大小", ja: "サイズ")
        }
    }
}

// MARK: - Downloads View (User-Initiated Offline Queue & Storage Manager)

public struct DownloadsView: View {
    @Bindable var store: AppStore
    let isSplitMode: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var selectedLabel: String? = nil
    @State private var statusFilter: DownloadStatusFilter = .all
    @State private var sortOption: DownloadSortOption = .newest
    @State private var searchQuery: String = ""
    @State private var showClearCompletedConfirmation: Bool = false
    @State private var showImportCBZPicker: Bool = false
    @State private var archiveImportTask: Task<Void, Never>?
    @State private var cbzExportTask: Task<Void, Never>?
    @State private var exportingGalleryID: String? = nil
    @State private var exportedCBZItem: ExportedCBZItem? = nil
    @State private var pendingCellularResumeGalleryID: String? = nil

    private var isImportingArchive: Bool { archiveImportTask != nil }

    private let quotaOptionsMB: [Int] = [256, 512, 1024, 2048, 4096, 8192]

    private var l10n: L10n { store.l10n }

    public init(store: AppStore, isSplitMode: Bool) {
        self.store = store
        self.isSplitMode = isSplitMode
    }

    private var uniqueLabels: [String] {
        let raw = Set(store.offlineTasks.map(\.label).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
        return raw.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    private var totalStoredBytes: Int64 {
        store.offlineTasks.reduce(0) { $0 + $1.bytesStored }
    }

    private var quotaBytes: Int64 {
        Int64(max(1, store.settings.offlineStorageQuotaMB)) * 1_048_576
    }

    private var quotaUsageFraction: Double {
        min(max(Double(totalStoredBytes) / Double(quotaBytes), 0), 1)
    }

    private var completedTasks: [OfflineDownloadTask] {
        store.offlineTasks.filter { $0.status == .completed }
    }

    private var filteredTasks: [OfflineDownloadTask] {
        let trimmedQuery = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = store.offlineTasks.filter { task in
            if let selectedLabel, task.label != selectedLabel {
                return false
            }
            guard statusFilter.matches(task.status) else { return false }
            if !trimmedQuery.isEmpty {
                let g = task.gallery
                let matchesMeta = g.title.localizedCaseInsensitiveContains(trimmedQuery)
                    || g.subtitle.localizedCaseInsensitiveContains(trimmedQuery)
                    || g.uploader.localizedCaseInsensitiveContains(trimmedQuery)
                    || task.label.localizedCaseInsensitiveContains(trimmedQuery)
                if matchesMeta { return true }
                let matchesTag = g.tags.contains { tag in
                    tag.name.localizedCaseInsensitiveContains(trimmedQuery)
                        || tag.id.localizedCaseInsensitiveContains(trimmedQuery)
                        || store.displayTag(tag).localizedCaseInsensitiveContains(trimmedQuery)
                }
                if !matchesTag { return false }
            }
            return true
        }
        switch sortOption {
        case .newest:
            return filtered.sorted { $0.createdAt > $1.createdAt }
        case .title:
            return filtered.sorted { $0.gallery.title.localizedStandardCompare($1.gallery.title) == .orderedAscending }
        case .size:
            return filtered.sorted { $0.bytesStored > $1.bytesStored }
        }
    }

    public var body: some View {
        Group {
            if store.offlineTasks.isEmpty {
                ScrollView {
                    VStack(spacing: 20) {
                        storageQuotaBanner
                            .padding(14)
                            .background(
                                Color.comicSecondarySystemGroupedBackground,
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                            )
                            .padding(.horizontal)
                            .padding(.top, 12)

                        ContentUnavailableView {
                            Label(
                                l10n.t(
                                    en: "No Offline Downloads",
                                    zhHans: "暂无离线下载",
                                    zhHant: "暫無離線下載",
                                    ja: "オフラインダウンロードはありません"
                                ),
                                systemImage: "arrow.down.circle"
                            )
                        } description: {
                            Text(
                                l10n.t(
                                    en: "Offline downloads are strictly user-initiated and never run automatically in the background. Open any gallery detail view and tap Save Offline, or import a local CBZ/ZIP archive.",
                                    zhHans: "离线下载严格由用户手动发起，绝不在后台自动触发。打开任意画廊详情页并点击“离线保存”，或导入本地 CBZ/ZIP 压缩包。",
                                    zhHant: "離線下載嚴格由使用者手動發起，絕不在背景自動觸發。開啟任意畫廊詳情頁並點擊「離線保存」，或匯入本地 CBZ/ZIP 壓縮檔。",
                                    ja: "オフラインダウンロードはユーザーの操作でのみ開始されます。ギャラリー詳細から「オフライン保存」するか、ローカルの CBZ/ZIP をインポートしてください。"
                                )
                            )
                        } actions: {
                            Button {
                                ComicHaptics.selection()
                                guard !store.isAppLocked else { return }
                                showImportCBZPicker = true
                            } label: {
                                Label(
                                    l10n.t(en: "Import CBZ / ZIP", zhHans: "导入本地 CBZ / ZIP", zhHant: "匯入本地 CBZ / ZIP", ja: "CBZ / ZIP をインポート"),
                                    systemImage: "folder.badge.plus"
                                )
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(isImportingArchive)
                        }
                        .padding(.top, 36)
                    }
                }
            } else {
                List {
                    if store.isDownloadQuotaTripped {
                        Section {
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: "exclamationmark.shield.fill")
                                    .font(.title3)
                                    .foregroundStyle(.orange)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(
                                        l10n.t(
                                            en: "509 Image Limit Reached — Downloads Paused",
                                            zhHans: "触发 509 图片配额上限 — 已自动暂停全部下载",
                                            zhHant: "觸發 509 圖片配額上限 — 已自動暫停全部下載",
                                            ja: "509 画像上限到達 — 全ダウンロードを自動一時停止"
                                        )
                                    )
                                    .font(.subheadline.weight(.semibold))
                                    Text(
                                        l10n.t(
                                            en: "All active download tasks were stopped automatically to protect your IP/account. Check Settings → Account → Image Viewing Limits before resuming.",
                                            zhHans: "为防止触发 IP 封禁，已立即停止所有下载任务。恢复前请先在「设置 → 账号 → 图片浏览配额」确认剩余额度。",
                                            zhHant: "為防止觸發 IP 封鎖，已立即停止所有下載任務。恢復前請先在「設定 → 帳號 → 圖片瀏覽配額」確認剩餘額度。",
                                            ja: "IP制限を防ぐため進行中のダウンロードを停止しました。再開前に「設定 → アカウント → 画像閲覧上限」をご確認ください。"
                                        )
                                    )
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }

                    Section {
                        storageQuotaBanner
                            .listRowInsets(EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14))
                    }

                    Section {
                        filterControls
                            .listRowInsets(EdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14))
                    }

                    if filteredTasks.isEmpty {
                        Section {
                            ContentUnavailableView {
                                Label(
                                    l10n.t(
                                        en: "No Matching Downloads",
                                        zhHans: "没有匹配的下载任务",
                                        zhHant: "沒有相符的下載任務",
                                        ja: "一致するダウンロードがありません"
                                    ),
                                    systemImage: "line.3.horizontal.decrease.circle"
                                )
                            } description: {
                                Text(
                                    l10n.t(
                                        en: "No offline tasks match your search or active filters.",
                                        zhHans: "当前搜索或筛选条件下没有匹配的离线任务。",
                                        zhHant: "目前搜尋或篩選條件下沒有相符的離線任務。",
                                        ja: "検索条件またはフィルターに一致するタスクはありません。"
                                    )
                                )
                            } actions: {
                                Button(l10n.clearFilters) {
                                    ComicHaptics.selection()
                                    withAnimation(ComicMotion.selection(reduceMotion: reduceMotion)) {
                                        selectedLabel = nil
                                        statusFilter = .all
                                        searchQuery = ""
                                    }
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                    } else {
                        Section(
                            l10n.t(
                                en: "Queue (\(filteredTasks.count))",
                                zhHans: "下载队列 (\(filteredTasks.count))",
                                zhHant: "下載佇列 (\(filteredTasks.count))",
                                ja: "キュー (\(filteredTasks.count))"
                            )
                        ) {
                            ForEach(filteredTasks) { task in
                                taskRowContainer(for: task)
                            }
                        }
                    }
                }
                .comicInsetGroupedListStyle()
            }
        }
        #if os(macOS)
        .onDrop(of: [.fileURL], isTargeted: nil, perform: importDroppedArchives)
        #endif
        .navigationTitle(l10n.tabTitle(.downloads))
        .searchable(
            text: $searchQuery,
            prompt: l10n.t(
                en: "Search title, uploader, or tags",
                zhHans: "搜索标题、上传者或标签（支持中文）",
                zhHant: "搜尋標題、上傳者或標籤（支援中文）",
                ja: "タイトル・投稿者・タグで検索"
            )
        )
        .toolbar {
            ToolbarItemGroup(placement: .comicTopBarTrailing) {
                Button {
                    ComicHaptics.selection()
                    guard !store.isAppLocked else { return }
                    showImportCBZPicker = true
                } label: {
                    if isImportingArchive {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Label(
                            l10n.t(en: "Import CBZ/ZIP", zhHans: "导入 CBZ/ZIP", zhHant: "匯入 CBZ/ZIP", ja: "CBZ/ZIP をインポート"),
                            systemImage: "folder.badge.plus"
                        )
                    }
                }
                .disabled(isImportingArchive)

                Menu {
                    Picker(
                        l10n.t(en: "Sort By", zhHans: "排序方式", zhHant: "排序方式", ja: "並び替え"),
                        selection: $sortOption
                    ) {
                        ForEach(DownloadSortOption.allCases) { option in
                            Text(option.localizedTitle(l10n)).tag(option)
                        }
                    }

                    Divider()

                    Menu(
                        l10n.t(
                            en: "Offline Storage Quota",
                            zhHans: "离线存储上限",
                            zhHant: "離線儲存上限",
                            ja: "オフライン容量上限"
                        )
                    ) {
                        ForEach(quotaOptionsMB, id: \.self) { mb in
                            Button {
                                ComicHaptics.selection()
                                Task {
                                    await store.updateSettings { $0.offlineStorageQuotaMB = mb }
                                }
                            } label: {
                                HStack {
                                    Text(formatQuotaMB(mb))
                                    if store.settings.offlineStorageQuotaMB == mb {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    }

                    if !completedTasks.isEmpty {
                        Divider()
                        Button(role: .destructive) {
                            showClearCompletedConfirmation = true
                        } label: {
                            Label(
                                l10n.t(
                                    en: "Clear Completed (\(completedTasks.count))",
                                    zhHans: "清除已完成 (\(completedTasks.count))",
                                    zhHant: "清除已完成 (\(completedTasks.count))",
                                    ja: "完了済みを消去 (\(completedTasks.count))"
                                ),
                                systemImage: "trash"
                            )
                        }
                    }
                } label: {
                    Label(
                        l10n.t(en: "Sort & Quota", zhHans: "排序与配额", zhHant: "排序與配額", ja: "並び替えと容量"),
                        systemImage: "arrow.up.arrow.down.circle"
                    )
                }
            }
        }
        .fileImporter(
            isPresented: $showImportCBZPicker,
            allowedContentTypes: [.zip, .archive],
            allowsMultipleSelection: false
        ) { result in
            guard !store.isAppLocked, !isImportingArchive else { return }
            switch result {
            case .success(let urls):
                guard let fileURL = urls.first else { return }
                archiveImportTask = Task {
                    defer { archiveImportTask = nil }
                    await importArchive(from: fileURL)
                }
            case .failure(let error):
                showImportError(error)
            }
        }
        .sheet(item: $exportedCBZItem) { item in
            ComicShareSheet(activityItems: [item.url])
                .onDisappear {
                    cleanupExportedArchiveDirectory(for: item.url)
                }
        }
        .alert(
            l10n.t(
                en: "Download on Cellular Network?",
                zhHans: "使用蜂窝网络继续下载？",
                zhHant: "使用行動網路繼續下載？",
                ja: "モバイルデータ通信でダウンロードしますか？"
            ),
            isPresented: Binding(
                get: { pendingCellularResumeGalleryID != nil },
                set: { if !$0 { pendingCellularResumeGalleryID = nil } }
            )
        ) {
            Button(
                l10n.t(en: "Continue on Cellular", zhHans: "继续下载", zhHant: "繼續下載", ja: "モバイル通信で続行")
            ) {
                if let gid = pendingCellularResumeGalleryID {
                    pendingCellularResumeGalleryID = nil
                    Task {
                        guard !store.isAppLocked else { return }
                        await store.resumeOfflineDownload(galleryID: gid, bypassCellularWarning: true)
                    }
                }
            }
            Button(l10n.cancel, role: .cancel) {
                pendingCellularResumeGalleryID = nil
            }
        } message: {
            Text(
                l10n.t(
                    en: "You are currently on a cellular connection. Resuming offline downloads may consume significant mobile data.",
                    zhHans: "当前正使用蜂窝移动网络，继续离线下载可能会消耗较多流量。",
                    zhHant: "目前正使用行動網路，繼續離線下載可能會消耗較多數據流量。",
                    ja: "現在モバイルデータ通信を使用しています。ダウンロードを再開すると大量のデータ通信が発生する場合があります。"
                )
            )
        }
        .confirmationDialog(
            l10n.t(
                en: "Clear Completed Downloads?",
                zhHans: "清除已完成的下载？",
                zhHant: "清除已完成的下載？",
                ja: "完了済みのダウンロードを消去しますか？"
            ),
            isPresented: $showClearCompletedConfirmation,
            titleVisibility: .visible
        ) {
            Button(
                l10n.t(
                    en: "Remove \(completedTasks.count) Completed Item(s)",
                    zhHans: "删除 \(completedTasks.count) 项已完成下载",
                    zhHant: "刪除 \(completedTasks.count) 項已完成下載",
                    ja: "完了済み \(completedTasks.count) 件を削除"
                ),
                role: .destructive
            ) {
                Task {
                    for task in completedTasks {
                        guard !store.isAppLocked else { return }
                        await store.deleteOfflineDownload(galleryID: task.gallery.id)
                    }
                }
            }
            Button(l10n.cancel, role: .cancel) {}
        } message: {
            Text(
                l10n.t(
                    en: "Local offline files for completed galleries will be deleted to reclaim storage. Your reading progress and favorites will remain intact.",
                    zhHans: "已完成画廊的本地离线文件将被删除以释放空间，您的阅读进度和收藏将被保留。",
                    zhHant: "已完成畫廊的本地離線檔案將被刪除以釋放空間，您的閱讀進度與收藏將被保留。",
                    ja: "完了済みギャラリーのローカルファイルを削除して容量を確保します。閲覧進捗やお気に入りは保持されます。"
                )
            )
        }
        .onChange(of: store.isAppLocked) { _, locked in
            guard locked else { return }
            showClearCompletedConfirmation = false
            showImportCBZPicker = false
            exportedCBZItem = nil
            pendingCellularResumeGalleryID = nil
            archiveImportTask?.cancel()
            cbzExportTask?.cancel()
        }
        .task {
            await store.refreshOfflineTasks()
        }
        .refreshable {
            await store.refreshOfflineTasks()
        }
    }

    // MARK: - Storage Quota Banner

    private var storageQuotaBanner: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Label(
                    l10n.t(en: "Offline Storage", zhHans: "离线存储空间", zhHant: "離線儲存空間", ja: "オフラインストレージ"),
                    systemImage: "internaldrive"
                )
                .font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(formatBytes(totalStoredBytes)) / \(formatQuotaMB(store.settings.offlineStorageQuotaMB))")
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(.secondary)
            }

            ProgressView(value: quotaUsageFraction)
                .tint(quotaTintColor)

            HStack(spacing: 12) {
                Text(
                    l10n.t(
                        en: "\(Int((quotaUsageFraction * 100).rounded()))% used",
                        zhHans: "已使用 \(Int((quotaUsageFraction * 100).rounded()))%",
                        zhHant: "已使用 \(Int((quotaUsageFraction * 100).rounded()))%",
                        ja: "\(Int((quotaUsageFraction * 100).rounded()))% 使用中"
                    )
                )
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)

                Spacer()

                if !completedTasks.isEmpty {
                    Button {
                        showClearCompletedConfirmation = true
                    } label: {
                        Text(
                            l10n.t(en: "Clear Completed", zhHans: "清除已完成", zhHant: "清除已完成", ja: "完了済みを消去")
                        )
                        .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.borderless)
                }

                Menu {
                    ForEach(quotaOptionsMB, id: \.self) { mb in
                        Button {
                            ComicHaptics.selection()
                            Task {
                                await store.updateSettings { $0.offlineStorageQuotaMB = mb }
                            }
                        } label: {
                            HStack {
                                Text(formatQuotaMB(mb))
                                if store.settings.offlineStorageQuotaMB == mb {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    Text(
                        l10n.t(en: "Adjust Quota", zhHans: "调整上限", zhHant: "調整上限", ja: "上限を変更")
                    )
                    .font(.caption.weight(.medium))
                }
                #if os(macOS)
                .menuStyle(.borderlessButton)
                .fixedSize()
                #endif
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
    }

    private var quotaTintColor: Color {
        if quotaUsageFraction >= 0.95 { return .red }
        if quotaUsageFraction >= 0.80 { return .orange }
        return .accentColor
    }

    // MARK: - Label Pills & Status Filter

    private var filterControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    labelPill(
                        title: l10n.t(en: "All", zhHans: "全部", zhHant: "全部", ja: "すべて"),
                        isSelected: selectedLabel == nil
                    ) {
                        selectedLabel = nil
                    }
                    ForEach(uniqueLabels, id: \.self) { label in
                        labelPill(title: l10n.downloadLabelTitle(label), isSelected: selectedLabel == label) {
                            selectedLabel = label
                        }
                    }
                }
            }

            Picker(
                l10n.t(en: "Status", zhHans: "状态", zhHant: "狀態", ja: "ステータス"),
                selection: $statusFilter
            ) {
                ForEach(DownloadStatusFilter.allCases) { filter in
                    Text(filter.localizedTitle(l10n)).tag(filter)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
        .padding(.vertical, 2)
    }

    private func labelPill(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            ComicHaptics.selection()
            withAnimation(ComicMotion.selection(reduceMotion: reduceMotion)) {
                action()
            }
        } label: {
            Text(title)
                .font(.caption.weight(isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    isSelected ? Color.accentColor : Color.comicTertiarySystemFill,
                    in: Capsule()
                )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - Task Row Container (Split vs Compact Navigation)

    private func requestResume(galleryID: String) {
        guard !store.isAppLocked else { return }
        if store.settings.warnOnCellularDownload && store.isOnCellularNetwork {
            pendingCellularResumeGalleryID = galleryID
        } else {
            Task { await store.resumeOfflineDownload(galleryID: galleryID) }
        }
    }

    private func exportCBZ(galleryID: String) {
        guard !store.isAppLocked, cbzExportTask == nil else { return }
        exportingGalleryID = galleryID
        cbzExportTask = Task {
            defer {
                cbzExportTask = nil
                exportingGalleryID = nil
            }
            guard !Task.isCancelled, !store.isAppLocked else { return }
            let result = await store.exportOfflineCBZ(galleryID: galleryID)
            guard !Task.isCancelled, !store.isAppLocked else {
                if case .success(let url) = result {
                    cleanupExportedArchiveDirectory(for: url)
                }
                return
            }
            switch result {
            case .success(let url):
                ComicHaptics.success()
                exportedCBZItem = ExportedCBZItem(url: url)
            case .failure(let error):
                if error is CancellationError { return }
                ComicHaptics.warning()
                store.showToast(l10n.localizedErrorMessage(error))
            }
        }
    }

    private func cleanupExportedArchiveDirectory(for fileURL: URL) {
        let parent = fileURL.deletingLastPathComponent()
        if parent.lastPathComponent.hasPrefix("EhSwiftCBZExport-") {
            try? FileManager.default.removeItem(at: parent)
        } else {
            try? FileManager.default.removeItem(at: fileURL)
        }
    }

    @ViewBuilder
    private func taskRowContainer(for task: OfflineDownloadTask) -> some View {
        let isExportingThis = (exportingGalleryID == task.gallery.id)
        if isSplitMode {
            let isSelected = store.selectedGallery?.id == task.gallery.id
            DownloadTaskRow(
                task: task,
                l10n: l10n,
                isExportingCBZ: isExportingThis,
                onSelectGallery: {
                    ComicHaptics.selection()
                    store.selectedGallery = task.gallery
                },
                onPause: { Task { await store.pauseOfflineDownload(galleryID: task.gallery.id) } },
                onResume: { requestResume(galleryID: task.gallery.id) },
                onCancel: { Task { await store.cancelOfflineDownload(galleryID: task.gallery.id) } },
                onDelete: { Task { await store.deleteOfflineDownload(galleryID: task.gallery.id) } },
                onReadOffline: { store.openReader(for: task.gallery) },
                onExportCBZ: { exportCBZ(galleryID: task.gallery.id) }
            )
            .listRowBackground(isSelected ? Color.accentColor.opacity(0.12) : nil)
            .contextMenu { taskContextMenu(for: task) }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                NavigationLink(value: task.gallery) {
                    DownloadTaskHeader(task: task, l10n: l10n)
                }
                DownloadTaskFooterAndActions(
                    task: task,
                    l10n: l10n,
                    isExportingCBZ: isExportingThis,
                    onPause: { Task { await store.pauseOfflineDownload(galleryID: task.gallery.id) } },
                    onResume: { requestResume(galleryID: task.gallery.id) },
                    onCancel: { Task { await store.cancelOfflineDownload(galleryID: task.gallery.id) } },
                    onDelete: { Task { await store.deleteOfflineDownload(galleryID: task.gallery.id) } },
                    onReadOffline: { store.openReader(for: task.gallery) },
                    onExportCBZ: { exportCBZ(galleryID: task.gallery.id) }
                )
            }
            .padding(.vertical, 4)
            .contextMenu { taskContextMenu(for: task) }
        }
    }

    private func importArchive(from url: URL) async {
        guard !Task.isCancelled, !store.isAppLocked else { return }
        let result = await store.importLocalArchive(from: url)
        guard !Task.isCancelled, !store.isAppLocked else { return }
        if case .failure(let error) = result {
            showImportError(error)
        }
    }

    private func showImportError(_ error: any Error) {
        ComicHaptics.warning()
        store.showToast(l10n.localizedErrorMessage(error))
    }

    #if os(macOS)
    private func importDroppedArchives(_ providers: [NSItemProvider]) -> Bool {
        let fileURLType = UTType.fileURL.identifier
        let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(fileURLType) }
        guard !store.isAppLocked, !isImportingArchive, !fileProviders.isEmpty else { return false }

        let (files, continuation) = AsyncStream.makeStream(of: Result<URL, any Error>.self)
        let loads = DispatchGroup()
        let progress = fileProviders.map { provider in
            loads.enter()
            return provider.loadDataRepresentation(forTypeIdentifier: fileURLType) { data, error in
                defer { loads.leave() }
                if let data, let url = URL(dataRepresentation: data, relativeTo: nil), url.isFileURL {
                    continuation.yield(.success(url))
                } else {
                    continuation.yield(.failure(error ?? CocoaError(.fileReadUnknown)))
                }
            }
        }
        continuation.onTermination = { termination in
            if case .cancelled = termination {
                for load in progress {
                    load.cancel()
                }
            }
        }
        loads.notify(queue: .main) { continuation.finish() }

        archiveImportTask = Task {
            defer { archiveImportTask = nil }
            for await result in files {
                guard !Task.isCancelled, !store.isAppLocked else { return }
                switch result {
                case .success(let url):
                    guard ["cbz", "zip"].contains(url.pathExtension.lowercased()) else {
                        store.showToast(l10n.t(
                            en: "Drop a CBZ or ZIP archive to import it.",
                            zhHans: "请拖入 CBZ 或 ZIP 压缩包以导入。",
                            zhHant: "請拖入 CBZ 或 ZIP 壓縮檔以匯入。",
                            ja: "インポートする CBZ または ZIP をドロップしてください。"
                        ))
                        continue
                    }
                    await importArchive(from: url)
                case .failure(let error):
                    showImportError(error)
                }
            }
        }
        return true
    }
    #endif

    @ViewBuilder
    private func taskContextMenu(for task: OfflineDownloadTask) -> some View {
        if task.status == .completed {
            Button {
                store.openReader(for: task.gallery)
            } label: {
                Label(
                    l10n.t(en: "Read Offline", zhHans: "离线阅读", zhHant: "離線閱讀", ja: "オフラインで読む"),
                    systemImage: "book.pages"
                )
            }

            Button {
                exportCBZ(galleryID: task.gallery.id)
            } label: {
                Label(
                    l10n.t(en: "Export as .cbz", zhHans: "导出为 .cbz", zhHant: "匯出為 .cbz", ja: ".cbz として書き出す"),
                    systemImage: "square.and.arrow.up"
                )
            }

            #if os(macOS)
            Button {
                Task {
                    do {
                        guard !store.isAppLocked else { return }
                        // The engine resolves both paths and requires a strict descendant of the storage root.
                        let url = try await store.downloadEngine.validatedGalleryDirectory(galleryID: task.gallery.id)
                        guard !store.isAppLocked else { return }
                        var isDirectory: ObjCBool = false
                        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
                              isDirectory.boolValue else {
                            throw CocoaError(.fileReadNoSuchFile)
                        }
                        ComicPlatform.revealInFinder(url: url)
                    } catch {
                        guard !store.isAppLocked else { return }
                        store.showToast(l10n.localizedErrorMessage(error))
                    }
                }
            } label: {
                Label(
                    l10n.t(en: "Reveal in Finder", zhHans: "在访达中显示", zhHant: "在 Finder 中顯示", ja: "Finder に表示"),
                    systemImage: "folder"
                )
            }
            #endif
        }
        Menu(l10n.t(en: "Move Label", zhHans: "移动标签分组", zhHant: "移動標籤分組", ja: "ラベルを移動")) {
            ForEach(["Default", "Reading List", "Short Reads", "Archive"], id: \.self) { label in
                Button(l10n.downloadLabelTitle(label)) {
                    Task {
                        await store.downloadEngine.moveLabel(galleryID: task.gallery.id, label: label)
                        await store.refreshOfflineTasks()
                    }
                }
            }
        }
        Divider()
        Button(role: .destructive) {
            Task { await store.deleteOfflineDownload(galleryID: task.gallery.id) }
        } label: {
            Label(
                l10n.t(en: "Delete Offline Files", zhHans: "删除离线文件", zhHant: "刪除離線檔案", ja: "オフラインファイルを削除"),
                systemImage: "trash"
            )
        }
    }

    // MARK: - Formatting Helpers

    private func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func formatQuotaMB(_ mb: Int) -> String {
        if mb >= 1024 && mb % 1024 == 0 {
            return "\(mb / 1024) GB"
        }
        return "\(mb) MB"
    }
}

// MARK: - Per-Task Row Subviews

private struct DownloadTaskRow: View {
    let task: OfflineDownloadTask
    let l10n: L10n
    let isExportingCBZ: Bool
    let onSelectGallery: () -> Void
    let onPause: () -> Void
    let onResume: () -> Void
    let onCancel: () -> Void
    let onDelete: () -> Void
    let onReadOffline: () -> Void
    let onExportCBZ: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: onSelectGallery) {
                DownloadTaskHeader(task: task, l10n: l10n)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            DownloadTaskFooterAndActions(
                task: task,
                l10n: l10n,
                isExportingCBZ: isExportingCBZ,
                onPause: onPause,
                onResume: onResume,
                onCancel: onCancel,
                onDelete: onDelete,
                onReadOffline: onReadOffline,
                onExportCBZ: onExportCBZ
            )
        }
        .padding(.vertical, 4)
    }
}

private struct DownloadTaskHeader: View {
    let task: OfflineDownloadTask
    let l10n: L10n

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            SyntheticCoverArtwork(gallery: task.gallery)
                .frame(width: 58, height: 80)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 5) {
                Text(task.gallery.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)

                HStack(spacing: 6) {
                    statusBadge

                    Text(l10n.downloadLabelTitle(task.label))
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.comicTertiarySystemFill, in: Capsule())
                        .lineLimit(1)
                }

                HStack(spacing: 8) {
                    Text(
                        l10n.t(
                            en: "\(task.completedPages.count)/\(task.gallery.pageCount) pages",
                            zhHans: "\(task.completedPages.count)/\(task.gallery.pageCount) 页",
                            zhHant: "\(task.completedPages.count)/\(task.gallery.pageCount) 頁",
                            ja: "\(task.completedPages.count)/\(task.gallery.pageCount) ページ"
                        )
                    )
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)

                    Text("·")
                        .foregroundStyle(.tertiary)

                    Text(ByteCountFormatter.string(fromByteCount: task.bytesStored, countStyle: .file))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var statusBadge: some View {
        let meta = statusMeta(task.status)
        return Label(meta.title, systemImage: meta.icon)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(meta.color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(meta.color.opacity(0.14), in: Capsule())
    }

    private func statusMeta(_ status: OfflineTaskStatus) -> (title: String, icon: String, color: Color) {
        switch status {
        case .queued:
            (l10n.t(en: "Queued", zhHans: "等待中", zhHant: "等待中", ja: "待機中"), "clock", .secondary)
        case .downloading:
            (l10n.t(en: "Downloading", zhHans: "下载中", zhHant: "下載中", ja: "ダウンロード中"), "arrow.down.circle.fill", .blue)
        case .paused:
            (l10n.t(en: "Paused", zhHans: "已暂停", zhHant: "已暫停", ja: "一時停止"), "pause.circle.fill", .orange)
        case .completed:
            (l10n.t(en: "Completed", zhHans: "已完成", zhHant: "已完成", ja: "完了"), "checkmark.circle.fill", .green)
        case .failed:
            (l10n.t(en: "Failed", zhHans: "失败", zhHant: "失敗", ja: "失敗"), "exclamationmark.triangle.fill", .red)
        case .cancelled:
            (l10n.t(en: "Cancelled", zhHans: "已取消", zhHant: "已取消", ja: "キャンセル済み"), "xmark.circle.fill", .secondary)
        }
    }
}

private struct DownloadTaskFooterAndActions: View {
    let task: OfflineDownloadTask
    let l10n: L10n
    let isExportingCBZ: Bool
    let onPause: () -> Void
    let onResume: () -> Void
    let onCancel: () -> Void
    let onDelete: () -> Void
    let onReadOffline: () -> Void
    let onExportCBZ: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ProgressView(value: task.progressFraction)
                .tint(progressTint)

            if let errorMessage = task.lastErrorMessage, !errorMessage.isEmpty {
                Label(LogRedactor.redact(errorMessage), systemImage: "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(task.status == .failed ? .red : .orange)
                    .lineLimit(3)
            }

            HStack(spacing: 8) {
                switch task.status {
                case .downloading, .queued:
                    Button {
                        ComicHaptics.selection()
                        onPause()
                    } label: {
                        Label(
                            l10n.t(en: "Pause", zhHans: "暂停", zhHant: "暫停", ja: "一時停止"),
                            systemImage: "pause.fill"
                        )
                        .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)

                    Button(role: .destructive) {
                        ComicHaptics.warning()
                        onCancel()
                    } label: {
                        Label(l10n.cancel, systemImage: "xmark")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)

                case .paused, .failed, .cancelled:
                    Button {
                        ComicHaptics.selection()
                        onResume()
                    } label: {
                        Label(
                            task.status == .failed
                                ? l10n.retry
                                : l10n.t(en: "Resume", zhHans: "继续", zhHant: "繼續", ja: "再開"),
                            systemImage: "play.fill"
                        )
                        .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)

                    Button(role: .destructive) {
                        ComicHaptics.warning()
                        onDelete()
                    } label: {
                        Label(
                            l10n.t(en: "Delete", zhHans: "删除", zhHant: "刪除", ja: "削除"),
                            systemImage: "trash"
                        )
                        .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)

                case .completed:
                    Button {
                        ComicHaptics.lightImpact()
                        onReadOffline()
                    } label: {
                        Label(
                            l10n.t(en: "Read Offline", zhHans: "离线阅读", zhHant: "離線閱讀", ja: "オフラインで読む"),
                            systemImage: "book.pages"
                        )
                        .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)

                    Button {
                        ComicHaptics.selection()
                        onExportCBZ()
                    } label: {
                        if isExportingCBZ {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Label(
                                l10n.t(en: ".cbz", zhHans: "导出 .cbz", zhHant: "匯出 .cbz", ja: ".cbz"),
                                systemImage: "square.and.arrow.up"
                            )
                            .font(.caption.weight(.semibold))
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(isExportingCBZ)

                    Button(role: .destructive) {
                        ComicHaptics.warning()
                        onDelete()
                    } label: {
                        Label(
                            l10n.t(en: "Delete", zhHans: "删除", zhHant: "刪除", ja: "削除"),
                            systemImage: "trash"
                        )
                        .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                }

                Spacer(minLength: 0)
            }
            #if os(macOS)
            .controlSize(.small)
            #endif
        }
    }

    private var progressTint: Color {
        switch task.status {
        case .completed: .green
        case .failed: .red
        case .paused: .orange
        default: .accentColor
        }
    }
}
