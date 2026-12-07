import ComicCore
import SwiftUI
#if os(iOS)
import UIKit
#endif

private struct ReaderShareFileItem: Identifiable {
    let id = UUID()
    let url: URL
}

public struct ReaderContainerView: View {
    @Bindable var store: AppStore
    let request: ReaderSessionRequest

    #if os(iOS)
    @Environment(\.dismiss) private var dismiss
    #elseif os(macOS)
    @Environment(\.dismissWindow) private var dismissWindow
    #endif
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var sessionWipeEpoch: UInt64
    @State private var currentPageIndex: Int
    @State private var effectiveReadingDirection: ReadingDirection
    @State private var isHUDVisible: Bool = true
    @State private var activeZoomScale: CGFloat = 1.0
    @State private var isCurrentPageOffline: Bool = false
    @State private var resetZoomToken: Int = 0
    @State private var reloadPageToken: Int = 0
    @State private var autoReadStepToken: Int = 0
    @State private var hudJumpToken: Int = 0
    @State private var isAutoReading: Bool = false
    @State private var showQuickSettings: Bool = false
    #if os(iOS)
    @State private var originalScreenBrightness: CGFloat? = nil
    #elseif os(macOS)
    @State private var macPageLoader = MacReaderPageLoader()
    #endif
    @State private var persistProgressTask: Task<Void, Never>?
    @State private var sharePageItem: ReaderShareFileItem? = nil
    @State private var sharePageTask: Task<Void, Never>?
    @State private var fallbackPreviewThumbnails: [Int: GalleryPreviewThumbnail] = [:]

    public init(store: AppStore, request: ReaderSessionRequest) {
        self.store = store
        self.request = request
        _sessionWipeEpoch = State(initialValue: store.libraryWipeEpoch)
        _currentPageIndex = State(initialValue: request.startPageIndex)
        _effectiveReadingDirection = State(initialValue: store.settings.defaultReadingDirection)
    }

    private var previewThumbnails: [Int: GalleryPreviewThumbnail] {
        if case .loaded(let detail) = store.detailByID[request.gallery.id], !detail.previewThumbnails.isEmpty {
            return detail.previewThumbnails
        }
        return fallbackPreviewThumbnails
    }

    #if os(iOS)
    private var activeWindowScreen: UIScreen? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first(where: { $0.activationState == .foregroundActive })?.screen
            ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.screen
    }
    #endif

    private var readerService: any ComicServiceProtocol {
        store.activeService
    }

    private var fetchReaderPage: @Sendable (Int, Bool, Bool) async throws -> ComicPageAsset {
        { [store, gallery = request.gallery] pageIndex, reloadAlternate, preferOriginal in
            try await store.fetchPageAssetWithOptions(
                gallery: gallery,
                pageIndex: pageIndex,
                reloadWithAlternateNode: reloadAlternate,
                preferOriginal: preferOriginal
            )
        }
    }

    private var autoReadTaskKey: String {
        "\(isAutoReading)-\(Int(store.settings.autoReadIntervalSeconds.rounded()))"
    }

    private var readerCanvas: some View {
        #if os(macOS)
        MacComicReaderView(
            source: macPageSource,
            loader: macPageLoader,
            readingDirection: store.settings.defaultReadingDirection,
            separateLandscapeDirection: store.settings.readerSeparateLandscapeDirection,
            landscapeDirection: store.settings.readerLandscapeDirection,
            firstPageAloneInSpread: store.settings.firstPageAloneInSpread,
            readerBackdrop: store.settings.readerBackdrop,
            preloadAheadCount: store.settings.preloadAheadCount,
            tapZonePreset: store.settings.readerTapZonePreset,
            pageFitMode: store.settings.readerPageFitMode,
            webtoonPageSpacing: store.settings.readerWebtoonPageSpacing,
            currentPageIndex: $currentPageIndex,
            isHUDVisible: $isHUDVisible,
            activeZoomScale: $activeZoomScale,
            isCurrentPageOffline: $isCurrentPageOffline,
            effectiveReadingDirection: $effectiveReadingDirection,
            sessionRevision: store.sessionRevision,
            jumpCommandID: hudJumpToken,
            isInputSuspended: showQuickSettings || sharePageItem != nil || shouldProtectReaderContent,
            resetZoomToken: resetZoomToken,
            reloadPageToken: reloadPageToken,
            autoReadStepToken: autoReadStepToken,
            onUserDidDrag: stopAutoRead,
            onAutoReadReachedEnd: stopAutoRead,
            onDismiss: closeReader
        )
        #else
        CompositionalReaderRepresentable(
            gallery: request.gallery,
            readingDirection: store.settings.defaultReadingDirection,
            separateLandscapeDirection: store.settings.readerSeparateLandscapeDirection,
            landscapeDirection: store.settings.readerLandscapeDirection,
            firstPageAloneInSpread: store.settings.firstPageAloneInSpread,
            readerBackdrop: store.settings.readerBackdrop,
            preloadAheadCount: store.settings.preloadAheadCount,
            tapZonePreset: store.settings.readerTapZonePreset,
            pageFitMode: store.settings.readerPageFitMode,
            webtoonPageSpacing: store.settings.readerWebtoonPageSpacing,
            preferOriginalImage: store.settings.readerPreferOriginalImage,
            pageCache: store.pageCache,
            downloadEngine: store.downloadEngine,
            service: readerService,
            fetchPageWithOptions: fetchReaderPage,
            currentPageIndex: $currentPageIndex,
            isHUDVisible: $isHUDVisible,
            activeZoomScale: $activeZoomScale,
            isCurrentPageOffline: $isCurrentPageOffline,
            effectiveReadingDirection: $effectiveReadingDirection,
            jumpCommandToken: hudJumpToken,
            resetZoomToken: resetZoomToken,
            reloadPageToken: reloadPageToken,
            autoReadStepToken: autoReadStepToken,
            onUserDidDrag: stopAutoRead,
            onAutoReadReachedEnd: stopAutoRead,
            onDismiss: closeReader
        )
        #endif
    }

    public var body: some View {
        ZStack {
            readerCanvas
                .ignoresSafeArea()
                .allowsHitTesting(!shouldProtectReaderContent)
                .accessibilityHidden(shouldProtectReaderContent)
                #if os(macOS)
                .disabled(shouldProtectReaderContent)
                #else
                .blur(radius: shouldProtectReaderContent ? 28 : 0)
                #endif

            VStack(spacing: 10) {
                if isHUDVisible {
                    ReaderTopGlassBar(
                        store: store,
                        gallery: request.gallery,
                        effectiveDirection: effectiveReadingDirection,
                        currentPageIndex: currentPageIndex,
                        isOfflineLocal: isCurrentPageOffline,
                        isAutoReading: isAutoReading,
                        showQuickSettings: $showQuickSettings,
                        onToggleAutoRead: {
                            toggleAutoRead()
                        },
                        onShareCurrentPage: startShare,
                        onReloadCurrentPage: {
                            reloadPageToken &+= 1
                        },
                        onClose: closeReader
                    )
                    .transition(ComicMotion.chromeTransition(edge: .top, reduceMotion: reduceMotion))
                }

                Spacer()

                if activeZoomScale > 1.02 {
                    ReaderZoomLockBadge(zoomScale: activeZoomScale) {
                        resetZoomToken &+= 1
                    }
                    .transition(.opacity)
                }

                if isHUDVisible && request.gallery.pageCount > 0 {
                    ReaderBottomGlassBar(
                        gallery: request.gallery,
                        direction: effectiveReadingDirection,
                        firstPageAloneInSpread: store.settings.firstPageAloneInSpread,
                        previewThumbnails: previewThumbnails,
                        showStatusHUD: store.settings.showReaderHUDStatus,
                        isOfflineLocal: isCurrentPageOffline,
                        l10n: store.l10n,
                        currentPageIndex: currentPageIndex,
                        onJumpToPage: jumpToPage
                    )
                    .transition(ComicMotion.chromeTransition(edge: .bottom, reduceMotion: reduceMotion))
                } else if store.settings.showReaderHUDStatus && request.gallery.pageCount > 0 {
                    HStack {
                        Spacer()
                        ReaderCompactStatusHUD(
                            currentPageIndex: currentPageIndex,
                            pageCount: request.gallery.pageCount,
                            isOfflineLocal: isCurrentPageOffline,
                            isAutoReading: isAutoReading
                        )
                    }
                    .transition(.opacity)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .animation(ComicMotion.toolbar(reduceMotion: reduceMotion), value: isHUDVisible)
            .animation(ComicMotion.feedback(reduceMotion: reduceMotion), value: activeZoomScale > 1.02)
            .allowsHitTesting(!shouldProtectReaderContent)
            .accessibilityHidden(shouldProtectReaderContent)
            .disabled(shouldProtectReaderContent)

            #if os(iOS)
            .blur(radius: shouldProtectReaderContent ? 24 : 0)
            #endif

            #if os(iOS)
            if shouldShowPrivacyBlur && !store.isAppLocked {
                ZStack {
                    Color.comicSystemBackground.opacity(0.92).ignoresSafeArea()
                    VStack(spacing: 12) {
                        Image(systemName: "eye.slash.fill")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                        Text(
                            store.l10n.t(
                                en: "Private Reading Protected",
                                zhHans: "隐私阅读保护中",
                                zhHant: "隱私閱讀保護中",
                                ja: "プライバシー保護中"
                            )
                        )
                        .font(.headline)
                    }
                }
                .accessibilityLabel("Privacy screen active")
            }

            if store.isAppLocked {
                PrivacyAppLockOverlayView(store: store)
            }
            #endif
        }
        #if os(macOS)
        .navigationTitle(windowTitle)
        #endif
        .comicStatusBarHidden(!isHUDVisible && !shouldProtectReaderContent)
        .sheet(item: Binding(
            get: { shouldProtectReaderContent ? nil : sharePageItem },
            set: { sharePageItem = $0 }
        )) { item in
            ComicShareSheet(activityItems: [item.url])
                .onDisappear {
                    let parent = item.url.deletingLastPathComponent()
                    if parent.lastPathComponent.hasPrefix("EhSwiftPageExport-") {
                        try? FileManager.default.removeItem(at: parent)
                    } else {
                        try? FileManager.default.removeItem(at: item.url)
                    }
                }
        }
        .task(id: autoReadTaskKey) {
            guard isAutoReading else { return }
            let clampedInterval = max(2.0, min(store.settings.autoReadIntervalSeconds, 10.0))
            while !Task.isCancelled && isAutoReading {
                try? await Task.sleep(for: .seconds(clampedInterval))
                guard !Task.isCancelled && isAutoReading else { break }
                if shouldProtectReaderContent {
                    isAutoReading = false
                    break
                }
                #if os(iOS)
                if currentPageIndex + 1 >= request.gallery.pageCount {
                    isAutoReading = false
                    break
                }
                #endif
                autoReadStepToken &+= 1
            }
        }
        .task(id: store.sessionRevision) {
            guard request.gallery.pageCount > 0 else { return }
            let revision = store.sessionRevision
            fallbackPreviewThumbnails = [:]
            if case .loaded(let detail) = store.detailByID[request.gallery.id], !detail.previewThumbnails.isEmpty {
                return
            }
            let fetched = await store.loadPreviewThumbnails(for: request.gallery, previewPage: 0)
            if !Task.isCancelled, store.sessionRevision == revision, store.libraryWipeEpoch == sessionWipeEpoch {
                fallbackPreviewThumbnails = fetched
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase != .active {
                isAutoReading = false
            }
            #if os(iOS)
            if newPhase == .background && store.settings.appLockEnabled {
                store.lockAppNow()
            }
            #endif
        }
        .onChange(of: shouldProtectReaderContent, initial: true) { _, isProtected in
            if isProtected { clearSensitivePresentation() }
        }
        .onChange(of: store.isAppLocked) { _, isLocked in
            if isLocked { clearSensitivePresentation() }
        }
        .onChange(of: store.lockEpoch) { _, _ in clearSensitivePresentation() }
        .onChange(of: store.libraryWipeEpoch) { _, newEpoch in
            if newEpoch != sessionWipeEpoch { closeReader() }
        }
        .onChange(of: store.sessionRevision) { _, _ in
            cancelShare()
            sharePageItem = nil
        }
        .onChange(of: store.pendingReaderJump, initial: true) { _, command in
            guard command?.galleryID == request.gallery.id,
                  let page = store.consumePendingReaderJump(for: request.gallery.id) else { return }
            jumpToPage(page)
        }
        .onAppear {
            #if os(iOS)
            UIApplication.shared.isIdleTimerDisabled = store.settings.keepScreenAwake
            if originalScreenBrightness == nil, let screen = activeWindowScreen {
                originalScreenBrightness = screen.brightness
            }
            applyReaderBrightnessIfNeeded()
            #endif
            persistProgress(currentPageIndex, onlyIfMissing: !request.isExplicitStartPage)
        }
        #if os(iOS)
        .onChange(of: store.settings.keepScreenAwake) { _, keepAwake in
            UIApplication.shared.isIdleTimerDisabled = keepAwake
        }
        .onChange(of: store.settings.readerCustomBrightnessEnabled) { _, _ in
            applyReaderBrightnessIfNeeded()
        }
        .onChange(of: store.settings.readerCustomBrightness) { _, _ in
            applyReaderBrightnessIfNeeded()
        }
        #endif
        .onChange(of: currentPageIndex) { _, newPage in
            persistProgress(newPage, debounced: effectiveReadingDirection.isVertical)
        }
        .onDisappear {
            persistProgressTask?.cancel()
            persistProgressTask = nil
            persistProgress(currentPageIndex, onlyIfMissing: false, debounced: false)
            clearSensitivePresentation()
            #if os(iOS)
            UIApplication.shared.isIdleTimerDisabled = false
            restoreOriginalBrightness()
            #endif
            let galleryID = request.gallery.id
            let pageCache = store.pageCache
            Task {
                await pageCache.cancelAllPrefetches(forGallery: galleryID)
                await store.refreshCacheStats()
            }
        }
    }

    private func closeReader() {
        clearSensitivePresentation()
        #if os(iOS)
        dismiss()
        #elseif os(macOS)
        dismissWindow(id: "reader", value: ReaderWindowDescriptor(gallery: request.gallery))
        #endif
    }

    private func stopAutoRead() {
        if isAutoReading { isAutoReading = false }
    }

    private func cancelShare() {
        sharePageTask?.cancel()
        sharePageTask = nil
    }

    private func clearSensitivePresentation() {
        showQuickSettings = false
        sharePageItem = nil
        stopAutoRead()
        cancelShare()
    }

    private func jumpToPage(_ page: Int) {
        guard request.gallery.pageCount > 0, store.libraryWipeEpoch == sessionWipeEpoch else { return }
        let target = min(max(0, page), request.gallery.pageCount - 1)
        if target == currentPageIndex {
            persistProgress(target)
        } else {
            currentPageIndex = target
        }
        hudJumpToken &+= 1
    }

    private func persistProgress(_ page: Int, onlyIfMissing: Bool = false, debounced: Bool = false) {
        guard request.gallery.pageCount > 0 else { return }
        let wipeEpoch = sessionWipeEpoch
        persistProgressTask?.cancel()
        let task = Task {
            if debounced {
                try? await Task.sleep(for: .milliseconds(320))
                guard !Task.isCancelled else { return }
            }
            guard currentPageIndex == page, store.libraryWipeEpoch == wipeEpoch else { return }
            let hasHistoryEntry = store.history.contains { $0.gallery.id == request.gallery.id }
            if let savedPage = store.readingProgress[request.gallery.id]?.currentPageIndex {
                if onlyIfMissing {
                    guard !hasHistoryEntry else { return }
                    await store.updateReadingProgress(gallery: request.gallery, pageIndex: savedPage, wipeEpoch: wipeEpoch)
                    return
                }
                if savedPage == page && hasHistoryEntry { return }
            }
            await store.updateReadingProgress(gallery: request.gallery, pageIndex: page, wipeEpoch: wipeEpoch)
        }
        persistProgressTask = task
    }

    #if os(macOS)
    private var windowTitle: String {
        guard !shouldProtectReaderContent, request.gallery.pageCount > 0 else { return "EhSwift" }
        return "\(request.gallery.title) — \(currentPageIndex + 1)/\(request.gallery.pageCount)"
    }

    private var macPageSource: MacReaderPageSource {
        let revision = store.sessionRevision
        let wipeEpoch = sessionWipeEpoch
        return MacReaderPageSource(
            gallery: request.gallery,
            preferOriginal: store.settings.readerPreferOriginalImage,
            sessionRevision: revision,
            pageCache: store.pageCache,
            downloadEngine: store.downloadEngine,
            service: readerService,
            fetchPageWithOptions: fetchReaderPage,
            isSessionCurrent: { [store] in
                store.sessionRevision == revision && store.libraryWipeEpoch == wipeEpoch
            }
        )
    }
    #endif

    private var isAtAutoReadEnd: Bool {
        #if os(macOS)
        if effectiveReadingDirection.isDualPage {
            let slots = ReaderSlotBuilder.buildSlots(
                pageCount: request.gallery.pageCount,
                direction: effectiveReadingDirection,
                firstPageAlone: store.settings.firstPageAloneInSpread
            )
            return (slots.last?.primaryPageIndex ?? 0) <= currentPageIndex
        }
        #endif
        return currentPageIndex + 1 >= request.gallery.pageCount
    }

    private func toggleAutoRead() {
        guard request.gallery.pageCount > 0, !shouldProtectReaderContent else { return }
        ComicHaptics.selection()
        if isAutoReading {
            isAutoReading = false
        } else {
            if isAtAutoReadEnd {
                store.showToast(
                    store.l10n.t(
                        en: "Already on the last page",
                        zhHans: "已在最后一页",
                        zhHant: "已在最後一頁",
                        ja: "すでに最後のページです"
                    )
                )
                return
            }
            isAutoReading = true
        }
    }

    #if os(iOS)
    private func applyReaderBrightnessIfNeeded() {
        guard let screen = activeWindowScreen else { return }
        if store.settings.readerCustomBrightnessEnabled {
            let clamped = CGFloat(max(0.1, min(store.settings.readerCustomBrightness, 1.0)))
            screen.brightness = clamped
        } else if let saved = originalScreenBrightness {
            screen.brightness = saved
        }
    }

    private func restoreOriginalBrightness() {
        if let saved = originalScreenBrightness, let screen = activeWindowScreen {
            screen.brightness = saved
        }
    }
    #endif

    private func startShare() {
        guard request.gallery.pageCount > 0, !shouldProtectReaderContent, sharePageItem == nil else { return }
        cancelShare()
        sharePageTask = Task {
            defer {
                if !Task.isCancelled { sharePageTask = nil }
            }
            await shareCurrentPage()
        }
    }

    private func shareCurrentPage() async {
        let gallery = request.gallery
        guard gallery.pageCount > 0 else { return }
        let pageIndex = currentPageIndex
        let lockEpoch = store.lockEpoch
        let sessionRevision = store.sessionRevision

        func canPresentShare() -> Bool {
            !Task.isCancelled && !store.isAppLocked && !shouldProtectReaderContent
                && store.lockEpoch == lockEpoch && store.sessionRevision == sessionRevision
                && store.libraryWipeEpoch == sessionWipeEpoch
        }

        guard canPresentShare() else { return }
        #if os(iOS)
        let preferOriginal = store.settings.readerPreferOriginalImage

        let renderedCache = ReaderRenderedImageCache.shared
        var resolvedImage = [isCurrentPageOffline, !isCurrentPageOffline].lazy.compactMap { offline in
            renderedCache.image(
                galleryID: gallery.id,
                pageIndex: pageIndex,
                isOffline: offline,
                preferOriginal: preferOriginal
            )
        }.first

        if resolvedImage == nil {
            let offlineAsset = await store.downloadEngine.localPageAsset(galleryID: gallery.id, pageIndex: pageIndex)
            guard canPresentShare() else { return }
            let asset: ComicPageAsset?
            if let offlineAsset {
                asset = offlineAsset
            } else if preferOriginal {
                asset = try? await store.liveService.fetchPageAsset(
                    galleryID: gallery.id,
                    pageIndex: pageIndex,
                    reloadWithAlternateNode: false,
                    preferOriginal: true
                )
            } else {
                asset = try? await store.pageCache.page(
                    galleryID: gallery.id,
                    pageIndex: pageIndex,
                    totalPages: gallery.pageCount,
                    preloadAhead: 0,
                    service: store.activeService,
                    offlineLookup: nil
                )
            }
            if let asset, canPresentShare() {
                let maxPx = preferOriginal ? 4096 : ReaderRenderedImageCache.defaultMaxPixelSize
                let decode = Task.detached(priority: .userInitiated) { () -> UIImage? in
                    guard !Task.isCancelled else { return nil }
                    return ReaderRenderedImageCache.decodeOrRenderPage(
                        asset: asset,
                        galleryTitle: gallery.title,
                        categoryLabel: gallery.category.displayName,
                        languageLabel: gallery.language,
                        paletteHexes: gallery.coverPalette,
                        totalPages: gallery.pageCount,
                        aspectRatio: gallery.coverAspectRatio,
                        maxPixelSize: maxPx,
                        allowSyntheticFallback: false
                    )
                }
                resolvedImage = await withTaskCancellationHandler {
                    await decode.value
                } onCancel: {
                    decode.cancel()
                }
            }
        }

        guard canPresentShare() else { return }
        let hasImage = resolvedImage != nil
        let pngData = resolvedImage?.pngData()
        let jpgData = pngData == nil ? resolvedImage?.jpegData(compressionQuality: 0.95) : nil
        #elseif os(macOS)
        let renderedPage = try? await macPageLoader.pageForExport(macPageSource, index: pageIndex)
        guard canPresentShare() else { return }
        let hasImage = renderedPage != nil
        let pngData: Data?
        if let renderedPage {
            let encode = Task.detached(priority: .userInitiated) { () -> Data? in
                guard !Task.isCancelled else { return nil }
                return renderedPage.pngData()
            }
            pngData = await withTaskCancellationHandler {
                await encode.value
            } onCancel: {
                encode.cancel()
            }
        } else {
            pngData = nil
        }
        let jpgData: Data? = nil
        #endif

        guard canPresentShare() else { return }
        guard hasImage else {
            ComicHaptics.warning()
            store.showToast(
                store.l10n.t(
                    en: "Current page image is not loaded yet",
                    zhHans: "当前页面图片尚未加载完成",
                    zhHant: "目前頁面圖片尚未載入完成",
                    ja: "現在のページ画像がまだ読み込まれていません"
                )
            )
            return
        }

        guard let outputData = pngData ?? jpgData else {
            ComicHaptics.warning()
            store.showToast(
                store.l10n.t(
                    en: "Failed to encode page image",
                    zhHans: "导出页面图片失败",
                    zhHant: "匯出頁面圖片失敗",
                    ja: "ページ画像のエンコードに失敗しました"
                )
            )
            return
        }

        let safeID = gallery.id.replacingOccurrences(of: "/", with: "_")
        let ext = pngData != nil ? "png" : "jpg"
        let fileManager = FileManager.default
        let directory = fileManager.temporaryDirectory
            .appendingPathComponent("EhSwiftPageExport-\(UUID().uuidString)", isDirectory: true)
        let tempURL = directory.appendingPathComponent("comic_\(safeID)_p\(pageIndex + 1).\(ext)")
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: false)
            try outputData.write(to: tempURL, options: [.atomic])
            guard canPresentShare() else {
                try? fileManager.removeItem(at: directory)
                return
            }
            ComicHaptics.success()
            sharePageItem = ReaderShareFileItem(url: tempURL)
        } catch {
            try? fileManager.removeItem(at: directory)
            ComicHaptics.warning()
            store.showToast(LogRedactor.redact(error.localizedDescription))
        }
    }

    private var shouldShowPrivacyBlur: Bool {
        #if os(macOS)
        store.settings.blurAppSwitcherPreview && store.isApplicationInactiveForPrivacy
        #else
        store.settings.blurAppSwitcherPreview && scenePhase != .active
        #endif
    }

    private var shouldProtectReaderContent: Bool {
        store.isAppLocked || shouldShowPrivacyBlur
    }
}
