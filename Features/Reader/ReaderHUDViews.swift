import ComicCore
import SwiftUI

// MARK: - Reader Slot Model (Single Page & Dual-Page Spreads)

public struct ReaderPageSlot: Hashable, Sendable {
    public let primaryPageIndex: Int
    public let secondaryPageIndex: Int?

    public var pageIndices: [Int] {
        if let secondaryPageIndex {
            return [primaryPageIndex, secondaryPageIndex]
        }
        return [primaryPageIndex]
    }

    public var displayRangeLabel: String {
        if let secondaryPageIndex {
            return "\(primaryPageIndex + 1)–\(secondaryPageIndex + 1)"
        }
        return "\(primaryPageIndex + 1)"
    }
}

public enum ReaderSlotBuilder {
    public static func buildSlots(
        pageCount: Int,
        direction: ReadingDirection,
        firstPageAlone: Bool
    ) -> [ReaderPageSlot] {
        guard pageCount > 0 else { return [] }
        guard direction.isDualPage else {
            return (0..<pageCount).map { ReaderPageSlot(primaryPageIndex: $0, secondaryPageIndex: nil) }
        }

        var slots: [ReaderPageSlot] = []
        var cursor = 0
        if firstPageAlone {
            slots.append(ReaderPageSlot(primaryPageIndex: 0, secondaryPageIndex: nil))
            cursor = 1
        }
        while cursor < pageCount {
            let next = cursor + 1
            if next < pageCount {
                slots.append(ReaderPageSlot(primaryPageIndex: cursor, secondaryPageIndex: next))
                cursor += 2
            } else {
                slots.append(ReaderPageSlot(primaryPageIndex: cursor, secondaryPageIndex: nil))
                cursor += 1
            }
        }
        return slots
    }

    public static func slotIndex(containing pageIndex: Int, in slots: [ReaderPageSlot]) -> Int {
        if let match = slots.firstIndex(where: { $0.primaryPageIndex == pageIndex || $0.secondaryPageIndex == pageIndex }) {
            return match
        }
        return 0
    }
}

// MARK: - Top Hideable Liquid Glass Bar + Quick Reader Settings Popover

struct ReaderTopGlassBar: View {
    @Bindable var store: AppStore
    let gallery: GallerySummary
    let effectiveDirection: ReadingDirection
    let currentPageIndex: Int
    let isOfflineLocal: Bool
    let isAutoReading: Bool
    @Binding var showQuickSettings: Bool
    let onToggleAutoRead: () -> Void
    let onShareCurrentPage: () -> Void
    let onReloadCurrentPage: () -> Void
    let onClose: () -> Void

    private var l10n: L10n { store.l10n }

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .frame(width: 40, height: 40)
            }
            .buttonStyle(.plain)
            .comicGlassChrome(in: Circle(), interactive: true)
            .accessibilityLabel(l10n.t(en: "Close reader", zhHans: "关闭阅读器", zhHant: "關閉閱讀器", ja: "リーダーを閉じる"))

            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(gallery.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    if gallery.pageCount > 0 {
                        Text(
                            l10n.t(
                                en: "Page \(currentPageIndex + 1) / \(gallery.pageCount) · \(l10n.readingDirectionTitle(effectiveDirection))",
                                zhHans: "第 \(currentPageIndex + 1) / \(gallery.pageCount) 页 · \(l10n.readingDirectionTitle(effectiveDirection))",
                                zhHant: "第 \(currentPageIndex + 1) / \(gallery.pageCount) 頁 · \(l10n.readingDirectionTitle(effectiveDirection))",
                                ja: "\(currentPageIndex + 1) / \(gallery.pageCount) ページ · \(l10n.readingDirectionTitle(effectiveDirection))"
                            )
                        )
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                if gallery.pageCount > 0 && isOfflineLocal {
                    Label(
                        l10n.t(en: "Offline", zhHans: "离线", zhHant: "離線", ja: "オフライン"),
                        systemImage: "checkmark.icloud.fill"
                    )
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.green)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.green.opacity(0.16), in: Capsule())
                    .accessibilityLabel("Reading from local offline storage")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .comicGlassChrome(in: Capsule(), interactive: false)

            HStack(spacing: 2) {
                Button(action: onToggleAutoRead) {
                    Image(systemName: isAutoReading ? "pause.fill" : "play.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isAutoReading ? Color.accentColor : Color.primary)
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(.plain)
                .disabled(gallery.pageCount == 0)
                .accessibilityLabel(
                    isAutoReading
                        ? l10n.t(en: "Pause auto-read", zhHans: "暂停自动翻页", zhHant: "暫停自動翻頁", ja: "自動ページ送りを一時停止")
                        : l10n.t(en: "Start auto-read", zhHans: "开始自动翻页", zhHant: "開始自動翻頁", ja: "自動ページ送りを開始")
                )

                Button {
                    ComicHaptics.selection()
                    showQuickSettings = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(l10n.t(en: "Reader settings", zhHans: "阅读器设置", zhHant: "閱讀器設定", ja: "リーダー設定"))
                .popover(isPresented: $showQuickSettings, arrowEdge: .top) {
                    ReaderQuickSettingsPopover(
                        store: store,
                        hasPages: gallery.pageCount > 0,
                        isAutoReading: isAutoReading,
                        onToggleAutoRead: {
                            onToggleAutoRead()
                        },
                        onShareCurrentPage: {
                            showQuickSettings = false
                            onShareCurrentPage()
                        },
                        onReloadCurrentPage: {
                            showQuickSettings = false
                            onReloadCurrentPage()
                        }
                    )
                    #if os(iOS)
                    .presentationCompactAdaptation(.popover)
                    #endif
                }
            }
            .padding(.horizontal, 3)
            .padding(.vertical, 2)
            .comicGlassChrome(in: Capsule(), interactive: true)
        }
    }
}

// MARK: - Quick Reader Settings Popover

struct ReaderQuickSettingsPopover: View {
    @Bindable var store: AppStore
    let hasPages: Bool
    let isAutoReading: Bool
    let onToggleAutoRead: () -> Void
    let onShareCurrentPage: () -> Void
    let onReloadCurrentPage: () -> Void

    @Environment(\.dismiss) private var dismiss

    private var l10n: L10n { store.l10n }

    private var displaySectionTitle: String {
        #if os(iOS)
        l10n.t(en: "Display & Brightness", zhHans: "显示与亮度", zhHant: "顯示與亮度", ja: "表示と明るさ")
        #elseif os(macOS)
        l10n.t(en: "Display", zhHans: "显示", zhHant: "顯示", ja: "表示")
        #endif
    }

    var body: some View {
        ComicSheetContainer(
            title: l10n.t(en: "Reader Settings", zhHans: "阅读器设置", zhHant: "閱讀器設定", ja: "リーダー設定"),
            minWidth: 420,
            idealWidth: 480,
            minHeight: 480,
            idealHeight: 600
        ) {
            Form {
                Section(l10n.t(en: "Reading Direction", zhHans: "阅读方向", zhHant: "閱讀方向", ja: "閲覧方向")) {
                    Picker(l10n.t(en: "Direction", zhHans: "方向", zhHant: "方向", ja: "方向"), selection: Binding(
                        get: { store.settings.defaultReadingDirection },
                        set: { newDir in
                            ComicHaptics.selection()
                            Task {
                                await store.updateSettings { $0.defaultReadingDirection = newDir }
                            }
                        }
                    )) {
                        ForEach(ReadingDirection.allCases) { direction in
                            Text(l10n.readingDirectionTitle(direction)).tag(direction)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()

                    Toggle(
                        l10n.t(en: "Separate Landscape Direction", zhHans: "横屏独立阅读方向", zhHant: "橫向獨立閱讀方向", ja: "横画面で別の方向を使用"),
                        isOn: Binding(
                            get: { store.settings.readerSeparateLandscapeDirection },
                            set: { value in
                                Task { await store.updateSettings { $0.readerSeparateLandscapeDirection = value } }
                            }
                        )
                    )

                    if store.settings.readerSeparateLandscapeDirection {
                        Picker(
                            l10n.t(en: "Landscape Direction", zhHans: "横屏方向", zhHant: "橫向方向", ja: "横画面の方向"),
                            selection: Binding(
                                get: { store.settings.readerLandscapeDirection },
                                set: { dir in
                                    Task { await store.updateSettings { $0.readerLandscapeDirection = dir } }
                                }
                            )
                        ) {
                            ForEach(ReadingDirection.allCases) { direction in
                                Text(l10n.readingDirectionTitle(direction)).tag(direction)
                            }
                        }
                    }
                }

                Section(l10n.t(en: "Layout & Controls", zhHans: "排版与操控", zhHant: "排版與操控", ja: "レイアウトと操作")) {
                    Picker(
                        l10n.t(en: "Page Fit Mode", zhHans: "页面缩放模式", zhHant: "頁面縮放模式", ja: "ページフィット"),
                        selection: Binding(
                            get: { store.settings.readerPageFitMode },
                            set: { mode in
                                ComicHaptics.selection()
                                Task { await store.updateSettings { $0.readerPageFitMode = mode } }
                            }
                        )
                    ) {
                        ForEach(ReaderPageFitMode.allCases) { mode in
                            Text(l10n.readerPageFitTitle(mode)).tag(mode)
                        }
                    }

                    Picker(
                        l10n.t(en: "Tap Zone Preset", zhHans: "点击翻页区域", zhHant: "點擊翻頁區域", ja: "タップ操作プリセット"),
                        selection: Binding(
                            get: { store.settings.readerTapZonePreset },
                            set: { preset in
                                ComicHaptics.selection()
                                Task { await store.updateSettings { $0.readerTapZonePreset = preset } }
                            }
                        )
                    ) {
                        ForEach(ReaderTapZonePreset.allCases) { preset in
                            Text(l10n.readerTapZoneTitle(preset)).tag(preset)
                        }
                    }

                    Toggle(
                        l10n.t(en: "First Page Alone (Cover)", zhHans: "双页模式封面单页", zhHant: "雙頁模式封面單頁", ja: "表紙を単独表示"),
                        isOn: Binding(
                            get: { store.settings.firstPageAloneInSpread },
                            set: { value in
                                Task {
                                    await store.updateSettings { $0.firstPageAloneInSpread = value }
                                }
                            }
                        )
                    )
                    .disabled(!store.settings.defaultReadingDirection.isDualPage && !store.settings.readerLandscapeDirection.isDualPage)

                    if store.settings.defaultReadingDirection.isVertical || (store.settings.readerSeparateLandscapeDirection && store.settings.readerLandscapeDirection.isVertical) {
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
                                l10n.t(en: "Webtoon Spacing", zhHans: "条漫页间距", zhHant: "條漫頁間距", ja: "縦読み間隔"),
                                value: "\(store.settings.readerWebtoonPageSpacing) pt"
                            )
                        }
                    }

                    Picker(
                        l10n.t(en: "Backdrop", zhHans: "背景色调", zhHant: "背景色調", ja: "背景"),
                        selection: Binding(
                            get: { store.settings.readerBackdrop },
                            set: { backdrop in
                                Task {
                                    await store.updateSettings { $0.readerBackdrop = backdrop }
                                }
                            }
                        )
                    ) {
                        ForEach(ReaderBackdrop.allCases) { backdrop in
                            Text(l10n.readerBackdropTitle(backdrop)).tag(backdrop)
                        }
                    }
                }

                Section(l10n.t(en: "Auto-Read", zhHans: "自动翻页", zhHant: "自動翻頁", ja: "自動ページ送り")) {
                    Button {
                        onToggleAutoRead()
                    } label: {
                        Label(
                            isAutoReading
                                ? l10n.t(en: "Pause Auto-Read", zhHans: "暂停自动翻页", zhHant: "暫停自動翻頁", ja: "自動送りを一時停止")
                                : l10n.t(en: "Start Auto-Read", zhHans: "开始自动翻页", zhHant: "開始自動翻頁", ja: "自動送りを開始"),
                            systemImage: isAutoReading ? "pause.circle.fill" : "play.circle.fill"
                        )
                    }

                    Stepper(
                        value: Binding(
                            get: { max(2.0, min(store.settings.autoReadIntervalSeconds, 10.0)) },
                            set: { interval in
                                Task {
                                    await store.updateSettings { $0.autoReadIntervalSeconds = max(2.0, min(interval, 10.0)) }
                                }
                            }
                        ),
                        in: 2.0...10.0,
                        step: 1.0
                    ) {
                        let secs = Int(max(2.0, min(store.settings.autoReadIntervalSeconds, 10.0)).rounded())
                        LabeledContent(
                            l10n.t(en: "Interval", zhHans: "翻页间隔", zhHant: "翻頁間隔", ja: "間隔"),
                            value: l10n.t(en: "\(secs)s", zhHans: "\(secs) 秒", zhHant: "\(secs) 秒", ja: "\(secs) 秒")
                        )
                    }
                }
                .disabled(!hasPages)

                Section(displaySectionTitle) {
                    #if os(iOS)
                    Toggle(
                        l10n.t(en: "Custom Brightness", zhHans: "独立阅读亮度", zhHant: "獨立閱讀亮度", ja: "リーダー専用明るさ"),
                        isOn: Binding(
                            get: { store.settings.readerCustomBrightnessEnabled },
                            set: { enabled in
                                Task {
                                    await store.updateSettings { $0.readerCustomBrightnessEnabled = enabled }
                                }
                            }
                        )
                    )

                    if store.settings.readerCustomBrightnessEnabled {
                        HStack(spacing: 10) {
                            Image(systemName: "sun.min")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Slider(
                                value: Binding(
                                    get: { max(0.1, min(store.settings.readerCustomBrightness, 1.0)) },
                                    set: { brightness in
                                        Task {
                                            await store.updateSettings { $0.readerCustomBrightness = max(0.1, min(brightness, 1.0)) }
                                        }
                                    }
                                ),
                                in: 0.1...1.0
                            )
                            Image(systemName: "sun.max")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text("\(Int((max(0.1, min(store.settings.readerCustomBrightness, 1.0)) * 100).rounded()))%")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 38, alignment: .trailing)
                        }
                    }

                    Toggle(
                        l10n.t(en: "Keep Screen Awake", zhHans: "保持屏幕常亮", zhHant: "保持螢幕常亮", ja: "画面をスリープしない"),
                        isOn: Binding(
                            get: { store.settings.keepScreenAwake },
                            set: { awake in
                                Task {
                                    await store.updateSettings { $0.keepScreenAwake = awake }
                                }
                            }
                        )
                    )

                    #endif

                    Toggle(
                        l10n.t(en: "Show Status HUD", zhHans: "显示状态角标", zhHant: "顯示狀態角標", ja: "状態HUDを表示"),
                        isOn: Binding(
                            get: { store.settings.showReaderHUDStatus },
                            set: { show in
                                Task {
                                    await store.updateSettings { $0.showReaderHUDStatus = show }
                                }
                            }
                        )
                    )
                }

                Section(l10n.t(en: "Image Quality & Page", zhHans: "画质与页面操作", zhHant: "畫質與頁面操作", ja: "画質とページ操作")) {
                    Toggle(
                        l10n.t(en: "Original Image", zhHans: "优先加载原图", zhHant: "優先載入原圖", ja: "オリジナル画像を優先"),
                        isOn: Binding(
                            get: { store.settings.readerPreferOriginalImage },
                            set: { preferOrig in
                                ComicHaptics.selection()
                                Task {
                                    await store.updateSettings { $0.readerPreferOriginalImage = preferOrig }
                                }
                            }
                        )
                    )

                    Button {
                        ComicHaptics.lightImpact()
                        onReloadCurrentPage()
                    } label: {
                        Label(
                            l10n.t(
                                en: "Reload Current Page (Switch Node)",
                                zhHans: "重载当前页（切换节点）",
                                zhHant: "重新載入目前頁（切換節點）",
                                ja: "現在のページを再読込（ノード切替）"
                            ),
                            systemImage: "arrow.triangle.2.circlepath"
                        )
                    }
                    .disabled(!hasPages)

                    Button {
                        ComicHaptics.selection()
                        onShareCurrentPage()
                    } label: {
                        Label(
                            l10n.t(
                                en: "Save / Share Current Page",
                                zhHans: "保存 / 分享当前页",
                                zhHant: "儲存 / 分享目前頁面",
                                ja: "現在のページを保存・共有"
                            ),
                            systemImage: "square.and.arrow.up"
                        )
                    }
                    .disabled(!hasPages)
                }
            }
            .comicGroupedFormStyle()
        } trailingFooter: {
            Button(l10n.done) { dismiss() }
                #if os(macOS)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.cancelAction)
                #endif
        }
        .onChange(of: store.isAppLocked) { _, locked in
            if locked { dismiss() }
        }
        #if os(iOS)
        .frame(minWidth: 320, idealWidth: 340, minHeight: 480)
        #endif
    }
}

// MARK: - Zoom-Lock Reset Pill

struct ReaderZoomLockBadge: View {
    @Environment(\.appL10n) private var l10n
    let zoomScale: CGFloat
    let onReset: () -> Void

    var body: some View {
        Button {
            ComicHaptics.lightImpact()
            onReset()
        } label: {
            Label(
                l10n.t(
                    en: "\(String(format: "%.1fx", zoomScale)) · Pan Locked · Reset",
                    zhHans: "\(String(format: "%.1fx", zoomScale)) · 缩放锁定 · 复位",
                    zhHant: "\(String(format: "%.1fx", zoomScale)) · 縮放鎖定 · 重設",
                    ja: "\(String(format: "%.1fx", zoomScale)) · 拡大固定 · リセット"
                ),
                systemImage: "arrow.down.right.and.arrow.up.left"
            )
            .font(.caption.monospacedDigit().weight(.semibold))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .buttonStyle(.plain)
        .comicGlassChrome(in: Capsule(), interactive: true)
        .accessibilityLabel(
            l10n.t(
                en: "Zoomed to \(String(format: "%.1f", zoomScale)) times. Tap to reset zoom.",
                zhHans: "当前缩放 \(String(format: "%.1f", zoomScale)) 倍，轻点复位。",
                zhHant: "目前縮放 \(String(format: "%.1f", zoomScale)) 倍，輕點重設。",
                ja: "\(String(format: "%.1f", zoomScale)) 倍に拡大中。タップしてリセット。"
            )
        )
    }
}

// MARK: - Bottom Liquid Glass Scrubber Bar + Thumbnail Jump Strip + Status HUD

struct ReaderBottomGlassBar: View {
    let gallery: GallerySummary
    let direction: ReadingDirection
    let firstPageAloneInSpread: Bool
    let previewThumbnails: [Int: GalleryPreviewThumbnail]
    let showStatusHUD: Bool
    let isOfflineLocal: Bool
    let l10n: L10n
    let currentPageIndex: Int
    let onJumpToPage: (Int) -> Void

    private var isRTL: Bool {
        direction.isRTL
    }

    var body: some View {
        VStack(spacing: 10) {
            ReaderThumbnailJumpStrip(
                gallery: gallery,
                isRTL: isRTL,
                previewThumbnails: previewThumbnails,
                l10n: l10n,
                currentPageIndex: currentPageIndex,
                onJumpToPage: onJumpToPage
            )

            HStack(spacing: 8) {
                Button {
                    stepPage(visualLeft: true)
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 34, height: 34)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isRTL ? "Next page" : "Previous page")

                ReaderRTLPageScrubber(
                    currentPageIndex: currentPageIndex,
                    pageCount: gallery.pageCount,
                    isRTL: isRTL,
                    onJumpToPage: onJumpToPage
                )

                Button {
                    stepPage(visualLeft: false)
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 34, height: 34)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isRTL ? "Previous page" : "Next page")
            }
            .disabled(gallery.pageCount < 2)

            if showStatusHUD {
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    HStack(spacing: 8) {
                        Text(isRTL
                             ? l10n.t(en: "p. \(gallery.pageCount) ← p. 1", zhHans: "第 \(gallery.pageCount) 页 ← 第 1 页", zhHant: "第 \(gallery.pageCount) 頁 ← 第 1 頁", ja: "\(gallery.pageCount)P ← 1P")
                             : l10n.t(en: "p. 1 → p. \(gallery.pageCount)", zhHans: "第 1 页 → 第 \(gallery.pageCount) 页", zhHant: "第 1 頁 → 第 \(gallery.pageCount) 頁", ja: "1P → \(gallery.pageCount)P"))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)

                        if isOfflineLocal {
                            Text(l10n.t(en: "· Offline", zhHans: "· 离线", zhHant: "· 離線", ja: "· オフライン"))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.green)
                        }

                        Spacer()

                        Text(l10n.t(
                            en: "Page \(currentPageIndex + 1) / \(gallery.pageCount)",
                            zhHans: "第 \(currentPageIndex + 1) / \(gallery.pageCount) 页",
                            zhHant: "第 \(currentPageIndex + 1) / \(gallery.pageCount) 頁",
                            ja: "\(currentPageIndex + 1) / \(gallery.pageCount) P"
                        ))
                            .font(.caption.monospacedDigit().weight(.semibold))

                        Text("·")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        Text(context.date, style: .time)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 6)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .comicGlassChrome(in: RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: false)
    }

    private func stepPage(visualLeft: Bool) {
        let delta: Int
        if visualLeft {
            delta = isRTL ? 1 : -1
        } else {
            delta = isRTL ? -1 : 1
        }
        let target: Int
        if direction.isDualPage {
            let slots = ReaderSlotBuilder.buildSlots(
                pageCount: gallery.pageCount,
                direction: direction,
                firstPageAlone: firstPageAloneInSpread
            )
            let currentSlotIdx = ReaderSlotBuilder.slotIndex(containing: currentPageIndex, in: slots)
            let nextSlotIdx = max(0, min(currentSlotIdx + delta, max(0, slots.count - 1)))
            target = slots.indices.contains(nextSlotIdx) ? slots[nextSlotIdx].primaryPageIndex : currentPageIndex
        } else {
            target = max(0, min(currentPageIndex + delta, max(0, gallery.pageCount - 1)))
        }
        if target != currentPageIndex {
            onJumpToPage(target)
            ComicHaptics.selection()
        }
    }
}

// MARK: - Compact Status HUD Pill (Shown When Full Chrome Is Hidden)

struct ReaderCompactStatusHUD: View {
    let currentPageIndex: Int
    let pageCount: Int
    let isOfflineLocal: Bool
    var isAutoReading: Bool = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            HStack(spacing: 6) {
                if isAutoReading {
                    Image(systemName: "play.circle.fill")
                        .font(.caption2)
                        .foregroundStyle(Color.accentColor)
                }
                if isOfflineLocal {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.caption2)
                        .foregroundStyle(.green)
                }
                Text("\(currentPageIndex + 1)/\(pageCount)")
                    .font(.caption2.monospacedDigit().weight(.semibold))
                Text("·")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(context.date, style: .time)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .comicGlassChrome(in: Capsule(), interactive: false)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

// MARK: - Thumbnail Jump Strip

private struct ReaderThumbnailJumpStrip: View {
    let gallery: GallerySummary
    let isRTL: Bool
    let previewThumbnails: [Int: GalleryPreviewThumbnail]
    let l10n: L10n
    let currentPageIndex: Int
    let onJumpToPage: (Int) -> Void

    private var orderedPages: [Int] {
        let range = Array(0..<max(0, gallery.pageCount))
        return isRTL ? range.reversed() : range
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 6) {
                    ForEach(orderedPages, id: \.self) { idx in
                        let isSelected = (idx == currentPageIndex)
                        Button {
                            onJumpToPage(idx)
                            ComicHaptics.selection()
                        } label: {
                            VStack(spacing: 4) {
                                EHPreviewThumbnailView(
                                    gallery: gallery,
                                    pageIndex: idx,
                                    thumbnail: previewThumbnails[idx]
                                )
                                .frame(width: 44, height: 60)
                                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .strokeBorder(isSelected ? Color.accentColor : Color.white.opacity(0.22), lineWidth: isSelected ? 2 : 0.75)
                                )

                                Text("\(idx + 1)")
                                    .font(.caption2.monospacedDigit().weight(isSelected ? .bold : .medium))
                                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                        .id(idx)
                        .accessibilityLabel(
                            l10n.t(
                                en: "Jump to page \(idx + 1)",
                                zhHans: "跳转到第 \(idx + 1) 页",
                                zhHant: "跳轉到第 \(idx + 1) 頁",
                                ja: "\(idx + 1) ページへ移動"
                            )
                        )
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 2)
                .padding(.vertical, 2)
            }
            .fixedSize(horizontal: false, vertical: true)
            .onAppear {
                proxy.scrollTo(currentPageIndex, anchor: .center)
            }
            .onChange(of: currentPageIndex) { _, newPage in
                proxy.scrollTo(newPage, anchor: .center)
            }
        }
    }
}

// MARK: - RTL-Aware Scrubber with Haptic Page Ticks & VoiceOver Adjustable Support

private struct ReaderRTLPageScrubber: View {
    let currentPageIndex: Int
    let pageCount: Int
    let isRTL: Bool
    let onJumpToPage: (Int) -> Void

    private var progress: Double {
        guard pageCount > 1 else { return 0 }
        return Double(min(max(0, currentPageIndex), pageCount - 1)) / Double(pageCount - 1)
    }

    var body: some View {
        GeometryReader { proxy in
            let width = max(1, proxy.size.width)
            let normalizedVisual = isRTL ? (1.0 - progress) : progress
            let thumbX = width * CGFloat(normalizedVisual)

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.18))
                    .frame(height: 6)

                if isRTL {
                    HStack(spacing: 0) {
                        Spacer(minLength: 0)
                        Capsule()
                            .fill(Color.accentColor)
                            .frame(width: max(6, width - thumbX), height: 6)
                    }
                } else {
                    Capsule()
                        .fill(Color.accentColor)
                        .frame(width: max(6, thumbX), height: 6)
                }

                Circle()
                    .fill(Color.white)
                    .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
                    .frame(width: 22, height: 22)
                    .offset(x: max(0, min(width - 22, thumbX - 11)))
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard pageCount > 1 else { return }
                        let rawFrac = max(0.0, min(1.0, Double(value.location.x / width)))
                        let logicalFrac = isRTL ? (1.0 - rawFrac) : rawFrac
                        selectPage(Int((logicalFrac * Double(pageCount - 1)).rounded()))
                    }
            )
        }
        .frame(height: 30)
        .accessibilityElement()
        .accessibilityLabel("Page scrubber")
        .accessibilityValue("Page \(currentPageIndex + 1) of \(pageCount)\(isRTL ? ", Right-to-Left" : "")")
        .accessibilityAdjustableAction { direction in
            guard pageCount > 1 else { return }
            switch direction {
            case .increment:
                selectPage(currentPageIndex + 1)
            case .decrement:
                selectPage(currentPageIndex - 1)
            @unknown default:
                break
            }
        }
        .disabled(pageCount < 2)
    }

    private func selectPage(_ target: Int) {
        guard (0..<pageCount).contains(target), target != currentPageIndex else { return }
        onJumpToPage(target)
        ComicHaptics.selection()
    }
}
