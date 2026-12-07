import ComicCore
import SwiftUI
#if os(macOS)
import AppKit
#endif

@main
public struct ComicClientApp: App {
    @State private var store = AppStore()
    #if os(macOS)
    @State private var lifecycleMonitor = MacAppLifecycleMonitor()
    #endif

    public init() {}

    public var body: some Scene {
        #if os(macOS)
        WindowGroup {
            MacAppSecurityGateView(store: store, lifecycleMonitor: lifecycleMonitor, unmountContentWhenLocked: false) {
                AdaptiveRootView(store: store)
            }
            .preferredColorScheme(preferredColorScheme)
            .environment(\.locale, store.l10n.locale)
            .environment(\.appL10n, store.l10n)
        }
        .defaultSize(width: 1280, height: 820)
        .commands {
            EhSwiftMacCommands(store: store)
        }

        WindowGroup(id: "reader", for: ReaderWindowDescriptor.self) { $descriptor in
            MacAppSecurityGateView(store: store, lifecycleMonitor: lifecycleMonitor, unmountContentWhenLocked: false) {
                if let descriptor {
                    let initialPage = store.readingProgress[descriptor.gallery.id]?.currentPageIndex ?? 0
                    ReaderContainerView(
                        store: store,
                        request: ReaderSessionRequest(gallery: descriptor.gallery, startPageIndex: initialPage)
                    )
                } else {
                    ContentUnavailableView(
                        store.l10n.t(en: "No Gallery Selected", zhHans: "未选择画廊", zhHant: "未選擇畫廊", ja: "ギャラリー未選択"),
                        systemImage: "book.closed"
                    )
                    .frame(minWidth: 640, minHeight: 480)
                }
            }
            .preferredColorScheme(preferredColorScheme)
            .environment(\.locale, store.l10n.locale)
            .environment(\.appL10n, store.l10n)
        }
        .defaultSize(width: 1120, height: 860)
        .commandsRemoved()

        Settings {
            MacAppSecurityGateView(store: store, lifecycleMonitor: lifecycleMonitor, unmountContentWhenLocked: true) {
                TabView {
                    AccountView(store: store)
                        .tabItem {
                            Label(store.l10n.tabTitle(.account), systemImage: RootDestination.account.systemImage)
                        }

                    SettingsView(store: store, showsAccountLink: false)
                        .tabItem {
                            Label(store.l10n.tabTitle(.settings), systemImage: RootDestination.settings.systemImage)
                        }
                }
            }
            .frame(minWidth: 660, idealWidth: 740, minHeight: 560, idealHeight: 680)
            .preferredColorScheme(preferredColorScheme)
            .environment(\.locale, store.l10n.locale)
            .environment(\.appL10n, store.l10n)
        }
        #else
        WindowGroup {
            Group {
                if store.isBootstrapping {
                    ZStack {
                        Color.comicSystemBackground.ignoresSafeArea()
                        VStack(spacing: 14) {
                            Image(systemName: "books.vertical")
                                .font(.largeTitle)
                                .foregroundStyle(.secondary)
                            ProgressView()
                        }
                    }
                } else {
                    AdaptiveRootView(store: store)
                }
            }
            .preferredColorScheme(preferredColorScheme)
            .environment(\.locale, store.l10n.locale)
            .environment(\.appL10n, store.l10n)
            .task {
                await store.bootstrap()
            }
        }
        #endif
    }

    private var preferredColorScheme: ColorScheme? {
        switch store.settings.appearance {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

#if os(macOS)
@MainActor
private final class MacAppLifecycleMonitor {
    private var observers: [NSObjectProtocol] = []
    private weak var attachedStore: AppStore?

    func attach(to store: AppStore) {
        if attachedStore === store, !observers.isEmpty {
            return
        }
        detach()
        attachedStore = store

        let appCenter = NotificationCenter.default
        let workspaceCenter = NSWorkspace.shared.notificationCenter

        observers.append(
            appCenter.addObserver(
                forName: NSApplication.didResignActiveNotification,
                object: nil,
                queue: .main
            ) { [weak store] _ in
                Task { @MainActor in
                    guard let store else { return }
                    store.isApplicationInactiveForPrivacy = true
                    if !store.isBootstrapping && store.settings.appLockEnabled {
                        store.lockAppNow()
                    }
                }
            }
        )

        observers.append(
            appCenter.addObserver(
                forName: NSApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak store] _ in
                Task { @MainActor in
                    store?.isApplicationInactiveForPrivacy = false
                }
            }
        )

        for workspaceEvent in [
            NSWorkspace.screensDidSleepNotification,
            NSWorkspace.sessionDidResignActiveNotification
        ] {
            observers.append(
                workspaceCenter.addObserver(
                    forName: workspaceEvent,
                    object: nil,
                    queue: .main
                ) { [weak store] _ in
                    Task { @MainActor in
                        guard let store else { return }
                        store.isApplicationInactiveForPrivacy = true
                        if !store.isBootstrapping && store.settings.appLockEnabled {
                            store.lockAppNow()
                        }
                    }
                }
            )
        }
    }

    func detach() {
        let appCenter = NotificationCenter.default
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        for token in observers {
            appCenter.removeObserver(token)
            workspaceCenter.removeObserver(token)
        }
        observers.removeAll()
    }
}

private struct MacAppSecurityGateView<Content: View>: View {
    @Bindable var store: AppStore
    let lifecycleMonitor: MacAppLifecycleMonitor
    let unmountContentWhenLocked: Bool
    @ViewBuilder let content: () -> Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openWindow) private var openWindow
    @Environment(\.controlActiveState) private var controlActiveState

    private var shouldShowPrivacyBlur: Bool {
        store.settings.blurAppSwitcherPreview && store.isApplicationInactiveForPrivacy
    }

    private var isProtected: Bool {
        store.isBootstrapping || store.isAppLocked || shouldShowPrivacyBlur
    }

    var body: some View {
        ZStack {
            if store.isBootstrapping {
                ZStack {
                    Color.comicSystemBackground.ignoresSafeArea()
                    VStack(spacing: 14) {
                        Image(systemName: "lock.shield")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                        ProgressView()
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isModal)
                .navigationTitle("EhSwift")
            } else {
                if !unmountContentWhenLocked || !isProtected {
                    content()
                        .blur(radius: isProtected ? 28 : 0)
                        .allowsHitTesting(!isProtected)
                        .accessibilityHidden(isProtected)
                }

                if shouldShowPrivacyBlur && !store.isAppLocked {
                    PrivacyBackdropOverlayView(store: store)
                        .accessibilityAddTraits(.isModal)
                        .navigationTitle("EhSwift")
                }

                if store.isAppLocked {
                    PrivacyAppLockOverlayView(store: store)
                        .accessibilityAddTraits(.isModal)
                        .navigationTitle("EhSwift")
                }
            }

            let visibleToast: String? = if store.isAppLocked {
                store.lockScreenToastMessage
            } else if !isProtected {
                store.toastMessage
            } else {
                nil
            }

            if let toast = visibleToast {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.footnote.weight(.medium))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .comicGlassChrome(in: Capsule())
                        .padding(.bottom, 24)
                        .transition(ComicMotion.chromeTransition(edge: .bottom, reduceMotion: reduceMotion))
                        .accessibilityAddTraits(.isStaticText)
                }
                .allowsHitTesting(false)
            }
        }
        .animation(ComicMotion.feedback(reduceMotion: reduceMotion), value: store.toastMessage)
        .animation(ComicMotion.feedback(reduceMotion: reduceMotion), value: store.lockScreenToastMessage)
        .onChange(of: store.pendingMacReaderOpen) { _, _ in
            tryOpenPendingMacReader()
        }
        .onChange(of: controlActiveState) { _, _ in
            tryOpenPendingMacReader()
        }
        .task {
            lifecycleMonitor.attach(to: store)
            await store.bootstrap()
        }
    }

    private func tryOpenPendingMacReader() {
        guard store.pendingMacReaderOpen != nil else { return }
        guard !store.isAppLocked && !store.isBootstrapping && !store.isWipingLibrary else { return }
        let keyWindow = NSApplication.shared.keyWindow
        let canOpenFromHere = controlActiveState == .key
            || keyWindow == nil
            || keyWindow?.sheetParent != nil
        if canOpenFromHere, let descriptor = store.consumePendingMacReaderOpen() {
            openWindow(id: "reader", value: descriptor)
        }
    }
}

private struct EhSwiftMacCommands: Commands {
    @Bindable var store: AppStore

    private var isDisabled: Bool {
        store.isBootstrapping || store.isAppLocked
    }

    var body: some Commands {
        CommandMenu(store.l10n.t(en: "Navigate", zhHans: "导航", zhHant: "導覽", ja: "ナビゲート")) {
            Button(store.l10n.tabTitle(.browse)) {
                store.selectedDestination = .browse
            }
            .keyboardShortcut("1", modifiers: .command)
            .disabled(isDisabled)

            Button(store.l10n.tabTitle(.favorites)) {
                store.selectedDestination = .favorites
            }
            .keyboardShortcut("2", modifiers: .command)
            .disabled(isDisabled)

            Button(store.l10n.tabTitle(.history)) {
                store.selectedDestination = .history
            }
            .keyboardShortcut("3", modifiers: .command)
            .disabled(isDisabled)

            Button(store.l10n.tabTitle(.downloads)) {
                store.selectedDestination = .downloads
            }
            .keyboardShortcut("4", modifiers: .command)
            .disabled(isDisabled)

            Button(store.l10n.tabTitle(.account)) {
                store.selectedDestination = .account
            }
            .keyboardShortcut("5", modifiers: .command)
            .disabled(isDisabled)

            Button(store.l10n.tabTitle(.settings)) {
                store.selectedDestination = .settings
            }
            .keyboardShortcut("6", modifiers: .command)
            .disabled(isDisabled)

            Divider()

            Button(store.l10n.t(en: "Reload Feed", zhHans: "刷新列表", zhHant: "重新整理清單", ja: "リストを再読み込み")) {
                Task { await store.loadBrowse(reset: true) }
            }
            .keyboardShortcut("r", modifiers: .command)
            .disabled(isDisabled)

            if store.settings.appLockEnabled {
                Divider()
                Button(store.l10n.t(en: "Lock Session", zhHans: "锁定应用", zhHant: "鎖定應用程式", ja: "セッションをロック")) {
                    store.lockAppNow()
                }
                .keyboardShortcut("l", modifiers: [.command, .shift])
                .disabled(store.isBootstrapping)
            }
        }
    }
}
#endif
