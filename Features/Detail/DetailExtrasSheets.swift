import ComicCore
import SwiftUI

// MARK: - Archive Download Sheet (Transparent GP/Credit Cost + In-App ZIP Import & Safari Download)

public struct ArchiveDownloadSheetView: View {
    @Bindable var store: AppStore
    let gallery: GallerySummary

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var isLoading = true
    @State private var archiveInfo: GalleryArchiveInfo?
    @State private var errorMessage: String?
    @State private var pendingOption: ArchiveOption?
    @State private var pendingImportInApp = false
    @State private var isRequestingLink = false
    @State private var generatedDownloadURL: URL?
    @State private var importedOfflineCount: Int?

    public init(store: AppStore, gallery: GallerySummary) {
        self.store = store
        self.gallery = gallery
    }

    public var body: some View {
        ComicSheetContainer(
            title: store.l10n.archiveDownload,
            minWidth: 520,
            idealWidth: 600,
            minHeight: 440,
            idealHeight: 580
        ) {
            Group {
                if isLoading {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text(store.l10n.t(en: "Checking archive sizes & costs…", zhHans: "正在查询归档大小与费用…", zhHant: "正在查詢歸檔大小與費用…", ja: "アーカイブ情報と費用を確認中…"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let errorMessage {
                    ContentUnavailableView {
                        Label(store.l10n.t(en: "Archive Unavailable", zhHans: "无法获取归档信息", zhHant: "無法取得歸檔資訊", ja: "アーカイブを取得できません"), systemImage: "archivebox")
                    } description: {
                        Text(errorMessage)
                    } actions: {
                        Button(store.l10n.retry) {
                            Task { await loadInfo() }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                } else if let info = archiveInfo {
                    List {
                        if info.currentGP != nil || info.currentCredits != nil {
                            Section(store.l10n.t(en: "Account Balance (Read-Only)", zhHans: "账号余额（只读）", zhHant: "帳號餘額（唯讀）", ja: "残高（閲覧のみ）")) {
                                if let gp = info.currentGP {
                                    LabeledContent("GP", value: gp)
                                }
                                if let credits = info.currentCredits {
                                    LabeledContent("Credits", value: credits)
                                }
                            }
                        }

                        Section {
                            if info.options.isEmpty {
                                Text(store.l10n.t(en: "No archive options returned by server.", zhHans: "服务器未返回可用的归档选项。", zhHant: "伺服器未回傳可用的歸檔選項。", ja: "利用可能なアーカイブがありません。"))
                                    .foregroundStyle(.secondary)
                            } else {
                                ForEach(info.options) { option in
                                    Button {
                                        pendingOption = option
                                    } label: {
                                        HStack {
                                            VStack(alignment: .leading, spacing: 4) {
                                                Text(option.title)
                                                    .font(.headline)
                                                    .foregroundStyle(.primary)
                                                Text(option.fileSizeDescription)
                                                    .font(.caption.monospacedDigit())
                                                    .foregroundStyle(.secondary)
                                            }
                                            Spacer()
                                            Text(option.costDescription)
                                                .font(.caption.weight(.semibold))
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 5)
                                                .foregroundStyle(option.isFree ? .green : .orange)
                                                .background((option.isFree ? Color.green : Color.orange).opacity(0.14), in: Capsule())
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.vertical, 2)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(isRequestingLink)
                                }
                            }
                        } header: {
                            Text(store.l10n.t(en: "Archive Options", zhHans: "归档选项", zhHant: "歸檔選項", ja: "アーカイブ形式"))
                        } footer: {
                            Text(store.l10n.t(
                                en: "This app never spends GP or Credits automatically. Selecting a paid option always asks for explicit confirmation first.",
                                zhHans: "本应用绝不会自动消耗 GP 或 Credits，选择任何付费归档前都会弹窗向你二次确认具体费用。",
                                zhHant: "本應用程式絕不會自動消耗 GP 或 Credits，選擇任何付費歸檔前皆會再次向你確認費用。",
                                ja: "GPやCreditsを自動消費することはありません。実行前に必ず確認ダイアログが表示されます。"
                            ))
                        }

                        if let importedOfflineCount {
                            Section(store.l10n.t(en: "Imported to Offline Library", zhHans: "已解压导入离线书架", zhHant: "已解壓匯入離線書架", ja: "オフライン保存完了")) {
                                Label(
                                    store.l10n.t(
                                        en: "Extracted \(importedOfflineCount) pages — ready for offline reading.",
                                        zhHans: "已成功解压 \(importedOfflineCount) 页，可直接离线阅读。",
                                        zhHant: "已成功解壓 \(importedOfflineCount) 頁，可直接離線閱讀。",
                                        ja: "\(importedOfflineCount) ページを展開しました。オフラインで閲覧可能です。"
                                    ),
                                    systemImage: "checkmark.circle.fill"
                                )
                                .foregroundStyle(.green)
                            }
                        }

                        if let generatedDownloadURL {
                            Section(store.l10n.t(en: "Ready to Download", zhHans: "归档链接已就绪", zhHant: "歸檔連結已就緒", ja: "ダウンロード準備完了")) {
                                Button {
                                    openURL(generatedDownloadURL)
                                } label: {
                                    Label(store.l10n.t(en: "Open Archive in Safari / Files", zhHans: "在 Safari 中下载归档 ZIP", zhHant: "在 Safari 中下載歸檔 ZIP", ja: "SafariでZIPをダウンロード"), systemImage: "arrow.down.doc.fill")
                                }
                                .buttonStyle(.borderedProminent)
                            }
                        }
                    }
                    .comicInsetGroupedListStyle()
                }
            }
        } trailingFooter: {
            Button(store.l10n.done) { dismiss() }
                #if os(macOS)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.cancelAction)
                #endif
        }
        .task {
            await loadInfo()
        }
        .onChange(of: store.isAppLocked) { _, locked in
            guard locked else { return }
            pendingOption = nil
            dismiss()
        }
        .confirmationDialog(
            store.l10n.t(en: "Confirm Archive Download", zhHans: "确认归档下载", zhHant: "確認歸檔下載", ja: "アーカイブDLの確認"),
            isPresented: Binding(get: { pendingOption != nil }, set: { if !$0 { pendingOption = nil } }),
            titleVisibility: .visible
        ) {
            if let option = pendingOption {
                Button(store.l10n.t(
                    en: "Download & Import In-App (\(option.costDescription))",
                    zhHans: "应用内下载并解压阅读（\(option.costDescription)）",
                    zhHant: "應用內下載並解壓閱讀（\(option.costDescription)）",
                    ja: "アプリ内でDLして展開（\(option.costDescription)）"
                )) {
                    let res = option.resolution
                    pendingOption = nil
                    Task { await downloadInApp(resolution: res) }
                }
                Button(store.l10n.t(
                    en: "Open in Safari (\(option.costDescription))",
                    zhHans: "在 Safari 打开下载（\(option.costDescription)）",
                    zhHant: "在 Safari 開啟下載（\(option.costDescription)）",
                    ja: "Safariで開く（\(option.costDescription)）"
                )) {
                    let res = option.resolution
                    pendingOption = nil
                    Task { await requestDownload(resolution: res) }
                }
            }
            Button(store.l10n.cancel, role: .cancel) {
                pendingOption = nil
            }
        } message: {
            if let option = pendingOption {
                Text("\(option.title) · \(option.fileSizeDescription)\n\(store.l10n.t(en: "Server Cost:", zhHans: "服务器费用：", zhHant: "伺服器費用：", ja: "費用：")) \(option.costDescription)")
            }
        }
    }

    private func loadInfo() async {
        isLoading = true
        errorMessage = nil
        switch await store.loadArchiveInfo(for: gallery) {
        case .success(let info):
            archiveInfo = info
        case .failure(let error):
            errorMessage = store.l10n.serviceErrorMessage(error)
        }
        isLoading = false
    }

    private func requestDownload(resolution: ArchiveResolution) async {
        isRequestingLink = true
        switch await store.requestArchiveDownload(for: gallery, resolution: resolution) {
        case .success(let url):
            generatedDownloadURL = url
            openURL(url)
        case .failure(let error):
            errorMessage = store.l10n.serviceErrorMessage(error)
        }
        isRequestingLink = false
    }

    private func downloadInApp(resolution: ArchiveResolution) async {
        isRequestingLink = true
        errorMessage = nil
        switch await store.downloadAndImportArchive(for: gallery, resolution: resolution) {
        case .success(let task):
            importedOfflineCount = task.completedPages.count
        case .failure(let error):
            errorMessage = store.l10n.serviceErrorMessage(error)
        }
        isRequestingLink = false
    }
}

// MARK: - Full Comments Sheet (Load All hc=1 + User-Initiated Comment Composer)

public struct GalleryCommentsSheetView: View {
    @Bindable var store: AppStore
    let gallery: GallerySummary
    @Binding var comments: [GalleryComment]

    @Environment(\.dismiss) private var dismiss
    @State private var isLoadingAll = false
    @State private var draftComment = ""
    @State private var isPosting = false
    @State private var statusError: String?
    @State private var editingComment: GalleryComment?
    @State private var editDraftText = ""

    public init(store: AppStore, gallery: GallerySummary, comments: Binding<[GalleryComment]>) {
        self.store = store
        self.gallery = gallery
        self._comments = comments
    }

    private var canPost: Bool {
        if case .authorized = store.sessionStatus { return true }
        return false
    }

    public var body: some View {
        ComicSheetContainer(
            title: "\(store.l10n.commentsTitle) (\(comments.count))",
            minWidth: 560,
            idealWidth: 680,
            minHeight: 480,
            idealHeight: 640
        ) {
            VStack(spacing: 0) {
                if let statusError {
                    Text(statusError)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                }

                List {
                    if comments.isEmpty {
                        Text(store.l10n.t(en: "No comments yet.", zhHans: "暂无评论。", zhHant: "暫無評論。", ja: "コメントはまだありません。"))
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(comments) { comment in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(comment.author)
                                        .font(.caption.weight(.semibold))
                                    Spacer()
                                    Text(comment.postedAt.formatted(date: .abbreviated, time: .shortened))
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                    Text(
                                        store.l10n.t(
                                            en: "Score \(comment.score >= 0 ? "+\(comment.score)" : "\(comment.score)")",
                                            zhHans: "评分 \(comment.score >= 0 ? "+\(comment.score)" : "\(comment.score)")",
                                            zhHant: "評分 \(comment.score >= 0 ? "+\(comment.score)" : "\(comment.score)")",
                                            ja: "評価 \(comment.score >= 0 ? "+\(comment.score)" : "\(comment.score)")"
                                        )
                                    )
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                }
                                Text(comment.body)
                                    .font(.subheadline)
                                    .fixedSize(horizontal: false, vertical: true)

                                HStack(spacing: 14) {
                                    Button {
                                        Task { await vote(comment: comment, value: 1) }
                                    } label: {
                                        Label("+1", systemImage: comment.voteState == 1 ? "hand.thumbsup.fill" : "hand.thumbsup")
                                            .font(.caption)
                                            .foregroundStyle(comment.voteState == 1 ? Color.accentColor : .secondary)
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(!canPost)

                                    Button {
                                        Task { await vote(comment: comment, value: -1) }
                                    } label: {
                                        Label("-1", systemImage: comment.voteState == -1 ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                                            .font(.caption)
                                            .foregroundStyle(comment.voteState == -1 ? Color.red : .secondary)
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(!canPost)

                                    Spacer()

                                    if comment.isEditable {
                                        Button {
                                            editingComment = comment
                                            editDraftText = comment.body
                                        } label: {
                                            Label(store.l10n.t(en: "Edit", zhHans: "编辑", zhHant: "編輯", ja: "編集"), systemImage: "pencil")
                                                .font(.caption)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.top, 2)
                            }
                            .padding(.vertical, 4)
                        }
                    }

                    Section {
                        Button {
                            Task { await loadAll() }
                        } label: {
                            HStack {
                                Spacer()
                                if isLoadingAll {
                                    ProgressView()
                                        .controlSize(.small)
                                } else {
                                    Label(store.l10n.loadAllComments, systemImage: "text.bubble")
                                }
                                Spacer()
                            }
                        }
                        .buttonStyle(.borderless)
                        .disabled(isLoadingAll)
                    }
                }
                .comicInsetGroupedListStyle()

                Divider()

                // Comment Composer
                HStack(spacing: 10) {
                    TextField(
                        canPost
                            ? store.l10n.t(en: "Write a comment (min 10 chars)…", zhHans: "写一条评论（至少 10 字）…", zhHant: "寫一條評論（至少 10 字）…", ja: "コメントを入力（10文字以上）…")
                            : store.l10n.t(en: "Sign in to post comments", zhHans: "登录后即可发表评论", zhHant: "登入後即可發表評論", ja: "ログインしてコメントを投稿"),
                        text: $draftComment,
                        axis: .vertical
                    )
                    .lineLimit(1...4)
                    .textFieldStyle(.roundedBorder)
                    .disabled(!canPost || isPosting)

                    Button {
                        Task { await submitComment() }
                    } label: {
                        if isPosting {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "paperplane.fill")
                                .font(.headline)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!canPost || isPosting || draftComment.trimmingCharacters(in: .whitespacesAndNewlines).count < 10)
                    .accessibilityLabel(store.l10n.postComment)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.bar)
            }
        } trailingFooter: {
            Button(store.l10n.done) { dismiss() }
                #if os(macOS)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.cancelAction)
                #endif
        }
        .onChange(of: store.isAppLocked) { _, locked in
            guard locked else { return }
            editingComment = nil
            dismiss()
        }
        .sheet(item: $editingComment) { target in
            ComicSheetContainer(
                title: store.l10n.t(en: "Edit Comment", zhHans: "编辑评论", zhHant: "編輯評論", ja: "コメント編集"),
                minWidth: 460,
                idealWidth: 540,
                minHeight: 280,
                idealHeight: 360
            ) {
                Form {
                    Section(store.l10n.t(en: "Comment", zhHans: "评论内容", zhHant: "評論內容", ja: "コメント")) {
                        TextField(
                            "",
                            text: $editDraftText,
                            prompt: Text(store.l10n.t(en: "Edit comment (min 10 chars)", zhHans: "编辑评论（至少 10 字）", zhHant: "編輯評論（至少 10 字）", ja: "コメントを編集")),
                            axis: .vertical
                        )
                        .labelsHidden()
                        .lineLimit(4...10)
                        #if os(macOS)
                        .textFieldStyle(.roundedBorder)
                        #endif
                    }
                }
                .comicGroupedFormStyle()
            } leadingFooter: {
                #if os(iOS)
                Button(store.l10n.cancel) { editingComment = nil }
                #else
                EmptyView()
                #endif
            } trailingFooter: {
                #if os(macOS)
                HStack(spacing: 8) {
                    Button(store.l10n.cancel) { editingComment = nil }
                        .keyboardShortcut(.cancelAction)
                    saveEditedCommentButton(for: target)
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }
                #else
                saveEditedCommentButton(for: target)
                    .fontWeight(.semibold)
                #endif
            }
            .presentationDetents([.medium])
        }
    }

    private func saveEditedCommentButton(for target: GalleryComment) -> some View {
        Button(store.l10n.t(en: "Save", zhHans: "保存", zhHant: "儲存", ja: "保存")) {
            let cid = target.id
            let text = editDraftText
            editingComment = nil
            Task {
                switch await store.editComment(gallery: gallery, commentID: cid, text: text) {
                case .success(let updated):
                    comments = updated
                case .failure(let err):
                    statusError = err.localizedDescription
                }
            }
        }
        .disabled(editDraftText.trimmingCharacters(in: .whitespacesAndNewlines).count < 10)
    }

    private func vote(comment: GalleryComment, value: Int) async {
        statusError = nil
        switch await store.voteComment(gallery: gallery, commentID: comment.id, vote: value) {
        case .success(let result):
            if let idx = comments.firstIndex(where: { $0.id == comment.id }) {
                let c = comments[idx]
                comments[idx] = GalleryComment(
                    id: c.id,
                    author: c.author,
                    postedAt: c.postedAt,
                    score: result.score,
                    body: c.body,
                    isEditable: c.isEditable,
                    voteState: result.voteState
                )
            }
        case .failure(let error):
            statusError = store.l10n.serviceErrorMessage(error)
        }
    }

    private func loadAll() async {
        isLoadingAll = true
        statusError = nil
        switch await store.loadAllComments(for: gallery) {
        case .success(let all):
            comments = all
        case .failure(let error):
            statusError = store.l10n.serviceErrorMessage(error)
        }
        isLoadingAll = false
    }

    private func submitComment() async {
        isPosting = true
        statusError = nil
        let text = draftComment
        switch await store.postComment(for: gallery, text: text) {
        case .success(let updated):
            comments = updated
            draftComment = ""
        case .failure(let error):
            statusError = store.l10n.serviceErrorMessage(error)
        }
        isPosting = false
    }
}

// MARK: - Torrents Sheet (gallerytorrents.php — Magnet Copy + .torrent Download)

public struct GalleryTorrentsSheetView: View {
    @Bindable var store: AppStore
    let gallery: GallerySummary

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var isLoading = true
    @State private var torrents: [GalleryTorrent] = []
    @State private var errorMessage: String?

    public init(store: AppStore, gallery: GallerySummary) {
        self.store = store
        self.gallery = gallery
    }

    public var body: some View {
        ComicSheetContainer(
            title: store.l10n.t(en: "Torrents", zhHans: "BT 种子列表", zhHant: "BT 種子清單", ja: "トレント"),
            minWidth: 540,
            idealWidth: 640,
            minHeight: 440,
            idealHeight: 580
        ) {
            Group {
                if isLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let errorMessage {
                    ContentUnavailableView {
                        Label(store.l10n.t(en: "Could Not Load Torrents", zhHans: "无法加载种子列表", zhHant: "無法載入種子清單", ja: "トレントを読み込めません"), systemImage: "arrow.down.doc")
                    } description: {
                        Text(errorMessage)
                    } actions: {
                        Button(store.l10n.retry) { Task { await load() } }
                            .buttonStyle(.borderedProminent)
                    }
                } else if torrents.isEmpty {
                    ContentUnavailableView(
                        store.l10n.t(en: "No Torrents Available", zhHans: "暂无 BT 种子", zhHant: "暫無 BT 種子", ja: "トレントはありません"),
                        systemImage: "arrow.down.doc"
                    )
                } else {
                    List(torrents) { torrent in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(torrent.name)
                                .font(.subheadline.weight(.semibold))
                                .fixedSize(horizontal: false, vertical: true)

                            HStack(spacing: 12) {
                                Label(torrent.sizeDescription, systemImage: "internaldrive")
                                Label("\(torrent.seeds)", systemImage: "arrow.up")
                                    .foregroundStyle(.green)
                                Label("\(torrent.peers)", systemImage: "arrow.down")
                                    .foregroundStyle(.orange)
                                Label("\(torrent.downloads)", systemImage: "checkmark.circle")
                            }
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)

                            Text("\(torrent.uploader) · \(torrent.postedAt)")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)

                            HStack(spacing: 10) {
                                if let magnet = torrent.magnetURI {
                                    Button {
                                        ComicPlatform.copyToPasteboard(magnet)
                                        ComicHaptics.success()
                                        store.showToast(store.l10n.t(en: "Magnet link copied", zhHans: "磁力链接已复制", zhHant: "磁力連結已複製", ja: "マグネットリンクをコピーしました"))
                                    } label: {
                                        Label(store.l10n.t(en: "Copy Magnet", zhHans: "复制磁力链", zhHant: "複製磁力鏈", ja: "マグネットをコピー"), systemImage: "link")
                                            .font(.caption.weight(.semibold))
                                    }
                                    .buttonStyle(.bordered)
                                }
                                if let url = torrent.downloadURL {
                                    Button {
                                        openURL(url)
                                    } label: {
                                        Label(".torrent", systemImage: "arrow.down.circle")
                                            .font(.caption.weight(.semibold))
                                    }
                                    .buttonStyle(.borderedProminent)
                                }
                            }
                            .padding(.top, 2)
                        }
                        .padding(.vertical, 4)
                    }
                    .comicInsetGroupedListStyle()
                }
            }
        } trailingFooter: {
            Button(store.l10n.done) { dismiss() }
                #if os(macOS)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.cancelAction)
                #endif
        }
        .task { await load() }
        .onChange(of: store.isAppLocked) { _, locked in
            if locked { dismiss() }
        }
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        switch await store.loadTorrents(for: gallery) {
        case .success(let items):
            torrents = items
        case .failure(let err):
            errorMessage = err.localizedDescription
        }
        isLoading = false
    }
}

// MARK: - Gallery Stats Sheet (stats.php)

public struct GalleryStatsSheetView: View {
    @Bindable var store: AppStore
    let gallery: GallerySummary

    @Environment(\.dismiss) private var dismiss
    @State private var isLoading = true
    @State private var stats: GalleryStatsInfo?
    @State private var errorMessage: String?

    public init(store: AppStore, gallery: GallerySummary) {
        self.store = store
        self.gallery = gallery
    }

    public var body: some View {
        ComicSheetContainer(
            title: store.l10n.t(en: "Gallery Stats", zhHans: "画廊统计", zhHant: "畫廊統計", ja: "ギャラリー統計"),
            minWidth: 480,
            idealWidth: 560,
            minHeight: 420,
            idealHeight: 540
        ) {
            Group {
                if isLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let errorMessage {
                    ContentUnavailableView(
                        store.l10n.t(en: "Stats Unavailable", zhHans: "无法获取统计信息", zhHant: "無法取得統計資訊", ja: "統計を取得できません"),
                        systemImage: "chart.bar.xaxis",
                        description: Text(errorMessage)
                    )
                } else if let stats {
                    List {
                        Section(store.l10n.t(en: "Visits & Activity", zhHans: "访问统计", zhHant: "造訪統計", ja: "閲覧統計")) {
                            LabeledContent(store.l10n.t(en: "All-Time", zhHans: "历史总计", zhHant: "歷史總計", ja: "全期間"), value: stats.visitsAllTime)
                            LabeledContent(store.l10n.t(en: "Past Year", zhHans: "近一年", zhHant: "近一年", ja: "過去1年"), value: stats.visitsPastYear)
                            LabeledContent(store.l10n.t(en: "Past Month", zhHans: "近一月", zhHant: "近一月", ja: "過去1ヶ月"), value: stats.visitsPastMonth)
                            LabeledContent(store.l10n.t(en: "Yesterday", zhHans: "昨日", zhHant: "昨日", ja: "昨日"), value: stats.visitsYesterday)
                            if let favs = stats.favoritesCount {
                                LabeledContent(store.l10n.t(en: "Favorited", zhHans: "收藏总数", zhHant: "收藏總數", ja: "お気に入り数"), value: favs)
                            }
                        }

                        Section(store.l10n.t(en: "Ranking History", zhHans: "登榜记录", zhHant: "登榜紀錄", ja: "ランキング履歴")) {
                            LabeledContent(store.l10n.t(en: "All-Time Rank", zhHans: "总榜排名", zhHant: "總榜排名", ja: "総合順位"), value: stats.rankAllTime ?? "—")
                            LabeledContent(store.l10n.t(en: "Yearly Rank", zhHans: "年榜排名", zhHant: "年榜排名", ja: "年間順位"), value: stats.rankPastYear ?? "—")
                            LabeledContent(store.l10n.t(en: "Monthly Rank", zhHans: "月榜排名", zhHant: "月榜排名", ja: "月間順位"), value: stats.rankPastMonth ?? "—")
                            LabeledContent(store.l10n.t(en: "Daily Rank", zhHans: "日榜排名", zhHant: "日榜排名", ja: "日間順位"), value: stats.rankYesterday ?? "—")
                        }
                    }
                    .comicInsetGroupedListStyle()
                }
            }
        } trailingFooter: {
            Button(store.l10n.done) { dismiss() }
                #if os(macOS)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.cancelAction)
                #endif
        }
        .task {
            isLoading = true
            switch await store.loadGalleryStats(for: gallery) {
            case .success(let info): stats = info
            case .failure(let err): errorMessage = err.localizedDescription
            }
            isLoading = false
        }
        .onChange(of: store.isAppLocked) { _, locked in
            if locked { dismiss() }
        }
    }
}

// MARK: - Interactive Star Rating Sheet (0.5–5.0★ rategallery)

public struct GalleryRatingSheetView: View {
    @Bindable var store: AppStore
    let gallery: GallerySummary
    let onRated: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var ratingValue: Double
    @State private var isSubmitting = false
    @State private var errorMessage: String?

    public init(store: AppStore, gallery: GallerySummary, onRated: @escaping () -> Void) {
        self.store = store
        self.gallery = gallery
        self.onRated = onRated
        let initial = max(0.5, min(5.0, (gallery.rating * 2.0).rounded() / 2.0))
        self._ratingValue = State(initialValue: initial > 0 ? initial : 4.5)
    }

    private func submitRating() {
        Task {
            isSubmitting = true
            errorMessage = nil
            let err = await store.rateGallery(gallery, rating: ratingValue)
            isSubmitting = false
            if let err {
                errorMessage = err
            } else {
                onRated()
                dismiss()
            }
        }
    }

    public var body: some View {
        ComicSheetContainer(
            title: store.l10n.t(en: "Rate Gallery", zhHans: "给画廊评分", zhHant: "給畫廊評分", ja: "ギャラリーを評価"),
            minWidth: 400,
            idealWidth: 460,
            minHeight: 300,
            idealHeight: 340
        ) {
            VStack(spacing: 18) {
                Text(String(format: "%.1f / 5.0", ratingValue))
                    .font(.largeTitle.bold().monospacedDigit())
                    .foregroundStyle(.orange)

                HStack(spacing: 8) {
                    ForEach(1...5, id: \.self) { idx in
                        let full = Double(idx)
                        let icon = ratingValue >= full
                            ? "star.fill"
                            : (ratingValue >= full - 0.5 ? "star.leadinghalf.filled" : "star")
                        Image(systemName: icon)
                            .font(.title)
                            .foregroundStyle(.orange)
                            .onTapGesture {
                                ComicHaptics.selection()
                                ratingValue = full
                            }
                    }
                }

                Slider(value: $ratingValue, in: 0.5...5.0, step: 0.5)
                    .tint(.orange)
                    .padding(.horizontal, 24)

                if let errorMessage {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }

                #if os(iOS)
                Button {
                    submitRating()
                } label: {
                    if isSubmitting {
                        ProgressView().frame(maxWidth: .infinity)
                    } else {
                        Text(store.l10n.t(en: "Submit Rating", zhHans: "提交评分", zhHant: "提交評分", ja: "評価を送信"))
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .padding(.horizontal, 24)
                .disabled(isSubmitting)
                #endif
            }
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } leadingFooter: {
            #if os(iOS)
            Button(store.l10n.cancel) { dismiss() }
            #else
            EmptyView()
            #endif
        } trailingFooter: {
            #if os(macOS)
            HStack(spacing: 8) {
                Button(store.l10n.cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)

                Button {
                    submitRating()
                } label: {
                    if isSubmitting {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Text(store.l10n.t(en: "Submit Rating", zhHans: "提交评分", zhHant: "提交評分", ja: "評価を送信"))
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(isSubmitting)
            }
            #else
            EmptyView()
            #endif
        }
        .onChange(of: store.isAppLocked) { _, locked in
            if locked { dismiss() }
        }
    }
}
