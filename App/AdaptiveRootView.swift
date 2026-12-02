import ComicCore
import SwiftUI

// MARK: - Adaptive Root View (iPhone TabView + iPad 3-Column NavigationSplitView + Privacy Gate)

public struct AdaptiveRootView: View {
    @Bindable var store: AppStore
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var heroNamespace

    @State private var splitVisibility: NavigationSplitViewVisibility = .all

    public init(store: AppStore) {
        self.store = store
    }

    public var body: some View {
        ZStack {
            Group {
                if horizontalSizeClass == .regular {
                    regularSplitShell
                } else {
                    compactTabShell
                }
            }
            .blur(radius: shouldShowPrivacyBlur ? 24 : 0)
            .allowsHitTesting(!store.isAppLocked && !shouldShowPrivacyBlur)

            if shouldShowPrivacyBlur && !store.isAppLocked {
                privacyBackdropOverlay
            }

            if store.isAppLocked {
                appLockOverlay
            }

            if let toast = store.toastMessage {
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
        }
        .animation(ComicMotion.feedback(reduceMotion: reduceMotion), value: store.toastMessage)
        .fullScreenCover(item: $store.activeReaderRequest) { request in
            ReaderContainerView(store: store, request: request)
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .background && store.settings.appLockEnabled {
                store.isAppLocked = true
            }
        }
    }

    private var shouldShowPrivacyBlur: Bool {
        store.settings.blurAppSwitcherPreview && scenePhase != .active
    }

    // MARK: - iPhone Compact Shell (TabView + Interactive Zoom Stack)

    private var compactTabShell: some View {
        TabView(selection: $store.selectedDestination) {
            Tab(store.l10n.tabTitle(.browse), systemImage: RootDestination.browse.systemImage, value: .browse) {
                NavigationStack(path: $store.browseNavigationPath) {
                    BrowseView(store: store, heroNamespace: heroNamespace, isSplitMode: false)
                        .navigationDestination(for: GallerySummary.self) { gallery in
                            let useZoom = !reduceMotion && store.visibleBrowseGalleryIDs.contains(gallery.id)
                            DetailView(store: store, gallery: gallery, heroNamespace: heroNamespace)
                                .toolbar(.hidden, for: .tabBar)
                                .comicAdaptiveZoomTransition(sourceID: gallery.id, in: heroNamespace, isEnabled: useZoom)
                        }
                }
            }

            Tab(store.l10n.tabTitle(.favorites), systemImage: RootDestination.favorites.systemImage, value: .favorites) {
                NavigationStack {
                    FavoritesView(store: store, heroNamespace: heroNamespace, isSplitMode: false)
                        .navigationDestination(for: GallerySummary.self) { gallery in
                            DetailView(store: store, gallery: gallery, heroNamespace: heroNamespace)
                                .toolbar(.hidden, for: .tabBar)
                        }
                }
            }

            Tab(store.l10n.tabTitle(.history), systemImage: RootDestination.history.systemImage, value: .history) {
                NavigationStack {
                    HistoryView(store: store, heroNamespace: heroNamespace, isSplitMode: false)
                        .navigationDestination(for: GallerySummary.self) { gallery in
                            DetailView(store: store, gallery: gallery, heroNamespace: heroNamespace)
                                .toolbar(.hidden, for: .tabBar)
                        }
                }
            }

            Tab(store.l10n.tabTitle(.downloads), systemImage: RootDestination.downloads.systemImage, value: .downloads) {
                NavigationStack {
                    DownloadsView(store: store, isSplitMode: false)
                        .navigationDestination(for: GallerySummary.self) { gallery in
                            DetailView(store: store, gallery: gallery, heroNamespace: heroNamespace)
                                .toolbar(.hidden, for: .tabBar)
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

                Section("Status") {
                    LabeledContent("Mode", value: store.settings.serviceMode == .mockSanitized ? "Mock" : "Authorized")
                        .font(.caption)
                }
            }
            .navigationTitle("Comic Client")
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
            case .settings:
                SettingsView(store: store)
            }
        } detail: {
            if let gallery = store.selectedGallery {
                DetailView(store: store, gallery: gallery, heroNamespace: heroNamespace)
                    .id(gallery.id)
            } else {
                ContentUnavailableView(
                    "Select a Gallery",
                    systemImage: "book.closed",
                    description: Text("Choose any gallery from the catalog to inspect metadata, tags, previews, and resume reading.")
                )
            }
        }
        .navigationSplitViewStyle(.balanced)
    }

    // MARK: - Privacy & Biometric Overlays

    private var privacyBackdropOverlay: some View {
        ZStack {
            Color(uiColor: .systemBackground).opacity(0.85).ignoresSafeArea()
            VStack(spacing: 12) {
                Image(systemName: "eye.slash.fill")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                Text("Private Session Protected")
                    .font(.headline)
            }
        }
        .accessibilityLabel("Privacy screen active")
    }

    private var appLockOverlay: some View {
        PrivacyAppLockOverlayView(store: store)
    }
}

public struct PrivacyAppLockOverlayView: View {
    @Bindable var store: AppStore

    public init(store: AppStore) {
        self.store = store
    }

    public var body: some View {
        ZStack {
            Color(uiColor: .systemBackground).ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: "lock.shield")
                    .font(.largeTitle)
                    .imageScale(.large)
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                Text("Session Locked")
                    .font(.title2.weight(.semibold))
                Text("Authenticate with Face ID, Touch ID, or device passcode to continue.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
                Button {
                    Task { await store.unlockWithBiometrics() }
                } label: {
                    Label("Unlock", systemImage: "faceid")
                        .padding(.horizontal, 12)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
        }
    }
}
