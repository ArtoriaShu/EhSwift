import ComicCore
import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
#endif

private struct LibraryBackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    let data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

private struct DiagnosticLogShareItem: Identifiable {
    let id = UUID()
    let url: URL
}

public struct SettingsView: View {
    @Bindable var store: AppStore
    public let showsAccountLink: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var newRuleKind: BlockRuleKind = .titleContains
    @State private var newRulePattern: String = ""
    @State private var showWipeConfirmation: Bool = false
    @State private var backupExportDocument: LibraryBackupDocument? = nil
    @State private var showBackupExporter: Bool = false
    @State private var showBackupImporter: Bool = false
    @State private var showFeedOrderSheet: Bool = false
    #if os(iOS)
    @State private var currentAlternateIconName: String? = UIApplication.shared.alternateIconName
    #endif
    @State private var backupTask: Task<Void, Never>?
    @State private var diagnosticLogExportTask: Task<Void, Never>?
    @State private var diagnosticLogShareItem: DiagnosticLogShareItem? = nil

    private let quotaOptionsMB: [Int] = [256, 512, 1024, 2048, 4096, 8192]
    private let pageCacheOptionsMinutes: [Int] = [0, 15, 60, 360, 1440]
    private let downloadDelayOptionsMs: [Int] = [0, 300, 600, 1000, 1500, 2000]

    public init(store: AppStore, showsAccountLink: Bool = true) {
        self.store = store
        self.showsAccountLink = showsAccountLink
    }

    private var l10n: L10n { store.l10n }
    private var isProcessingBackup: Bool { backupTask != nil }

    private var appVersionLabel: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }

    private var offlineStoredBytes: Int64 {
        store.offlineTasks.reduce(0) { $0 + $1.bytesStored }
    }

    public var body: some View {
        Form {
            if showsAccountLink {
                accountSection
            }
            appearanceAndBrowseSection
            tagTranslationAndFavoritesSection
            readerDefaultsSection
            cacheAndStorageSection
            backupAndDiagnosticsSection
            privacyAndSecuritySection
            contentBlockRulesSection
            aboutAndAccessibilitySection
        }
        .comicGroupedFormStyle()
        .navigationTitle(l10n.tabTitle(.settings))
        .fileExporter(
            isPresented: $showBackupExporter,
            document: backupExportDocument,
            contentTypes: [.json],
            defaultFilename: "ios-comic-client-backup"
        ) { result in
            backupExportDocument = nil
            guard !store.isAppLocked else { return }
            switch result {
            case .success:
                ComicHaptics.success()
                store.showToast(
                    l10n.t(
                        en: "Library backup exported",
                        zhHans: "本地数据备份已导出",
                        zhHant: "本地資料備份已匯出",
                        ja: "ライブラリバックアップを書き出しました"
                    )
                )
            case .failure(let error):
                ComicHaptics.warning()
                store.showToast(LogRedactor.redact(error.localizedDescription))
            }
        } onCancellation: {
            backupExportDocument = nil
        }
        .fileImporter(
            isPresented: $showBackupImporter,
            allowedContentTypes: [.json],
            allowsMultipleSelection: false
        ) { result in
            guard !store.isAppLocked else { return }
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                importBackup(from: url)
            case .failure(let error):
                ComicHaptics.warning()
                store.showToast(LogRedactor.redact(error.localizedDescription))
            }
        }
        .sheet(item: $diagnosticLogShareItem) { item in
            ComicShareSheet(activityItems: [item.url])
        }
        .sheet(isPresented: $showFeedOrderSheet) {
            BrowseFeedOrderSheetView(store: store)
                #if os(iOS)
                .presentationDetents([.medium, .large])
                .presentationCornerRadius(28)
                #endif
        }
        .confirmationDialog(
            l10n.t(
                en: "Wipe All Local Data?",
                zhHans: "清除所有本地数据？",
                zhHant: "清除所有本地資料？",
                ja: "すべてのローカルデータを消去しますか？"
            ),
            isPresented: $showWipeConfirmation,
            titleVisibility: .visible
        ) {
            Button(
                l10n.t(
                    en: "Wipe All Local Data",
                    zhHans: "清除所有本地数据",
                    zhHant: "清除所有本地資料",
                    ja: "すべてのローカルデータを消去"
                ),
                role: .destructive
            ) {
                guard !store.isAppLocked else { return }
                ComicHaptics.warning()
                Task {
                    guard !store.isAppLocked else { return }
                    await store.wipeAllLocalData()
                }
            }
            Button(l10n.cancel, role: .cancel) {}
        } message: {
            Text(
                l10n.t(
                    en: "This permanently removes Keychain credentials, cached page images, offline downloads, favorites, reading history, progress, quick searches, and content block rules.",
                    zhHans: "这将永久删除钥匙串凭据、页面图片缓存、离线下载、本地收藏、阅读历史、阅读进度、快捷搜索和内容屏蔽规则。",
                    zhHant: "這將永久刪除鑰匙圈憑據、頁面圖片快取、離線下載、本地收藏、閱讀歷史、閱讀進度、快捷搜尋與內容封鎖規則。",
                    ja: "Keychain の認証情報、画像キャッシュ、オフラインダウンロード、お気に入り、閲覧履歴、進捗、クイック検索、ブロックルールが完全に削除されます。"
                )
            )
        }
        .onChange(of: store.isAppLocked) { _, locked in
            guard locked else { return }
            showWipeConfirmation = false
            showBackupExporter = false
            backupExportDocument = nil
            showBackupImporter = false
            showFeedOrderSheet = false
            diagnosticLogShareItem = nil
            backupTask?.cancel()
            diagnosticLogExportTask?.cancel()
        }
        .task {
            await store.refreshCacheStats()
            await store.refreshSessionStatus()
            await store.refreshOfflineTasks()
        }
    }

    private var isSignedIn: Bool {
        if case .authorized = store.sessionStatus { return true }
        return false
    }

    private var accountSection: some View {
        Section(l10n.tabTitle(.account)) {
            accountStatus
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)

            #if os(macOS)
            Button {
                guard !store.isAppLocked else { return }
                store.selectedDestination = .account
            } label: {
                accountActionLabel
            }
            .buttonStyle(.borderedProminent)
            .disabled(store.isAppLocked)
            #else
            NavigationLink {
                AccountView(store: store)
            } label: {
                accountActionLabel
                    .foregroundStyle(.tint)
            }
            .disabled(store.isAppLocked)
            #endif
        }
    }

    private var accountStatus: some View {
        HStack(spacing: 12) {
            Image(systemName: isSignedIn ? "checkmark.seal.fill" : "person.crop.circle.badge.plus")
                .font(.title2)
                .foregroundStyle(isSignedIn ? Color.green : Color.accentColor)
                .accessibilityHidden(true)

            if case .authorized(let username, _, _) = store.sessionStatus {
                VStack(alignment: .leading, spacing: 4) {
                    Text(username)
                        .font(.headline)

                    Text(store.activeLiveHostLabel)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.accentColor.opacity(0.12), in: Capsule())
                }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text(l10n.t(en: "Not Signed In", zhHans: "未登录", zhHant: "未登入", ja: "未サインイン"))
                        .font(.headline)

                    if case .expired = store.sessionStatus {
                        Text(l10n.t(en: "Session expired", zhHans: "登录会话已过期", zhHant: "登入連線已過期", ja: "セッションの有効期限切れ"))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var accountActionLabel: some View {
        Label(
            isSignedIn
                ? l10n.t(en: "Manage Account", zhHans: "管理账号", zhHant: "管理帳號", ja: "アカウントを管理")
                : l10n.t(en: "Sign In", zhHans: "登录", zhHant: "登入", ja: "サインイン"),
            systemImage: isSignedIn ? "person.crop.circle" : "arrow.right.circle.fill"
        )
        .fontWeight(.semibold)
    }

    // MARK: - Appearance & Display

    private var appearanceAndBrowseSection: some View {
        Section(
            l10n.t(
                en: "Appearance & Display",
                zhHans: "外观与显示",
                zhHant: "外觀與顯示",
                ja: "外観と表示"
            )
        ) {
            Picker(l10n.languageLabel, selection: Binding(
                get: { store.settings.language },
                set: { newLang in
                    ComicHaptics.selection()
                    Task { await store.updateSettings { $0.language = newLang } }
                }
            )) {
                ForEach(AppLanguage.allCases) { lang in
                    Text(lang.nativeDisplayName).tag(lang)
                }
            }

            Picker(
                l10n.t(en: "Appearance", zhHans: "外观主题", zhHant: "外觀主題", ja: "外観"),
                selection: Binding(
                    get: { store.settings.appearance },
                    set: { value in
                        Task { await store.updateSettings { $0.appearance = value } }
                    }
                )
            ) {
                ForEach(AppAppearance.allCases) { appearance in
                    Text(localizedAppearance(appearance)).tag(appearance)
                }
            }

            #if os(iOS)
            NavigationLink {
                AppIconPickerView(
                    l10n: l10n,
                    selectedIconName: $currentAlternateIconName,
                    onError: { message in
                        ComicHaptics.warning()
                        store.showToast(message)
                    }
                )
            } label: {
                let currentOption = EhAppIconOption.matching(alternateIconName: currentAlternateIconName)
                HStack(spacing: 12) {
                    Text(l10n.t(en: "App Icon", zhHans: "应用图标", zhHant: "應用程式圖示", ja: "アプリアイコン"))
                    Spacer()
                    Text(currentOption.title(l10n: l10n))
                        .foregroundStyle(.secondary)
                    Image(currentOption.previewAssetName)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 28, height: 28)
                        .clipShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
                        )
                }
            }
            #endif

            Picker(
                l10n.t(en: "Browse Density", zhHans: "浏览布局密度", zhHant: "瀏覽版面密度", ja: "閲覧レイアウト"),
                selection: Binding(
                    get: { store.settings.browseDensity },
                    set: { value in
                        Task { await store.updateSettings { $0.browseDensity = value } }
                    }
                )
            ) {
                ForEach(BrowseDensity.allCases) { density in
                    Label(localizedDensity(density), systemImage: density.systemImage).tag(density)
                }
            }

            Button {
                ComicHaptics.selection()
                showFeedOrderSheet = true
            } label: {
                HStack {
                    Text(l10n.t(en: "Home Feeds & Startup", zhHans: "首页频道与默认启动页", zhHant: "首頁頻道與預設啟動頁", ja: "ホームフィード順序"))
                        .foregroundStyle(.primary)
                    Spacer()
                    Text(l10n.feedTitle(store.settings.defaultStartupFeed))
                        .foregroundStyle(.secondary)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }

            Toggle(
                l10n.t(
                    en: "Show Japanese Subtitles",
                    zhHans: "显示日文副标题",
                    zhHant: "顯示日文副標題",
                    ja: "日本語サブタイトルを表示"
                ),
                isOn: Binding(
                    get: { store.settings.showJapaneseSubtitle },
                    set: { value in
                        Task { await store.updateSettings { $0.showJapaneseSubtitle = value } }
                    }
                )
            )
        }
    }

    // MARK: - Tag Translations & Favorites

    private var tagTranslationAndFavoritesSection: some View {
        Section {
            Toggle(
                l10n.t(
                    en: "Chinese Tag Translations",
                    zhHans: "中文标签翻译",
                    zhHant: "中文標籤翻譯",
                    ja: "中国語タグ翻訳"
                ),
                isOn: Binding(
                    get: { store.settings.enableTagTranslation },
                    set: { enabled in
                        ComicHaptics.selection()
                        Task {
                            await store.updateSettings { $0.enableTagTranslation = enabled }
                            if enabled && !store.tagTranslationStatus.isDownloaded {
                                await syncTagDatabaseAction(force: false)
                            }
                        }
                    }
                )
            )

            LabeledContent(
                l10n.t(en: "Tag Database", zhHans: "标签翻译库", zhHant: "標籤翻譯庫", ja: "タグデータベース"),
                value: tagDatabaseStatusText
            )
            .font(.subheadline.monospacedDigit())

            if let updatedAt = store.tagTranslationStatus.updatedAt {
                LabeledContent(
                    l10n.t(en: "Last Updated", zhHans: "上次更新", zhHant: "上次更新", ja: "最終更新"),
                    value: updatedAt.formatted(date: .abbreviated, time: .shortened)
                )
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }

            if let tagSyncError = store.lastTagSyncError {
                Label(LogRedactor.redact(tagSyncError), systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            Button {
                ComicHaptics.selection()
                Task { await syncTagDatabaseAction(force: true) }
            } label: {
                HStack {
                    if store.isSyncingTagDatabase {
                        ProgressView()
                            .controlSize(.small)
                        Text(
                            l10n.t(
                                en: "Downloading EhTagTranslation…",
                                zhHans: "正在下载标签翻译库…",
                                zhHant: "正在下載標籤翻譯庫…",
                                ja: "タグデータベースをダウンロード中…"
                            )
                        )
                        .foregroundStyle(.secondary)
                    } else {
                        Label(
                            store.tagTranslationStatus.isDownloaded
                                ? l10n.t(
                                    en: "Update Tag Database",
                                    zhHans: "更新标签翻译库",
                                    zhHant: "更新標籤翻譯庫",
                                    ja: "タグデータベースを更新"
                                )
                                : l10n.t(
                                    en: "Download Tag Database",
                                    zhHans: "下载标签翻译库",
                                    zhHant: "下載標籤翻譯庫",
                                    ja: "タグデータベースをダウンロード"
                                ),
                            systemImage: store.tagTranslationStatus.isDownloaded
                                ? "arrow.triangle.2.circlepath"
                                : "arrow.down.circle"
                        )
                    }
                    Spacer()
                }
            }
            .disabled(store.isSyncingTagDatabase)

            if store.tagTranslationStatus.isDownloaded {
                Button(role: .destructive) {
                    ComicHaptics.selection()
                    Task { await store.clearTagTranslations() }
                } label: {
                    Label(
                        l10n.t(
                            en: "Remove Local Tag Database",
                            zhHans: "清除本地标签翻译库",
                            zhHant: "清除本機標籤翻譯庫",
                            ja: "ローカルタグデータベースを削除"
                        ),
                        systemImage: "trash"
                    )
                }
                .disabled(store.isSyncingTagDatabase)
            }

            Picker(
                l10n.t(
                    en: "Default Favorite Slot",
                    zhHans: "默认收藏分组",
                    zhHant: "預設收藏分組",
                    ja: "デフォルトのお気に入り枠"
                ),
                selection: Binding<Int?>(
                    get: { store.settings.defaultFavoriteSlot },
                    set: { newSlot in
                        ComicHaptics.selection()
                        Task { await store.updateSettings { $0.defaultFavoriteSlot = newSlot } }
                    }
                )
            ) {
                Text(
                    l10n.t(
                        en: "None (Ask Every Time)",
                        zhHans: "无（每次询问）",
                        zhHant: "無（每次詢問）",
                        ja: "なし（毎回選択）"
                    )
                )
                .tag(Int?.none)

                ForEach(0..<10, id: \.self) { idx in
                    Text("\(idx) · \(store.favoriteCategoryName(for: idx))")
                        .tag(Optional(idx))
                }
            }

            Picker(
                l10n.t(en: "Favorites View Style", zhHans: "收藏夹呈现方式", zhHant: "收藏夾呈現方式", ja: "お気に入り表示スタイル"),
                selection: Binding(
                    get: { store.settings.favoritesViewStyle },
                    set: { style in
                        ComicHaptics.selection()
                        Task { await store.updateSettings { $0.favoritesViewStyle = style } }
                    }
                )
            ) {
                ForEach(FavoritesViewStyle.allCases) { style in
                    Label(l10n.favoritesViewStyleTitle(style), systemImage: style.systemImage).tag(style)
                }
            }

            Picker(
                l10n.t(en: "Favorites Layout", zhHans: "收藏排列样式", zhHant: "收藏排列樣式", ja: "お気に入りレイアウト"),
                selection: Binding(
                    get: { store.settings.favoritesLayout },
                    set: { layout in
                        ComicHaptics.selection()
                        Task { await store.updateSettings { $0.favoritesLayout = layout } }
                    }
                )
            ) {
                ForEach(FavoritesLayout.allCases) { layout in
                    Label(l10n.favoritesLayoutTitle(layout), systemImage: layout.systemImage).tag(layout)
                }
            }
        } header: {
            Text(
                l10n.t(
                    en: "Tags & Favorites",
                    zhHans: "标签翻译与收藏",
                    zhHant: "標籤翻譯與收藏",
                    ja: "タグ翻訳とお気に入り"
                )
            )
        } footer: {
            Text(
                l10n.t(
                    en: "Downloaded on-device at runtime from EhTagTranslation/Database (CC BY-NC-SA 3.0) via jsDelivr / GitHub Releases — not bundled in the app binary. Auto-refreshes every 3 days when enabled.",
                    zhHans: "标签翻译库不内置在安装包内，开启后将由设备运行时直接从 EhTagTranslation/Database（CC BY-NC-SA 3.0，jsDelivr / GitHub Releases）下载并本地缓存，每 3 天自动检查更新。",
                    zhHant: "標籤翻譯庫不內建在安裝套件內，開啟後將由裝置於執行時直接從 EhTagTranslation/Database（CC BY-NC-SA 3.0，jsDelivr / GitHub Releases）下載並本機快取，每 3 天自動檢查更新。",
                    ja: "タグ翻訳データはアプリに同梱せず、有効時に EhTagTranslation/Database（CC BY-NC-SA 3.0）から実行時ダウンロードしてローカル保存します（3日ごとに自動更新）。"
                )
            )
        }
    }

    private var tagDatabaseStatusText: String {
        if store.isSyncingTagDatabase {
            return l10n.t(en: "Downloading…", zhHans: "下载中…", zhHant: "下載中…", ja: "ダウンロード中…")
        }
        if store.tagTranslationStatus.isDownloaded {
            return l10n.t(
                en: "\(store.tagTranslationStatus.totalTags) tags",
                zhHans: "\(store.tagTranslationStatus.totalTags) 条标签",
                zhHant: "\(store.tagTranslationStatus.totalTags) 筆標籤",
                ja: "\(store.tagTranslationStatus.totalTags) 件"
            )
        }
        return l10n.t(en: "Not Downloaded", zhHans: "未下载", zhHant: "未下載", ja: "未ダウンロード")
    }

    private func syncTagDatabaseAction(force: Bool = true) async {
        let err = await store.syncTagTranslations(silent: false, force: force)
        if err != nil {
            ComicHaptics.warning()
        } else {
            ComicHaptics.success()
        }
    }

    // MARK: - Reader Defaults & Advanced

    private var readerDefaultsSection: some View {
        Section(
            l10n.t(
                en: "Reader Defaults & Advanced",
                zhHans: "阅读器默认与高级设置",
                zhHant: "閱讀器預設與進階設定",
                ja: "リーダー設定と詳細"
            )
        ) {
            Picker(
                l10n.t(en: "Reading Direction", zhHans: "阅读方向", zhHant: "閱讀方向", ja: "閲覧方向"),
                selection: Binding(
                    get: { store.settings.defaultReadingDirection },
                    set: { value in
                        Task { await store.updateSettings { $0.defaultReadingDirection = value } }
                    }
                )
            ) {
                ForEach(ReadingDirection.allCases) { dir in
                    Text(localizedReadingDirection(dir)).tag(dir)
                }
            }

            Toggle(
                l10n.t(
                    en: "Separate Landscape Direction",
                    zhHans: "横屏使用独立阅读方向",
                    zhHant: "橫向使用獨立閱讀方向",
                    ja: "横画面で別の閲覧方向を使用"
                ),
                isOn: Binding(
                    get: { store.settings.readerSeparateLandscapeDirection },
                    set: { value in
                        Task { await store.updateSettings { $0.readerSeparateLandscapeDirection = value } }
                    }
                )
            )

            if store.settings.readerSeparateLandscapeDirection {
                Picker(
                    l10n.t(en: "Landscape Direction", zhHans: "横屏阅读方向", zhHant: "橫向閱讀方向", ja: "横画面の閲覧方向"),
                    selection: Binding(
                        get: { store.settings.readerLandscapeDirection },
                        set: { value in
                            Task { await store.updateSettings { $0.readerLandscapeDirection = value } }
                        }
                    )
                ) {
                    ForEach(ReadingDirection.allCases) { dir in
                        Text(localizedReadingDirection(dir)).tag(dir)
                    }
                }
            }

            Picker(
                l10n.t(en: "Tap Zone Preset", zhHans: "点击翻页区域", zhHant: "點擊翻頁區域", ja: "タップ操作プリセット"),
                selection: Binding(
                    get: { store.settings.readerTapZonePreset },
                    set: { preset in
                        Task { await store.updateSettings { $0.readerTapZonePreset = preset } }
                    }
                )
            ) {
                ForEach(ReaderTapZonePreset.allCases) { preset in
                    Text(localizedTapZonePreset(preset)).tag(preset)
                }
            }

            Picker(
                l10n.t(en: "Page Fit Mode", zhHans: "页面适配模式", zhHant: "頁面適配模式", ja: "ページフィットモード"),
                selection: Binding(
                    get: { store.settings.readerPageFitMode },
                    set: { mode in
                        Task { await store.updateSettings { $0.readerPageFitMode = mode } }
                    }
                )
            ) {
                ForEach(ReaderPageFitMode.allCases) { mode in
                    Text(localizedPageFitMode(mode)).tag(mode)
                }
            }

            Stepper(
                value: Binding(
                    get: { store.settings.readerWebtoonPageSpacing },
                    set: { spacing in
                        Task { await store.updateSettings { $0.readerWebtoonPageSpacing = max(0, min(spacing, 32)) } }
                    }
                ),
                in: 0...32,
                step: 2
            ) {
                LabeledContent(
                    l10n.t(en: "Webtoon Page Spacing", zhHans: "条漫页间距", zhHant: "條漫頁間距", ja: "縦スクロール間隔"),
                    value: "\(store.settings.readerWebtoonPageSpacing) pt"
                )
            }

            Toggle(
                l10n.t(
                    en: "Prefer Original Images",
                    zhHans: "优先加载原图",
                    zhHant: "優先載入原圖",
                    ja: "オリジナル画像を優先"
                ),
                isOn: Binding(
                    get: { store.settings.readerPreferOriginalImage },
                    set: { value in
                        Task { await store.updateSettings { $0.readerPreferOriginalImage = value } }
                    }
                )
            )

            Stepper(
                value: Binding(
                    get: { max(2.0, min(store.settings.autoReadIntervalSeconds, 10.0)) },
                    set: { interval in
                        Task { await store.updateSettings { $0.autoReadIntervalSeconds = max(2.0, min(interval, 10.0)) } }
                    }
                ),
                in: 2.0...10.0,
                step: 1.0
            ) {
                LabeledContent(
                    l10n.t(en: "Auto-Read Interval", zhHans: "自动翻页间隔", zhHant: "自動翻頁間隔", ja: "自動ページ送り間隔"),
                    value: l10n.t(
                        en: "\(Int(max(2.0, min(store.settings.autoReadIntervalSeconds, 10.0)).rounded()))s",
                        zhHans: "\(Int(max(2.0, min(store.settings.autoReadIntervalSeconds, 10.0)).rounded())) 秒",
                        zhHant: "\(Int(max(2.0, min(store.settings.autoReadIntervalSeconds, 10.0)).rounded())) 秒",
                        ja: "\(Int(max(2.0, min(store.settings.autoReadIntervalSeconds, 10.0)).rounded())) 秒"
                    )
                )
            }

            Toggle(
                l10n.t(
                    en: "First Page Alone in Spread",
                    zhHans: "双页模式封面单页显示",
                    zhHant: "雙頁模式封面單頁顯示",
                    ja: "見開き時に1ページ目を単独表示"
                ),
                isOn: Binding(
                    get: { store.settings.firstPageAloneInSpread },
                    set: { value in
                        Task { await store.updateSettings { $0.firstPageAloneInSpread = value } }
                    }
                )
            )

            Picker(
                l10n.t(en: "Reader Backdrop", zhHans: "阅读器背景", zhHant: "閱讀器背景", ja: "リーダー背景"),
                selection: Binding(
                    get: { store.settings.readerBackdrop },
                    set: { value in
                        Task { await store.updateSettings { $0.readerBackdrop = value } }
                    }
                )
            ) {
                ForEach(ReaderBackdrop.allCases) { backdrop in
                    Text(localizedBackdrop(backdrop)).tag(backdrop)
                }
            }

            #if os(iOS)
            Toggle(
                l10n.t(
                    en: "Keep Screen Awake",
                    zhHans: "阅读时保持屏幕常亮",
                    zhHant: "閱讀時保持螢幕常亮",
                    ja: "閲覧中は画面をスリープしない"
                ),
                isOn: Binding(
                    get: { store.settings.keepScreenAwake },
                    set: { value in
                        Task { await store.updateSettings { $0.keepScreenAwake = value } }
                    }
                )
            )
            #endif

            Toggle(
                l10n.t(
                    en: "Show Reader Status HUD",
                    zhHans: "显示阅读状态角标",
                    zhHant: "顯示閱讀狀態角標",
                    ja: "リーダー状態HUDを表示"
                ),
                isOn: Binding(
                    get: { store.settings.showReaderHUDStatus },
                    set: { value in
                        Task { await store.updateSettings { $0.showReaderHUDStatus = value } }
                    }
                )
            )

            Stepper(
                value: Binding(
                    get: { store.settings.preloadAheadCount },
                    set: { value in
                        Task { await store.updateSettings { $0.preloadAheadCount = max(1, min(value, 6)) } }
                    }
                ),
                in: 1...6
            ) {
                LabeledContent(
                    l10n.t(en: "Preload Ahead", zhHans: "预加载页数", zhHant: "預載頁數", ja: "先読みページ数"),
                    value: l10n.t(
                        en: "\(store.settings.preloadAheadCount) pages",
                        zhHans: "\(store.settings.preloadAheadCount) 页",
                        zhHant: "\(store.settings.preloadAheadCount) 頁",
                        ja: "\(store.settings.preloadAheadCount) ページ"
                    )
                )
            }
        }
    }

    // MARK: - Cache & Offline Storage

    private var cacheAndStorageSection: some View {
        Section {
            Toggle(
                l10n.t(
                    en: "Warn on Cellular Downloads",
                    zhHans: "蜂窝网络下载前提醒",
                    zhHant: "行動網路下載前提醒",
                    ja: "モバイル通信ダウンロード時に警告"
                ),
                isOn: Binding(
                    get: { store.settings.warnOnCellularDownload },
                    set: { value in
                        Task { await store.updateSettings { $0.warnOnCellularDownload = value } }
                    }
                )
            )

            LabeledContent(
                l10n.t(en: "Memory Page Cache", zhHans: "内存页面缓存", zhHant: "記憶體頁面快取", ja: "メモリキャッシュ"),
                value: l10n.t(
                    en: "\(store.cacheStats.memoryEntryCount) entries · \(formatByteCount(Int64(store.cacheStats.memoryBytes)))",
                    zhHans: "\(store.cacheStats.memoryEntryCount) 项 · \(formatByteCount(Int64(store.cacheStats.memoryBytes)))",
                    zhHant: "\(store.cacheStats.memoryEntryCount) 項 · \(formatByteCount(Int64(store.cacheStats.memoryBytes)))",
                    ja: "\(store.cacheStats.memoryEntryCount) 件 · \(formatByteCount(Int64(store.cacheStats.memoryBytes)))"
                )
            )
            .font(.subheadline.monospacedDigit())

            LabeledContent(
                l10n.t(en: "Disk Page Cache", zhHans: "磁盘图片缓存", zhHant: "磁碟圖片快取", ja: "ディスク画像キャッシュ"),
                value: formatByteCount(Int64(store.cacheStats.diskBytes))
            )
            .font(.subheadline.monospacedDigit())

            LabeledContent(
                l10n.t(en: "HTML Page Cache", zhHans: "详情/单图页缓存", zhHant: "詳情/單圖頁快取", ja: "HTMLページキャッシュ"),
                value: l10n.t(
                    en: "\(store.pageCacheStats.entryCount) pages · \(formatByteCount(store.pageCacheStats.diskBytes))",
                    zhHans: "\(store.pageCacheStats.entryCount) 页 · \(formatByteCount(store.pageCacheStats.diskBytes))",
                    zhHant: "\(store.pageCacheStats.entryCount) 頁 · \(formatByteCount(store.pageCacheStats.diskBytes))",
                    ja: "\(store.pageCacheStats.entryCount) ページ · \(formatByteCount(store.pageCacheStats.diskBytes))"
                )
            )
            .font(.subheadline.monospacedDigit())

            Picker(
                l10n.t(en: "Page Cache Duration", zhHans: "详情/单图页缓存时长", zhHant: "詳情/單圖頁快取時長", ja: "ページキャッシュ有効期間"),
                selection: Binding(
                    get: { store.settings.pageCacheMaxAgeMinutes },
                    set: { value in
                        Task { await store.updateSettings { $0.pageCacheMaxAgeMinutes = value } }
                    }
                )
            ) {
                ForEach(pageCacheOptionsMinutes, id: \.self) { minutes in
                    Text(localizedCacheDuration(minutes)).tag(minutes)
                }
            }

            Stepper(
                value: Binding(
                    get: { store.settings.downloadConcurrency },
                    set: { value in
                        Task { await store.updateSettings { $0.downloadConcurrency = max(1, min(value, 6)) } }
                    }
                ),
                in: 1...6
            ) {
                LabeledContent(
                    l10n.t(en: "Download Concurrency", zhHans: "下载并发线程", zhHant: "下載並行執行緒", ja: "ダウンロード同時接続数"),
                    value: l10n.t(
                        en: "\(store.settings.downloadConcurrency) threads",
                        zhHans: "\(store.settings.downloadConcurrency) 线程",
                        zhHant: "\(store.settings.downloadConcurrency) 執行緒",
                        ja: "\(store.settings.downloadConcurrency) スレッド"
                    )
                )
            }

            Picker(
                l10n.t(en: "Download Request Interval", zhHans: "下载请求间隔", zhHant: "下載請求間隔", ja: "ダウンロード間隔"),
                selection: Binding(
                    get: { store.settings.downloadDelayMs },
                    set: { value in
                        Task { await store.updateSettings { $0.downloadDelayMs = value } }
                    }
                )
            ) {
                ForEach(downloadDelayOptionsMs, id: \.self) { ms in
                    Text(ms == 0 ? l10n.t(en: "No Delay", zhHans: "无延迟", zhHant: "無延遲", ja: "遅延なし") : "\(ms) ms").tag(ms)
                }
            }

            LabeledContent(
                l10n.t(en: "Offline Downloads", zhHans: "离线下载占用", zhHant: "離線下載佔用", ja: "オフライン保存"),
                value: l10n.t(
                    en: "\(store.offlineTasks.count) item(s) · \(formatByteCount(offlineStoredBytes))",
                    zhHans: "\(store.offlineTasks.count) 项 · \(formatByteCount(offlineStoredBytes))",
                    zhHant: "\(store.offlineTasks.count) 項 · \(formatByteCount(offlineStoredBytes))",
                    ja: "\(store.offlineTasks.count) 件 · \(formatByteCount(offlineStoredBytes))"
                )
            )
            .font(.subheadline.monospacedDigit())

            Picker(
                l10n.t(en: "Offline Storage Quota", zhHans: "离线存储上限", zhHant: "離線儲存上限", ja: "オフライン容量上限"),
                selection: Binding(
                    get: { store.settings.offlineStorageQuotaMB },
                    set: { value in
                        Task { await store.updateSettings { $0.offlineStorageQuotaMB = value } }
                    }
                )
            ) {
                ForEach(quotaOptionsMB, id: \.self) { mb in
                    Text(formatQuotaMB(mb)).tag(mb)
                }
            }

            Button {
                ComicHaptics.lightImpact()
                Task { await store.clearPageCache() }
            } label: {
                Label(
                    l10n.t(en: "Clear HTML Page Cache", zhHans: "清除详情/单图页缓存", zhHant: "清除詳情/單圖頁快取", ja: "HTMLページキャッシュを消去"),
                    systemImage: "doc.text.magnifyingglass"
                )
            }

            Button {
                ComicHaptics.lightImpact()
                Task { await store.clearImageCache() }
            } label: {
                Label(
                    l10n.t(en: "Clear Image Cache", zhHans: "清除图片缓存", zhHant: "清除圖片快取", ja: "画像キャッシュを消去"),
                    systemImage: "trash.slash"
                )
            }
        } header: {
            Text(l10n.t(en: "Cache, Rate Limit & Storage", zhHans: "缓存、限流与存储", zhHant: "快取、限流與儲存", ja: "キャッシュ・レート制限・ストレージ"))
        } footer: {
            Text(
                l10n.t(
                    en: "Catalog feeds parse HTML directly without calling gdata API. Detail and image pages use persistent sliding-TTL cache (default 1 hour). Downloads honor concurrency & request interval and auto-pause all tasks if 509 image quota is hit.",
                    zhHans: "列表页直接解析 HTML（0 次 gdata API 调用）；详情与单图页采用持久化滑动缓存（默认 1 小时）；离线下载按并发数与间隔限速，触发 509 配额上限时自动暂停全部任务保护 IP。",
                    zhHant: "清單頁直接解析 HTML（0 次 gdata API 呼叫）；詳情與單圖頁採用持久化滑動快取（預設 1 小時）；離線下載依並行數與間隔限速，觸發 509 配額上限時自動暫停全部任務保護 IP。",
                    ja: "一覧は HTML を直接解析し gdata API を呼び出しません。詳細・画像ページは永続キャッシュ（既定1時間）を利用し、ダウンロードは同時接続数・間隔を制限して 509 上限到達時に自動停止します。"
                )
            )
        }
    }

    // MARK: - Backup, Restore & Redacted Diagnostics

    private var backupAndDiagnosticsSection: some View {
        Section {
            Button {
                guard !store.isAppLocked else { return }
                ComicHaptics.selection()
                exportBackupAction()
            } label: {
                HStack {
                    if isProcessingBackup {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Label(
                            l10n.t(
                                en: "Export Library Backup (JSON)",
                                zhHans: "导出本地数据备份 (JSON)",
                                zhHant: "匯出本地資料備份 (JSON)",
                                ja: "ライブラリバックアップを書き出す (JSON)"
                            ),
                            systemImage: "square.and.arrow.up.on.square"
                        )
                    }
                    Spacer()
                }
            }
            .disabled(isProcessingBackup)

            Button {
                guard !store.isAppLocked else { return }
                ComicHaptics.selection()
                showBackupImporter = true
            } label: {
                Label(
                    l10n.t(
                        en: "Import Library Backup (JSON)",
                        zhHans: "导入本地数据备份 (JSON)",
                        zhHant: "匯入本地資料備份 (JSON)",
                        ja: "ライブラリバックアップを読み込む (JSON)"
                    ),
                    systemImage: "square.and.arrow.down.on.square"
                )
            }
            .disabled(isProcessingBackup)

            Button {
                guard !store.isAppLocked else { return }
                ComicHaptics.selection()
                exportDiagnosticLogAction()
            } label: {
                Label(
                    l10n.t(
                        en: "Export Redacted Diagnostic Log",
                        zhHans: "导出脱敏诊断日志",
                        zhHant: "匯出去敏化診斷日誌",
                        ja: "マスク済み診断ログを書き出す"
                    ),
                    systemImage: "doc.text.below.ecg"
                )
            }
        } header: {
            Text(
                l10n.t(
                    en: "Backup & Diagnostics",
                    zhHans: "备份与诊断日志",
                    zhHant: "備份與診斷日誌",
                    ja: "バックアップと診断"
                )
            )
        } footer: {
            Text(
                l10n.t(
                    en: "JSON backups include settings, local favorites, history, progress, quick searches, and block rules (zero Keychain credentials). Diagnostic logs are automatically scrubbed by LogRedactor.",
                    zhHans: "JSON 备份包含应用设置、本地收藏、历史、阅读进度、快捷搜索和屏蔽规则（不含钥匙串凭据）。诊断日志已自动通过 LogRedactor 脱敏。",
                    zhHant: "JSON 備份包含應用程式設定、本地收藏、歷史、閱讀進度、快捷搜尋與封鎖規則（不含鑰匙圈憑據）。診斷日誌已自動透過 LogRedactor 去敏化。",
                    ja: "JSON バックアップには設定・ローカルお気に入り・履歴・進捗・クイック検索・ブロックルールが含まれます（Keychain 認証情報は含みません）。診断ログは自動でマスク処理されます。"
                )
            )
        }
    }

    private func exportBackupAction() {
        startBackupTask {
            let data = try await store.exportLibraryBackupData()
            guard !Task.isCancelled, !store.isAppLocked else { return }
            backupExportDocument = LibraryBackupDocument(data: data)
            showBackupExporter = true
        }
    }

    private func importBackup(from url: URL) {
        startBackupTask {
            let reader = Task.detached(priority: .userInitiated) {
                try Task.checkCancellation()
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                return try Data(contentsOf: url)
            }
            let data = try await withTaskCancellationHandler {
                try await reader.value
            } onCancel: {
                reader.cancel()
            }
            guard !Task.isCancelled, !store.isAppLocked else { return }
            try await store.importLibraryBackupData(data)
        }
    }

    private func startBackupTask(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !store.isAppLocked else { return }
        guard backupTask == nil else { return }
        backupTask = Task {
            defer { backupTask = nil }
            guard !Task.isCancelled, !store.isAppLocked else { return }
            do {
                try await operation()
            } catch {
                guard !Task.isCancelled, !store.isAppLocked else { return }
                ComicHaptics.warning()
                store.showToast(LogRedactor.redact(error.localizedDescription))
            }
        }
    }

    private func exportDiagnosticLogAction() {
        guard !store.isAppLocked, diagnosticLogExportTask == nil else { return }
        diagnosticLogExportTask = Task {
            defer { diagnosticLogExportTask = nil }
            guard !Task.isCancelled, !store.isAppLocked else { return }
            let logText = await store.exportDiagnosticLogText()
            guard !Task.isCancelled, !store.isAppLocked else { return }
            let tempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("ios-comic-client-diagnostics.txt")
            do {
                try logText.write(to: tempURL, atomically: true, encoding: .utf8)
                ComicHaptics.success()
                diagnosticLogShareItem = DiagnosticLogShareItem(url: tempURL)
            } catch {
                ComicHaptics.warning()
                store.showToast(LogRedactor.redact(error.localizedDescription))
            }
        }
    }

    // MARK: - Privacy & Security

    private var appLockTitle: String {
        #if os(macOS)
        l10n.t(
            en: "App Lock (Touch ID or Mac password)",
            zhHans: "触控 ID 或 Mac 密码应用锁",
            zhHant: "Touch ID 或 Mac 密碼應用程式鎖",
            ja: "Touch ID または Mac のパスワードでアプリをロック"
        )
        #else
        l10n.t(
            en: "Face ID / Touch ID App Lock",
            zhHans: "面容 ID / 触控 ID 应用锁",
            zhHant: "Face ID / Touch ID 應用程式鎖",
            ja: "Face ID / Touch ID アプリロック"
        )
        #endif
    }

    private var appLockUnavailableMessage: String {
        #if os(macOS)
        l10n.t(
            en: "Set up Touch ID or a Mac password in System Settings before turning on App Lock.",
            zhHans: "请先在“系统设置”中设置触控 ID 或 Mac 密码，再开启应用锁。",
            zhHant: "請先在「系統設定」中設定 Touch ID 或 Mac 密碼，再開啟應用程式鎖。",
            ja: "アプリロックを有効にする前に、システム設定で Touch ID または Mac のパスワードを設定してください。"
        )
        #else
        l10n.t(
            en: "Enable Face ID, Touch ID, or a device passcode in iOS Settings before turning on App Lock.",
            zhHans: "请先在系统设置中启用面容 ID、触控 ID 或设备密码，再开启应用锁。",
            zhHant: "請先在系統設定中啟用 Face ID、Touch ID 或裝置密碼，再開啟應用程式鎖。",
            ja: "アプリロックを有効にする前に、設定で Face ID・Touch ID またはパスコードを設定してください。"
        )
        #endif
    }

    private var privacyAndSecuritySection: some View {
        Section(
            l10n.t(
                en: "Privacy & Security",
                zhHans: "隐私与安全",
                zhHant: "隱私與安全",
                ja: "プライバシーとセキュリティ"
            )
        ) {
            Toggle(isOn: Binding(
                get: { store.settings.appLockEnabled },
                set: { value in
                    guard !store.isAppLocked else { return }
                    if value && !store.canAuthenticateDeviceOwner() {
                        store.showToast(appLockUnavailableMessage)
                        return
                    }
                    Task {
                        guard !store.isAppLocked else { return }
                        await store.updateSettings { $0.appLockEnabled = value }
                    }
                }
            )) {
                Label(appLockTitle, systemImage: ComicPlatform.isMacOS ? "touchid" : "faceid")
            }

            Toggle(isOn: Binding(
                get: { store.settings.blurAppSwitcherPreview },
                set: { value in
                    Task { await store.updateSettings { $0.blurAppSwitcherPreview = value } }
                }
            )) {
                Label(
                    l10n.t(
                        en: "Blur App Switcher Preview",
                        zhHans: "多任务切换模糊预览",
                        zhHant: "多工切換模糊預覽",
                        ja: "アプリスイッチャー画面をぼかす"
                    ),
                    systemImage: "eye.slash"
                )
            }

            Button(role: .destructive) {
                guard !store.isAppLocked else { return }
                showWipeConfirmation = true
            } label: {
                Label(
                    l10n.t(
                        en: "Wipe All Local Data",
                        zhHans: "清除所有本地数据",
                        zhHant: "清除所有本地資料",
                        ja: "すべてのローカルデータを消去"
                    ),
                    systemImage: "exclamationmark.triangle.fill"
                )
            }
        }
    }

    // MARK: - Content Block Rules Inline Manager

    private var contentBlockRulesSection: some View {
        Section {
            if store.blockRules.isEmpty {
                Text(
                    l10n.t(
                        en: "No active content filter rules. Add a rule below to hide matching titles, uploaders, or tags from catalog feeds.",
                        zhHans: "暂无内容屏蔽规则。在下方添加规则即可在列表中隐藏匹配的标题、上传者或标签。",
                        zhHant: "暫無內容封鎖規則。在下方新增規則即可在清單中隱藏相符的標題、上傳者或標籤。",
                        ja: "有効なブロックルールはありません。下からルールを追加すると、一致するタイトル・投稿者・タグを一覧から非表示にできます。"
                    )
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            } else {
                ForEach(store.blockRules) { rule in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(rule.pattern)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(rule.isEnabled ? .primary : .secondary)
                            Text(localizedBlockRuleKind(rule.kind))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        Toggle(
                            l10n.t(
                                en: "Enable \(rule.pattern)",
                                zhHans: "启用 \(rule.pattern)",
                                zhHant: "啟用 \(rule.pattern)",
                                ja: "\(rule.pattern) を有効化"
                            ),
                            isOn: Binding(
                                get: { rule.isEnabled },
                                set: { _ in
                                    Task { await store.toggleBlockRule(rule) }
                                }
                            )
                        )
                        .labelsHidden()

                        Button(role: .destructive) {
                            Task { await store.deleteBlockRule(id: rule.id) }
                        } label: {
                            Image(systemName: "trash")
                                .font(.subheadline)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(
                            l10n.t(
                                en: "Delete rule \(rule.pattern)",
                                zhHans: "删除规则 \(rule.pattern)",
                                zhHant: "刪除規則 \(rule.pattern)",
                                ja: "ルール \(rule.pattern) を削除"
                            )
                        )
                    }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            Task { await store.deleteBlockRule(id: rule.id) }
                        } label: {
                            Label(
                                l10n.t(en: "Delete", zhHans: "删除", zhHant: "刪除", ja: "削除"),
                                systemImage: "trash"
                            )
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                Picker(
                    l10n.t(en: "Rule Type", zhHans: "规则类型", zhHant: "規則類型", ja: "ルール種別"),
                    selection: $newRuleKind
                ) {
                    ForEach(BlockRuleKind.allCases) { kind in
                        Text(localizedBlockRuleKind(kind)).tag(kind)
                    }
                }
                .pickerStyle(.segmented)

                HStack(spacing: 8) {
                    TextField(placeholder(for: newRuleKind), text: $newRulePattern)
                        .comicDisableAutocapitalization()
                        .autocorrectionDisabled()
                        .textFieldStyle(.roundedBorder)

                    Button(l10n.t(en: "Add", zhHans: "添加", zhHant: "新增", ja: "追加")) {
                        let cleaned = newRulePattern.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !cleaned.isEmpty else { return }
                        newRulePattern = ""
                        ComicHaptics.success()
                        Task { await store.addBlockRule(kind: newRuleKind, pattern: cleaned) }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(newRulePattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(.vertical, 4)
        } header: {
            Text(
                l10n.t(
                    en: "Content Block Rules (\(store.blockRules.count))",
                    zhHans: "内容屏蔽规则 (\(store.blockRules.count))",
                    zhHant: "內容封鎖規則 (\(store.blockRules.count))",
                    ja: "コンテンツブロックルール (\(store.blockRules.count))"
                )
            )
        } footer: {
            Text(
                l10n.t(
                    en: "Matching galleries are excluded locally across Browse, Search, and Feed views.",
                    zhHans: "匹配的画廊将在浏览、搜索和信息流视图中于本地自动隐藏。",
                    zhHant: "相符的畫廊將在瀏覽、搜尋與動態檢視中於本地自動隱藏。",
                    ja: "一致するギャラリーは閲覧・検索・フィード画面からローカルで非表示になります。"
                )
            )
        }
    }

    private func placeholder(for kind: BlockRuleKind) -> String {
        switch kind {
        case .titleContains:
            l10n.t(en: "Keyword in title or subtitle", zhHans: "标题或副标题关键词", zhHant: "標題或副標題關鍵字", ja: "タイトルまたはサブタイトルの語句")
        case .uploaderExact:
            l10n.t(en: "Exact uploader handle", zhHans: "精确的上传者名称", zhHant: "精確的上傳者名稱", ja: "投稿者名（完全一致）")
        case .tagExact:
            l10n.t(en: "namespace:tag or tag name", zhHans: "命名空间:标签 或 标签名", zhHant: "命名空間:標籤 或 標籤名", ja: "namespace:tag またはタグ名")
        }
    }

    // MARK: - About & Accessibility

    private var aboutAndAccessibilitySection: some View {
        Section(
            l10n.t(
                en: "About & Accessibility",
                zhHans: "关于与无障碍",
                zhHant: "關於與輔助使用",
                ja: "このアプリとアクセシビリティ"
            )
        ) {
            LabeledContent(
                l10n.t(en: "Version", zhHans: "版本", zhHant: "版本", ja: "バージョン"),
                value: appVersionLabel
            )

            LabeledContent(
                l10n.t(en: "Reduce Motion", zhHans: "减弱动态效果", zhHant: "減少動態效果", ja: "視差効果を減らす"),
                value: reduceMotion
                    ? l10n.t(en: "Active", zhHans: "已开启", zhHant: "已開啟", ja: "オン")
                    : l10n.t(en: "Off", zhHans: "关闭", zhHant: "關閉", ja: "オフ")
            )
            LabeledContent(
                l10n.t(en: "Reduce Transparency", zhHans: "降低透明度", zhHant: "減少透明度", ja: "透明度を下げる"),
                value: reduceTransparency
                    ? l10n.t(en: "Active", zhHans: "已开启", zhHant: "已開啟", ja: "オン")
                    : l10n.t(en: "Off", zhHans: "关闭", zhHant: "關閉", ja: "オフ")
            )
            LabeledContent(
                l10n.t(en: "Dynamic Type", zhHans: "动态字体", zhHant: "動態字體", ja: "ダイナミックタイプ"),
                value: String(describing: dynamicTypeSize)
            )

            VStack(alignment: .leading, spacing: 6) {
                Text(
                    l10n.t(
                        en: "About EhSwift",
                        zhHans: "关于 EhSwift",
                        zhHant: "關於 EhSwift",
                        ja: "EhSwift について"
                    )
                )
                .font(.subheadline.weight(.semibold))
                Text(
                    l10n.t(
                        en: "EhSwift is an independent, clean-room native client for iOS, iPadOS, and macOS, licensed under GNU GPL-3.0. Optional Chinese tag translations are downloaded on-device at runtime from EhTagTranslation/Database (CC BY-NC-SA 3.0) and are not bundled.",
                        zhHans: "EhSwift 是基于 GNU GPL-3.0 协议开源的独立原生 iOS、iPadOS 和 macOS 客户端。可选中文标签翻译由设备在运行时从 EhTagTranslation/Database（CC BY-NC-SA 3.0）下载，不内置于安装包中。",
                        zhHant: "EhSwift 是基於 GNU GPL-3.0 授權條款開源的獨立原生 iOS、iPadOS 和 macOS 用戶端。可選中文標籤翻譯由裝置於執行時從 EhTagTranslation/Database（CC BY-NC-SA 3.0）下載，不內建於安裝套件中。",
                        ja: "EhSwift は GNU GPL-3.0 ライセンスで公開されている、iOS、iPadOS、macOS 向けの独立したネイティブクライアントです。中国語タグ翻訳は EhTagTranslation/Database（CC BY-NC-SA 3.0）から実行時ダウンロードされ、アプリには同梱されません。"
                    )
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)
        }
    }

    // MARK: - Localization & Formatting Helpers

    private func localizedAppearance(_ appearance: AppAppearance) -> String {
        switch appearance {
        case .system: l10n.t(en: "System", zhHans: "跟随系统", zhHant: "跟隨系統", ja: "システム設定")
        case .light: l10n.t(en: "Light", zhHans: "浅色", zhHant: "淺色", ja: "ライト")
        case .dark: l10n.t(en: "Dark", zhHans: "深色", zhHant: "深色", ja: "ダーク")
        }
    }

    private func localizedDensity(_ density: BrowseDensity) -> String {
        switch density {
        case .detailedList: l10n.t(en: "Detailed List", zhHans: "详细列表", zhHant: "詳細清單", ja: "詳細リスト")
        case .compactGrid: l10n.t(en: "Compact Grid", zhHans: "紧凑网格", zhHant: "精簡網格", ja: "コンパクトグリッド")
        case .waterfall: l10n.t(en: "Waterfall", zhHans: "瀑布流", zhHant: "瀑布流", ja: "ウォーターフォール")
        }
    }

    private func localizedReadingDirection(_ direction: ReadingDirection) -> String {
        switch direction {
        case .rightToLeft: l10n.t(en: "Right to Left", zhHans: "从右向左", zhHant: "由右至左", ja: "右から左")
        case .leftToRight: l10n.t(en: "Left to Right", zhHans: "从左向右", zhHant: "由左至右", ja: "左から右")
        case .verticalWebtoon: l10n.t(en: "Vertical Webtoon", zhHans: "条漫垂直滚动", zhHant: "條漫垂直捲動", ja: "縦スクロール")
        case .dualPageRTL: l10n.t(en: "Dual Page (RTL)", zhHans: "双页（右到左）", zhHant: "雙頁（右至左）", ja: "見開き（右から左）")
        case .dualPageLTR: l10n.t(en: "Dual Page (LTR)", zhHans: "双页（左到右）", zhHant: "雙頁（左至右）", ja: "見開き（左から右）")
        }
    }

    private func localizedBackdrop(_ backdrop: ReaderBackdrop) -> String {
        switch backdrop {
        case .pureBlack: l10n.t(en: "Pure Black (OLED)", zhHans: "纯黑 (OLED)", zhHant: "純黑 (OLED)", ja: "ピュアブラック (OLED)")
        case .charcoal: l10n.t(en: "Charcoal", zhHans: "炭灰", zhHant: "炭灰", ja: "チャコール")
        case .followSystem: l10n.t(en: "Follow System", zhHans: "跟随系统", zhHant: "跟隨系統", ja: "システムに合わせる")
        }
    }

    private func localizedTapZonePreset(_ preset: ReaderTapZonePreset) -> String {
        switch preset {
        case .standard:
            l10n.t(en: "Standard (Left / Menu / Right)", zhHans: "标准（左 / 菜单 / 右）", zhHant: "標準（左 / 選單 / 右）", ja: "標準（左 / メニュー / 右）")
        case .oneHandedRight:
            l10n.t(en: "One-Handed Right", zhHans: "右手单手（右侧与底部下一页）", zhHant: "右手單手（右側與底部下一頁）", ja: "右手片手モード")
        case .oneHandedLeft:
            l10n.t(en: "One-Handed Left", zhHans: "左手单手（左侧与底部下一页）", zhHant: "左手單手（左側與底部下一頁）", ja: "左手片手モード")
        case .vertical:
            l10n.t(en: "Vertical (Top Prev / Bottom Next)", zhHans: "上下点击（上页 / 菜单 / 下页）", zhHant: "上下點擊（上頁 / 選單 / 下頁）", ja: "上下（上:前へ / 下:次へ）")
        }
    }

    private func localizedPageFitMode(_ mode: ReaderPageFitMode) -> String {
        switch mode {
        case .fitScreen:
            l10n.t(en: "Fit Screen", zhHans: "适应屏幕", zhHant: "適應螢幕", ja: "画面に合わせる")
        case .fitWidth:
            l10n.t(en: "Fit Width", zhHans: "适应宽度", zhHant: "適應寬度", ja: "幅に合わせる")
        case .fitHeight:
            l10n.t(en: "Fit Height", zhHans: "适应高度", zhHant: "適應高度", ja: "高さに合わせる")
        }
    }

    private func localizedBlockRuleKind(_ kind: BlockRuleKind) -> String {
        switch kind {
        case .titleContains: l10n.t(en: "Title Contains", zhHans: "标题包含", zhHant: "標題包含", ja: "タイトル一致")
        case .uploaderExact: l10n.t(en: "Uploader", zhHans: "上传者", zhHant: "上傳者", ja: "投稿者")
        case .tagExact: l10n.t(en: "Tag", zhHans: "标签", zhHant: "標籤", ja: "タグ")
        }
    }

    private func formatByteCount(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func formatQuotaMB(_ mb: Int) -> String {
        if mb >= 1024 && mb % 1024 == 0 {
            return "\(mb / 1024) GB"
        }
        return "\(mb) MB"
    }

    private func localizedCacheDuration(_ minutes: Int) -> String {
        switch minutes {
        case 0:
            l10n.t(en: "Off", zhHans: "关闭", zhHant: "關閉", ja: "オフ")
        case 15:
            l10n.t(en: "15 Minutes", zhHans: "15 分钟", zhHant: "15 分鐘", ja: "15分")
        case 60:
            l10n.t(en: "1 Hour", zhHans: "1 小时", zhHant: "1 小時", ja: "1時間")
        case 360:
            l10n.t(en: "6 Hours", zhHans: "6 小时", zhHant: "6 小時", ja: "6時間")
        case 1440:
            l10n.t(en: "24 Hours", zhHans: "24 小时", zhHant: "24 小時", ja: "24時間")
        default:
            "\(minutes) min"
        }
    }
}

// MARK: - App Icon Picker (Supports Light / Dark / Tinted Alternate Icons)

#if os(iOS)
private enum EhAppIconOption: String, CaseIterable, Identifiable {
    case lineTeal
    case lineBlue
    case lineAmber
    case lineMaroon

    var id: String { rawValue }

    var alternateIconName: String? {
        switch self {
        case .lineTeal: nil
        case .lineBlue: "AppIconLineBlue"
        case .lineAmber: "AppIconLineAmber"
        case .lineMaroon: "AppIconLineMaroon"
        }
    }

    var previewAssetName: String {
        switch self {
        case .lineTeal: "IconPreviewLineTeal"
        case .lineBlue: "IconPreviewLineBlue"
        case .lineAmber: "IconPreviewLineAmber"
        case .lineMaroon: "IconPreviewLineMaroon"
        }
    }

    static func matching(alternateIconName: String?) -> EhAppIconOption {
        allCases.first { $0.alternateIconName == alternateIconName } ?? .lineTeal
    }

    func title(l10n: L10n) -> String {
        switch self {
        case .lineTeal:
            l10n.t(en: "Winking Panda", zhHans: "抱书眨眼熊猫", zhHant: "抱書眨眼熊貓", ja: "ウィンクパンダ")
        case .lineBlue:
            l10n.t(en: "Starlight Blue", zhHans: "蓝调书页熊猫", zhHant: "藍調書頁熊貓", ja: "スターライトブルー")
        case .lineAmber:
            l10n.t(en: "Warm Amber", zhHans: "眯眼暖橙熊猫", zhHant: "瞇眼暖橙熊貓", ja: "ウォームアンバー")
        case .lineMaroon:
            l10n.t(en: "Classic Duo", zhHans: "表/里漫画熊猫", zhHant: "表/裡漫畫熊貓", ja: "クラシックデュオ")
        }
    }

    func subtitle(l10n: L10n) -> String {
        switch self {
        case .lineTeal:
            l10n.t(
                en: "Playful line-art panda hugging a manga book (Default)",
                zhHans: "青绿简笔画 · 倾斜漫画书与探头眨眼熊猫（默认）",
                zhHant: "青綠簡筆畫 · 傾斜漫畫書與探頭眨眼熊貓（預設）",
                ja: "ティール線画・本を抱えるウィンクパンダ（デフォルト）"
            )
        case .lineBlue:
            l10n.t(
                en: "Minimal monoline panda with royal blue page accent",
                zhHans: "极简蓝调折角与四角星书页",
                zhHant: "極簡藍調折角與四角星書頁",
                ja: "ロイヤルブルーの折り返しと星モチーフ"
            )
        case .lineAmber:
            l10n.t(
                en: "Smiling doodle panda with warm persimmon accent",
                zhHans: "微歪头眯眼笑熊猫 · 暖橙折角与书签",
                zhHant: "微歪頭瞇眼笑熊貓 · 暖橙折角與書籤",
                ja: "にっこりパンダと温かなオレンジアクセント"
            )
        case .lineMaroon:
            l10n.t(
                en: "Maroon manga panels in Light, violet in Dark",
                zhHans: "浅色表站酒红 · 深色里站紫罗兰漫画分镜",
                zhHant: "淺色表站酒紅 · 深色裡站紫羅蘭漫畫分鏡",
                ja: "ライトはワインレッド・ダークはバイオレット"
            )
        }
    }
}

private struct AppIconPickerView: View {
    let l10n: L10n
    @Binding var selectedIconName: String?
    let onError: (String) -> Void

    @State private var isUpdating = false

    var body: some View {
        List {
            Section {
                ForEach(EhAppIconOption.allCases) { option in
                    let isSelected = option.alternateIconName == selectedIconName
                    Button {
                        apply(option)
                    } label: {
                        HStack(spacing: 14) {
                            Image(option.previewAssetName)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 56, height: 56)
                                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                                        .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.5)
                                )
                                .shadow(color: .black.opacity(0.12), radius: 4, y: 2)

                            VStack(alignment: .leading, spacing: 3) {
                                Text(option.title(l10n: l10n))
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text(option.subtitle(l10n: l10n))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }

                            Spacer(minLength: 8)

                            if isSelected {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.title3)
                                    .foregroundStyle(.tint)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .disabled(isUpdating)
                }
            } footer: {
                Text(
                    l10n.t(
                        en: "All icons automatically adapt to iOS Light, Dark, and Tinted Home Screen appearances.",
                        zhHans: "所有图标均已原生适配 iOS 浅色、深色与单色着色主屏幕模式。",
                        zhHant: "所有圖示均已原生適配 iOS 淺色、深色與單色著色主畫面模式。",
                        ja: "すべてのアイコンは iOS のライト・ダーク・ティント表示に自動対応します。"
                    )
                )
            }
        }
        .navigationTitle(l10n.t(en: "App Icon", zhHans: "应用图标", zhHant: "應用程式圖示", ja: "アプリアイコン"))
        .comicInlineNavigationTitle()
        .onAppear {
            selectedIconName = UIApplication.shared.alternateIconName
        }
    }

    private func apply(_ option: EhAppIconOption) {
        guard UIApplication.shared.supportsAlternateIcons else { return }
        guard option.alternateIconName != selectedIconName else { return }
        isUpdating = true
        ComicHaptics.selection()
        Task { @MainActor in
            defer { isUpdating = false }
            do {
                try await UIApplication.shared.setAlternateIconName(option.alternateIconName)
                selectedIconName = UIApplication.shared.alternateIconName
                ComicHaptics.success()
            } catch {
                onError(LogRedactor.redact(error.localizedDescription))
            }
        }
    }
}
#endif
