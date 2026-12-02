import ComicCore
import SwiftUI
import UIKit

// MARK: - Full Key-Value Gallery Metadata Inspector

public struct GalleryInspectorSheet: View {
    let gallery: GallerySummary
    let mode: ServiceMode
    @Environment(\.dismiss) private var dismiss
    @State private var copiedField: String?

    public init(gallery: GallerySummary, mode: ServiceMode) {
        self.gallery = gallery
        self.mode = mode
    }

    private var rows: [(label: String, value: String)] {
        [
            ("Gallery ID", gallery.id),
            ("Token", gallery.token),
            ("Data Source", mode.displayName),
            ("Title", gallery.title),
            ("Subtitle", gallery.subtitle.isEmpty ? "—" : gallery.subtitle),
            ("Category", gallery.category.displayName),
            ("Uploader", gallery.uploader),
            ("Language", gallery.language),
            ("Page Count", "\(gallery.pageCount)"),
            ("Estimated Size", ByteCountFormatter.string(fromByteCount: gallery.fileSizeBytes, countStyle: .file)),
            ("Rating", String(format: "%.2f (%d ratings)", gallery.rating, gallery.ratingCount)),
            ("Published", gallery.publishedAt.formatted(date: .abbreviated, time: .shortened)),
            ("Tag Count", "\(gallery.tags.count)")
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
                                        Text("Copied")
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
                    Text("Tap any row to copy its value to the pasteboard.")
                }
            }
            .navigationTitle("Gallery Metadata")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
