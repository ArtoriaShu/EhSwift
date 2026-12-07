#if os(macOS)
import ComicCore
import CoreGraphics
import CoreText
import ImageIO
import Observation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct MacComicReaderView: View {
    let source: MacReaderPageSource
    let loader: MacReaderPageLoader
    let readingDirection: ReadingDirection
    let separateLandscapeDirection: Bool
    let landscapeDirection: ReadingDirection
    let firstPageAloneInSpread: Bool
    let readerBackdrop: ReaderBackdrop
    let preloadAheadCount: Int
    let tapZonePreset: ReaderTapZonePreset
    let pageFitMode: ReaderPageFitMode
    let webtoonPageSpacing: Int
    @Binding var currentPageIndex: Int
    @Binding var isHUDVisible: Bool
    @Binding var activeZoomScale: CGFloat
    @Binding var isCurrentPageOffline: Bool
    @Binding var effectiveReadingDirection: ReadingDirection

    let sessionRevision: UInt64
    let jumpCommandID: Int
    let isInputSuspended: Bool
    let resetZoomToken: Int
    let reloadPageToken: Int
    let autoReadStepToken: Int
    let onUserDidDrag: () -> Void
    let onAutoReadReachedEnd: () -> Void
    let onDismiss: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appL10n) private var l10n
    @Environment(\.isEnabled) private var isEnabled
    @FocusState private var hasReaderFocus: Bool

    @State private var aspectRatios: [Int: CGFloat] = [:]
    @State private var offlinePages: [Int: MacReaderPageLoader.Key] = [:]
    @State private var pinchStartScale: CGFloat?
    @State private var webtoonReportsScroll = false
    @State private var webtoonNavigationToken = 0
    @State private var appliedWebtoonJump: WebtoonJump?
    @State private var webtoonZoomAnchor: MacReaderWebtoonZoomAnchor?
    @State private var scrollInteraction = MacReaderScrollInteraction()
    @State private var keyboardPan: MacReaderKeyboardPan?

    private var gallery: GallerySummary { source.gallery }
    private var pageSpacing: CGFloat { CGFloat(min(max(webtoonPageSpacing, 0), 32)) }

    var body: some View {
        GeometryReader { geometry in
            let viewport = geometry.size
            let direction = separateLandscapeDirection && viewport.height > 0 && viewport.width > viewport.height
                ? landscapeDirection : readingDirection
            let activePages = pageIndices(for: direction)
            let prefetch = upcomingPages(after: activePages.last).map { loader.key(for: source, index: $0) }
            let isOffline = !activePages.isEmpty && activePages.allSatisfy {
                offlinePages[$0] == loader.key(for: source, index: $0)
            }

            ZStack {
                backdrop
                if activePages.isEmpty {
                    ContentUnavailableView(
                        l10n.t(en: "No Pages", zhHans: "没有页面", zhHant: "沒有頁面", ja: "ページがありません"),
                        systemImage: "book.closed"
                    )
                    .foregroundStyle(readerForeground)
                } else if direction.isVertical {
                    webtoon(viewport: viewport)
                } else {
                    paged(viewport: viewport, direction: direction, pages: activePages)
                }
            }
            .contentShape(Rectangle())
            .gesture(clickGesture(in: viewport, direction: direction))
            .simultaneousGesture(magnifyGesture)
            .focusable()
            .focused($hasReaderFocus)
            .focusEffectDisabled()
            .defaultFocus($hasReaderFocus, !isInputSuspended)
            .onKeyPress { press in handleKey(press, direction: direction) }
            .accessibilityScrollAction { edge in
                guard !isInputSuspended else { return }
                switch edge {
                case .leading:
                    step(direction.isRTL ? 1 : -1, in: direction)
                case .trailing:
                    step(direction.isRTL ? -1 : 1, in: direction)
                case .top:
                    step(-1, in: direction)
                case .bottom:
                    step(1, in: direction)
                }
            }
            .onChange(of: direction, initial: true) { _, newDirection in
                effectiveReadingDirection = newDirection
                resetZoom(preservingWebtoonAnchor: false)
            }
            .onChange(of: currentPageIndex, initial: true) { _, index in
                let validIndex = clampedPage(index)
                if index != validIndex { currentPageIndex = validIndex }
            }
            .onChange(of: activePages.first) { _, _ in
                if !direction.isVertical { resetZoom(preservingWebtoonAnchor: false) }
            }
            .onChange(of: isOffline, initial: true) { _, offline in
                isCurrentPageOffline = offline
            }
            .onChange(of: sessionRevision) { _, revision in
                loader.discardPreviousSessions(keeping: revision)
                aspectRatios.removeAll()
                offlinePages.removeAll()
            }
            .onChange(of: isInputSuspended, initial: true) { _, suspended in
                hasReaderFocus = !suspended
            }
            .onChange(of: resetZoomToken) { _, _ in resetZoom() }
            .onChange(of: reloadPageToken) { _, _ in reload(activePages) }
            .onChange(of: autoReadStepToken) { _, _ in
                guard isEnabled, !isInputSuspended else { return }
                advanceAutoRead(in: direction)
            }
            .task(id: prefetch) {
                for key in prefetch {
                    if Task.isCancelled { break }
                    _ = try? await loader.load(source, key: key, priority: .utility)
                }
            }
        }
    }

    private func paged(viewport: CGSize, direction: ReadingDirection, pages: [Int]) -> some View {
        let orderedPages = direction.isRTL ? Array(pages.reversed()) : pages
        let gutter: CGFloat = pages.count > 1 ? 2 : 0
        let fullAspect = pages.map(aspectRatio(for:)).reduce(0, +)
        let fitWidth = max(1, viewport.width - gutter) / max(0.01, fullAspect)
        let fitHeight = max(1, viewport.height)
        let height = switch pageFitMode {
        case .fitScreen: min(fitWidth, fitHeight)
        case .fitWidth: fitWidth
        case .fitHeight: fitHeight
        }
        let scrollAnchor: UnitPoint = pageFitMode == .fitWidth ? .top : .center

        return MacReaderScrollSurface(
            canPan: activeZoomScale > 1.02,
            zoomScale: activeZoomScale,
            anchor: scrollAnchor,
            baseCanvasSize: CGSize(width: height * fullAspect + gutter, height: height),
            interaction: scrollInteraction,
            keyboardPan: keyboardPan,
            onUserDidDrag: onUserDidDrag
        ) {
            HStack(spacing: gutter * activeZoomScale) {
                ForEach(orderedPages, id: \.self) { index in
                    artwork(
                        index: index,
                        width: aspectRatio(for: index) * height * activeZoomScale,
                        height: height * activeZoomScale,
                        viewport: viewport
                    )
                }
            }
            .frame(minWidth: viewport.width, minHeight: viewport.height)
        }
        .id(pages.first)
    }

    private func webtoon(viewport: CGSize) -> some View {
        let width = max(1, viewport.width) * activeZoomScale
        let jump = WebtoonJump(hud: jumpCommandID, navigation: webtoonNavigationToken)

        return ScrollViewReader { proxy in
            MacReaderScrollSurface(
                canPan: activeZoomScale > 1.02,
                zoomScale: activeZoomScale,
                anchor: .top,
                interaction: scrollInteraction,
                keyboardPan: keyboardPan,
                webtoonZoomAnchor: webtoonZoomAnchor,
                onUserDidDrag: {
                    webtoonReportsScroll = true
                    onUserDidDrag()
                }
            ) {
                LazyVStack(spacing: pageSpacing) {
                    ForEach(0..<gallery.pageCount, id: \.self) { index in
                        artwork(index: index, width: width, height: width / aspectRatio(for: index), viewport: viewport)
                            .background {
                                GeometryReader { geometry in
                                    let frame = geometry.frame(in: .scrollView(axis: .vertical))
                                    Color.clear.preference(
                                        key: MacReaderVisiblePageKey.self,
                                        value: visiblePage(index: index, frame: frame, height: viewport.height)
                                    )
                                }
                            }
                            .id(index)
                    }
                }
                .scrollTargetLayout()
            }
            .onPreferenceChange(MacReaderVisiblePageKey.self) { page in
                scrollInteraction.visiblePage = page
                guard webtoonReportsScroll, appliedWebtoonJump == jump,
                      let page, page.index != currentPageIndex else { return }
                currentPageIndex = page.index
            }
            .onChange(of: jump, initial: true) { _, command in
                // Ignore intermediate layout preferences. The next user scroll resumes reporting.
                webtoonReportsScroll = false
                appliedWebtoonJump = command
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    proxy.scrollTo(clampedPage(currentPageIndex), anchor: .top)
                }
            }
        }
    }

    private func visiblePage(index: Int, frame: CGRect, height: CGFloat) -> MacReaderVisiblePage? {
        guard frame.maxY > 0, frame.minY < height else { return nil }
        let atStart = index == 0 && frame.minY >= -1
        let atEnd = index == gallery.pageCount - 1 && frame.maxY <= height + 1
        let midpoint = height / 2
        let distance = atStart || atEnd ? -1 : max(frame.minY - midpoint, midpoint - frame.maxY, 0)
        return MacReaderVisiblePage(index: index, frame: frame, distance: distance)
    }

    private func artwork(index: Int, width: CGFloat, height: CGFloat, viewport: CGSize) -> some View {
        let key = loader.key(for: source, index: index)
        return MacReaderArtwork(
            source: source,
            key: key,
            foreground: readerForeground,
            viewport: viewport,
            onResolved: { page in
                aspectRatios[index] = CGFloat(page.image.width) / CGFloat(page.image.height)
                if page.isOffline {
                    offlinePages[index] = key
                } else {
                    offlinePages[index] = nil
                }
            },
            onCleared: {
                offlinePages[index] = nil
            },
            onRetry: { reload([index]) },
            loader: loader
        )
        .id(key)
        .frame(width: max(1, width), height: max(1, height))
    }

    private var backdrop: Color {
        switch readerBackdrop {
        case .pureBlack: .black
        case .charcoal: Color(red: 0.11, green: 0.11, blue: 0.13)
        case .followSystem: .comicSystemBackground
        }
    }

    private var readerForeground: Color {
        readerBackdrop == .followSystem ? .primary : .white
    }

    private func aspectRatio(for index: Int) -> CGFloat {
        aspectRatios[index] ?? CGFloat(min(max(gallery.coverAspectRatio, 0.55), 1.45))
    }

    private func clampedPage(_ index: Int) -> Int {
        max(0, min(index, gallery.pageCount - 1))
    }

    private func spreadSlots(for direction: ReadingDirection) -> [ReaderPageSlot] {
        ReaderSlotBuilder.buildSlots(
            pageCount: gallery.pageCount,
            direction: direction,
            firstPageAlone: firstPageAloneInSpread
        )
    }

    private func pageIndices(for direction: ReadingDirection) -> [Int] {
        guard gallery.pageCount > 0 else { return [] }
        let index = clampedPage(currentPageIndex)
        guard direction.isDualPage else { return [index] }
        let slots = spreadSlots(for: direction)
        return slots[ReaderSlotBuilder.slotIndex(containing: index, in: slots)].pageIndices
    }

    private func upcomingPages(after index: Int?) -> [Int] {
        guard let index else { return [] }
        let first = index + 1
        let count = min(max(preloadAheadCount, 0), 8, gallery.pageCount - first)
        return Array(first..<(first + count))
    }

    private func step(_ delta: Int, in direction: ReadingDirection) {
        jump(to: clampedPage(currentPageIndex + delta), in: direction, step: delta)
    }

    private func jump(to index: Int, in direction: ReadingDirection, step: Int? = nil) {
        guard gallery.pageCount > 0 else { return }
        if direction.isDualPage {
            let slots = spreadSlots(for: direction)
            let slotIndex: Int
            if let step {
                let currentSlot = ReaderSlotBuilder.slotIndex(containing: currentPageIndex, in: slots)
                slotIndex = max(0, min(currentSlot + step, slots.count - 1))
                guard slotIndex != currentSlot else { return }
            } else {
                slotIndex = ReaderSlotBuilder.slotIndex(containing: index, in: slots)
            }
            currentPageIndex = slots[slotIndex].primaryPageIndex
        } else {
            let target = clampedPage(index)
            if direction.isVertical && (step == nil || target != currentPageIndex) {
                webtoonNavigationToken &+= 1
            }
            currentPageIndex = target
        }
    }

    private func advanceAutoRead(in direction: ReadingDirection) {
        step(1, in: direction)
        if (pageIndices(for: direction).last ?? 0) >= gallery.pageCount - 1 {
            onAutoReadReachedEnd()
        }
    }

    private func reload(_ pages: [Int]) {
        loader.reload(pages, source: source)
    }

    private func resetZoom(preservingWebtoonAnchor: Bool = true) {
        pinchStartScale = nil
        if preservingWebtoonAnchor {
            setZoom(1)
        } else {
            webtoonZoomAnchor = nil
            scrollInteraction.visiblePage = nil
            activeZoomScale = 1
        }
    }

    private func setZoom(_ scale: CGFloat) {
        let clampedScale = min(max(scale, 1), 5)
        guard clampedScale != activeZoomScale else { return }
        if effectiveReadingDirection.isVertical {
            if pinchStartScale == nil { captureWebtoonZoomAnchor() }
            webtoonReportsScroll = false
        }
        activeZoomScale = clampedScale
    }

    private func captureWebtoonZoomAnchor() {
        guard let page = scrollInteraction.visiblePage, page.frame.height > 0 else {
            webtoonZoomAnchor = nil
            return
        }
        let metrics = scrollInteraction.metrics
        let viewportY = min(max(metrics.viewport.height / 2, page.frame.minY), page.frame.maxY)
        webtoonZoomAnchor = MacReaderWebtoonZoomAnchor(
            pageIndex: page.index,
            pageStart: metrics.offset.y + page.frame.minY,
            fraction: (viewportY - page.frame.minY) / page.frame.height,
            pageHeight: page.frame.height,
            pageSpacing: pageSpacing,
            viewportY: viewportY,
            scale: activeZoomScale
        )
    }

    private func toggleZoom() {
        if effectiveReadingDirection.isVertical {
            setZoom(activeZoomScale > 1.02 ? 1 : 2.2)
        } else {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                setZoom(activeZoomScale > 1.02 ? 1 : 2.2)
            }
        }
    }

    private var magnifyGesture: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                guard isEnabled, !isInputSuspended, gallery.pageCount > 0 else { return }
                if pinchStartScale == nil {
                    if effectiveReadingDirection.isVertical { captureWebtoonZoomAnchor() }
                    pinchStartScale = activeZoomScale
                    onUserDidDrag()
                }
                setZoom((pinchStartScale ?? 1) * value.magnification)
            }
            .onEnded { _ in pinchStartScale = nil }
    }

    private func clickGesture(in viewport: CGSize, direction: ReadingDirection) -> some Gesture {
        SpatialTapGesture(count: 2)
            .exclusively(before: SpatialTapGesture())
            .onEnded { value in
                guard isEnabled, !isInputSuspended else { return }
                hasReaderFocus = true
                switch value {
                case .first:
                    if gallery.pageCount > 0 { toggleZoom() }
                case .second(let tap):
                    let x = tap.location.x / max(1, viewport.width)
                    let y = tap.location.y / max(1, viewport.height)
                    if let delta = clickStep(x: x, y: y, direction: direction) {
                        step(delta, in: direction)
                    } else {
                        isHUDVisible.toggle()
                    }
                }
            }
    }

    private func clickStep(x: CGFloat, y: CGFloat, direction: ReadingDirection) -> Int? {
        guard activeZoomScale <= 1.02 else { return nil }
        switch tapZonePreset {
        case .standard:
            if x < 0.25 { return direction.isRTL ? 1 : -1 }
            if x > 0.75 { return direction.isRTL ? -1 : 1 }
        case .oneHandedRight:
            if y > 0.68 || x > 0.65 { return 1 }
            if x < 0.28 { return -1 }
        case .oneHandedLeft:
            if y > 0.68 || x < 0.35 { return 1 }
            if x > 0.72 { return -1 }
        case .vertical:
            if y < 0.30 { return -1 }
            if y > 0.70 { return 1 }
        }
        return nil
    }

    private func handleKey(_ press: KeyPress, direction: ReadingDirection) -> KeyPress.Result {
        guard isEnabled, !isInputSuspended, press.modifiers.intersection([.command, .control, .option]).isEmpty else {
            return .ignored
        }
        if press.key == .escape {
            if press.phase == .down { onDismiss() }
            return .handled
        }
        guard gallery.pageCount > 0 else { return .ignored }

        let metrics = scrollInteraction.metrics
        if activeZoomScale > 1.02 || (direction.isVertical && metrics.contentSize.height > metrics.viewport.height + 1) {
            let distance: CGSize?
            switch press.key {
            case .leftArrow: distance = CGSize(width: -48, height: 0)
            case .rightArrow: distance = CGSize(width: 48, height: 0)
            case .upArrow: distance = CGSize(width: 0, height: -48)
            case .downArrow: distance = CGSize(width: 0, height: 48)
            case .space:
                let sign: CGFloat = press.modifiers.contains(.shift) ? -1 : 1
                distance = CGSize(width: 0, height: sign * metrics.viewport.height * 0.9)
            default: distance = nil
            }
            if let distance {
                keyboardPan = MacReaderKeyboardPan(distance: distance)
                return .handled
            }
        }

        switch press.key {
        case .leftArrow: step(direction.isRTL ? 1 : -1, in: direction)
        case .rightArrow: step(direction.isRTL ? -1 : 1, in: direction)
        case .upArrow: step(-1, in: direction)
        case .downArrow: step(1, in: direction)
        case .space: step(press.modifiers.contains(.shift) ? -1 : 1, in: direction)
        case .pageUp: step(-1, in: direction)
        case .pageDown: step(1, in: direction)
        case .home: jump(to: 0, in: direction)
        case .end: jump(to: gallery.pageCount - 1, in: direction)
        default:
            switch press.characters.lowercased() {
            case "[": step(-1, in: direction)
            case "]": step(1, in: direction)
            case "+", "=": setZoom(activeZoomScale * 1.25)
            case "-", "_": setZoom(activeZoomScale / 1.25)
            case "0": resetZoom()
            case "h":
                if press.phase == .down { isHUDVisible.toggle() }
            case "r":
                if press.phase == .down { reload(pageIndices(for: direction)) }
            default:
                return .ignored
            }
        }
        return .handled
    }

    private struct WebtoonJump: Equatable {
        let hud: Int
        let navigation: Int
    }
}

@MainActor
private struct MacReaderScrollSurface<Content: View>: View {
    let canPan: Bool
    let zoomScale: CGFloat
    let anchor: UnitPoint
    var baseCanvasSize: CGSize? = nil
    let interaction: MacReaderScrollInteraction
    let keyboardPan: MacReaderKeyboardPan?
    var webtoonZoomAnchor: MacReaderWebtoonZoomAnchor?
    let onUserDidDrag: () -> Void
    @ViewBuilder let content: () -> Content

    @State private var position = ScrollPosition()

    var body: some View {
        ScrollView([.horizontal, .vertical]) {
            content()
        }
        .defaultScrollAnchor(anchor, for: .initialOffset)
        .defaultScrollAnchor(baseCanvasSize == nil ? .top : .center, for: .alignment)
        .scrollPosition($position)
        .onScrollGeometryChange(for: MacReaderScrollMetrics.self) { geometry in
            MacReaderScrollMetrics(
                offset: CGPoint(
                    x: geometry.contentOffset.x + geometry.contentInsets.leading,
                    y: geometry.contentOffset.y + geometry.contentInsets.top
                ),
                viewport: geometry.containerSize,
                contentSize: geometry.contentSize
            )
        } action: { _, newMetrics in
            interaction.metrics = newMetrics
        }
        .onScrollPhaseChange { oldPhase, newPhase in
            if newPhase == .interacting && oldPhase != .interacting {
                onUserDidDrag()
            }
        }
        .onChange(of: position.isPositionedByUser) { _, positionedByUser in
            if positionedByUser { onUserDidDrag() }
        }
        .onChange(of: keyboardPan) { _, command in
            guard let command else { return }
            onUserDidDrag()
            let offset = interaction.metrics.offset
            scroll(to: CGPoint(x: offset.x + command.distance.width, y: offset.y + command.distance.height))
        }
        .onChange(of: zoomScale) { oldScale, newScale in
            let metrics = interaction.metrics
            let ratio = newScale / max(1, oldScale)
            let center = CGPoint(x: metrics.viewport.width / 2, y: metrics.viewport.height / 2)
            let insetX = max(0, center.x - (baseCanvasSize?.width ?? metrics.viewport.width) * oldScale / 2)
            let y: CGFloat
            if let baseCanvasSize {
                let insetY = max(0, center.y - baseCanvasSize.height * oldScale / 2)
                y = (metrics.offset.y + center.y - insetY) * ratio - center.y
            } else {
                y = webtoonZoomAnchor?.offset(at: newScale) ?? metrics.offset.y
            }
            scroll(to: CGPoint(x: (metrics.offset.x + center.x - insetX) * ratio - center.x, y: y))
        }
        .simultaneousGesture(panGesture, including: canPan ? .all : .subviews)
    }

    private var panGesture: some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                guard canPan else { return }
                if interaction.dragOrigin == nil {
                    interaction.dragOrigin = interaction.metrics.offset
                    onUserDidDrag()
                }
                guard let origin = interaction.dragOrigin else { return }
                scroll(to: CGPoint(
                    x: origin.x - value.translation.width,
                    y: origin.y - value.translation.height
                ))
            }
            .onEnded { _ in interaction.dragOrigin = nil }
    }

    private func scroll(to point: CGPoint) {
        position.scrollTo(point: CGPoint(x: max(0, point.x), y: max(0, point.y)))
    }
}

private struct MacReaderWebtoonZoomAnchor {
    let pageIndex: Int
    let pageStart: CGFloat
    let fraction: CGFloat
    let pageHeight: CGFloat
    let pageSpacing: CGFloat
    let viewportY: CGFloat
    let scale: CGFloat

    func offset(at newScale: CGFloat) -> CGFloat {
        // The page artwork scales, but the gaps before the anchored page stay fixed.
        let precedingSpacing = CGFloat(pageIndex) * pageSpacing
        let artworkOffset = pageStart - precedingSpacing + fraction * pageHeight
        return precedingSpacing + artworkOffset * newScale / scale - viewportY
    }
}

private struct MacReaderKeyboardPan: Equatable {
    let id = UUID()
    let distance: CGSize
}

private struct MacReaderScrollMetrics: Equatable {
    var offset: CGPoint = .zero
    var viewport: CGSize = .zero
    var contentSize: CGSize = .zero
}

@MainActor
private final class MacReaderScrollInteraction {
    var metrics = MacReaderScrollMetrics()
    var visiblePage: MacReaderVisiblePage?
    var dragOrigin: CGPoint?
}

private struct MacReaderVisiblePage: Equatable {
    let index: Int
    let frame: CGRect
    let distance: CGFloat
}

private struct MacReaderVisiblePageKey: PreferenceKey {
    static let defaultValue: MacReaderVisiblePage? = nil

    static func reduce(value: inout MacReaderVisiblePage?, nextValue: () -> MacReaderVisiblePage?) {
        guard let next = nextValue() else { return }
        if let current = value, current.distance <= next.distance { return }
        value = next
    }
}

@MainActor
private struct MacReaderArtwork: View {
    let source: MacReaderPageSource
    let key: MacReaderPageLoader.Key
    let foreground: Color
    let viewport: CGSize
    let onResolved: (MacReaderRenderedPage) -> Void
    let onCleared: () -> Void
    let onRetry: () -> Void
    let loader: MacReaderPageLoader

    @Environment(\.appL10n) private var l10n
    @State private var state: LoadState = .loading
    @State private var displayID = UUID()
    private var index: Int { key.index }

    var body: some View {
        GeometryReader { geometry in
            switch state {
            case .loading:
                ProgressView()
                    .controlSize(.small)
                    .tint(foreground)
                    .accessibilityLabel(l10n.t(
                        en: "Loading page \(index + 1)",
                        zhHans: "正在加载第 \(index + 1) 页",
                        zhHant: "正在載入第 \(index + 1) 頁",
                        ja: "\(index + 1) ページを読み込み中"
                    ))
                    .position(placeholderCenter(in: geometry))
            case .loaded(let page):
                Image(
                    page.image,
                    scale: 1,
                    label: Text(l10n.t(
                        en: "Page \(index + 1)",
                        zhHans: "第 \(index + 1) 页",
                        zhHant: "第 \(index + 1) 頁",
                        ja: "\(index + 1) ページ"
                    ))
                )
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: geometry.size.width, height: geometry.size.height)
            case .failed(let message):
                errorView(message)
                    .position(placeholderCenter(in: geometry))
            }
        }
        .foregroundStyle(foreground)
        .task(id: key) {
            state = .loading
            do {
                let page = try await loader.load(source, key: key)
                try loader.checkCurrent(key, source: source)
                loader.show(page, for: key, displayID: displayID)
                state = .loaded(page)
                onResolved(page)
            } catch {
                guard (try? loader.checkCurrent(key, source: source)) != nil else { return }
                onCleared()
                if let error = error as? ComicServiceError {
                    state = .failed(l10n.serviceErrorMessage(error))
                } else {
                    state = .failed(LogRedactor.redact(error.localizedDescription))
                }
            }
        }
        .onDisappear {
            // A lazy stack can retain the row after scrolling it offscreen.
            loader.hide(key, displayID: displayID)
            onCleared()
            state = .loading
        }
    }

    private func placeholderCenter(in geometry: GeometryProxy) -> CGPoint {
        let frame = geometry.frame(in: .scrollView)
        let visible = frame.intersection(CGRect(origin: .zero, size: viewport))
        guard !visible.isEmpty else {
            return CGPoint(x: geometry.size.width / 2, y: geometry.size.height / 2)
        }
        return CGPoint(x: visible.midX - frame.minX, y: visible.midY - frame.minY)
    }

    private func errorView(_ message: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle")
                .font(.title2.weight(.medium))
                .accessibilityHidden(true)
            Text(message)
                .font(.callout)
                .multilineTextAlignment(.center)
                .foregroundStyle(foreground.opacity(0.85))
            Button(action: onRetry) {
                Label(
                    l10n.t(en: "Retry", zhHans: "重试", zhHant: "重試", ja: "再試行"),
                    systemImage: "arrow.clockwise"
                )
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(16)
        .frame(maxWidth: 320)
    }

    private enum LoadState {
        case loading
        case loaded(MacReaderRenderedPage)
        case failed(String)
    }
}

@MainActor
@Observable
final class MacReaderPageLoader {
    struct Key: Hashable, Sendable {
        let source: MacReaderPageSource.Identity
        let index: Int
        let reloadID: UUID?

        fileprivate var page: Page {
            Page(galleryID: source.galleryID, index: index, sessionRevision: source.sessionRevision)
        }
    }

    fileprivate struct Page: Hashable {
        let galleryID: String
        let index: Int
        let sessionRevision: UInt64
    }

    private struct Flight {
        let id = UUID()
        let task: Task<MacReaderRenderedPage, Error>
        var clients: Set<UUID>
    }

    private var reloads: [Page: UUID] = [:]
    @ObservationIgnored private var flights: [Key: Flight] = [:]
    @ObservationIgnored private var corruptLocalPages: Set<Page> = []
    @ObservationIgnored private var displayed: [Key: (id: UUID, page: MacReaderRenderedPage)] = [:]

    func key(for source: MacReaderPageSource, index: Int) -> Key {
        let page = Page(galleryID: source.gallery.id, index: index, sessionRevision: source.sessionRevision)
        return Key(source: source.identity, index: index, reloadID: reloads[page])
    }

    func checkCurrent(_ key: Key, source: MacReaderPageSource) throws {
        try Task.checkCancellation()
        guard source.isSessionCurrent(), key == self.key(for: source, index: key.index) else {
            throw CancellationError()
        }
    }

    func show(_ page: MacReaderRenderedPage, for key: Key, displayID: UUID) {
        displayed[key] = (displayID, page)
    }

    func hide(_ key: Key, displayID: UUID) {
        if displayed[key]?.id == displayID { displayed[key] = nil }
    }

    func pageForExport(_ source: MacReaderPageSource, index: Int) async throws -> MacReaderRenderedPage {
        let key = key(for: source, index: index)
        try checkCurrent(key, source: source)
        if let page = displayed[key]?.page { return page }
        return try await load(source, key: key)
    }

    func load(
        _ source: MacReaderPageSource,
        key: Key,
        priority: TaskPriority = .userInitiated
    ) async throws -> MacReaderRenderedPage {
        try checkCurrent(key, source: source)
        if let page = displayed[key]?.page { return page }
        let client = UUID()
        let flight: Flight
        if var existing = flights[key] {
            existing.clients.insert(client)
            flights[key] = existing
            flight = existing
        } else {
            let task = Task(priority: priority) {
                try await source.loadPage(
                    key: key,
                    skipLocal: corruptLocalPages.contains(key.page),
                    priority: priority,
                    validate: { try self.checkCurrent(key, source: source) },
                    onCorruptLocal: { self.corruptLocalPages.insert(key.page) }
                )
            }
            flight = Flight(task: task, clients: [client])
            flights[key] = flight
        }

        return try await withTaskCancellationHandler {
            defer { release(key: key, flightID: flight.id, client: client) }
            let page = try await flight.task.value
            try checkCurrent(key, source: source)
            return page
        } onCancel: {
            Task { @MainActor in
                self.release(key: key, flightID: flight.id, client: client)
            }
        }
    }

    func reload(_ indices: [Int], source: MacReaderPageSource) {
        for index in indices {
            let page = key(for: source, index: index).page
            reloads[page] = UUID()
            discard { $0.page == page }
        }
    }

    func discardPreviousSessions(keeping revision: UInt64) {
        discard { $0.source.sessionRevision != revision }
        reloads = reloads.filter { $0.key.sessionRevision == revision }
        corruptLocalPages = corruptLocalPages.filter { $0.sessionRevision == revision }
    }

    private func discard(where shouldDiscard: (Key) -> Bool) {
        displayed = displayed.filter { !shouldDiscard($0.key) }
        for key in flights.keys.filter(shouldDiscard) {
            flights.removeValue(forKey: key)?.task.cancel()
        }
    }

    private func release(key: Key, flightID: UUID, client: UUID) {
        guard var flight = flights[key], flight.id == flightID else { return }
        flight.clients.remove(client)
        if flight.clients.isEmpty {
            flights.removeValue(forKey: key)
            flight.task.cancel()
        } else {
            flights[key] = flight
        }
    }
}

struct MacReaderRenderedPage: Sendable {
    let image: CGImage
    let isOffline: Bool

    nonisolated func pngData() -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}

@MainActor
final class ReaderRenderedImageCache {
    static let shared = ReaderRenderedImageCache()
    private let images = NSCache<NSString, CGImage>()
    private(set) var generation = UUID()

    private init() {
        images.countLimit = 24
        images.totalCostLimit = 96 * 1024 * 1024
    }

    func image(for key: MacReaderPageLoader.Key) -> CGImage? {
        images.object(forKey: cacheKey(key))
    }

    func store(_ image: CGImage, for key: MacReaderPageLoader.Key) {
        images.setObject(
            image,
            forKey: cacheKey(key),
            cost: image.bytesPerRow * image.height
        )
    }

    func removeAll() {
        generation = UUID()
        images.removeAllObjects()
    }

    private func cacheKey(_ key: MacReaderPageLoader.Key) -> NSString {
        let source = key.source
        let reload = key.reloadID?.uuidString ?? ""
        return "\(source.sessionRevision):\(source.mode.rawValue):\(source.original):\(key.index):\(reload):\(source.galleryID)" as NSString
    }
}

struct MacReaderPageSource: Sendable {
    struct Identity: Hashable, Sendable {
        let galleryID: String
        let mode: ServiceMode
        let original: Bool
        let sessionRevision: UInt64
    }

    let gallery: GallerySummary
    let preferOriginal: Bool
    let sessionRevision: UInt64
    let pageCache: BoundedPageCache
    let downloadEngine: OfflineDownloadEngine
    let service: any ComicServiceProtocol
    let fetchPageWithOptions: (@Sendable (Int, Bool, Bool) async throws -> ComicPageAsset)?
    let isSessionCurrent: @MainActor @Sendable () -> Bool

    var identity: Identity {
        Identity(galleryID: gallery.id, mode: service.mode, original: preferOriginal, sessionRevision: sessionRevision)
    }

    @MainActor
    fileprivate func loadPage(
        key: MacReaderPageLoader.Key,
        skipLocal: Bool,
        priority: TaskPriority,
        validate: () throws -> Void,
        onCorruptLocal: () -> Void
    ) async throws -> MacReaderRenderedPage {
        try validate()
        let index = key.index
        let reloadAlternate = key.reloadID != nil
        let renderedCache = ReaderRenderedImageCache.shared
        let generation = renderedCache.generation

        if !reloadAlternate, !skipLocal {
            let offline = await downloadEngine.localPageAsset(galleryID: gallery.id, pageIndex: index)
            try validate()
            if let offline, let image = try await decode(offline, priority: priority) {
                try validate()
                return MacReaderRenderedPage(image: image, isOffline: true)
            }
            try validate()
            if offline != nil { onCorruptLocal() }
        }
        if let image = renderedCache.image(for: key) {
            return MacReaderRenderedPage(image: image, isOffline: false)
        }
        if reloadAlternate {
            await pageCache.invalidatePage(galleryID: gallery.id, pageIndex: index)
            try validate()
        }

        let asset: ComicPageAsset
        if (reloadAlternate || preferOriginal), let fetchPageWithOptions {
            // The encoded cache has a single variant per page. Keep originals and alternate reloads separate.
            asset = try await fetchPageWithOptions(index, reloadAlternate, preferOriginal)
        } else {
            let cacheService: any ComicServiceProtocol
            if let fetchPageWithOptions {
                cacheService = MacReaderCacheService(base: service, fetch: fetchPageWithOptions)
            } else {
                cacheService = service
            }
            asset = try await pageCache.page(
                galleryID: gallery.id,
                pageIndex: index,
                totalPages: gallery.pageCount,
                preloadAhead: 0,
                service: cacheService
            )
        }

        try validate()
        guard let image = try await decode(asset, priority: priority) else {
            throw ComicServiceError.corruptImage(pageIndex: index)
        }
        try validate()
        if generation == renderedCache.generation {
            renderedCache.store(image, for: key)
        }
        return MacReaderRenderedPage(image: image, isOffline: false)
    }

    nonisolated private func decode(_ asset: ComicPageAsset, priority: TaskPriority) async throws -> CGImage? {
        try Task.checkCancellation()
        let allowSynthetic = service.mode == .mockSanitized || gallery.token.hasPrefix("mocktok")
        let pixelLimit = preferOriginal ? 4096 : 2400
        let decode = Task.detached(priority: priority) { () -> CGImage? in
            guard !Task.isCancelled else { return nil }
            if let image = ComicPlatform.decodeCGImage(from: asset.data, maxPixelSize: pixelLimit) {
                return image
            }
            guard allowSynthetic, asset.data.starts(with: "<svg ".utf8),
                  XMLParser(data: asset.data).parse() else { return nil }
            return MacReaderSyntheticPage.render(gallery: gallery, index: asset.pageIndex)
        }
        let image = await withTaskCancellationHandler {
            await decode.value
        } onCancel: {
            decode.cancel()
        }
        try Task.checkCancellation()
        return image
    }
}

private struct MacReaderCacheService: ComicServiceProtocol {
    let base: any ComicServiceProtocol
    let fetch: @Sendable (Int, Bool, Bool) async throws -> ComicPageAsset

    var mode: ServiceMode { base.mode }
    var favoriteCategories: [FavoriteCategory] { get async { await base.favoriteCategories } }

    func fetchPageAsset(galleryID: String, pageIndex: Int) async throws -> ComicPageAsset {
        try await fetch(pageIndex, false, false)
    }

    func fetchDetail(galleryID: String) async throws -> GalleryDetail {
        try await base.fetchDetail(galleryID: galleryID)
    }

    func fetchGalleries(
        source: FeedSource,
        filter: SearchFilter,
        toplistTimeframe: ToplistTimeframe,
        cursor: String?,
        pageSize: Int,
        blockRules: [ContentBlockRule]
    ) async throws -> GalleryPageResult {
        try await base.fetchGalleries(
            source: source,
            filter: filter,
            toplistTimeframe: toplistTimeframe,
            cursor: cursor,
            pageSize: pageSize,
            blockRules: blockRules
        )
    }
}

private enum MacReaderSyntheticPage {
    nonisolated static func render(gallery: GallerySummary, index: Int) -> CGImage? {
        let width = 1000
        let height = Int(CGFloat(width) / min(max(gallery.coverAspectRatio, 0.5), 1.45))
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }

        let page = CGRect(x: 0, y: 0, width: width, height: height)
        let ink = CGColor(gray: 0.12, alpha: 1)
        let paper = CGColor(srgbRed: 0.98, green: 0.96, blue: 0.92, alpha: 1)
        let primary = color(gallery.coverPalette.first, fallback: 0x1B3B6F)
        let secondary = color(gallery.coverPalette.dropFirst().first, fallback: 0x4E9AF1)
        context.setFillColor(paper)
        context.fill(page)

        let margin: CGFloat = 42
        let gutter: CGFloat = 17
        let panelArea = page.insetBy(dx: margin, dy: 72)
        let splitHeight = panelArea.height * (index.isMultiple(of: 2) ? 0.42 : 0.58)
        let bottom = CGRect(x: panelArea.minX, y: panelArea.minY, width: panelArea.width, height: splitHeight)
        let top = CGRect(
            x: panelArea.minX,
            y: bottom.maxY + gutter,
            width: panelArea.width,
            height: panelArea.maxY - bottom.maxY - gutter
        )
        let halfWidth = (bottom.width - gutter) / 2
        let panels = [
            top,
            CGRect(x: bottom.minX, y: bottom.minY, width: halfWidth, height: bottom.height),
            CGRect(x: bottom.minX + halfWidth + gutter, y: bottom.minY, width: halfWidth, height: bottom.height)
        ]

        for (offset, panel) in panels.enumerated() {
            context.saveGState()
            context.clip(to: panel)
            context.setFillColor((offset == 1 ? secondary : primary).copy(alpha: 0.76) ?? primary)
            context.fill(panel)

            let horizon = panel.minY + panel.height * 0.34
            let radius = min(panel.width, panel.height) * 0.23
            let phase = CGFloat((index % 7) + offset) / 10
            let centerX = panel.minX + panel.width * (0.24 + phase * 0.56)
            context.setFillColor(paper.copy(alpha: 0.78) ?? paper)
            context.fillEllipse(in: CGRect(x: centerX - radius, y: horizon, width: radius * 2, height: radius * 2))

            for ridge in 0..<3 {
                let rise = CGFloat(ridge + 1) * panel.height * 0.10
                context.setFillColor(ink.copy(alpha: 0.28 + CGFloat(ridge) * 0.16) ?? ink)
                context.move(to: CGPoint(x: panel.minX, y: panel.minY))
                context.addLine(to: CGPoint(x: panel.minX, y: horizon))
                context.addLine(to: CGPoint(x: panel.minX + panel.width * 0.24, y: horizon + rise))
                context.addLine(to: CGPoint(x: panel.midX + panel.width * 0.19, y: horizon - rise * 0.42))
                context.addLine(to: CGPoint(x: panel.maxX, y: horizon + rise * 0.64))
                context.addLine(to: CGPoint(x: panel.maxX, y: panel.minY))
                context.closePath()
                context.fillPath()
            }
            context.restoreGState()
            context.setLineWidth(4)
            context.setStrokeColor(ink)
            context.stroke(panel)
        }

        drawText(String(gallery.title.prefix(52)), at: CGPoint(x: margin, y: page.maxY - 48), in: context, color: ink)
        drawText(
            "\(gallery.category.displayName.uppercased())  ·  \(gallery.language.uppercased())  ·  \(index + 1)/\(gallery.pageCount)",
            at: CGPoint(x: margin, y: 34),
            in: context,
            color: ink
        )
        return context.makeImage()
    }

    nonisolated private static func drawText(_ text: String, at point: CGPoint, in context: CGContext, color: CGColor) {
        let font = CTFontCreateWithName("Menlo-Bold" as CFString, 20, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        context.textPosition = point
        CTLineDraw(line, context)
    }

    nonisolated private static func color(_ hex: String?, fallback: UInt32) -> CGColor {
        let digits = hex?.trimmingCharacters(in: CharacterSet(charactersIn: "#")) ?? ""
        let rgb = UInt32(digits, radix: 16) ?? fallback
        return CGColor(
            srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255,
            green: CGFloat((rgb >> 8) & 0xFF) / 255,
            blue: CGFloat(rgb & 0xFF) / 255,
            alpha: 1
        )
    }
}
#endif
