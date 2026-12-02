import ComicCore
import SwiftUI
import UIKit

private struct ReaderShareFileItem: Identifiable {
    let id = UUID()
    let url: URL
}

private struct ReaderActivityShareSheet: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

public struct ReaderContainerView: View {
    @Bindable var store: AppStore
    let request: ReaderSessionRequest

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var currentPageIndex: Int
    @State private var effectiveReadingDirection: ReadingDirection
    @State private var isHUDVisible: Bool = true
    @State private var activeZoomScale: CGFloat = 1.0
    @State private var isCurrentPageOffline: Bool = false
    @State private var resetZoomToken: Int = 0
    @State private var reloadPageToken: Int = 0
    @State private var autoReadStepToken: Int = 0
    @State private var isAutoReading: Bool = false
    @State private var showQuickSettings: Bool = false
    @State private var originalScreenBrightness: CGFloat? = nil
    @State private var sharePageItem: ReaderShareFileItem? = nil
    @State private var fallbackPreviewThumbnails: [Int: GalleryPreviewThumbnail] = [:]

    public init(store: AppStore, request: ReaderSessionRequest) {
        self.store = store
        self.request = request
        _currentPageIndex = State(initialValue: request.startPageIndex)
        _effectiveReadingDirection = State(initialValue: store.settings.defaultReadingDirection)
    }

    private var previewThumbnails: [Int: GalleryPreviewThumbnail] {
        if case .loaded(let detail) = store.detailByID[request.gallery.id], !detail.previewThumbnails.isEmpty {
            return detail.previewThumbnails
        }
        return fallbackPreviewThumbnails
    }

    private var activeWindowScreen: UIScreen? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first(where: { $0.activationState == .foregroundActive })?.screen
            ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.screen
    }

    private var autoReadTaskKey: String {
        "\(isAutoReading)-\(Int(store.settings.autoReadIntervalSeconds.rounded()))"
    }

    public var body: some View {
        ZStack {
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
                service: request.gallery.token.hasPrefix("mocktok") ? store.mockService : store.activeService,
                fetchPageWithOptions: { [store, gallery = request.gallery] pageIndex, reloadAlternate, preferOriginal in
                    try await store.fetchPageAssetWithOptions(
                        gallery: gallery,
                        pageIndex: pageIndex,
                        reloadWithAlternateNode: reloadAlternate,
                        preferOriginal: preferOriginal
                    )
                },
                currentPageIndex: $currentPageIndex,
                isHUDVisible: $isHUDVisible,
                activeZoomScale: $activeZoomScale,
                isCurrentPageOffline: $isCurrentPageOffline,
                effectiveReadingDirection: $effectiveReadingDirection,
                resetZoomToken: resetZoomToken,
                reloadPageToken: reloadPageToken,
                autoReadStepToken: autoReadStepToken,
                onUserDidDrag: {
                    if isAutoReading {
                        isAutoReading = false
                    }
                },
                onAutoReadReachedEnd: {
                    if isAutoReading {
                        isAutoReading = false
                    }
                },
                onDismiss: {
                    isAutoReading = false
                    dismiss()
                }
            )
            .ignoresSafeArea()
            .blur(radius: shouldProtectReaderContent ? 28 : 0)
            .allowsHitTesting(!shouldProtectReaderContent)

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
                        onShareCurrentPage: {
                            Task { await shareCurrentPage() }
                        },
                        onReloadCurrentPage: {
                            reloadPageToken &+= 1
                        },
                        onClose: {
                            isAutoReading = false
                            dismiss()
                        }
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

                if isHUDVisible {
                    ReaderBottomGlassBar(
                        gallery: request.gallery,
                        direction: effectiveReadingDirection,
                        firstPageAloneInSpread: store.settings.firstPageAloneInSpread,
                        previewThumbnails: previewThumbnails,
                        showStatusHUD: store.settings.showReaderHUDStatus,
                        isOfflineLocal: isCurrentPageOffline,
                        l10n: store.l10n,
                        currentPageIndex: $currentPageIndex
                    )
                    .transition(ComicMotion.chromeTransition(edge: .bottom, reduceMotion: reduceMotion))
                } else if store.settings.showReaderHUDStatus {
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
            .blur(radius: shouldProtectReaderContent ? 24 : 0)
            .allowsHitTesting(!shouldProtectReaderContent)

            if shouldShowPrivacyBlur && !store.isAppLocked {
                ZStack {
                    Color(uiColor: .systemBackground).opacity(0.92).ignoresSafeArea()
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
        }
        .statusBarHidden(!isHUDVisible && !shouldProtectReaderContent)
        .sheet(item: $sharePageItem) { item in
            ReaderActivityShareSheet(activityItems: [item.url])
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
                if currentPageIndex + 1 >= request.gallery.pageCount {
                    isAutoReading = false
                    break
                }
                autoReadStepToken &+= 1
            }
        }
        .task(id: request.gallery.id) {
            if case .loaded(let detail) = store.detailByID[request.gallery.id], !detail.previewThumbnails.isEmpty {
                return
            }
            let fetched = await store.loadPreviewThumbnails(for: request.gallery, previewPage: 0)
            if !fetched.isEmpty {
                fallbackPreviewThumbnails = fetched
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase != .active {
                isAutoReading = false
            }
            if newPhase == .background && store.settings.appLockEnabled {
                store.isAppLocked = true
            }
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = store.settings.keepScreenAwake
            if originalScreenBrightness == nil, let screen = activeWindowScreen {
                originalScreenBrightness = screen.brightness
            }
            applyReaderBrightnessIfNeeded()
            Task {
                await store.updateReadingProgress(gallery: request.gallery, pageIndex: currentPageIndex)
            }
        }
        .onChange(of: store.settings.keepScreenAwake) { _, keepAwake in
            UIApplication.shared.isIdleTimerDisabled = keepAwake
        }
        .onChange(of: store.settings.readerCustomBrightnessEnabled) { _, _ in
            applyReaderBrightnessIfNeeded()
        }
        .onChange(of: store.settings.readerCustomBrightness) { _, _ in
            applyReaderBrightnessIfNeeded()
        }
        .onChange(of: currentPageIndex) { _, newPage in
            Task {
                await store.updateReadingProgress(gallery: request.gallery, pageIndex: newPage)
            }
        }
        .onDisappear {
            isAutoReading = false
            UIApplication.shared.isIdleTimerDisabled = false
            restoreOriginalBrightness()
            let galleryID = request.gallery.id
            let pageCache = store.pageCache
            Task {
                await pageCache.cancelAllPrefetches(forGallery: galleryID)
                await store.refreshCacheStats()
            }
        }
    }

    private func toggleAutoRead() {
        ComicHaptics.selection()
        if isAutoReading {
            isAutoReading = false
        } else {
            if currentPageIndex + 1 >= request.gallery.pageCount {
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

    private func shareCurrentPage() async {
        let gallery = request.gallery
        let pageIndex = currentPageIndex
        let preferOriginal = store.settings.readerPreferOriginalImage
        let isMock = gallery.token.hasPrefix("mocktok") || store.settings.serviceMode == .mockSanitized

        // First look up the exact cached variant matching the current offline / original preference
        var resolvedImage = ReaderRenderedImageCache.shared.image(
            galleryID: gallery.id,
            pageIndex: pageIndex,
            isOffline: isCurrentPageOffline,
            preferOriginal: preferOriginal
        ) ?? ReaderRenderedImageCache.shared.image(
            galleryID: gallery.id,
            pageIndex: pageIndex,
            isOffline: true,
            preferOriginal: false
        )

        if resolvedImage == nil {
            let offlineAsset = await store.downloadEngine.localPageAsset(galleryID: gallery.id, pageIndex: pageIndex)
            let asset: ComicPageAsset?
            if let offlineAsset {
                asset = offlineAsset
            } else if !isMock && preferOriginal {
                asset = try? await store.liveService.fetchPageAsset(
                    galleryID: gallery.id,
                    pageIndex: pageIndex,
                    reloadWithAlternateNode: false,
                    preferOriginal: true
                )
            } else {
                let service = isMock ? store.mockService : store.activeService
                asset = try? await store.pageCache.page(
                    galleryID: gallery.id,
                    pageIndex: pageIndex,
                    totalPages: gallery.pageCount,
                    preloadAhead: 0,
                    service: service,
                    offlineLookup: nil
                )
            }
            if let asset {
                let maxPx = preferOriginal ? 4096 : ReaderRenderedImageCache.defaultMaxPixelSize
                resolvedImage = await Task.detached(priority: .userInitiated) {
                    ReaderRenderedImageCache.decodeOrRenderPage(
                        asset: asset,
                        galleryTitle: gallery.title,
                        categoryLabel: gallery.category.displayName,
                        languageLabel: gallery.language,
                        paletteHexes: gallery.coverPalette,
                        totalPages: gallery.pageCount,
                        aspectRatio: gallery.coverAspectRatio,
                        maxPixelSize: maxPx,
                        allowSyntheticFallback: isMock
                    )
                }.value
            }
        }

        guard let image = resolvedImage else {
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

        let safeID = gallery.id.replacingOccurrences(of: "/", with: "_")
        let pngData = image.pngData()
        let jpgData = pngData == nil ? image.jpegData(compressionQuality: 0.95) : nil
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

        let ext = pngData != nil ? "png" : "jpg"
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("comic_\(safeID)_p\(pageIndex + 1).\(ext)")
        do {
            try outputData.write(to: tempURL, options: [.atomic])
            ComicHaptics.success()
            sharePageItem = ReaderShareFileItem(url: tempURL)
        } catch {
            ComicHaptics.warning()
            store.showToast(LogRedactor.redact(error.localizedDescription))
        }
    }

    private var shouldShowPrivacyBlur: Bool {
        store.settings.blurAppSwitcherPreview && scenePhase != .active
    }

    private var shouldProtectReaderContent: Bool {
        store.isAppLocked || shouldShowPrivacyBlur
    }
}
