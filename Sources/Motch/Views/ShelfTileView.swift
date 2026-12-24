import AppKit
import SwiftUI

/// Compact tile representing one item on the Temporary Shelf.
/// - Click copies it back to the clipboard (with a brief checkmark flash).
/// - Drag takes it out to Finder or another app.
/// - Pin keeps it past expiry and eviction limits; Close deletes it and its stored copy.
struct ShelfTileView: View {
    let item: ShelfItem
    let shelfStore: ShelfStore

    private static let accentBlue = Color(red: 0.29, green: 0.62, blue: 1.0)

    private var isJustCopied: Bool {
        shelfStore.recentlyCopiedID == item.id
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topTrailing) {
                thumbnail
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay {
                        if isJustCopied {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.black.opacity(0.72))
                                .overlay {
                                    Label("Copied", systemImage: "checkmark")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(Color(red: 0.30, green: 0.86, blue: 0.56))
                                }
                        }
                    }

                HStack(spacing: 3) {
                    Button {
                        shelfStore.togglePin(item.id)
                    } label: {
                        Image(systemName: item.isPinned ? "pin.fill" : "pin")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(item.isPinned ? Self.accentBlue : Color.white.opacity(0.78))
                            .frame(width: 17, height: 17)
                            .background(Color.black.opacity(0.72), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.isPinned ? "Unpin \(item.title)" : "Pin \(item.title)")

                    Button {
                        shelfStore.delete(item.id)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(Color.white.opacity(0.78))
                            .frame(width: 17, height: 17)
                            .background(Color.black.opacity(0.72), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Delete \(item.title)")
                }
                .padding(4)
            }
            .frame(height: 52)

            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Text(item.isPinned ? "Pinned • \(item.formattedSize)" : item.formattedSize)
                    .font(.system(size: 9, weight: .regular))
                    .foregroundStyle(item.isPinned ? Self.accentBlue.opacity(0.9) : Color.white.opacity(0.45))
                    .lineLimit(1)
            }
        }
        .padding(7)
        .frame(width: 106, height: 96, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(item.isPinned ? 0.08 : 0.05))
        )
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(
                    item.isPinned ? Self.accentBlue.opacity(0.45) : Color.white.opacity(0.08),
                    lineWidth: 0.75
                )
        }
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onTapGesture {
            shelfStore.copyToPasteboard(item)
        }
        .onDrag {
            shelfStore.itemProvider(for: item)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(item.kind.rawValue) item: \(item.title)")
        .accessibilityHint("Click to copy, or drag out to another app.")
    }

    @ViewBuilder
    private var thumbnail: some View {
        switch item.kind {
        case .image:
            if let url = shelfStore.fileURL(for: item), let nsImage = NSImage(contentsOf: url) {
                Image(nsImage: nsImage)
                    .resizable()
                    .scaledToFill()
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else {
                iconBadge("photo")
            }

        case .file:
            if let url = shelfStore.fileURL(for: item) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable()
                    .scaledToFit()
                    .frame(width: 30, height: 30)
            } else {
                iconBadge("doc")
            }

        case .link:
            iconBadge("link", color: Self.accentBlue)

        case .text:
            Text(item.textContent ?? item.title)
                .font(.system(size: 8.5, weight: .regular))
                .foregroundStyle(Color.white.opacity(0.72))
                .lineLimit(3)
                .multilineTextAlignment(.leading)
                .padding(.horizontal, 6)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func iconBadge(_ symbol: String, color: Color = Color.white.opacity(0.82)) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 18, weight: .medium))
            .foregroundStyle(color)
    }
}
