import AppKit
import Combine
import LirisCore
import UniformTypeIdentifiers

enum Section: String, CaseIterable {
    case listening = "Now Playing", search = "Find Lyrics", appearance = "Appearance", help = "Connection Guide"
    var symbol: String {
        switch self { case .listening: "play.circle"; case .search: "magnifyingglass"; case .appearance: "slider.horizontal.3"; case .help: "questionmark.circle" }
    }
}

enum OverlayMode: String, CaseIterable, Identifiable {
    case classic = "3-Line"
    case compact = "1-Line"
    case minimal = "Minimal"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .classic: "text.aligncenter"
        case .compact: "minus.rectangle"
        case .minimal: "textformat"
        }
    }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var section: Section = .listening
    @Published var source: MusicSource { didSet { UserDefaults.standard.set(source.rawValue, forKey: "source"); sourceChanged() } }
    @Published var browser: Browser { didSet { UserDefaults.standard.set(browser.rawValue, forKey: "browser"); sourceChanged() } }
    @Published var connected = false
    @Published var demo = false
    @Published private(set) var audioActivity = AudioCaptureActivity()
    @Published var snapshot: TrackSnapshot?
    @Published var record: LyricsRecord? { didSet { lines = record?.lines ?? [] } }
    private(set) var lines: [LyricLine] = []
    @Published var position: Double = 0
    @Published var duration: Double = 0
    @Published var playing = false { didSet { if playing != oldValue { updateOverlayAutoHide() } } }
    @Published var loading = false
    @Published var status = "Ready to listen"
    @Published var transientNotice: String?
    @Published var connectionError: String?
    @Published var lyricsError: String?
    @Published var lyricsResolution: LyricsResolution?
    @Published var playerTimeHealth: PlayerTimeHealth = .consistent
    @Published var playerTimeMessage = ""
    @Published private(set) var effectiveTimeSource: PlayerTimeSource = .media
    @Published var searchQuery = ""
    @Published var searchResults: [LyricsRecord] = []
    @Published var searching = false
    @Published var searchError: String?
    @Published var didSearch = false
    @Published var offset: Double = 0 {
        didSet {
            guard let activeSignature, offset.isFinite else { return }
            var saved = UserDefaults.standard.dictionary(forKey: "trackOffsets") ?? [:]
            if abs(offset) < 0.001 {
                guard saved.removeValue(forKey: activeSignature.key) != nil else { return }
            } else { saved[activeSignature.key] = offset }
            UserDefaults.standard.set(saved, forKey: "trackOffsets")
        }
    }
    @Published var overlayVisible = false { didSet { if overlayVisible != oldValue { updateOverlayAutoHide() } } }
    @Published var overlayLocked: Bool {
        didSet {
            if persistLockState { UserDefaults.standard.set(overlayLocked, forKey: "overlayLocked") }
            if overlayVisible { overlayController.updateLock() }
        }
    }
    @Published var overlayMode: OverlayMode {
        didSet {
            UserDefaults.standard.set(overlayMode.rawValue, forKey: "overlayMode")
            if overlayVisible { overlayController.updateAppearance() }
        }
    }
    @Published var overlayVibrancy: Bool {
        didSet {
            UserDefaults.standard.set(overlayVibrancy, forKey: "overlayVibrancy")
            if overlayVisible { overlayController.updateAppearance() }
        }
    }
    @Published var autoHideOverlayWhenPaused: Bool {
        didSet {
            UserDefaults.standard.set(autoHideOverlayWhenPaused, forKey: "autoHideOverlayWhenPaused")
            updateOverlayAutoHide()
        }
    }
    @Published var menuBarLyricsEnabled: Bool {
        didSet { UserDefaults.standard.set(menuBarLyricsEnabled, forKey: "menuBarLyricsEnabled") }
    }
    @Published var globalHotKeysEnabled: Bool {
        didSet {
            UserDefaults.standard.set(globalHotKeysEnabled, forKey: "globalHotKeysEnabled")
            updateGlobalHotKeys()
        }
    }
    @Published var fontSize: Double { didSet { UserDefaults.standard.set(fontSize, forKey: "fontSize") } }
    @Published var opacity: Double { didSet { UserDefaults.standard.set(opacity, forKey: "opacity") } }
    @Published var accentName: String { didSet { UserDefaults.standard.set(accentName, forKey: "accent") } }

    private var pollTask: Task<Void, Never>?
    private let audio: any AudioCaptureControlling
    private let pollPlayer: @MainActor (MusicSource, Browser) async throws -> TrackSnapshot?
    private let allowGlobalHotKeys: Bool
    private let persistLockState: Bool
    private var hotKeyManager: GlobalHotKeyManager?
    private var overlayAutoHideTask: Task<Void, Never>?
    private var overlayAutoHidden = false
    private var noticeTask: Task<Void, Never>?
    private var nextImportID = -2
    private var audioActivityPreview: AudioCaptureActivity?
    private var audioStartTask: Task<Void, Never>?
    private var audioRequest = UUID()
    private var lyricTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private var ticker: AnyCancellable?
    private var clock = PlaybackClock()
    private var timeMonitor = PlayerTimeMonitor()
    private var activeSignature: TrackSignature?
    private var generation = UUID()
    private var searchGeneration = UUID()
    private var lyricGeneration = UUID()
    private var selectedTrackKey = ""
    private var selectedDuration: Double = 0
    private let client: LyricsClient
    lazy var overlayController = OverlayController(model: self)

    var activeIndex: Int? { LRCParser.activeIndex(in: lines, at: position, adjustment: offset) }
    var title: String { snapshot?.title ?? record?.trackName ?? "Play a song.\nFollow the lyrics." }
    var artist: String { snapshot?.artist ?? record?.artistName ?? (connected ? "Waiting for music from your player." : "Connect a player to start listening.") }
    var hasTrack: Bool { snapshot != nil || record != nil }
    var canSeek: Bool { hasTrack && snapshot?.positionSource != "recognition" && snapshot?.positionSource != "extension-progress" && !(connected && source == .youtube && effectiveTimeSource != .media) }
    var syncNeedsAttention: Bool { playerTimeHealth == .waiting || playerTimeHealth == .limited || lyricsResolution?.confidence != .compatible }
    var syncHeadline: String {
        if playerTimeHealth == .waiting { return "Waiting for the player clock" }
        if !connected { return "Manual timer · player disconnected" }
        if loading { return "Checking the lyrics…" }
        if lyricsResolution?.confidence == .incompatible { return "Lyrics version mismatch" }
        if lyricsResolution?.confidence == .uncertain { return "Check the lyrics timing" }
        if playerTimeHealth == .recovered { return "Timing corrected automatically" }
        if playerTimeHealth == .limited { return "Limited timing information" }
        return lyricsResolution?.savedChoice == true ? "Using your saved version" : "Track details and timestamps match"
    }
    var syncExplanation: String {
        if playerTimeHealth == .waiting { return playerTimeMessage }
        if !connected { return "Connect a player or start the manual timer when your music starts." }
        if let issue = lyricsResolution?.reasons.first { return issue }
        if playerTimeHealth == .recovered || playerTimeHealth == .limited { return playerTimeMessage }
        if lyricsResolution?.savedChoice == true { return "Liris remembers your lyrics version and timing adjustment for this track." }
        return "Liris checks the title, artist, version, duration, and timestamps. Alignment with the vocals is unverified."
    }
    var currentText: String {
        if connected && playerTimeHealth == .waiting { return "Waiting for the player clock…" }
        guard let index = activeIndex else { return hasTrack ? "Waiting for the first line…" : "Your music, word by word." }
        return lines[index].text.isEmpty ? "♪" : lines[index].text
    }
    var previousText: String {
        if connected && playerTimeHealth == .waiting { return "" }
        guard let index = activeIndex, index > 0 else { return "" }
        return lines[index - 1].text
    }
    var nextText: String {
        if connected && playerTimeHealth == .waiting { return "" }
        let index = (activeIndex ?? -1) + 1
        guard lines.indices.contains(index) else { return "" }
        return lines[index].text
    }
    var menuBarLyricPreview: String? {
        guard menuBarLyricsEnabled, playing, !audioActivity.isEngaged, hasTrack,
              record?.hasSync == true, playerTimeHealth != .waiting,
              let index = activeIndex else { return nil }
        let raw = lines[index].text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        return raw.count > 34 ? String(raw.prefix(33)) + "…" : raw
    }

    init(connectOnLaunch: Bool = false, audio: (any AudioCaptureControlling)? = nil,
         pollPlayer: @escaping @MainActor (MusicSource, Browser) async throws -> TrackSnapshot? = { try await MediaBridge.poll(source: $0, browser: $1) }) {
        self.audio = audio ?? AutoHub.shared.audio
        self.pollPlayer = pollPlayer
        self.allowGlobalHotKeys = connectOnLaunch
        self.persistLockState = connectOnLaunch
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: "autoAudioEnabled") // Migrate the old opt-in; each session now requires a click.
        source = MusicSource(rawValue: defaults.string(forKey: "source") ?? "") ?? .auto
        browser = Browser(rawValue: defaults.string(forKey: "browser") ?? "") ?? .brave
        let rawFontSize = defaults.object(forKey: "fontSize") == nil ? 28.0 : defaults.double(forKey: "fontSize")
        fontSize = rawFontSize.isFinite ? min(42, max(18, rawFontSize)) : 28
        let rawOpacity = defaults.object(forKey: "opacity") == nil ? 0.88 : defaults.double(forKey: "opacity")
        opacity = rawOpacity.isFinite ? min(1, max(0.15, rawOpacity)) : 0.88
        accentName = defaults.string(forKey: "accent") ?? "Lime"
        overlayLocked = connectOnLaunch ? defaults.bool(forKey: "overlayLocked") : false
        overlayMode = OverlayMode(rawValue: defaults.string(forKey: "overlayMode") ?? "") ?? .classic
        overlayVibrancy = defaults.object(forKey: "overlayVibrancy") == nil ? true : defaults.bool(forKey: "overlayVibrancy")
        autoHideOverlayWhenPaused = defaults.bool(forKey: "autoHideOverlayWhenPaused")
        menuBarLyricsEnabled = defaults.bool(forKey: "menuBarLyricsEnabled")
        globalHotKeysEnabled = defaults.object(forKey: "globalHotKeysEnabled") == nil ? true : defaults.bool(forKey: "globalHotKeysEnabled")

        let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("id.local.liris/lyrics", isDirectory: true)
        client = LyricsClient(cacheDirectory: cache)
        ticker = Timer.publish(every: 0.1, on: .main, in: .common).autoconnect().sink { [weak self] _ in self?.tick() }
        updateGlobalHotKeys()
        if ProcessInfo.processInfo.arguments.contains("--demo") {
            startDemo()
        } else if connectOnLaunch {
            connect()
        }
    }

    private func updateGlobalHotKeys() {
        guard allowGlobalHotKeys else { return }
        guard globalHotKeysEnabled else {
            hotKeyManager?.unregisterAll()
            hotKeyManager = nil
            return
        }
        let manager = hotKeyManager ?? GlobalHotKeyManager()
        hotKeyManager = manager
        manager.register(actions: GlobalHotKeyActions(
            onToggleOverlay: { [weak self] in
                self?.toggleOverlay()
            },
            onToggleLock: { [weak self] in
                guard let self, self.overlayVisible else { return }
                self.overlayLocked.toggle()
                self.showTransientNotice(self.overlayLocked ? "Overlay locked" : "Overlay unlocked")
            },
            onAdvanceOffset: { [weak self] in
                guard let self else { return }
                self.nudgeOffset(0.2)
            },
            onDelayOffset: { [weak self] in
                guard let self else { return }
                self.nudgeOffset(-0.2)
            },
            onResetOffset: { [weak self] in
                self?.resetOffset()
            }
        ))
    }

    func showTransientNotice(_ message: String) {
        noticeTask?.cancel()
        transientNotice = message
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1800))
            guard !Task.isCancelled else { return }
            self?.transientNotice = nil
        }
    }

    private func updateOverlayAutoHide() {
        overlayAutoHideTask?.cancel()
        overlayAutoHideTask = nil
        guard autoHideOverlayWhenPaused, overlayVisible else {
            if overlayAutoHidden {
                overlayAutoHidden = false
                overlayController.setTemporarilyHidden(false)
            }
            return
        }
        if playing {
            if overlayAutoHidden {
                overlayAutoHidden = false
                overlayController.setTemporarilyHidden(false)
            }
            return
        }
        overlayAutoHideTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(2500))
            guard !Task.isCancelled, let self, self.autoHideOverlayWhenPaused, self.overlayVisible, !self.playing else { return }
            self.overlayAutoHidden = true
            self.overlayController.setTemporarilyHidden(true)
        }
    }

    func nudgeOffset(_ delta: Double) {
        guard delta.isFinite else { return }
        let clamped = min(10, max(-10, offset + delta))
        offset = (clamped * 10).rounded() / 10
        showTransientNotice(String(format: "Timing %+.1f s", offset))
    }

    func resetOffset() {
        offset = 0
        showTransientNotice("Timing reset (0.0 s)")
    }

    @discardableResult
    func copyCurrentLyric() -> Bool {
        guard hasTrack else { return false }
        let text: String
        if let index = activeIndex, lines.indices.contains(index) {
            text = lines[index].text.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            text = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !text.isEmpty, text != "♪" else { return false }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        showTransientNotice("Copied current lyric")
        return true
    }

    @discardableResult
    func copyAllLyrics() -> Bool {
        let content: String
        if !lines.isEmpty {
            content = lines.map(\.text).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.joined(separator: "\n")
        } else if let plain = record?.plainLyrics?.trimmingCharacters(in: .whitespacesAndNewlines), !plain.isEmpty {
            content = plain
        } else {
            return false
        }
        guard !content.isEmpty else { return false }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(content, forType: .string)
        showTransientNotice("Copied full lyrics")
        return true
    }

    private func tick() {
        refreshAudioActivity()
        guard playing else { return }
        // Monotonic interpolation follows actual player snapshots; no accumulating timer drift.
        position = min(duration > 0 ? duration : .greatestFiniteMagnitude,
                       clock.position(at: ProcessInfo.processInfo.systemUptime))
        if duration > 0 && position >= duration && (!connected || demo) {
            anchor(position, playing: false)
        }
    }

    private func anchor(_ position: Double, playing: Bool) {
        self.position = max(0, position.isFinite ? position : 0)
        clock = PlaybackClock()
        clock.update(position: self.position, playing: playing, uptime: ProcessInfo.processInfo.systemUptime)
        self.playing = playing
    }

    private func sourceChanged() { disconnect(clear: true) }

    func connect() {
        disconnect(clear: true)
        connected = true; demo = false; connectionError = nil
        let token = UUID(); generation = token
        let selectedSource = source, selectedBrowser = browser
        let pollPlayer = self.pollPlayer
        status = "Connecting to \(selectedSource.rawValue)…"
        pollTask = Task { [weak self] in
            var interval = Duration.seconds(1)
            while !Task.isCancelled {
                do {
                    let track = try await pollPlayer(selectedSource, selectedBrowser)
                    guard let self, self.generation == token, !Task.isCancelled else { return }
                    self.connectionError = nil
                    if let track {
                        self.receive(track)
                        interval = self.effectiveTimeSource != .media ? .milliseconds(250) : .seconds(1)
                    }
                    else {
                        self.clearTrack()
                        self.status = selectedSource == .auto ? AutoHub.shared.route : selectedSource == .youtube ? "Open music.youtube.com in \(selectedBrowser.rawValue) and play a song." : "Open \(selectedSource.rawValue) and play a song."
                    }
                } catch {
                    guard let self, self.generation == token, !Task.isCancelled else { return }
                    self.connectionError = error.localizedDescription
                    self.status = "Check your connection"
                    self.connected = false; self.anchor(self.position, playing: false)
                    return // Avoid repeating permission dialogs or failed requests.
                }
                if let self, self.source == .auto {
                    AutoHub.shared.diagnosticExtras = ["detectedTitle": self.snapshot?.title ?? "", "detectedArtist": self.snapshot?.artist ?? "",
                        "lyricLines": self.lines.count, "lyricsError": self.lyricsError ?? "", "uiStatus": self.status, "connected": self.connected]
                }
                try? await Task.sleep(for: interval)
            }
        }
    }

    func disconnect(clear: Bool = false) {
        stopAudioRecognition()
        AutoHub.shared.stop()
        generation = UUID(); pollTask?.cancel(); pollTask = nil
        connected = false; playing = false; demo = false
        connectionError = nil; status = "Ready to listen"
        if clear { clearTrack() }
    }

    private func clearTrack() {
        lyricTask?.cancel(); lyricGeneration = UUID(); loading = false
        activeSignature = nil; lyricsResolution = nil
        timeMonitor = PlayerTimeMonitor(); playerTimeHealth = .consistent; playerTimeMessage = ""; effectiveTimeSource = .media
        snapshot = nil; record = nil; selectedTrackKey = ""; selectedDuration = 0; lyricsError = nil
        anchor(0, playing: false); duration = 0; offset = 0
    }

    private func receive(_ track: TrackSnapshot) {
        if track.advertisement == true {
            clearTrack(); status = "An ad is playing. Lyrics will return when the song starts."
            return
        }
        let newTrack = snapshot?.key != track.key
        if newTrack { clock = PlaybackClock(); timeMonitor = PlayerTimeMonitor() }
        let measuredDuration = max(0, track.duration ?? 0)
        duration = track.positionSource == "recognition" && measuredDuration == 0 ? (newTrack ? 0 : record?.duration ?? 0) : measuredDuration
        snapshot = track
        let now = ProcessInfo.processInfo.systemUptime
        let decision = (source == .youtube || (source == .auto && track.positionSource?.hasPrefix("extension") == true)) ? timeMonitor.evaluate(media: track.mediaPosition,
            progress: track.progressPosition, visibleClock: track.clockPosition, duration: duration,
            playing: track.playing == true, mediaPlaying: track.mediaPlaying, uptime: now)
            : PlayerTimeDecision(position: track.position ?? 0, source: .media, health: track.positionSource == "recognition" ? .limited : .consistent,
                reason: track.positionSource == "recognition" ? "Position is estimated from an audio sample and adjusted as more samples arrive." : "Player timing is available.")
        playerTimeHealth = decision.health; playerTimeMessage = decision.reason; effectiveTimeSource = decision.source
        clock.update(position: decision.position ?? position, playing: decision.position != nil && track.playing == true,
                     uptime: now, wholeSeconds: decision.wholeSeconds,
                     playbackRate: track.playbackRate ?? 1)
        position = clock.position(at: now)
        playing = decision.position != nil && track.playing == true
        status = source == .auto ? AutoHub.shared.route : decision.health == .waiting ? "Waiting for the player clock" : playing ? "Following \(source.rawValue)" : "Playback paused"
        let changedTrack = selectedTrackKey != track.key
        let resolvedDuration = measuredDuration > 0 && abs(measuredDuration - selectedDuration) > 2
        guard changedTrack || resolvedDuration else { return }
        selectedTrackKey = track.key; selectedDuration = measuredDuration; record = nil; lyricsResolution = nil
        let signature = TrackSignature(title: track.title ?? "", artist: track.artist ?? "", album: track.album ?? "", duration: measuredDuration)
        activeSignature = signature
        if changedTrack || resolvedDuration {
            let saved = UserDefaults.standard.dictionary(forKey: "trackOffsets")?[signature.key] as? Double ?? 0
            offset = saved.isFinite ? min(10, max(-10, saved)) : 0
        }
        loadLyrics()
    }

    func loadLyrics(forceRefresh: Bool = false) {
        lyricTask?.cancel(); lyricGeneration = UUID()
        guard let track = snapshot, let signature = activeSignature else { return }
        let token = lyricGeneration, key = track.key
        loading = true; lyricsError = nil
        lyricTask = Task {
            defer { if lyricGeneration == token { loading = false } }
            do {
                let result = try await client.resolve(signature, forceRefresh: forceRefresh)
                guard !Task.isCancelled, lyricGeneration == token, snapshot?.key == key else { return }
                record = result.record; lyricsResolution = result
                if duration <= 0, let length = result.record?.duration { duration = length }
                if result.record == nil { lyricsError = result.reasons.first ?? "No lyrics found. Try searching by title and artist, or import an .lrc file." }
            } catch {
                guard !Task.isCancelled, lyricGeneration == token else { return }
                lyricsError = "Couldn’t load the lyrics. \(error.localizedDescription)"
            }
        }
    }

    func search() {
        searchTask?.cancel(); searchGeneration = UUID()
        let token = searchGeneration, query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { searchResults = []; didSearch = false; searching = false; return }
        searching = true; searchError = nil; didSearch = true
        searchTask = Task {
            defer { if searchGeneration == token { searching = false } }
            do {
                let results = try await client.search(query)
                guard !Task.isCancelled, searchGeneration == token else { return }
                searchResults = results.sorted { $0.hasSync && !$1.hasSync }
            } catch {
                guard !Task.isCancelled, searchGeneration == token else { return }
                searchError = error.localizedDescription; searchResults = []
            }
        }
    }

    func select(_ result: LyricsRecord) {
        lyricTask?.cancel(); lyricGeneration = UUID(); loading = false
        demo = false
        record = result; offset = 0; lyricsError = nil; section = .listening
        if let signature = activeSignature {
            let assessment = SyncAssessment.assess(result, for: signature)
            lyricsResolution = LyricsResolution(record: result,
                alternatives: lyricsResolution?.alternatives ?? [result], confidence: assessment.confidence,
                reasons: assessment.reasons, comparedVersions: lyricsResolution?.comparedVersions ?? false,
                savedChoice: assessment.confidence != .incompatible)
            Task { await client.rememberChoice(result, for: signature) }
        }
        if snapshot == nil { duration = result.duration; anchor(0, playing: false); status = "Manual lyrics · start the timer with your music" }
    }

    func useAutomaticLyrics() {
        guard let signature = activeSignature else { return }
        Task {
            await client.clearChoice(for: signature)
            guard activeSignature == signature else { return }
            offset = 0
            loadLyrics()
        }
    }

    func importLRC() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "lrc") ?? .plainText, .plainText]
        panel.allowsMultipleSelection = false; panel.message = "Choose a timed lyrics file (.lrc) for the current track."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            guard data.count <= 2_000_000 else { throw BridgeError(message: "This file is too large. Choose an LRC file under 2 MB.") }
            guard let text = String(data: data, encoding: .utf8), !LRCParser.parse(text).isEmpty else {
                throw BridgeError(message: "Choose a UTF-8 LRC file with timestamps such as [00:12.50].")
            }
            let parsed = LRCParser.parse(text)
            let importID = nextImportID
            nextImportID -= 1
            select(LyricsRecord(id: importID, trackName: snapshot?.title ?? url.deletingPathExtension().lastPathComponent,
                                artistName: snapshot?.artist ?? "Local file", duration: duration > 0 ? duration : (parsed.last?.time ?? 0) + 10,
                                syncedLyrics: text))
        } catch { lyricsError = error.localizedDescription }
    }

    func togglePlayback() {
        guard hasTrack else { return }
        if connected, let snapshot {
            let token = generation, selectedSource = source, selectedBrowser = browser
            Task {
                do { try await MediaBridge.control(source: selectedSource, browser: selectedBrowser, track: snapshot) }
                catch { if token == generation { connectionError = error.localizedDescription } }
            }
        } else { anchor(position, playing: !playing) }
    }

    func seek(_ value: Double) {
        guard value.isFinite, canSeek else { return }
        let value = min(max(0, value), max(duration, 0))
        if connected, let snapshot {
            let token = generation, selectedSource = source, selectedBrowser = browser
            Task {
                do {
                    try await MediaBridge.control(source: selectedSource, browser: selectedBrowser, track: snapshot, position: value)
                    if token == generation { anchor(value, playing: playing) }
                } catch { if token == generation { connectionError = error.localizedDescription } }
            }
        } else { anchor(value, playing: playing) }
    }

    func toggleOverlay() {
        if overlayVisible { overlayController.hide() } else { overlayController.show() }
    }

    func startDemo() {
        disconnect(clear: true); demo = true
        let text = """
        [00:00.00]A note hangs in the air
        [00:05.00]It drifts across the evening light
        [00:10.00]Let the world turn for a moment
        [00:15.00]We hear the same old story
        [00:21.00]Every word finds its note
        [00:27.00]In the room we call our own
        [00:33.00]Let the hours wander on
        [00:39.00]This song is ours to keep
        [00:45.00]
        """
        record = LyricsRecord(id: -1, trackName: "Evening Room", artistName: "Liris Studio", albumName: "Studio Demo", duration: 50, syncedLyrics: text)
        duration = 50; anchor(16, playing: true)
        status = "Visual demo · original lyrics, no audio"
        section = .listening
    }

    func applyDiagnosticTrack(title: String, artist: String) {
        source = .auto; connected = true
        receive(TrackSnapshot(available: true, id: "diagnostic", title: title, artist: artist, position: 30, duration: 0, playing: true, positionSource: "recognition"))
    }

    func openAutoExtension() {
        // Register this installed bundle, so downloads require no Python/terminal setup.
        guard let helper = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("LirisBridge"),
              FileManager.default.isExecutableFile(atPath: helper.path) else { return }
        do {
            let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/BraveSoftware/Brave-Browser/NativeMessagingHosts")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let config: [String: Any] = ["name": "id.local.liris.bridge", "description": "Liris local playback bridge", "path": helper.path,
                "type": "stdio", "allowed_origins": ["chrome-extension://lbogacejhoidbiplndajhinepmobfphh/"]]
            try JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted]).write(to: folder.appendingPathComponent("id.local.liris.bridge.json"), options: .atomic)
        } catch { connectionError = "Brave setup failed: " + error.localizedDescription; return }
        if let folder = Bundle.main.resourceURL?.appendingPathComponent("AutoExtension") { NSWorkspace.shared.open(folder) }
        let url = URL(string: "brave://extensions")!
        if let brave = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.brave.Browser") {
            NSWorkspace.shared.open([url], withApplicationAt: brave, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    var canStartAudioRecognition: Bool {
        connected && source == .auto && audio.configured && !audioActivity.isEngaged && audioStartTask == nil
    }
    func refreshAudioActivity() {
        let latest = audioActivityPreview ?? audio.activity
        if latest != audioActivity { audioActivity = latest }
    }
    func enableAudioRecognition() {
        guard canStartAudioRecognition else { return }
        let token = generation, request = UUID()
        audioRequest = request
        audioActivity = AudioCaptureActivity(phase: .starting)
        audioStartTask = Task {
            defer {
                if audioRequest == request { audioStartTask = nil; refreshAudioActivity() }
            }
            guard audioRequest == request, generation == token, connected, source == .auto, !Task.isCancelled else { return }
            do {
                try await audio.start()
                guard audioRequest == request, generation == token, !Task.isCancelled else { return }
                refreshAudioActivity()
                if audioActivity.phase == .active { status = "Listening to system audio with ShazamIO…" }
            } catch {
                guard audioRequest == request, generation == token, !Task.isCancelled else { return }
                audio.reportStartFailure(error); connectionError = error.localizedDescription
            }
        }
    }
    func stopAudioRecognition() {
        audioRequest = UUID(); audioStartTask?.cancel(); audioStartTask = nil
        audio.stop(); refreshAudioActivity()
        if snapshot?.positionSource == "recognition" { clearTrack() }
        status = "Audio recognition turned off"
    }

    // Rendering previews never start capture or a worker.
    func previewAudioActivity(_ activity: AudioCaptureActivity) { audioActivityPreview = activity; refreshAudioActivity() }

    func openYouTube() { NSWorkspace.shared.open(URL(string: "https://music.youtube.com")!) }
    func openAudioPrivacy() { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!) }
    func openAutomation() { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!) }
}
