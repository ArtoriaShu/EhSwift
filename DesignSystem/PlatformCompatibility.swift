import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

// MARK: - Cross-Platform Semantic Colors

public extension Color {
    static var comicSystemBackground: Color {
        #if os(iOS)
        Color(uiColor: .systemBackground)
        #elseif os(macOS)
        Color(nsColor: .windowBackgroundColor)
        #endif
    }

    static var comicSecondarySystemBackground: Color {
        #if os(iOS)
        Color(uiColor: .secondarySystemBackground)
        #elseif os(macOS)
        Color(nsColor: .controlBackgroundColor)
        #endif
    }

    static var comicTertiarySystemBackground: Color {
        #if os(iOS)
        Color(uiColor: .tertiarySystemBackground)
        #elseif os(macOS)
        Color(nsColor: .underPageBackgroundColor)
        #endif
    }

    static var comicSystemGroupedBackground: Color {
        #if os(iOS)
        Color(uiColor: .systemGroupedBackground)
        #elseif os(macOS)
        Color(nsColor: .windowBackgroundColor)
        #endif
    }

    static var comicSecondarySystemGroupedBackground: Color {
        #if os(iOS)
        Color(uiColor: .secondarySystemGroupedBackground)
        #elseif os(macOS)
        Color(nsColor: .controlBackgroundColor)
        #endif
    }

    static var comicTertiarySystemGroupedBackground: Color {
        #if os(iOS)
        Color(uiColor: .tertiarySystemGroupedBackground)
        #elseif os(macOS)
        Color(nsColor: .underPageBackgroundColor)
        #endif
    }

    static var comicSystemFill: Color {
        #if os(iOS)
        Color(uiColor: .systemFill)
        #elseif os(macOS)
        Color(nsColor: .unemphasizedSelectedContentBackgroundColor)
        #endif
    }

    static var comicSecondarySystemFill: Color {
        #if os(iOS)
        Color(uiColor: .secondarySystemFill)
        #elseif os(macOS)
        Color(nsColor: .quaternaryLabelColor).opacity(0.35)
        #endif
    }

    static var comicTertiarySystemFill: Color {
        #if os(iOS)
        Color(uiColor: .tertiarySystemFill)
        #elseif os(macOS)
        Color(nsColor: .quaternaryLabelColor).opacity(0.28)
        #endif
    }

    static var comicQuaternarySystemFill: Color {
        #if os(iOS)
        Color(uiColor: .quaternarySystemFill)
        #elseif os(macOS)
        Color(nsColor: .quaternaryLabelColor).opacity(0.18)
        #endif
    }

    static var comicSeparator: Color {
        #if os(iOS)
        Color(uiColor: .separator)
        #elseif os(macOS)
        Color(nsColor: .separatorColor)
        #endif
    }

    static var comicOpaqueSeparator: Color {
        #if os(iOS)
        Color(uiColor: .opaqueSeparator)
        #elseif os(macOS)
        Color(nsColor: .gridColor)
        #endif
    }

    static var comicLabel: Color {
        #if os(iOS)
        Color(uiColor: .label)
        #elseif os(macOS)
        Color(nsColor: .labelColor)
        #endif
    }

    static var comicSecondaryLabel: Color {
        #if os(iOS)
        Color(uiColor: .secondaryLabel)
        #elseif os(macOS)
        Color(nsColor: .secondaryLabelColor)
        #endif
    }
}

// MARK: - Platform Result & Error Types

public enum ComicSaveFileResult: Equatable, Sendable {
    case saved(URL)
    case cancelled
    case failed(String)
}

public enum ComicImageSearchEncodingError: Error, LocalizedError, Sendable {
    case inputTooLarge(maxBytes: Int)
    case unsupportedImageFormat
    case encodingFailed

    public var errorDescription: String? {
        switch self {
        case .inputTooLarge(let maxBytes):
            let mb = max(1, maxBytes / (1024 * 1024))
            return "Selected image exceeds the \(mb) MB limit."
        case .unsupportedImageFormat:
            return "Could not decode the selected image."
        case .encodingFailed:
            return "Failed to encode the selected image as JPEG."
        }
    }
}

// MARK: - Platform Utilities (Pasteboard, ImageIO, File Operations)

public enum ComicPlatform {
    public static var isMacOS: Bool {
        #if os(macOS)
        return true
        #else
        return false
        #endif
    }

    @MainActor
    public static func copyToPasteboard(_ text: String) {
        #if os(iOS)
        UIPasteboard.general.string = text
        #elseif os(macOS)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        #endif
    }

    @MainActor
    public static func dismissKeyboard() {
        #if os(iOS)
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        #endif
    }

    /// Decodes a `CGImage` from encoded image data.
    /// When `maxPixelSize` is provided, strictly returns a bounded, EXIF-oriented thumbnail without
    /// silently falling back to an unbounded full-resolution decode.
    public static func decodeCGImage(from data: Data, maxPixelSize: Int? = nil) -> CGImage? {
        let cfData = data as CFData
        guard let source = CGImageSourceCreateWithData(cfData, nil) else {
            return nil
        }
        if let maxPixelSize, maxPixelSize > 0 {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        }
        let options: [CFString: Any] = [
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateImageAtIndex(source, 0, options as CFDictionary)
    }

    /// Encodes image data for reverse image search while preserving EXIF orientation.
    /// On iOS, preserves the exact `UIImage` JPEG re-encoding path; on macOS, enforces input size
    /// and pixel dimension bounds with EXIF transform applied.
    public static func prepareImageSearchJPEGData(
        from rawData: Data,
        maxInputBytes: Int = 25 * 1024 * 1024,
        maxPixelSize: Int = 2048,
        compressionQuality: CGFloat = 0.9
    ) throws -> Data {
        #if os(iOS)
        if let uiImage = UIImage(data: rawData),
           let jpeg = uiImage.jpegData(compressionQuality: compressionQuality) {
            return jpeg
        }
        guard !rawData.isEmpty else {
            throw ComicImageSearchEncodingError.unsupportedImageFormat
        }
        return rawData
        #else
        guard rawData.count <= maxInputBytes else {
            throw ComicImageSearchEncodingError.inputTooLarge(maxBytes: maxInputBytes)
        }
        guard let cgImage = decodeCGImage(from: rawData, maxPixelSize: maxPixelSize) else {
            throw ComicImageSearchEncodingError.unsupportedImageFormat
        }
        let mutableData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            mutableData,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            throw ComicImageSearchEncodingError.encodingFailed
        }
        let options: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: compressionQuality
        ]
        CGImageDestinationAddImage(destination, cgImage, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw ComicImageSearchEncodingError.encodingFailed
        }
        return mutableData as Data
        #endif
    }

    public static func encodeJPEGData(from rawData: Data, compressionQuality: CGFloat = 0.9) -> Data {
        (try? prepareImageSearchJPEGData(from: rawData, compressionQuality: compressionQuality)) ?? rawData
    }

    #if os(macOS)
    @MainActor
    public static var isExportAuthorized: (@MainActor () -> Bool)?

    @MainActor
    private static weak var activeSavePanel: NSSavePanel?

    @MainActor
    public static func cancelActiveSavePanels() {
        activeSavePanel?.cancel(nil)
        activeSavePanel = nil
    }

    @MainActor
    public static func revealInFinder(url: URL) {
        if let auth = isExportAuthorized, !auth() { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @MainActor
    @discardableResult
    public static func saveFileWithPanel(from sourceURL: URL, suggestedFileName: String? = nil) -> ComicSaveFileResult {
        if let auth = isExportAuthorized, !auth() {
            return .cancelled
        }
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = suggestedFileName ?? sourceURL.lastPathComponent
        activeSavePanel = panel
        defer {
            if activeSavePanel === panel {
                activeSavePanel = nil
            }
        }
        guard panel.runModal() == .OK, let destinationURL = panel.url else {
            return .cancelled
        }
        if let auth = isExportAuthorized, !auth() {
            return .cancelled
        }

        let resolvedSource = sourceURL.resolvingSymlinksInPath().standardizedFileURL
        let resolvedDest = destinationURL.resolvingSymlinksInPath().standardizedFileURL
        if resolvedSource == resolvedDest {
            return .failed("Destination cannot be the same as the source file.")
        }

        let fm = FileManager.default
        guard fm.fileExists(atPath: resolvedSource.path) else {
            return .failed("Source file is no longer available.")
        }

        do {
            // Stage on the destination volume first, then atomically replace or move into place.
            let stagingDir = try fm.url(
                for: .itemReplacementDirectory,
                in: .userDomainMask,
                appropriateFor: destinationURL,
                create: true
            )
            defer { try? fm.removeItem(at: stagingDir) }

            let stagedFile = stagingDir.appendingPathComponent(destinationURL.lastPathComponent)
            try fm.copyItem(at: resolvedSource, to: stagedFile)

            if fm.fileExists(atPath: destinationURL.path) {
                _ = try fm.replaceItemAt(destinationURL, withItemAt: stagedFile)
            } else {
                try fm.moveItem(at: stagedFile, to: destinationURL)
            }
            return .saved(destinationURL)
        } catch {
            return .failed(error.localizedDescription)
        }
    }
    #endif
}

// MARK: - Cross-Platform Share Sheet

#if os(iOS)
public struct ComicShareSheet: UIViewControllerRepresentable {
    public let activityItems: [Any]

    public init(activityItems: [Any]) {
        self.activityItems = activityItems
    }

    public func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    public func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
#elseif os(macOS)
public struct ComicShareSheet: View {
    public let activityItems: [Any]
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appL10n) private var l10n
    @State private var statusMessage: String? = nil
    @State private var isStatusError: Bool = false

    public init(activityItems: [Any]) {
        self.activityItems = activityItems
    }

    private var fileURLs: [URL] {
        activityItems.compactMap { item in
            guard let url = item as? URL, url.isFileURL else { return nil }
            return url
        }
    }

    private var webURLs: [URL] {
        activityItems.compactMap { item in
            guard let url = item as? URL, !url.isFileURL else { return nil }
            return url
        }
    }

    private var textItems: [String] {
        activityItems.compactMap { $0 as? String }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Image(systemName: "square.and.arrow.up")
                    .font(.title2)
                    .foregroundStyle(Color.accentColor)
                Text(l10n.t(en: "Share / Export", zhHans: "分享与导出", zhHant: "分享與匯出", ja: "共有・書き出し"))
                    .font(.headline)
                Spacer()
                Button(l10n.done) { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }

            Divider()

            if let fileURL = fileURLs.first {
                VStack(alignment: .leading, spacing: 6) {
                    Text(fileURL.lastPathComponent)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                    Text(fileURL.path)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.comicSecondarySystemBackground, in: RoundedRectangle(cornerRadius: 8))

                HStack(spacing: 10) {
                    Button {
                        switch ComicPlatform.saveFileWithPanel(from: fileURL) {
                        case .saved(let savedURL):
                            isStatusError = false
                            statusMessage = l10n.t(
                                en: "Saved to \(savedURL.lastPathComponent)",
                                zhHans: "已保存到 \(savedURL.lastPathComponent)",
                                zhHant: "已儲存至 \(savedURL.lastPathComponent)",
                                ja: "\(savedURL.lastPathComponent) に保存しました"
                            )
                        case .cancelled:
                            break
                        case .failed(let reason):
                            isStatusError = true
                            statusMessage = l10n.t(
                                en: "Save failed: \(reason)",
                                zhHans: "保存失败：\(reason)",
                                zhHant: "儲存失敗：\(reason)",
                                ja: "保存に失敗しました：\(reason)"
                            )
                        }
                    } label: {
                        Label(
                            l10n.t(en: "Save As…", zhHans: "另存为…", zhHant: "另存新檔…", ja: "別名で保存…"),
                            systemImage: "square.and.arrow.down"
                        )
                    }
                    .buttonStyle(.borderedProminent)

                    Button {
                        ComicPlatform.revealInFinder(url: fileURL)
                    } label: {
                        Label(
                            l10n.t(en: "Reveal in Finder", zhHans: "在访达中显示", zhHant: "在 Finder 中顯示", ja: "Finder で表示"),
                            systemImage: "folder"
                        )
                    }
                    .buttonStyle(.bordered)

                    ShareLink(item: fileURL) {
                        Label(
                            l10n.t(en: "System Share", zhHans: "系统分享", zhHant: "系統分享", ja: "共有"),
                            systemImage: "square.and.arrow.up"
                        )
                    }
                    .buttonStyle(.bordered)
                }
            } else if let webURL = webURLs.first {
                Text(webURL.absoluteString)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.comicSecondarySystemBackground, in: RoundedRectangle(cornerRadius: 8))

                HStack(spacing: 10) {
                    Button {
                        ComicPlatform.copyToPasteboard(webURL.absoluteString)
                        isStatusError = false
                        statusMessage = l10n.t(en: "Copied to clipboard", zhHans: "已复制到剪贴板", zhHant: "已複製到剪貼簿", ja: "クリップボードにコピーしました")
                    } label: {
                        Label(
                            l10n.t(en: "Copy Link", zhHans: "复制链接", zhHant: "複製連結", ja: "リンクをコピー"),
                            systemImage: "doc.on.doc"
                        )
                    }
                    .buttonStyle(.borderedProminent)

                    ShareLink(item: webURL) {
                        Label(
                            l10n.t(en: "System Share", zhHans: "系统分享", zhHant: "系統分享", ja: "共有"),
                            systemImage: "square.and.arrow.up"
                        )
                    }
                    .buttonStyle(.bordered)
                }
            } else if let text = textItems.first {
                ScrollView {
                    Text(text)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 160)
                .padding(10)
                .background(Color.comicSecondarySystemBackground, in: RoundedRectangle(cornerRadius: 8))

                HStack(spacing: 10) {
                    Button {
                        ComicPlatform.copyToPasteboard(text)
                        isStatusError = false
                        statusMessage = l10n.t(en: "Copied to clipboard", zhHans: "已复制到剪贴板", zhHant: "已複製到剪貼簿", ja: "クリップボードにコピーしました")
                    } label: {
                        Label(
                            l10n.t(en: "Copy Text", zhHans: "复制文本", zhHant: "複製文字", ja: "テキストをコピー"),
                            systemImage: "doc.on.doc"
                        )
                    }
                    .buttonStyle(.borderedProminent)

                    ShareLink(item: text) {
                        Label(
                            l10n.t(en: "System Share", zhHans: "系统分享", zhHant: "系統分享", ja: "共有"),
                            systemImage: "square.and.arrow.up"
                        )
                    }
                    .buttonStyle(.bordered)
                }
            }

            if let statusMessage {
                Text(statusMessage)
                    .font(.caption)
                    .foregroundStyle(isStatusError ? Color.red : Color.secondary)
            }
        }
        .padding(20)
        .frame(minWidth: 420, idealWidth: 480)
    }
}
#endif

// MARK: - Cross-Platform Toolbar Placements & SwiftUI View Modifiers

public extension ToolbarItemPlacement {
    static var comicTopBarTrailing: ToolbarItemPlacement {
        #if os(iOS)
        return .topBarTrailing
        #elseif os(macOS)
        return .primaryAction
        #endif
    }

    static var comicTopBarLeading: ToolbarItemPlacement {
        #if os(iOS)
        return .topBarLeading
        #elseif os(macOS)
        return .navigation
        #endif
    }
}

public extension View {
    @ViewBuilder
    func comicInlineNavigationTitle() -> some View {
        #if os(iOS)
        self.navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }

    @ViewBuilder
    func comicLargeNavigationTitle() -> some View {
        #if os(iOS)
        self.navigationBarTitleDisplayMode(.large)
        #else
        self
        #endif
    }

    @ViewBuilder
    func comicDisableAutocapitalization() -> some View {
        #if os(iOS)
        self.textInputAutocapitalization(.never)
        #else
        self
        #endif
    }

    @ViewBuilder
    func comicKeyboardTypeURL() -> some View {
        #if os(iOS)
        self.keyboardType(.URL)
        #else
        self
        #endif
    }

    @ViewBuilder
    func comicKeyboardTypeNumbers() -> some View {
        #if os(iOS)
        self.keyboardType(.numberPad)
        #else
        self
        #endif
    }

    @ViewBuilder
    func comicInsetGroupedListStyle() -> some View {
        #if os(iOS)
        self.listStyle(.insetGrouped)
        #elseif os(macOS)
        self.listStyle(.inset)
        #endif
    }

    @ViewBuilder
    func comicHideTabBar() -> some View {
        #if os(iOS)
        self.toolbar(.hidden, for: .tabBar)
        #else
        self
        #endif
    }

    @ViewBuilder
    func comicScrollDismissesKeyboard() -> some View {
        #if os(iOS)
        self.scrollDismissesKeyboard(.interactively)
        #else
        self
        #endif
    }

    @ViewBuilder
    func comicStatusBarHidden(_ hidden: Bool) -> some View {
        #if os(iOS)
        self.statusBarHidden(hidden)
        #else
        self
        #endif
    }

    @ViewBuilder
    func comicGroupedFormStyle() -> some View {
        #if os(macOS)
        self.formStyle(.grouped)
        #else
        self
        #endif
    }

    @ViewBuilder
    func comicSheetFrame(
        minWidth: CGFloat = 520,
        idealWidth: CGFloat = 620,
        minHeight: CGFloat = 460,
        idealHeight: CGFloat = 660
    ) -> some View {
        #if os(macOS)
        self.frame(minWidth: minWidth, idealWidth: idealWidth, minHeight: minHeight, idealHeight: idealHeight)
        #else
        self
        #endif
    }
}

// MARK: - Native Cross-Platform Sheet Container (Prevents Overlapping macOS Sheet Toolbars)

/// Renders a standard `NavigationStack` + inline toolbar on iOS, and a native macOS sheet layout
/// with a dedicated header bar, full-bleed scrollable content, and non-overlapping bottom footer bar.
public struct ComicSheetContainer<Content: View, LeadingFooter: View, TrailingFooter: View>: View {
    private let title: String
    private let subtitle: String?
    private let minWidth: CGFloat
    private let idealWidth: CGFloat
    private let minHeight: CGFloat
    private let idealHeight: CGFloat
    private let content: () -> Content
    private let leadingFooter: () -> LeadingFooter
    private let trailingFooter: () -> TrailingFooter

    public init(
        title: String,
        subtitle: String? = nil,
        minWidth: CGFloat = 520,
        idealWidth: CGFloat = 620,
        minHeight: CGFloat = 440,
        idealHeight: CGFloat = 640,
        @ViewBuilder content: @escaping () -> Content,
        @ViewBuilder leadingFooter: @escaping () -> LeadingFooter = { EmptyView() },
        @ViewBuilder trailingFooter: @escaping () -> TrailingFooter
    ) {
        self.title = title
        self.subtitle = subtitle
        self.minWidth = minWidth
        self.idealWidth = idealWidth
        self.minHeight = minHeight
        self.idealHeight = idealHeight
        self.content = content
        self.leadingFooter = leadingFooter
        self.trailingFooter = trailingFooter
    }

    public var body: some View {
        #if os(macOS)
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.headline)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .background(Color.comicSecondarySystemBackground.opacity(0.6))

            Divider()

            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            HStack(spacing: 10) {
                leadingFooter()
                Spacer(minLength: 12)
                trailingFooter()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(Color.comicSecondarySystemBackground.opacity(0.6))
        }
        .frame(minWidth: minWidth, idealWidth: idealWidth, minHeight: minHeight, idealHeight: idealHeight)
        #else
        NavigationStack {
            content()
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        leadingFooter()
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        trailingFooter()
                    }
                }
        }
        #endif
    }
}
