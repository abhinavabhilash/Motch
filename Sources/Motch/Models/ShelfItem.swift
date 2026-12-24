import Foundation

/// Expiry policy for unpinned Shelf items.
enum ShelfExpiry: String, CaseIterable, Identifiable, Codable, Sendable {
    case oneHour = "1h"
    case twentyFourHours = "24h"
    case untilQuit = "quit"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .oneHour: return "1 hour"
        case .twentyFourHours: return "24 hours"
        case .untilQuit: return "Until quit"
        }
    }

    var timeInterval: TimeInterval? {
        switch self {
        case .oneHour: return 3600
        case .twentyFourHours: return 86_400
        case .untilQuit: return nil
        }
    }
}

/// Kind of content stored in a Shelf tile.
enum ShelfItemKind: String, Codable, Sendable {
    case file
    case image
    case link
    case text
}

/// Metadata record persisted in `~/Library/Application Support/Motch/Shelf/index.json`.
/// Files and images live alongside it in `Shelf/files/` so moving or deleting the
/// original never breaks an item on the shelf.
struct ShelfItem: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let kind: ShelfItemKind
    let title: String
    /// Plain text or URL string for `.text` and `.link` items.
    let textContent: String?
    /// Relative filename inside `Shelf/files/` for `.file` and `.image` items.
    let storedFileName: String?
    /// Size in bytes counted toward the 500 MB cap.
    let byteSize: Int64
    let createdAt: Date
    var isPinned: Bool

    var formattedSize: String {
        if byteSize <= 0 { return kind == .link ? "Link" : "Text" }
        return ByteCountFormatter.string(fromByteCount: byteSize, countStyle: .file)
    }

    var shortAge: String {
        let elapsed = max(0, Date().timeIntervalSince(createdAt))
        if elapsed < 60 { return "Just now" }
        if elapsed < 3600 { return "\(Int(elapsed / 60))m ago" }
        if elapsed < 86_400 { return "\(Int(elapsed / 3600))h ago" }
        return "\(Int(elapsed / 86_400))d ago"
    }
}

/// Lightweight transient notification shown briefly after ⌥⌘V, ⌘V, or paste refusal.
struct ShelfFeedback: Equatable, Sendable {
    enum Tone: Equatable, Sendable {
        case info
        case success
        case warning
    }

    let id: UUID
    let message: String
    let tone: Tone

    init(message: String, tone: Tone) {
        self.id = UUID()
        self.message = message
        self.tone = tone
    }
}
