import AppKit
import AudioToolbox
import CoreAudio
import SwiftUI

/// Now-playing activity supporting:
/// 1. Apple Music & Spotify via public `DistributedNotificationCenter` events.
/// 2. YouTube Music / YouTube in Brave Browser, Google Chrome, Safari, Arc, Microsoft Edge,
///    Vivaldi, or Opera — reading tab metadata, album artwork, playback state, and progress.
///
/// Artwork is downloaded from public YouTube thumbnail URLs (`i.ytimg.com`) using the video ID
/// (or read from Apple Music / Spotify / MediaSession when available) and cached in memory.
/// Exact `currentTime` & `duration` are read automatically when a browser allows Apple Events JS,
/// with a graceful local fallback timer when JS access is disabled.
@MainActor
@Observable
final class MusicActivityProvider: ActivityProvider {
    enum SourceApp: Equatable, Sendable {
        case appleMusic
        case spotify
        case browser(appName: String, bundleID: String, site: String)

        var displayName: String {
            switch self {
            case .appleMusic: return "Music"
            case .spotify: return "Spotify"
            case .browser(_, _, let site): return site
            }
        }

        var bundleID: String {
            switch self {
            case .appleMusic: return "com.apple.Music"
            case .spotify: return "com.spotify.client"
            case .browser(_, let bundleID, _): return bundleID
            }
        }

        var isBrowser: Bool {
            if case .browser = self { return true }
            return false
        }
    }

    private struct BrowserSpec: Sendable {
        let appName: String
        let bundleID: String
        let isSafari: Bool
    }

    private static let supportedBrowsers: [BrowserSpec] = [
        BrowserSpec(appName: "Brave Browser", bundleID: "com.brave.Browser", isSafari: false),
        BrowserSpec(appName: "Google Chrome", bundleID: "com.google.Chrome", isSafari: false),
        BrowserSpec(appName: "Arc", bundleID: "company.thebrowser.Browser", isSafari: false),
        BrowserSpec(appName: "Microsoft Edge", bundleID: "com.microsoft.edgemac", isSafari: false),
        BrowserSpec(appName: "Vivaldi", bundleID: "com.vivaldi.Vivaldi", isSafari: false),
        BrowserSpec(appName: "Opera", bundleID: "com.operasoftware.Opera", isSafari: false),
        BrowserSpec(appName: "Safari", bundleID: "com.apple.Safari", isSafari: true)
    ]

    let id = "music"
    let displayName = "Now Playing"
    let priority = 80

    private(set) var source: SourceApp?
    private(set) var title: String = ""
    private(set) var artist: String = ""
    private(set) var album: String = ""
    private(set) var artwork: NSImage?
    private(set) var isPlaying: Bool = false
    private(set) var duration: TimeInterval = 0
    private(set) var elapsed: TimeInterval = 0
    private(set) var automationError: String?

    @ObservationIgnored
    var onChange: (() -> Void)?

    @ObservationIgnored
    private var observers: [NSObjectProtocol] = []

    @ObservationIgnored
    private var progressTask: Task<Void, Never>?

    @ObservationIgnored
    private var browserPollTask: Task<Void, Never>?

    @ObservationIgnored
    private var lastTickDate: Date?

    @ObservationIgnored
    private var isNativePlayerActive: Bool = false

    @ObservationIgnored
    private var isSystemAudioRunning: Bool = false

    @ObservationIgnored
    private var observedDeviceID: AudioDeviceID = kAudioObjectUnknown

    @ObservationIgnored
    private var defaultDeviceListener: AudioObjectPropertyListenerBlock?

    @ObservationIgnored
    private var runningStateListener: AudioObjectPropertyListenerBlock?

    @ObservationIgnored
    private var deniedBrowserBundleIDs: Set<String> = []

    @ObservationIgnored
    private var isQueryingBrowser: Bool = false

    @ObservationIgnored
    private var isEnabledLocally: Bool = false

    @ObservationIgnored
    private let mediaBridge = LocalMediaBridge()

    @ObservationIgnored
    private var lastBridgeUpdateDate: Date = .distantPast

    @ObservationIgnored
    private var isBridgeActive: Bool {
        Date().timeIntervalSince(lastBridgeUpdateDate) < 8.0
    }

    /// True when the companion browser extension is actively pushing updates over `127.0.0.1`.
    private(set) var isExtensionConnected: Bool = false

    /// Live scrubber state (stored on this `@Observable` provider to avoid `@State`).
    private(set) var isScrubbing: Bool = false
    private(set) var scrubFraction: Double = 0

    @ObservationIgnored
    private var scrubLockUntil: Date = .distantPast

    @ObservationIgnored
    private var currentTrackKey: String = ""

    @ObservationIgnored
    private var artworkCache: [String: NSImage] = [:]

    @ObservationIgnored
    private var artworkFetchTask: Task<Void, Never>?

    var isActive: Bool {
        source != nil && !title.isEmpty && isPlaying
    }

    var hasTrack: Bool {
        source != nil && !title.isEmpty
    }

    var accentColor: Color {
        switch source {
        case .spotify:
            return Color(red: 0.12, green: 0.84, blue: 0.38) // Spotify green
        case .browser:
            return Color(red: 1.0, green: 0.22, blue: 0.28) // YouTube Music red
        case .appleMusic, .none:
            return Color(red: 1.0, green: 0.24, blue: 0.45) // Apple Music pink
        }
    }

    var edgeProgress: Double? {
        guard isActive else { return nil }
        guard duration > 0 else { return 1.0 }
        return playbackProgress
    }

    var playbackProgress: Double {
        if isScrubbing {
            return min(1.0, max(0.0, scrubFraction))
        }
        guard duration > 0 else { return 0 }
        return min(1.0, max(0.0, elapsed / duration))
    }

    var displayedElapsed: TimeInterval {
        if isScrubbing && duration > 0 {
            return duration * min(1.0, max(0.0, scrubFraction))
        }
        return elapsed
    }

    var canScrub: Bool {
        duration > 0
    }

    func formattedTime(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        let mins = total / 60
        let secs = total % 60
        return String(format: "%d:%02d", mins, secs)
    }

    func start() {
        isEnabledLocally = true
        mediaBridge.onNowPlaying = { [weak self] payload in
            self?.handleBridgePayload(payload)
        }
        mediaBridge.onClear = { [weak self] in
            self?.handleBridgeClear()
        }
        mediaBridge.start()
        installNotificationObservers()
        installAudioActivityListeners()
        Task { [weak self] in
            await self?.checkBrowserMediaIfNeeded()
        }
        startBrowserPollLoop()
    }

    func stop() {
        isEnabledLocally = false
        mediaBridge.stop()
        isExtensionConnected = false
        let center = DistributedNotificationCenter.default()
        for observer in observers {
            center.removeObserver(observer)
        }
        observers.removeAll()
        stopProgressLoop()
        browserPollTask?.cancel()
        browserPollTask = nil
        artworkFetchTask?.cancel()
        artworkFetchTask = nil
        detachAudioRunningListener()
        removeDefaultDeviceListener()
        if isPlaying {
            isPlaying = false
            onChange?()
        }
    }

    func openSourceApp() {
        if let source, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: source.bundleID) {
            NSWorkspace.shared.open(url)
            return
        }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: SourceApp.appleMusic.bundleID) {
            NSWorkspace.shared.open(url)
        }
    }

    func openAutomationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }

    func retryBrowserDetection() {
        deniedBrowserBundleIDs.removeAll()
        automationError = nil
        Task { [weak self] in
            await self?.checkBrowserMediaIfNeeded(force: true)
        }
    }

    func togglePlayPause() {
        if isBridgeActive && (source?.isBrowser == true) {
            mediaBridge.enqueueCommand("playpause")
            isPlaying.toggle()
            if isPlaying { startProgressLoop() } else { stopProgressLoop() }
            onChange?()
            return
        }
        if let source, source.isBrowser {
            sendMediaKey(keyType: 16) // NX_KEYTYPE_PLAY
            isPlaying.toggle()
            if isPlaying {
                startProgressLoop()
            } else {
                stopProgressLoop()
            }
            onChange?()
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(550))
                await self?.checkBrowserMediaIfNeeded(force: true)
            }
            return
        }
        runAppleScriptCommand("playpause")
    }

    func nextTrack() {
        if isBridgeActive && (source?.isBrowser == true) {
            mediaBridge.enqueueCommand("next")
            return
        }
        if let source, source.isBrowser {
            sendMediaKey(keyType: 17) // NX_KEYTYPE_NEXT
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(750))
                await self?.checkBrowserMediaIfNeeded(force: true)
            }
            return
        }
        runAppleScriptCommand("next track")
    }

    func previousTrack() {
        if isBridgeActive && (source?.isBrowser == true) {
            mediaBridge.enqueueCommand("previous")
            return
        }
        if let source, source.isBrowser {
            sendMediaKey(keyType: 18) // NX_KEYTYPE_PREVIOUS
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(750))
                await self?.checkBrowserMediaIfNeeded(force: true)
            }
            return
        }
        runAppleScriptCommand("previous track")
    }

    /// Updates the live scrubber preview position while dragging the tracker.
    func updateScrub(fraction: Double) {
        guard duration > 0 else { return }
        isScrubbing = true
        scrubFraction = min(1.0, max(0.0, fraction))
    }

    /// Commits a scrub/seek gesture on release and locks incoming polls briefly to avoid snap-back.
    func seek(to fraction: Double) {
        guard duration > 0 else {
            isScrubbing = false
            return
        }
        let clampedFraction = min(1.0, max(0.0, fraction))
        let targetSeconds = duration * clampedFraction
        isScrubbing = false
        scrubFraction = clampedFraction
        elapsed = targetSeconds
        scrubLockUntil = Date().addingTimeInterval(1.2)
        onChange?()

        if isBridgeActive && (source?.isBrowser == true) {
            mediaBridge.enqueueCommand(String(format: "seek:%.1f", targetSeconds))
        } else if case .browser(let appName, let bundleID, _) = source {
            // Best-effort JS seek fallback when the extension isn't active.
            let isSafari = (bundleID == "com.apple.Safari")
            let js = "var v=document.querySelector('video');if(v){v.currentTime=\(String(format: "%.1f", targetSeconds));}"
            let script: String
            if isSafari {
                script = """
                tell application "Safari"
                    repeat with w in windows
                        repeat with t in tabs of w
                            set u to ""
                            try
                                set u to URL of t
                            end try
                            if u contains "music.youtube.com" or u contains "youtube.com/watch" then
                                try
                                    do JavaScript "\(js)" in t
                                end try
                                return
                            end if
                        end repeat
                    end repeat
                end tell
                """
            } else {
                script = """
                tell application "\(appName)"
                    repeat with w in windows
                        repeat with t in tabs of w
                            set u to ""
                            try
                                set u to URL of t
                            end try
                            if u contains "music.youtube.com" or u contains "youtube.com/watch" then
                                try
                                    execute t javascript "\(js)"
                                end try
                                return
                            end if
                        end repeat
                    end repeat
                end tell
                """
            }
            Task.detached {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                process.arguments = ["-e", script]
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                try? process.run()
            }
        } else if source == .spotify {
            runAppleScriptCommand(String(format: "set player position to %.1f", targetSeconds))
        } else if source == .appleMusic {
            runAppleScriptCommand(String(format: "set player position to %.1f", targetSeconds))
        }
    }

    private func handleBridgePayload(_ payload: BridgeNowPlayingPayload) {
        // Ignore bridge updates while native Apple Music / Spotify is actively playing.
        if isNativePlayerActive { return }

        lastBridgeUpdateDate = Date()
        isExtensionConnected = true
        automationError = nil

        let trimmedTitle = payload.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            handleBridgeClear()
            return
        }

        let browserName = payload.browser ?? "Browser"
        let bundleID = Self.supportedBrowsers.first(where: {
            browserName.lowercased().contains($0.appName.lowercased().components(separatedBy: " ").first ?? "")
        })?.bundleID ?? "com.google.Chrome"
        let newSource = SourceApp.browser(appName: browserName, bundleID: bundleID, site: payload.site)

        let videoID = payload.url.flatMap { Self.extractYouTubeVideoID(from: $0) }
        let trackKey = videoID.map { "ext-yt:\($0)" } ?? "ext:\(trimmedTitle)|\(payload.artist)"
        let trackChanged = (trackKey != currentTrackKey)
        currentTrackKey = trackKey

        let changed = (source != newSource || title != trimmedTitle || artist != payload.artist || isPlaying != payload.isPlaying || trackChanged)
        source = newSource
        title = trimmedTitle
        artist = payload.artist
        album = payload.album ?? ""
        duration = max(0, payload.duration)
        if !isScrubbing && (trackChanged || Date() >= scrubLockUntil) {
            elapsed = duration > 0 ? min(duration, max(0, payload.elapsed)) : max(0, payload.elapsed)
        }
        isPlaying = payload.isPlaying

        if trackChanged || artwork == nil {
            if let cached = artworkCache[trackKey] {
                artwork = cached
            } else {
                if trackChanged { artwork = nil }
                if let artStr = payload.artworkURL, let artURL = URL(string: artStr) {
                    fetchBrowserArtwork(primaryURL: artURL, fallbackVideoID: videoID, cacheKey: trackKey)
                } else if let videoID, let fallbackURL = URL(string: "https://i.ytimg.com/vi/\(videoID)/hqdefault.jpg") {
                    fetchBrowserArtwork(primaryURL: fallbackURL, fallbackVideoID: nil, cacheKey: trackKey)
                }
            }
        }

        if isPlaying {
            startProgressLoop()
        } else {
            stopProgressLoop()
        }

        if changed {
            onChange?()
        }
    }

    private func handleBridgeClear() {
        isExtensionConnected = false
        lastBridgeUpdateDate = .distantPast
        if source?.isBrowser == true {
            clearBrowserTrack()
        }
    }

    /// Left wing: crisp music icon (accent tinted).
    func makeCompactLeading() -> AnyView {
        AnyView(
            Image(systemName: isPlaying ? "music.note" : "pause.fill")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(accentColor)
                .accessibilityLabel("Now playing: \(title)")
        )
    }

    /// Right wing: rounded square album photo (per user preference — no truncated text name).
    func makeCompactTrailing() -> AnyView {
        AnyView(
            Group {
                if let artwork {
                    Image(nsImage: artwork)
                        .resizable()
                        .scaledToFill()
                } else {
                    ZStack {
                        accentColor.opacity(0.22)
                        Image(systemName: "music.note")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(accentColor)
                    }
                }
            }
            .frame(width: 24, height: 24)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(Color.white.opacity(0.18), lineWidth: 0.6)
            }
            .accessibilityLabel(title.isEmpty ? "Album artwork" : "\(title) artwork")
        )
    }

    /// Minimal detached circle: circular progress ring wrapping album photo (or music icon).
    func makeMinimalBadge() -> AnyView {
        AnyView(
            ZStack {
                if let artwork {
                    Image(nsImage: artwork)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 20, height: 20)
                        .clipShape(Circle())
                } else {
                    Image(systemName: "music.note")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(accentColor)
                }

                Circle()
                    .stroke(Color.white.opacity(0.16), lineWidth: 2.0)
                Circle()
                    .trim(from: 0, to: CGFloat(edgeProgress ?? 1.0))
                    .stroke(accentColor, style: StrokeStyle(lineWidth: 2.0, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .padding(4)
            .accessibilityLabel("\(title) by \(artist)")
        )
    }

    func makeExpandedView() -> AnyView {
        AnyView(MusicExpandedCard(provider: self))
    }

    // MARK: - Title & Video ID Parsing (pure, unit-testable)

    static func parseBrowserMediaTitle(rawTitle: String, url: String) -> (site: String, title: String, artist: String)? {
        let lowerURL = url.lowercased()
        let isYouTubeMusic = lowerURL.contains("music.youtube.com")
        let isYouTubeWatch = lowerURL.contains("youtube.com/watch")
        guard isYouTubeMusic || isYouTubeWatch else { return nil }

        var cleaned = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }

        if let regex = try? NSRegularExpression(pattern: #"^\(\d+\)\s+"#) {
            let range = NSRange(cleaned.startIndex..., in: cleaned)
            cleaned = regex.stringByReplacingMatches(in: cleaned, range: range, withTemplate: "")
        }

        let site = isYouTubeMusic ? "YT Music" : "YouTube"
        for suffix in [" - YouTube Music", " | YouTube Music", " — YouTube Music", " - YouTube", " | YouTube"] {
            if cleaned.hasSuffix(suffix) {
                cleaned = String(cleaned.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                break
            }
        }

        if cleaned.isEmpty || cleaned.caseInsensitiveCompare("YouTube Music") == .orderedSame || cleaned.caseInsensitiveCompare("YouTube") == .orderedSame {
            return nil
        }

        if let separatorRange = cleaned.range(of: " - ") {
            let first = String(cleaned[..<separatorRange.lowerBound]).trimmingCharacters(in: .whitespaces)
            let rest = String(cleaned[separatorRange.upperBound...]).trimmingCharacters(in: .whitespaces)
            if !first.isEmpty && !rest.isEmpty {
                return (site: site, title: first, artist: rest)
            }
        }

        return (site: site, title: cleaned, artist: "")
    }

    static func extractYouTubeVideoID(from urlString: String) -> String? {
        guard let components = URLComponents(string: urlString) else { return nil }
        if let v = components.queryItems?.first(where: { $0.name == "v" })?.value, !v.isEmpty {
            return v
        }
        return nil
    }

    // MARK: - Native Apple Music & Spotify

    private func installNotificationObservers() {
        guard observers.isEmpty else { return }
        let center = DistributedNotificationCenter.default()

        let musicObserver = center.addObserver(
            forName: NSNotification.Name("com.apple.Music.playerInfo"),
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let info = notification.userInfo
            let state = info?["Player State"] as? String ?? ""
            let name = info?["Name"] as? String ?? ""
            let artist = info?["Artist"] as? String ?? ""
            let album = info?["Album"] as? String ?? ""
            let totalMs = (info?["Total Time"] as? NSNumber)?.doubleValue ?? 0
            MainActor.assumeIsolated {
                self?.handleNativeTrackUpdate(
                    source: .appleMusic,
                    state: state,
                    title: name,
                    artist: artist,
                    album: album,
                    durationSeconds: totalMs / 1000.0
                )
            }
        }
        observers.append(musicObserver)

        let spotifyObserver = center.addObserver(
            forName: NSNotification.Name("com.spotify.client.PlaybackStateChanged"),
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let info = notification.userInfo
            let state = info?["Player State"] as? String ?? ""
            let name = info?["Name"] as? String ?? ""
            let artist = info?["Artist"] as? String ?? ""
            let album = info?["Album"] as? String ?? ""
            let totalMs = (info?["Duration"] as? NSNumber)?.doubleValue ?? 0
            let pos = (info?["Playback Position"] as? NSNumber)?.doubleValue ?? 0
            MainActor.assumeIsolated {
                self?.handleNativeTrackUpdate(
                    source: .spotify,
                    state: state,
                    title: name,
                    artist: artist,
                    album: album,
                    durationSeconds: totalMs / 1000.0,
                    positionSeconds: pos
                )
            }
        }
        observers.append(spotifyObserver)
    }

    private func handleNativeTrackUpdate(
        source newSource: SourceApp,
        state: String,
        title newTitle: String,
        artist newArtist: String,
        album newAlbum: String,
        durationSeconds: TimeInterval,
        positionSeconds: TimeInterval? = nil
    ) {
        let normalizedState = state.lowercased()
        if normalizedState == "stopped" || newTitle.isEmpty {
            if self.source == newSource {
                isNativePlayerActive = false
                isPlaying = false
                stopProgressLoop()
                onChange?()
            }
            return
        }

        let trackKey = "\(newSource.displayName)|\(newTitle)|\(newArtist)"
        let trackChanged = (trackKey != currentTrackKey)
        currentTrackKey = trackKey

        source = newSource
        title = newTitle
        artist = newArtist
        album = newAlbum
        duration = max(0, durationSeconds)
        automationError = nil

        if let positionSeconds {
            elapsed = max(0, min(duration > 0 ? duration : positionSeconds, positionSeconds))
        } else if trackChanged {
            elapsed = 0
        }

        if trackChanged {
            artwork = artworkCache[trackKey]
            fetchNativeArtworkIfNeeded(source: newSource, trackKey: trackKey)
        }

        let playing = (normalizedState == "playing")
        isPlaying = playing
        isNativePlayerActive = playing
        if playing {
            startProgressLoop()
        } else {
            stopProgressLoop()
        }
        onChange?()
    }

    private func fetchNativeArtworkIfNeeded(source: SourceApp, trackKey: String) {
        guard artworkCache[trackKey] == nil else { return }
        artworkFetchTask?.cancel()
        if source == .spotify {
            artworkFetchTask = Task { [weak self] in
                let artURLString = await self?.runScriptReturningString(
                    "tell application \"Spotify\" to return artwork url of current track"
                )
                guard let self, !Task.isCancelled,
                      let artURLString,
                      let url = URL(string: artURLString) else { return }
                await self.downloadArtwork(from: url, cacheKey: trackKey)
            }
        }
    }

    // MARK: - Browser Media Detection (YouTube Music / YouTube)

    private func startBrowserPollLoop() {
        guard browserPollTask == nil else { return }
        browserPollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2.0))
                guard !Task.isCancelled, let self, self.isEnabledLocally else { return }
                await self.checkBrowserMediaIfNeeded()
            }
        }
    }

    private func checkBrowserMediaIfNeeded(force: Bool = false) async {
        guard isEnabledLocally, !isQueryingBrowser else { return }
        if isNativePlayerActive { return }
        // Skip AppleScript polling whenever the companion browser extension is streaming updates.
        if isBridgeActive { return }
        if isExtensionConnected {
            isExtensionConnected = false
        }

        let runningBundleIDs = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let candidates = Self.supportedBrowsers.filter {
            runningBundleIDs.contains($0.bundleID) && !deniedBrowserBundleIDs.contains($0.bundleID)
        }
        guard !candidates.isEmpty else {
            if let source, source.isBrowser {
                clearBrowserTrack()
            }
            return
        }

        if !force && !isSystemAudioRunning && !(source?.isBrowser == true) {
            return
        }

        isQueryingBrowser = true
        defer { isQueryingBrowser = false }

        var foundAny = false
        for browser in candidates {
            let result = await queryBrowserTab(browser)
            switch result {
            case .found(let info):
                if let parsed = Self.parseBrowserMediaTitle(rawTitle: info.title, url: info.url) {
                    foundAny = true
                    automationError = nil

                    let newSource = SourceApp.browser(appName: browser.appName, bundleID: browser.bundleID, site: parsed.site)
                    let videoID = Self.extractYouTubeVideoID(from: info.url)
                    let trackKey = videoID.map { "yt:\($0)" } ?? "br:\(parsed.title)|\(parsed.artist)"
                    let trackChanged = (trackKey != currentTrackKey)
                    currentTrackKey = trackKey

                    let resolvedPlaying: Bool
                    if let jsPaused = info.jsPaused {
                        resolvedPlaying = !jsPaused
                    } else {
                        resolvedPlaying = isSystemAudioRunning
                    }

                    let changed = (source != newSource || title != parsed.title || artist != parsed.artist || isPlaying != resolvedPlaying || trackChanged)
                    source = newSource
                    title = parsed.title
                    artist = parsed.artist
                    album = ""
                    isPlaying = resolvedPlaying

                    if let jsDuration = info.jsDuration, jsDuration > 0 {
                        duration = jsDuration
                    } else if trackChanged {
                        duration = 0
                    }

                    if let jsCurrentTime = info.jsCurrentTime, jsCurrentTime >= 0 {
                        if !isScrubbing && (trackChanged || Date() >= scrubLockUntil) {
                            elapsed = duration > 0 ? min(duration, jsCurrentTime) : jsCurrentTime
                        }
                    } else if trackChanged {
                        elapsed = 0
                    }

                    if trackChanged || artwork == nil {
                        if let cached = artworkCache[trackKey] {
                            artwork = cached
                        } else {
                            if trackChanged { artwork = nil }
                            if let jsArt = info.jsArtworkURL, let url = URL(string: jsArt) {
                                fetchBrowserArtwork(primaryURL: url, fallbackVideoID: videoID, cacheKey: trackKey)
                            } else if let videoID, let url = URL(string: "https://i.ytimg.com/vi/\(videoID)/hqdefault.jpg") {
                                fetchBrowserArtwork(primaryURL: url, fallbackVideoID: nil, cacheKey: trackKey)
                            }
                        }
                    }

                    if isPlaying {
                        startProgressLoop()
                    } else {
                        stopProgressLoop()
                    }

                    if changed {
                        onChange?()
                    }
                    break
                }
            case .permissionDenied:
                deniedBrowserBundleIDs.insert(browser.bundleID)
                automationError = "Allow \(browser.appName) in Automation"
                onChange?()
            case .notFound:
                break
            }
            if foundAny { break }
        }

        if !foundAny, let source, source.isBrowser {
            clearBrowserTrack()
        }
    }

    private func fetchBrowserArtwork(primaryURL: URL, fallbackVideoID: String?, cacheKey: String) {
        artworkFetchTask?.cancel()
        artworkFetchTask = Task { [weak self] in
            guard let self else { return }
            let loaded = await self.downloadArtwork(from: primaryURL, cacheKey: cacheKey)
            if !loaded, let videoID = fallbackVideoID,
               let fallbackURL = URL(string: "https://i.ytimg.com/vi/\(videoID)/hqdefault.jpg") {
                await self.downloadArtwork(from: fallbackURL, cacheKey: cacheKey)
            }
        }
    }

    @discardableResult
    private func downloadArtwork(from url: URL, cacheKey: String) async -> Bool {
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard !Task.isCancelled else { return false }
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return false
            }
            guard let image = NSImage(data: data) else { return false }
            // Keep memory cache small (~25 recent songs).
            if artworkCache.count > 24 {
                artworkCache.removeAll()
            }
            artworkCache[cacheKey] = image
            if currentTrackKey == cacheKey {
                artwork = image
                onChange?()
            }
            return true
        } catch {
            return false
        }
    }

    private func clearBrowserTrack() {
        currentTrackKey = ""
        source = nil
        title = ""
        artist = ""
        album = ""
        artwork = nil
        duration = 0
        elapsed = 0
        isPlaying = false
        stopProgressLoop()
        onChange?()
    }

    private struct BrowserTabInfo: Sendable {
        let url: String
        let title: String
        let jsCurrentTime: TimeInterval?
        let jsDuration: TimeInterval?
        let jsPaused: Bool?
        let jsArtworkURL: String?
    }

    private enum BrowserQueryResult: Sendable {
        case found(BrowserTabInfo)
        case permissionDenied
        case notFound
    }

    private func queryBrowserTab(_ browser: BrowserSpec) async -> BrowserQueryResult {
        // Optional JS metadata snippet: silently skipped if the browser disables Apple Events JS.
        let jsSnippet = """
        (function(){var v=document.querySelector('video');var a='';try{var ms=navigator.mediaSession&&navigator.mediaSession.metadata;if(ms&&ms.artwork&&ms.artwork.length){a=ms.artwork[ms.artwork.length-1].src||'';}}catch(e){}return v?(Math.floor(v.currentTime*10)/10+'|'+Math.floor((v.duration||0)*10)/10+'|'+(v.paused?'1':'0')+'|'+a):'';})()
        """

        let script: String
        if browser.isSafari {
            script = """
            tell application "Safari"
                repeat with w in windows
                    repeat with t in tabs of w
                        set u to ""
                        try
                            set u to URL of t
                        end try
                        if u contains "music.youtube.com" or u contains "youtube.com/watch" then
                            set meta to ""
                            try
                                set meta to do JavaScript "\(jsSnippet)" in t
                            end try
                            return u & linefeed & (name of t) & linefeed & meta
                        end if
                    end repeat
                end repeat
            end tell
            return ""
            """
        } else {
            // Prefer music.youtube.com first, then youtube.com/watch.
            script = """
            tell application "\(browser.appName)"
                repeat with targetSite in {"music.youtube.com", "youtube.com/watch"}
                    repeat with w in windows
                        repeat with t in tabs of w
                            set u to ""
                            try
                                set u to URL of t
                            end try
                            if u contains targetSite then
                                set meta to ""
                                try
                                    set meta to execute t javascript "\(jsSnippet)"
                                end try
                                return u & linefeed & (title of t) & linefeed & meta
                            end if
                        end repeat
                    end repeat
                end repeat
            end tell
            return ""
            """
        }

        return await Task.detached(priority: .utility) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", script]

            let outPipe = Pipe()
            let errPipe = Pipe()
            process.standardOutput = outPipe
            process.standardError = errPipe

            do {
                try process.run()
                process.waitUntilExit()
            } catch {
                return .notFound
            }

            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            if process.terminationStatus != 0 {
                let errString = String(data: errData, encoding: .utf8) ?? ""
                if errString.contains("-1743") || errString.lowercased().contains("not authorized") {
                    return .permissionDenied
                }
                return .notFound
            }

            let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            let output = (String(data: outData, encoding: .utf8) ?? "").trimmingCharacters(in: .newlines)
            guard !output.isEmpty else { return .notFound }

            let lines = output.components(separatedBy: .newlines)
            guard lines.count >= 2 else { return .notFound }
            let url = lines[0].trimmingCharacters(in: .whitespacesAndNewlines)
            let tabTitle = lines[1].trimmingCharacters(in: .whitespacesAndNewlines)

            var jsCurrent: TimeInterval?
            var jsDuration: TimeInterval?
            var jsPaused: Bool?
            var jsArt: String?

            if lines.count >= 3 {
                let meta = lines[2].trimmingCharacters(in: .whitespacesAndNewlines)
                if !meta.isEmpty {
                    let parts = meta.split(separator: "|", maxSplits: 3, omittingEmptySubsequences: false)
                    if parts.count >= 3 {
                        jsCurrent = Double(parts[0])
                        if let d = Double(parts[1]), d > 0 {
                            jsDuration = d
                        }
                        jsPaused = (parts[2] == "1")
                        if parts.count == 4 && !parts[3].isEmpty {
                            jsArt = String(parts[3])
                        }
                    }
                }
            }

            return .found(BrowserTabInfo(
                url: url,
                title: tabTitle,
                jsCurrentTime: jsCurrent,
                jsDuration: jsDuration,
                jsPaused: jsPaused,
                jsArtworkURL: jsArt
            ))
        }.value
    }

    // MARK: - CoreAudio Output Running Listener

    private func installAudioActivityListeners() {
        guard defaultDeviceListener == nil else { return }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in
                self?.attachToCurrentOutputDevice()
            }
        }
        defaultDeviceListener = block
        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            DispatchQueue.main,
            block
        )
        attachToCurrentOutputDevice()
    }

    private func removeDefaultDeviceListener() {
        guard let block = defaultDeviceListener else { return }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectRemovePropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            DispatchQueue.main,
            block
        )
        defaultDeviceListener = nil
    }

    private func attachToCurrentOutputDevice() {
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        )
        guard status == noErr, deviceID != kAudioObjectUnknown else {
            detachAudioRunningListener()
            isSystemAudioRunning = false
            return
        }
        if deviceID == observedDeviceID { return }

        detachAudioRunningListener()
        observedDeviceID = deviceID
        readAudioRunningState()

        var runAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in
                self?.readAudioRunningState()
            }
        }
        runningStateListener = block
        AudioObjectAddPropertyListenerBlock(deviceID, &runAddr, DispatchQueue.main, block)
    }

    private func detachAudioRunningListener() {
        guard observedDeviceID != kAudioObjectUnknown, let block = runningStateListener else {
            observedDeviceID = kAudioObjectUnknown
            runningStateListener = nil
            return
        }
        var runAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectRemovePropertyListenerBlock(observedDeviceID, &runAddr, DispatchQueue.main, block)
        runningStateListener = nil
        observedDeviceID = kAudioObjectUnknown
    }

    private func readAudioRunningState() {
        guard observedDeviceID != kAudioObjectUnknown else { return }
        var runAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var running: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(observedDeviceID, &runAddr, 0, nil, &size, &running)
        guard status == noErr else { return }

        let nowRunning = (running != 0)
        let changed = (nowRunning != isSystemAudioRunning)
        isSystemAudioRunning = nowRunning

        if changed {
            if let source, source.isBrowser {
                isPlaying = nowRunning
                if isPlaying {
                    startProgressLoop()
                } else {
                    stopProgressLoop()
                }
                onChange?()
            }
            if nowRunning && !isNativePlayerActive {
                Task { [weak self] in
                    await self?.checkBrowserMediaIfNeeded(force: true)
                }
            }
        }
    }

    // MARK: - Playback Progress & Controls

    private func startProgressLoop() {
        lastTickDate = Date()
        guard progressTask == nil else { return }
        progressTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled, let self, self.isPlaying else { return }
                let now = Date()
                let delta = now.timeIntervalSince(self.lastTickDate ?? now)
                self.lastTickDate = now
                if !self.isScrubbing && Date() >= self.scrubLockUntil {
                    if self.duration > 0 {
                        self.elapsed = min(self.duration, self.elapsed + delta)
                    } else {
                        self.elapsed += delta
                    }
                    self.onChange?()
                }
            }
        }
    }

    private func stopProgressLoop() {
        progressTask?.cancel()
        progressTask = nil
        lastTickDate = nil
    }

    private func runAppleScriptCommand(_ command: String) {
        let appName = (source == .spotify) ? "Spotify" : "Music"
        let script = "tell application \"\(appName)\" to \(command)"
        Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", script]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try? process.run()
        }
    }

    private func runScriptReturningString(_ script: String) async -> String? {
        await Task.detached(priority: .utility) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", script]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
                process.waitUntilExit()
            } catch {
                return nil
            }
            guard process.terminationStatus == 0 else { return nil }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let str = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (str?.isEmpty == false) ? str : nil
        }.value
    }

    /// Posts a macOS media key press + release (Play/Pause = 16, Next = 17, Previous = 18).
    private func sendMediaKey(keyType: Int32) {
        func post(isDown: Bool) {
            let flags = isDown ? 0xA00 : 0xB00
            let data1 = Int((keyType << 16) | Int32(flags))
            let event = NSEvent.otherEvent(
                with: .systemDefined,
                location: .zero,
                modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(flags)),
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                subtype: 8,
                data1: data1,
                data2: -1
            )
            event?.cgEvent?.post(tap: .cghidEventTap)
        }
        post(isDown: true)
        post(isDown: false)
    }
}

/// Full-width Now Playing hero card when a song is loaded (album art, title, artist,
/// song progress bar, and Prev / Play-Pause / Next controls).
private struct MusicExpandedCard: View {
    let provider: MusicActivityProvider

    var body: some View {
        if provider.hasTrack {
            fullNowPlayingCard
        } else {
            emptyMusicCard
        }
    }

    private var fullNowPlayingCard: some View {
        HStack(spacing: 12) {
            // Album photo
            Group {
                if let artwork = provider.artwork {
                    Image(nsImage: artwork)
                        .resizable()
                        .scaledToFill()
                } else {
                    ZStack {
                        provider.accentColor.opacity(0.22)
                        Image(systemName: "music.note")
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundStyle(provider.accentColor)
                    }
                }
            }
            .frame(width: 70, height: 70)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.white.opacity(0.14), lineWidth: 0.75)
            }
            .shadow(color: provider.accentColor.opacity(provider.isPlaying ? 0.25 : 0.08), radius: 8, x: 0, y: 2)

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .top, spacing: 6) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(provider.title)
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white)
                            .lineLimit(1)

                        Text(provider.artist.isEmpty ? (provider.source?.displayName ?? "Music") : provider.artist)
                            .font(.system(size: 10.5, weight: .regular))
                            .foregroundStyle(Color.white.opacity(0.58))
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    Button {
                        provider.openSourceApp()
                    } label: {
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.60))
                            .frame(width: 20, height: 20)
                            .background(Color.white.opacity(0.08), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Open \(provider.source?.displayName ?? "Music")")
                }

                // Interactive song progress tracker (click or drag knob smoothly to seek).
                VStack(spacing: 3) {
                    GeometryReader { geo in
                        let progress = CGFloat(provider.playbackProgress)
                        let trackHeight: CGFloat = provider.isScrubbing ? 6 : 4
                        let knobSize: CGFloat = provider.isScrubbing ? 12 : 9
                        let clampedWidth = max(0, geo.size.width)
                        let fillWidth = max(0, clampedWidth * progress)

                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.white.opacity(0.18))
                                .frame(height: trackHeight)

                            if provider.canScrub {
                                Capsule()
                                    .fill(provider.accentColor)
                                    .frame(width: max(trackHeight, fillWidth), height: trackHeight)

                                Circle()
                                    .fill(Color.white)
                                    .frame(width: knobSize, height: knobSize)
                                    .shadow(color: provider.accentColor.opacity(0.65), radius: provider.isScrubbing ? 5 : 2)
                                    .offset(x: min(max(0, fillWidth - knobSize / 2), max(0, clampedWidth - knobSize)))
                            } else if provider.isPlaying {
                                Capsule()
                                    .fill(provider.accentColor.opacity(0.85))
                                    .frame(width: clampedWidth, height: trackHeight)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        .animation(provider.isScrubbing ? nil : .linear(duration: 0.25), value: progress)
                        .animation(.easeOut(duration: 0.12), value: provider.isScrubbing)
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { gesture in
                                    guard provider.canScrub, clampedWidth > 0 else { return }
                                    provider.updateScrub(fraction: Double(gesture.location.x / clampedWidth))
                                }
                                .onEnded { gesture in
                                    guard provider.canScrub, clampedWidth > 0 else { return }
                                    provider.seek(to: Double(gesture.location.x / clampedWidth))
                                }
                        )
                    }
                    .frame(height: 14)

                    HStack {
                        Text(provider.formattedTime(provider.displayedElapsed))
                            .font(.system(size: 9, weight: provider.isScrubbing ? .semibold : .medium, design: .monospaced))
                            .foregroundStyle(provider.isScrubbing ? .white : Color.white.opacity(0.45))

                        Spacer()

                        Text(provider.duration > 0 ? provider.formattedTime(provider.duration) : (provider.source?.displayName ?? "Live"))
                            .font(.system(size: 9, weight: .medium, design: .monospaced))
                            .foregroundStyle(Color.white.opacity(0.45))
                    }
                }

                // Playback buttons: Previous / Play-Pause / Next
                HStack(spacing: 22) {
                    Spacer()
                    Button { provider.previousTrack() } label: {
                        Image(systemName: "backward.fill")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.white.opacity(0.88))
                            .frame(width: 24, height: 20)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Previous song")

                    Button { provider.togglePlayPause() } label: {
                        Image(systemName: provider.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 12))
                            .fontWeight(.bold)
                            .foregroundStyle(.black)
                            .frame(width: 30, height: 22)
                            .background(provider.accentColor, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(provider.isPlaying ? "Pause song" : "Play song")

                    Button { provider.nextTrack() } label: {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.white.opacity(0.88))
                            .frame(width: 24, height: 20)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Next song")
                    Spacer()
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(width: 472, height: 100, alignment: .center)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.white.opacity(0.06))
        )
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(provider.accentColor.opacity(provider.isPlaying ? 0.38 : 0.14), lineWidth: 0.75)
        }
    }

    private var emptyMusicCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: "music.note")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(provider.accentColor)
                Text("Now Playing")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
                Button {
                    provider.openSourceApp()
                } label: {
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.55))
                        .frame(width: 18, height: 18)
                        .background(Color.white.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
            }

            if let errorText = provider.automationError {
                Text(errorText)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(Color(red: 1.0, green: 0.72, blue: 0.24))
                    .lineLimit(2)
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    Button {
                        provider.openAutomationSettings()
                    } label: {
                        Text("Settings")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.white.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        provider.retryBrowserDetection()
                    } label: {
                        Text("Retry")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(provider.accentColor, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            } else {
                Text("Play in Music, Spotify, or YT Music in your browser")
                    .font(.system(size: 9.5, weight: .regular))
                    .foregroundStyle(Color.white.opacity(0.50))
                    .lineLimit(2)
                Spacer(minLength: 0)
                Button {
                    provider.retryBrowserDetection()
                } label: {
                    Text("Detect Browser")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(provider.accentColor.opacity(0.28), in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(10)
        .frame(width: 204, height: 96, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(0.055))
        )
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.white.opacity(0.08), lineWidth: 0.75)
        }
    }
}
