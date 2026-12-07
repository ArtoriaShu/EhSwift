import ComicCore
import SwiftUI
#if os(iOS)
import UIKit
#endif

// MARK: - Adaptive Root View (iPhone TabView + iPad 3-Column + macOS Native Desktop Shell)

public struct AdaptiveRootView: View {
    @Bindable var store: AppStore
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var heroNamespace

    @State private var splitVisibility: NavigationSplitViewVisibility = .all
    @State private var showSidebarSignInSheet: Bool = false

    public init(store: AppStore) {
        self.store = store
    }

    public var body: some View {
        ZStack {
            Group {
                #if os(iOS)
                if horizontalSizeClass == .regular {
                    regularSplitShell
                } else {
                    compactTabShell
                }
                #elseif os(macOS)
                macDesktopShell
                    .frame(minWidth: 960, minHeight: 620)
                #endif
            }
            #if os(iOS)
            .blur(radius: shouldShowPrivacyBlur ? 24 : 0)
            .allowsHitTesting(!store.isAppLocked && !shouldShowPrivacyBlur)
            .accessibilityHidden(store.isAppLocked || shouldShowPrivacyBlur)
            #endif

            #if os(iOS)
            if shouldShowPrivacyBlur && !store.isAppLocked {
                privacyBackdropOverlay
            }

            if store.isAppLocked {
                appLockOverlay
            }

            let visibleToast = store.isAppLocked
                ? store.lockScreenToastMessage
                : (shouldShowPrivacyBlur ? nil : store.toastMessage)
            if let toast = visibleToast {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.footnote.weight(.medium))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .comicGlassChrome(in: Capsule())
                        .padding(.bottom, 28)
                        .transition(ComicMotion.chromeTransition(edge: .bottom, reduceMotion: reduceMotion))
                        .accessibilityAddTraits(.isStaticText)
                }
                .allowsHitTesting(false)
            }
            #endif
        }
        #if os(iOS)
        .background(
            PrivacyShieldWindowPresenter(
                store: store,
                isLocked: store.isAppLocked,
                isPrivacyBlurActive: shouldShowPrivacyBlur
            )
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        )
        .animation(ComicMotion.feedback(reduceMotion: reduceMotion), value: store.toastMessage)
        .fullScreenCover(item: $store.activeReaderRequest) { request in
            ReaderContainerView(store: store, request: request)
                .environment(\.locale, store.l10n.locale)
                .environment(\.appL10n, store.l10n)
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .background && store.settings.appLockEnabled {
                store.lockAppNow()
            }
        }
        #endif
        .onChange(of: store.isAppLocked) { _, locked in
            if locked {
                showSidebarSignInSheet = false
            }
        }
        .sheet(isPresented: $showSidebarSignInSheet) {
            AccountWebSignInSheet(initialTargetHost: store.activeLiveHost, l10n: store.l10n) { memberID, passHash, igneous, chosenHost in
                guard showSidebarSignInSheet, !store.isAppLocked else { return }
                showSidebarSignInSheet = false
                Task {
                    _ = await store.saveLiveEHSession(
                        memberID: memberID,
                        passHash: passHash,
                        igneous: igneous,
                        username: "Member \(memberID)",
                        host: chosenHost
                    )
                }
            }
        }
        .alert(
            store.l10n.t(en: "Download on Cellular Network?", zhHans: "使用蜂窝网络下载？", zhHant: "使用行動網路下載？", ja: "モバイル通信でダウンロードしますか？"),
            isPresented: Binding(
                get: { !store.isAppLocked && store.pendingCellularActionTitle != nil },
                set: { presented in
                    if !presented { store.cancelPendingCellularDownload() }
                }
            )
        ) {
            Button(store.l10n.cancel, role: .cancel) {
                store.cancelPendingCellularDownload()
            }
            Button(store.l10n.t(en: "Continue Download", zhHans: "继续下载", zhHant: "繼續下載", ja: "ダウンロードを続行")) {
                Task { await store.confirmPendingCellularDownload() }
            }
        } message: {
            Text(
                store.l10n.t(
                    en: "You are currently on cellular data. Continue downloading \"\(store.pendingCellularActionTitle ?? "")\"?",
                    zhHans: "当前正在使用蜂窝移动数据，确定要下载「\(store.pendingCellularActionTitle ?? "")」吗？",
                    zhHant: "目前正在使用行動數據，確定要下載「\(store.pendingCellularActionTitle ?? "")」嗎？",
                    ja: "現在モバイル通信を使用しています。「\(store.pendingCellularActionTitle ?? "")」のダウンロードを続行しますか？"
                )
            )
        }
    }

    #if os(iOS)
    private var shouldShowPrivacyBlur: Bool {
        store.settings.blurAppSwitcherPreview && scenePhase != .active
    }
    #endif

    // MARK: - Prominent Sidebar Account Card

    private var sidebarAccountCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch store.sessionStatus {
            case .authorized(let user, let host, _):
                Button {
                    store.selectedDestination = .account
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.title3)
                            .foregroundStyle(.green)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(user)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            Text(host == "exhentai.org" ? "ExHentai" : "E-Hentai")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(10)
                    .background(Color.comicSecondarySystemBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.comicSeparator.opacity(0.6), lineWidth: 0.5)
                    )
                }
                .buttonStyle(.plain)

            case .expired(let user, _):
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(user)
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                            Text(store.l10n.t(en: "Session expired", zhHans: "登录已过期", zhHant: "登入已過期", ja: "セッション期限切れ"))
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        }
                        Spacer(minLength: 0)
                    }
                    Button {
                        showSidebarSignInSheet = true
                    } label: {
                        Label(
                            store.l10n.t(en: "Sign In Again", zhHans: "重新登录", zhHant: "重新登入", ja: "再サインイン"),
                            systemImage: "person.badge.key.fill"
                        )
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                .padding(10)
                .background(Color.comicSecondarySystemBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.orange.opacity(0.45), lineWidth: 0.75)
                )

            case .signedOut, .mockActive:
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "person.crop.circle.badge.plus")
                            .font(.title3)
                            .foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(store.l10n.t(en: "E-Hentai Account", zhHans: "E-Hentai 账号", zhHant: "E-Hentai 帳號", ja: "E-Hentai アカウント"))
                                .font(.caption.weight(.semibold))
                            Text(store.l10n.t(en: "Sign in for ExHentai & sync", zhHans: "登录以解锁 ExHentai 与云同步", zhHant: "登入以解鎖 ExHentai 與雲同步", ja: "ExHentai や同期を利用"))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 0)
                    }
                    Button {
                        showSidebarSignInSheet = true
                    } label: {
                        Label(
                            store.l10n.t(en: "Sign In", zhHans: "登录账号", zhHant: "登入帳號", ja: "サインイン"),
                            systemImage: "person.crop.circle.fill"
                        )
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                .padding(10)
                .background(Color.comicSecondarySystemBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.accentColor.opacity(0.25), lineWidth: 0.75)
                )
            }
        }
    }

    // MARK: - macOS Native Desktop Shell (Full-Width Catalog + On-Demand Detail Inspector)

    #if os(macOS)
    private enum MacSidebarItem: Hashable {
        case feed(FeedSource)
        case destination(RootDestination)
    }

    private var macSidebarSelection: Binding<MacSidebarItem?> {
        Binding(
            get: {
                if store.selectedDestination == .browse {
                    return .feed(store.feedSource)
                }
                return .destination(store.selectedDestination)
            },
            set: { newValue in
                guard let newValue else { return }
                switch newValue {
                case .feed(let source):
                    ComicHaptics.selection()
                    let needsReload = store.feedSource != source || store.selectedDestination != .browse
                    store.selectedGallery = nil
                    store.feedSource = source
                    store.selectedDestination = .browse
                    if needsReload {
                        Task { await store.loadBrowse(reset: true) }
                    }
                case .destination(let dest):
                    if store.selectedDestination != dest {
                        store.selectedGallery = nil
                        store.selectedDestination = dest
                    }
                }
            }
        )
    }

    private var macDesktopShell: some View {
        NavigationSplitView(columnVisibility: $splitVisibility) {
            List(selection: macSidebarSelection) {
                Section(store.l10n.t(en: "Feeds", zhHans: "榜单与目录", zhHant: "榜單與目錄", ja: "フィード")) {
                    ForEach(store.settings.visibleFeedOrder) { source in
                        Label(store.l10n.feedTitle(source), systemImage: source.systemImage)
                            .tag(MacSidebarItem.feed(source))
                    }
                }

                Section(store.l10n.t(en: "Library", zhHans: "我的内容", zhHant: "我的內容", ja: "ライブラリ")) {
                    ForEach(RootDestination.allCases.filter { $0 != .browse }) { dest in
                        Label(store.l10n.tabTitle(dest), systemImage: dest.systemImage)
                            .tag(MacSidebarItem.destination(dest))
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                sidebarAccountCard
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(.bar)
            }
            .navigationTitle("EhSwift")
            .navigationSplitViewColumnWidth(min: 205, ideal: 225, max: 270)
        } detail: {
            Group {
                switch store.selectedDestination {
                case .account:
                    NavigationStack {
                        AccountView(store: store)
                    }
                case .settings:
                    NavigationStack {
                        SettingsView(store: store)
                    }
                case .browse, .favorites, .history, .downloads:
                    NavigationStack {
                        switch store.selectedDestination {
                        case .browse:
                            BrowseView(store: store, heroNamespace: heroNamespace, isSplitMode: true)
                        case .favorites:
                            FavoritesView(store: store, heroNamespace: heroNamespace, isSplitMode: true)
                        case .history:
                            HistoryView(store: store, heroNamespace: heroNamespace, isSplitMode: true)
                        case .downloads:
                            DownloadsView(store: store, isSplitMode: true)
                        case .account, .settings:
                            EmptyView()
                        }
                    }
                    .inspector(
                        isPresented: Binding(
                            get: { store.selectedGallery != nil },
                            set: { presented in
                                if !presented {
                                    store.selectedGallery = nil
                                }
                            }
                        )
                    ) {
                        if let gallery = store.selectedGallery {
                            NavigationStack {
                                DetailView(store: store, gallery: gallery, heroNamespace: heroNamespace)
                                    .id(gallery.id)
                                    .toolbar {
                                        ToolbarItem(placement: .cancellationAction) {
                                            Button {
                                                store.selectedGallery = nil
                                            } label: {
                                                Label(
                                                    store.l10n.t(en: "Close Detail", zhHans: "关闭详情", zhHant: "關閉詳情", ja: "詳細を閉じる"),
                                                    systemImage: "xmark"
                                                )
                                            }
                                            .keyboardShortcut(.escape, modifiers: [])
                                            .help(store.l10n.t(en: "Close Detail", zhHans: "关闭详情", zhHant: "關閉詳情", ja: "詳細を閉じる"))
                                        }
                                    }
                            }
                            .inspectorColumnWidth(min: 360, ideal: 440, max: 580)
                        }
                    }
                }
            }
        }
        .navigationSplitViewStyle(.balanced)
    }
    #endif

    // MARK: - iPhone Compact Shell (TabView + Interactive Zoom Stack)

    #if os(iOS)
    private var compactTabShell: some View {
        TabView(selection: $store.selectedDestination) {
            Tab(store.l10n.tabTitle(.browse), systemImage: RootDestination.browse.systemImage, value: .browse) {
                NavigationStack(path: $store.browseNavigationPath) {
                    BrowseView(store: store, heroNamespace: heroNamespace, isSplitMode: false)
                        .navigationDestination(for: GallerySummary.self) { gallery in
                            let useZoom = !reduceMotion && store.visibleBrowseGalleryIDs.contains(gallery.id)
                            DetailView(store: store, gallery: gallery, heroNamespace: heroNamespace)
                                .comicHideTabBar()
                                .comicAdaptiveZoomTransition(sourceID: gallery.id, in: heroNamespace, isEnabled: useZoom)
                        }
                }
            }

            Tab(store.l10n.tabTitle(.favorites), systemImage: RootDestination.favorites.systemImage, value: .favorites) {
                NavigationStack {
                    FavoritesView(store: store, heroNamespace: heroNamespace, isSplitMode: false)
                        .navigationDestination(for: GallerySummary.self) { gallery in
                            DetailView(store: store, gallery: gallery, heroNamespace: heroNamespace)
                                .comicHideTabBar()
                        }
                }
            }

            Tab(store.l10n.tabTitle(.history), systemImage: RootDestination.history.systemImage, value: .history) {
                NavigationStack {
                    HistoryView(store: store, heroNamespace: heroNamespace, isSplitMode: false)
                        .navigationDestination(for: GallerySummary.self) { gallery in
                            DetailView(store: store, gallery: gallery, heroNamespace: heroNamespace)
                                .comicHideTabBar()
                        }
                }
            }

            Tab(store.l10n.tabTitle(.downloads), systemImage: RootDestination.downloads.systemImage, value: .downloads) {
                NavigationStack {
                    DownloadsView(store: store, isSplitMode: false)
                        .navigationDestination(for: GallerySummary.self) { gallery in
                            DetailView(store: store, gallery: gallery, heroNamespace: heroNamespace)
                                .comicHideTabBar()
                        }
                }
            }

            Tab(store.l10n.tabTitle(.settings), systemImage: RootDestination.settings.systemImage, value: .settings) {
                NavigationStack {
                    SettingsView(store: store)
                }
            }
        }
        .comicTabBarMinimizeOnScroll()
    }

    // MARK: - iPad Regular Shell (3-Column Balanced NavigationSplitView)

    private var regularSplitShell: some View {
        NavigationSplitView(columnVisibility: $splitVisibility) {
            List(selection: Binding<RootDestination?>(
                get: { store.selectedDestination },
                set: { if let v = $0 { store.selectedDestination = v } }
            )) {
                Section(store.l10n.t(en: "Library", zhHans: "功能导航", zhHant: "功能導覽", ja: "ライブラリ")) {
                    ForEach(RootDestination.allCases) { dest in
                        Label(store.l10n.tabTitle(dest), systemImage: dest.systemImage)
                            .tag(dest)
                    }
                }

                Section(store.l10n.t(en: "Feeds", zhHans: "榜单与目录", zhHant: "榜單與目錄", ja: "フィード")) {
                    ForEach(store.settings.visibleFeedOrder) { source in
                        Button {
                            ComicHaptics.selection()
                            store.feedSource = source
                            store.selectedDestination = .browse
                            Task { await store.loadBrowse(reset: true) }
                        } label: {
                            HStack {
                                Label(store.l10n.feedTitle(source), systemImage: source.systemImage)
                                Spacer()
                                if store.selectedDestination == .browse && store.feedSource == source {
                                    Image(systemName: "checkmark")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.tint)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }

                Section(store.l10n.t(en: "Account", zhHans: "账号", zhHant: "帳號", ja: "アカウント")) {
                    sidebarAccountCard
                        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                        .listRowBackground(Color.clear)
                }
            }
            .navigationTitle("EhSwift")
        } content: {
            switch store.selectedDestination {
            case .browse:
                BrowseView(store: store, heroNamespace: heroNamespace, isSplitMode: true)
            case .favorites:
                FavoritesView(store: store, heroNamespace: heroNamespace, isSplitMode: true)
            case .history:
                HistoryView(store: store, heroNamespace: heroNamespace, isSplitMode: true)
            case .downloads:
                DownloadsView(store: store, isSplitMode: true)
            case .account:
                AccountView(store: store)
            case .settings:
                SettingsView(store: store)
            }
        } detail: {
            if let gallery = store.selectedGallery {
                DetailView(store: store, gallery: gallery, heroNamespace: heroNamespace)
                    .id(gallery.id)
            } else {
                ContentUnavailableView(
                    store.l10n.t(en: "Select a Gallery", zhHans: "选择一个画廊", zhHant: "選擇一個畫廊", ja: "ギャラリーを選択"),
                    systemImage: "book.closed",
                    description: Text(
                        store.l10n.t(
                            en: "Choose any gallery from the catalog to inspect metadata, tags, previews, and resume reading.",
                            zhHans: "从列表中选择任意画廊以查看元数据、标签、预览图并开始阅读。",
                            zhHant: "從清單中選擇任意畫廊以檢視中繼資料、標籤、預覽圖並開始閱讀。",
                            ja: "カタログからギャラリーを選択して詳細・タグ・プレビューを確認できます。"
                        )
                    )
                )
            }
        }
        .navigationSplitViewStyle(.balanced)
    }

    // MARK: - Privacy & Biometric Overlays

    private var privacyBackdropOverlay: some View {
        PrivacyBackdropOverlayView(store: store)
    }

    private var appLockOverlay: some View {
        PrivacyAppLockOverlayView(store: store)
    }
    #endif
}

public struct PrivacyBackdropOverlayView: View {
    @Bindable var store: AppStore

    public init(store: AppStore) {
        self.store = store
    }

    public var body: some View {
        ZStack {
            Color.comicSystemBackground.ignoresSafeArea()
            VStack(spacing: 12) {
                Image(systemName: "eye.slash.fill")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(store.l10n.t(en: "Private Session Protected", zhHans: "隐私保护中", zhHant: "隱私保護中", ja: "プライバシー保護中"))
                    .font(.headline)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(store.l10n.t(en: "Privacy screen active", zhHans: "隐私保护屏幕已启用", zhHant: "隱私保護畫面已啟用", ja: "プライバシー保護中"))
    }
}

#if os(iOS)
/// Hosts an opaque scene-level `UIWindow` above every presented sheet, popover, and `fullScreenCover`
/// whenever App Lock or App Switcher Privacy Blur is active, isolating both visuals and VoiceOver.
private struct PrivacyShieldWindowPresenter: UIViewRepresentable {
    @Bindable var store: AppStore
    let isLocked: Bool
    let isPrivacyBlurActive: Bool

    final class Coordinator {
        var shieldWindow: UIWindow?
        var hostingController: UIHostingController<AnyView>?

        @MainActor
        func update(in windowScene: UIWindowScene?, store: AppStore, isLocked: Bool, isPrivacyBlurActive: Bool) {
            let shouldShow = isLocked || isPrivacyBlurActive
            guard shouldShow, let windowScene else {
                shieldWindow?.isHidden = true
                shieldWindow?.rootViewController = nil
                shieldWindow = nil
                hostingController = nil
                return
            }

            let contentView: AnyView = if isLocked {
                AnyView(
                    PrivacyAppLockOverlayView(store: store)
                        .environment(\.locale, store.l10n.locale)
                        .environment(\.appL10n, store.l10n)
                )
            } else {
                AnyView(
                    PrivacyBackdropOverlayView(store: store)
                        .environment(\.locale, store.l10n.locale)
                        .environment(\.appL10n, store.l10n)
                )
            }

            if let existingHost = hostingController, let existingWindow = shieldWindow, existingWindow.windowScene === windowScene {
                existingHost.rootView = contentView
                existingWindow.isHidden = false
                existingWindow.makeKeyAndVisible()
            } else {
                let host = UIHostingController(rootView: contentView)
                host.view.backgroundColor = .systemBackground
                host.view.accessibilityViewIsModal = true

                let window = UIWindow(windowScene: windowScene)
                window.windowLevel = .alert + 100
                window.backgroundColor = .systemBackground
                window.rootViewController = host
                window.accessibilityViewIsModal = true
                window.isHidden = false
                window.makeKeyAndVisible()

                self.hostingController = host
                self.shieldWindow = window
            }
        }

        @MainActor
        func tearDown() {
            shieldWindow?.isHidden = true
            shieldWindow?.rootViewController = nil
            shieldWindow = nil
            hostingController = nil
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: .zero)
        view.isHidden = true
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        let scene = uiView.window?.windowScene
            ?? UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .first
        context.coordinator.update(in: scene, store: store, isLocked: isLocked, isPrivacyBlurActive: isPrivacyBlurActive)
    }

    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
        coordinator.tearDown()
    }
}
#endif

public struct PrivacyAppLockOverlayView: View {
    @Bindable var store: AppStore

    public init(store: AppStore) {
        self.store = store
    }

    public var body: some View {
        ZStack {
            Color.comicSystemBackground.ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: "lock.shield")
                    .font(.largeTitle)
                    .imageScale(.large)
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                Text(store.l10n.t(en: "Session Locked", zhHans: "应用已锁定", zhHant: "應用程式已鎖定", ja: "ロック中"))
                    .font(.title2.weight(.semibold))
                Text(
                    ComicPlatform.isMacOS
                        ? store.l10n.t(
                            en: "Authenticate with Touch ID or your Mac password to continue.",
                            zhHans: "请使用触控 ID 或 Mac 登录密码解锁后继续。",
                            zhHant: "請使用 Touch ID 或 Mac 登入密碼解鎖後繼續。",
                            ja: "続けるには Touch ID または Mac のパスワードで認証してください。"
                        )
                        : store.l10n.t(
                            en: "Authenticate with Face ID, Touch ID, or device passcode to continue.",
                            zhHans: "请使用面容 ID、触控 ID 或设备密码解锁后继续。",
                            zhHant: "請使用 Face ID、Touch ID 或裝置密碼解鎖後繼續。",
                            ja: "続けるには Face ID・Touch ID またはパスコードで認証してください。"
                        )
                )
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
                Button {
                    Task { await store.unlockWithBiometrics() }
                } label: {
                    Label(
                        store.l10n.t(en: "Unlock", zhHans: "解锁", zhHant: "解鎖", ja: "ロック解除"),
                        systemImage: ComicPlatform.isMacOS ? "touchid" : "faceid"
                    )
                    .padding(.horizontal, 12)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
        }
    }
}
