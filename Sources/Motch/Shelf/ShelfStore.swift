import AppKit
import Foundation
import UniformTypeIdentifiers

/// Disk-backed Temporary Shelf store with expiry, pinning, size/count caps,
/// atomic JSON indexing, and refusal of concealed password-manager entries.
@MainActor
@Observable
final class ShelfStore {
    static let maxItems = 30
    static let maxTotalBytes: Int64 = 500 * 1024 * 1024 // 500 MB

    /// Pasteboard markers used by 1Password, Bitwarden, Keychain, and other managers
    /// to signal sensitive or transient clipboard contents.
    static let concealedPasteboardTypes: Set<String> = [
        "org.nspasteboard.ConcealedType",
        "org.nspasteboard.TransientType",
        "com.agilebits.onepassword",
        "de.petermaurer.TransientPasteboardType"
    ]

    private(set) var items: [ShelfItem] = []

    /// Transient confirmation or refusal notice (e.g. "Stashed on Shelf", "Password refused").
    private(set) var latestFeedback: ShelfFeedback?

    /// Item ID that was just clicked/copied, used for a subtle checkmark flash on the tile.
    private(set) var recentlyCopiedID: UUID?

    let rootDirectory: URL
    let filesDirectory: URL
    let indexURL: URL

    private let settings: AppSettings
    private let fileManager = FileManager.default
    private var feedbackClearTask: Task<Void, Never>?
    private var copiedClearTask: Task<Void, Never>?
    private var expiryTimer: Task<Void, Never>?

    var onFeedback: ((ShelfFeedback) -> Void)?

    var totalBytes: Int64 {
        items.reduce(0) { $0 + $1.byteSize }
    }

    var formattedUsage: String {
        let size = ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
        return "\(items.count)/\(Self.maxItems) items • \(size) / 500 MB"
    }

    init(settings: AppSettings, baseDirectory: URL? = nil) {
        self.settings = settings
        let resolvedRoot: URL
        if let baseDirectory {
            resolvedRoot = baseDirectory
        } else {
            let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            resolvedRoot = appSupport
                .appendingPathComponent("Motch", isDirectory: true)
                .appendingPathComponent("Shelf", isDirectory: true)
        }

        self.rootDirectory = resolvedRoot
        self.filesDirectory = resolvedRoot.appendingPathComponent("files", isDirectory: true)
        self.indexURL = resolvedRoot.appendingPathComponent("index.json", isDirectory: false)

        ensureDirectories()
        loadIndex()
        pruneExpired()
        cleanupOrphanedFiles()
    }

    /// Starts a lightweight periodic cleanup loop (every 5 minutes) for expired items.
    func startMaintenanceLoop() {
        guard expiryTimer == nil else { return }
        expiryTimer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(300))
                guard !Task.isCancelled, let self else { return }
                self.pruneExpired()
            }
        }
    }

    func stopMaintenanceLoop() {
        expiryTimer?.cancel()
        expiryTimer = nil
        feedbackClearTask?.cancel()
        copiedClearTask?.cancel()
    }

    /// Returns the full disk URL for a stored file or image item.
    func fileURL(for item: ShelfItem) -> URL? {
        guard let name = item.storedFileName else { return nil }
        return filesDirectory.appendingPathComponent(name, isDirectory: false)
    }

    /// Checks whether a pasteboard declares any concealed/password-manager types
    /// either at the pasteboard level or on any individual `NSPasteboardItem`.
    static func isConcealed(_ pasteboard: NSPasteboard) -> Bool {
        if let types = pasteboard.types,
           types.contains(where: { concealedPasteboardTypes.contains($0.rawValue) }) {
            return true
        }
        if let items = pasteboard.pasteboardItems {
            return items.contains { item in
                item.types.contains { concealedPasteboardTypes.contains($0.rawValue) }
            }
        }
        return false
    }

    /// Quick check for whether a drag pasteboard contains anything the Shelf accepts.
    static func canAccept(_ pasteboard: NSPasteboard) -> Bool {
        guard !isConcealed(pasteboard) else { return false }
        let supported: [NSPasteboard.PasteboardType] = [
            .fileURL, .URL, .png, .tiff, .string
        ]
        return pasteboard.canReadItem(withDataConformingToTypes: supported.map(\.rawValue))
            || !(pasteboard.types ?? []).filter({ supported.contains($0) }).isEmpty
    }

    /// Adds supported contents from a pasteboard (used by `⌘V`, `⌥⌘V`, and drag-and-drop).
    /// Returns true if at least one item was stashed.
    @discardableResult
    func addFromPasteboard(_ pasteboard: NSPasteboard, sourceLabel: String) -> Bool {
        pruneExpired()

        // Privacy rule: strictly refuse concealed entries marked by password managers.
        if Self.isConcealed(pasteboard) {
            emitFeedback("Refused protected clipboard item", tone: .warning)
            return false
        }

        // 1. Files (Finder drops / copied files)
        let urlOptions: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        if let fileURLs = pasteboard.readObjects(forClasses: [NSURL.self], options: urlOptions) as? [URL],
           !fileURLs.isEmpty {
            var addedCount = 0
            for url in fileURLs {
                if addFile(at: url, notify: false) {
                    addedCount += 1
                }
            }
            if addedCount > 0 {
                let message = addedCount == 1 ? "Stashed file" : "Stashed \(addedCount) files"
                emitFeedback(message, tone: .success)
                return true
            }
            return false
        }

        // 2. Images (copied screenshots, Safari/Preview image drags)
        if let pngData = pasteboard.data(forType: .png) {
            return addImageData(pngData, preferredExtension: "png", sourceLabel: sourceLabel)
        }
        if let tiffData = pasteboard.data(forType: .tiff),
           let pngData = convertToPNG(tiffData) {
            return addImageData(pngData, preferredExtension: "png", sourceLabel: sourceLabel)
        }

        // 3. Web links (URL objects)
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL],
           let webURL = urls.first(where: { !$0.isFileURL }) {
            return addLink(webURL)
        }

        // 4. Plain text (auto-detect single HTTP(S) URLs as links)
        if let rawText = pasteboard.string(forType: .string) {
            let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                emitFeedback("Clipboard is empty", tone: .info)
                return false
            }

            if let detectedURL = detectWebURL(in: trimmed) {
                return addLink(detectedURL)
            }
            return addText(trimmed)
        }

        emitFeedback("Nothing supported to stash", tone: .info)
        return false
    }

    /// Copies a file or directory into `Shelf/files/` so moving/deleting the original never breaks it.
    @discardableResult
    func addFile(at sourceURL: URL, notify: Bool = true) -> Bool {
        ensureDirectories()

        let fileSize = computeSize(at: sourceURL)
        guard fileSize <= Self.maxTotalBytes else {
            emitFeedback("File exceeds 500 MB shelf limit", tone: .warning)
            return false
        }

        let id = UUID()
        let originalName = sourceURL.lastPathComponent.isEmpty ? "Item" : sourceURL.lastPathComponent
        let sanitizedName = sanitizeFilename(originalName)
        let storedName = "\(id.uuidString)-\(sanitizedName)"
        let destinationURL = filesDirectory.appendingPathComponent(storedName, isDirectory: false)

        // Evict oldest unpinned items first if needed so space is free before copying.
        evictIfNeeded(makingRoomForBytes: fileSize, addingCount: 1)
        if items.count >= Self.maxItems {
            emitFeedback("Shelf full (30 pinned items)", tone: .warning)
            return false
        }
        if totalBytes + fileSize > Self.maxTotalBytes {
            emitFeedback("Shelf full (unpin items to free space)", tone: .warning)
            return false
        }

        do {
            try fileManager.copyItem(at: sourceURL, to: destinationURL)
        } catch {
            emitFeedback("Could not copy file to Shelf", tone: .warning)
            return false
        }

        let actualSize = computeSize(at: destinationURL)
        let item = ShelfItem(
            id: id,
            kind: .file,
            title: originalName,
            textContent: nil,
            storedFileName: storedName,
            byteSize: actualSize,
            createdAt: Date(),
            isPinned: false
        )

        items.insert(item, at: 0)
        evictIfNeeded(makingRoomForBytes: 0, addingCount: 0)
        saveIndex()

        if notify {
            emitFeedback("Stashed \(originalName)", tone: .success)
        }
        return true
    }

    @discardableResult
    func addImageData(_ data: Data, preferredExtension: String = "png", sourceLabel: String) -> Bool {
        ensureDirectories()

        let size = Int64(data.count)
        guard size > 0 else {
            emitFeedback("Image was empty", tone: .warning)
            return false
        }
        guard size <= Self.maxTotalBytes else {
            emitFeedback("Image exceeds 500 MB shelf limit", tone: .warning)
            return false
        }

        let id = UUID()
        let formatter = DateFormatter()
        formatter.dateFormat = "HH-mm-ss"
        let title = "Image \(formatter.string(from: Date())).\(preferredExtension)"
        let storedName = "\(id.uuidString).\(preferredExtension)"
        let destinationURL = filesDirectory.appendingPathComponent(storedName, isDirectory: false)

        evictIfNeeded(makingRoomForBytes: size, addingCount: 1)
        if items.count >= Self.maxItems {
            emitFeedback("Shelf full (30 pinned items)", tone: .warning)
            return false
        }
        if totalBytes + size > Self.maxTotalBytes {
            emitFeedback("Shelf full (unpin items to free space)", tone: .warning)
            return false
        }

        do {
            try data.write(to: destinationURL, options: .atomic)
        } catch {
            emitFeedback("Could not save image to Shelf", tone: .warning)
            return false
        }

        let item = ShelfItem(
            id: id,
            kind: .image,
            title: title,
            textContent: nil,
            storedFileName: storedName,
            byteSize: size,
            createdAt: Date(),
            isPinned: false
        )

        items.insert(item, at: 0)
        evictIfNeeded(makingRoomForBytes: 0, addingCount: 0)
        saveIndex()
        emitFeedback("Stashed image", tone: .success)
        return true
    }

    @discardableResult
    func addLink(_ url: URL) -> Bool {
        let string = url.absoluteString
        let displayTitle = url.host(percentEncoded: false) ?? string
        let byteSize = Int64(string.utf8.count)

        evictIfNeeded(makingRoomForBytes: byteSize, addingCount: 1)
        if items.count >= Self.maxItems {
            emitFeedback("Shelf full (30 pinned items)", tone: .warning)
            return false
        }
        if totalBytes + byteSize > Self.maxTotalBytes {
            emitFeedback("Shelf full (unpin items to free space)", tone: .warning)
            return false
        }

        let item = ShelfItem(
            id: UUID(),
            kind: .link,
            title: displayTitle,
            textContent: string,
            storedFileName: nil,
            byteSize: byteSize,
            createdAt: Date(),
            isPinned: false
        )

        items.insert(item, at: 0)
        saveIndex()
        emitFeedback("Stashed link", tone: .success)
        return true
    }

    @discardableResult
    func addText(_ text: String) -> Bool {
        let byteSize = Int64(text.utf8.count)
        guard byteSize <= Self.maxTotalBytes else {
            emitFeedback("Text exceeds 500 MB shelf limit", tone: .warning)
            return false
        }

        evictIfNeeded(makingRoomForBytes: byteSize, addingCount: 1)
        if items.count >= Self.maxItems {
            emitFeedback("Shelf full (30 pinned items)", tone: .warning)
            return false
        }
        if totalBytes + byteSize > Self.maxTotalBytes {
            emitFeedback("Shelf full (unpin items to free space)", tone: .warning)
            return false
        }

        let firstLine = text
            .split(whereSeparator: \.isNewline)
            .first
            .map(String.init)?
            .trimmingCharacters(in: .whitespaces) ?? text
        let previewTitle = firstLine.count > 44 ? String(firstLine.prefix(44)) + "…" : firstLine

        let item = ShelfItem(
            id: UUID(),
            kind: .text,
            title: previewTitle,
            textContent: text,
            storedFileName: nil,
            byteSize: byteSize,
            createdAt: Date(),
            isPinned: false
        )

        items.insert(item, at: 0)
        saveIndex()
        emitFeedback("Stashed text", tone: .success)
        return true
    }

    /// Copies the item's payload back onto the system clipboard.
    func copyToPasteboard(_ item: ShelfItem) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()

        switch item.kind {
        case .file:
            if let url = fileURL(for: item), fileManager.fileExists(atPath: url.path) {
                pasteboard.writeObjects([url as NSURL])
            } else {
                emitFeedback("Stored file missing", tone: .warning)
                return
            }
        case .image:
            if let url = fileURL(for: item), let image = NSImage(contentsOf: url) {
                pasteboard.writeObjects([image])
            } else {
                emitFeedback("Stored image missing", tone: .warning)
                return
            }
        case .link:
            if let raw = item.textContent, let url = URL(string: raw) {
                pasteboard.setString(raw, forType: .string)
                pasteboard.writeObjects([url as NSURL])
            } else if let raw = item.textContent {
                pasteboard.setString(raw, forType: .string)
            }
        case .text:
            if let raw = item.textContent {
                pasteboard.setString(raw, forType: .string)
            }
        }

        recentlyCopiedID = item.id
        copiedClearTask?.cancel()
        copiedClearTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled, let self else { return }
            if self.recentlyCopiedID == item.id {
                self.recentlyCopiedID = nil
            }
        }
        emitFeedback("Copied to clipboard", tone: .success)
    }

    /// Creates a drag payload so users can drag tiles out into Finder, Mail, Slack, etc.
    func itemProvider(for item: ShelfItem) -> NSItemProvider {
        switch item.kind {
        case .file, .image:
            if let url = fileURL(for: item), fileManager.fileExists(atPath: url.path) {
                let provider = NSItemProvider(contentsOf: url) ?? NSItemProvider()
                provider.suggestedName = item.title
                return provider
            }
            return NSItemProvider()
        case .link:
            if let raw = item.textContent, let url = URL(string: raw) {
                return NSItemProvider(object: url as NSURL)
            }
            return NSItemProvider(object: (item.textContent ?? "") as NSString)
        case .text:
            return NSItemProvider(object: (item.textContent ?? "") as NSString)
        }
    }

    func togglePin(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].isPinned.toggle()
        saveIndex()
    }

    func delete(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        let removed = items.remove(at: index)
        removeStoredFile(for: removed)
        saveIndex()
    }

    func clearUnpinned() {
        let toRemove = items.filter { !$0.isPinned }
        guard !toRemove.isEmpty else { return }
        for item in toRemove {
            removeStoredFile(for: item)
        }
        items.removeAll { !$0.isPinned }
        saveIndex()
    }

    /// Removes unpinned items older than the current expiry setting (skipped for `.untilQuit`).
    func pruneExpired(now: Date = Date()) {
        guard let maxAge = settings.shelfExpiry.timeInterval else { return }
        let cutoff = now.addingTimeInterval(-maxAge)
        let expired = items.filter { !$0.isPinned && $0.createdAt < cutoff }
        guard !expired.isEmpty else { return }
        for item in expired {
            removeStoredFile(for: item)
        }
        items.removeAll { !$0.isPinned && $0.createdAt < cutoff }
        saveIndex()
    }

    func revealShelfFolder() {
        ensureDirectories()
        NSWorkspace.shared.open(rootDirectory)
    }

    // MARK: - Private helpers

    /// Evicts oldest unpinned items first until both count and total byte caps are satisfied.
    private func evictIfNeeded(makingRoomForBytes extraBytes: Int64, addingCount extraCount: Int) {
        while (items.count + extraCount > Self.maxItems) || (totalBytes + extraBytes > Self.maxTotalBytes) {
            guard let oldestUnpinnedIndex = items
                .enumerated()
                .filter({ !$0.element.isPinned })
                .min(by: { $0.element.createdAt < $1.element.createdAt })?
                .offset else {
                // Only pinned items remain; stop evicting rather than deleting pinned data.
                break
            }
            let evicted = items.remove(at: oldestUnpinnedIndex)
            removeStoredFile(for: evicted)
        }
    }

    private func ensureDirectories() {
        try? fileManager.createDirectory(at: filesDirectory, withIntermediateDirectories: true)
    }

    private func loadIndex() {
        guard let data = try? Data(contentsOf: indexURL) else {
            items = []
            return
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let decoded = try? decoder.decode([ShelfItem].self, from: data) else {
            items = []
            return
        }
        // Filter out file/image records whose stored copy vanished from disk.
        items = decoded.filter { item in
            guard item.kind == .file || item.kind == .image else { return true }
            guard let url = fileURL(for: item) else { return false }
            return fileManager.fileExists(atPath: url.path)
        }
    }

    private func saveIndex() {
        ensureDirectories()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(items) else { return }
        try? data.write(to: indexURL, options: .atomic)
    }

    private func removeStoredFile(for item: ShelfItem) {
        guard let url = fileURL(for: item) else { return }
        try? fileManager.removeItem(at: url)
    }

    private func cleanupOrphanedFiles() {
        let referenced = Set(items.compactMap(\.storedFileName))
        guard let existing = try? fileManager.contentsOfDirectory(atPath: filesDirectory.path) else { return }
        for filename in existing where !referenced.contains(filename) {
            try? fileManager.removeItem(at: filesDirectory.appendingPathComponent(filename))
        }
    }

    private func emitFeedback(_ message: String, tone: ShelfFeedback.Tone) {
        let feedback = ShelfFeedback(message: message, tone: tone)
        latestFeedback = feedback
        onFeedback?(feedback)

        feedbackClearTask?.cancel()
        feedbackClearTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled, let self else { return }
            if self.latestFeedback?.id == feedback.id {
                self.latestFeedback = nil
            }
        }
    }

    private func convertToPNG(_ tiffData: Data) -> Data? {
        guard let rep = NSBitmapImageRep(data: tiffData) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }

    private func detectWebURL(in text: String) -> URL? {
        // Only treat a single trimmed line without whitespace as a link.
        guard !text.contains(where: { $0.isWhitespace }),
              let url = URL(string: text),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host(percentEncoded: false) != nil else {
            return nil
        }
        return url
    }

    private func sanitizeFilename(_ name: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        let cleaned = name.components(separatedBy: forbidden).joined(separator: "_")
        return cleaned.isEmpty ? "Item" : cleaned
    }

    private func computeSize(at url: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .fileSizeKey, .totalFileAllocatedSizeKey]
        guard let values = try? url.resourceValues(forKeys: keys) else { return 0 }
        if values.isDirectory == true {
            guard let enumerator = fileManager.enumerator(
                at: url,
                includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
            ) else { return 0 }
            var total: Int64 = 0
            for case let fileURL as URL in enumerator {
                let info = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                if info?.isRegularFile == true {
                    total += Int64(info?.fileSize ?? 0)
                }
            }
            return total
        }
        return Int64(values.fileSize ?? values.totalFileAllocatedSize ?? 0)
    }
}
