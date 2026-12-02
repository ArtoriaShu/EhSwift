import ComicCore
import SwiftUI
import UIKit

// MARK: - Full Key-Value Gallery Metadata Inspector

public struct GalleryInspectorSheet: View {
    let gallery: GallerySummary
    let mode: ServiceMode
    let l10n: L10n
    @Environment(\.dismiss) private var dismiss
    @State private var copiedField: String?

    public init(gallery: GallerySummary, mode: ServiceMode, l10n: L10n = L10n(language: .system)) {
        self.gallery = gallery
        self.mode = mode
        self.l10n = l10n
    }

    private var rows: [(label: String, value: String)] {
        [
            (l10n.t(en: "Gallery ID", zhHans: "画廊 ID", zhHant: "畫廊 ID", ja: "ギャラリー ID"), gallery.id),
            (l10n.t(en: "Token", zhHans: "令牌 (Token)", zhHant: "權杖 (Token)", ja: "トークン"), gallery.token),
            (l10n.t(en: "Data Source", zhHans: "数据源", zhHant: "資料來源", ja: "データソース"), l10n.serviceModeTitle(mode)),
            (l10n.t(en: "Title", zhHans: "主标题", zhHant: "主標題", ja: "タイトル"), gallery.title),
            (l10n.t(en: "Subtitle", zhHans: "副标题", zhHant: "副標題", ja: "サブタイトル"), gallery.subtitle.isEmpty ? "—" : gallery.subtitle),
            (l10n.t(en: "Category", zhHans: "分类", zhHant: "分類", ja: "カテゴリ"), l10n.categoryTitle(gallery.category)),
            (l10n.t(en: "Uploader", zhHans: "上传者", zhHant: "上傳者", ja: "投稿者"), gallery.uploader),
            (l10n.t(en: "Language", zhHans: "语言", zhHant: "語言", ja: "言語"), l10n.galleryLanguageTitle(gallery.language)),
            (l10n.t(en: "Page Count", zhHans: "页数", zhHant: "頁數", ja: "ページ数"), "\(gallery.pageCount)"),
            (l10n.t(en: "Estimated Size", zhHans: "文件大小", zhHant: "檔案大小", ja: "ファイルサイズ"), gallery.fileSizeBytes > 0 ? ByteCountFormatter.string(fromByteCount: gallery.fileSizeBytes, countStyle: .file) : "—"),
            (
                l10n.t(en: "Rating", zhHans: "评分", zhHant: "評分", ja: "評価"),
                l10n.t(
                    en: String(format: "%.2f (%d ratings)", gallery.rating, gallery.ratingCount),
                    zhHans: String(format: "%.2f（%d 次评分）", gallery.rating, gallery.ratingCount),
                    zhHant: String(format: "%.2f（%d 次評分）", gallery.rating, gallery.ratingCount),
                    ja: String(format: "%.2f（%d 件の評価）", gallery.rating, gallery.ratingCount)
                )
            ),
            (l10n.t(en: "Published", zhHans: "发布时间", zhHant: "發布時間", ja: "投稿日時"), gallery.publishedAt.formatted(date: .abbreviated, time: .shortened)),
            (l10n.t(en: "Tag Count", zhHans: "标签数量", zhHant: "標籤數量", ja: "タグ数"), "\(gallery.tags.count)")
        ]
    }

    public var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(rows, id: \.label) { row in
                        Button {
                            UIPasteboard.general.string = row.value
                            copiedField = row.label
                            ComicHaptics.selection()
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(row.label)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    if copiedField == row.label {
                                        Text(l10n.t(en: "Copied", zhHans: "已复制", zhHant: "已複製", ja: "コピー済み"))
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.green)
                                    }
                                }
                                Text(row.value)
                                    .font(.subheadline)
                                    .foregroundStyle(.primary)
                                    .textSelection(.enabled)
                            }
                            .padding(.vertical, 2)
                        }
                        .buttonStyle(.plain)
                    }
                } footer: {
                    Text(
                        l10n.t(
                            en: "Tap any row to copy its value to the pasteboard.",
                            zhHans: "轻点任意行即可复制该项内容到剪贴板。",
                            zhHant: "輕點任意列即可複製該項內容到剪貼簿。",
                            ja: "各行をタップすると値をクリップボードにコピーできます。"
                        )
                    )
                }
            }
            .navigationTitle(l10n.t(en: "Gallery Metadata", zhHans: "画廊元数据", zhHant: "畫廊中繼資料", ja: "ギャラリー情報"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(l10n.done) { dismiss() }
                }
            }
        }
    }
}
