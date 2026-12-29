import SwiftUI
import AVFoundation
import OfflineCore

@MainActor final class HistoryModel: NSObject, ObservableObject, AVAudioPlayerDelegate {
    let store: TranslationHistory
    @Published private(set) var entries: [HistoryEntry] = []
    @Published var error: String?
    @Published private(set) var playingID: UUID?
    @Published private(set) var isPaused = false
    @Published private(set) var playbackSpeed = PlaybackSpeed.normal
    private var player: AVAudioPlayer?
    private var playbackURL: URL?
    private var generation = 0
    private var prepared = false
    private let temporary: URL
    private let defaults: UserDefaults
    init(store: TranslationHistory, defaults: UserDefaults = .standard,
         temporary: URL = FileManager.default.temporaryDirectory.appendingPathComponent("HistoryExports")) {
        self.store = store; self.defaults = defaults; self.temporary = temporary
        super.init()
    }
    /// Limits as currently edited; settings persist every slider step immediately.
    static func policy(in d: UserDefaults) -> HistoryPolicy {
        HistoryPolicy(textCount: d.object(forKey: "historyTextCount") == nil ? 100 : d.integer(forKey: "historyTextCount"),
            audioCount: d.object(forKey: "historyAudioCount") == nil ? 10 : d.integer(forKey: "historyAudioCount"),
            textDays: d.object(forKey: "historyTextDays") == nil ? 30 : d.integer(forKey: "historyTextDays"),
            audioDays: d.object(forKey: "historyAudioDays") == nil ? 30 : d.integer(forKey: "historyAudioDays"),
            imageCount: d.object(forKey: "historyImageCount") == nil ? 20 : d.integer(forKey: "historyImageCount"),
            imageDays: d.object(forKey: "historyImageDays") == nil ? 30 : d.integer(forKey: "historyImageDays"))
    }
    static let appliedPolicyKey = "historyAppliedPolicy"
    /// Pruning uses the limits confirmed by closing the settings: a scene activation while the
    /// slider passes "1 day" must not delete older history (audit 22.10, iOS M1).
    /// The first refresh (also after an update from a build without this key) confirms the limits then in effect.
    var appliedPolicy: HistoryPolicy {
        if let policy = defaults.data(forKey: Self.appliedPolicyKey).flatMap({ try? JSONDecoder().decode(HistoryPolicy.self, from: $0) }) { return policy }
        return confirmCurrentPolicy()
    }
    @discardableResult private func confirmCurrentPolicy() -> HistoryPolicy {
        let policy = Self.policy(in: defaults)
        if let data = try? JSONEncoder().encode(policy) { defaults.set(data, forKey: Self.appliedPolicyKey) }
        return policy
    }
    func confirmPolicy() async { confirmCurrentPolicy(); await refresh() }
    /// A camera workspace can avoid rasterizing a result that won't be archived.
    private func recordingEnabled(_ key: String) -> Bool {
        // UserDefaults arguments and migrated values can be strings ("NO").
        // Preserve the default only for an absent preference, not a string false.
        defaults.boolPreference(key, fallback: true)
    }
    var imageArchiveOptions: (text: Bool, image: Bool) {
        (recordingEnabled("historyRecordText"), recordingEnabled("historyRecordImages"))
    }
    func applyRecordingSettings() async {
        let options = imageArchiveOptions
        await store.setRecording(text: options.text,
                                 audio: recordingEnabled("historyRecordAudio"),
                                 images: options.image)
    }
    func refresh() async {
        await applyRecordingSettings()
        do {
            if !prepared { try? FileManager.default.removeItem(at: temporary); prepared = true }
            try await store.setPolicy(appliedPolicy)
            let current = try await store.list()
            if entries != current { entries = current }
            if error != nil { error = nil }
        } catch { self.error = error.localizedDescription }
    }
    func clear() async {
        stopPlayback()
        do {
            try await store.removeAll()
            entries = try await store.list()
            if FileManager.default.fileExists(atPath: temporary.path) { try FileManager.default.removeItem(at: temporary) }
            error = nil
        } catch { self.error = error.localizedDescription }
    }
    func remove(_ entry: HistoryEntry) async {
        if playingID == entry.id { stopPlayback() }
        do { try await store.remove(entry.id); await refresh() } catch { self.error = error.localizedDescription }
    }
    func imageURL(_ id: UUID) async -> URL? {
        do { return try await store.copyImage(id, into: temporary) }
        catch { self.error = error.localizedDescription; return nil }
    }
    #if os(macOS)
    func saveRenderedImage(_ image: CGImage?, blocks: [TranslatedImageBlock], source: SpeechLanguage, target: SpeechLanguage) async throws {
        await applyRecordingSettings()
        try await store.saveRenderedImage(image, original: blocks.map(\.original).joined(separator: "\n\n"),
            translation: blocks.map(\.translation).joined(separator: "\n\n"), source: source, target: target)
        await refresh()
    }
    #endif
    func saveImage(_ png: Data?, blocks: [TranslatedImageBlock], source: SpeechLanguage, target: SpeechLanguage) async throws {
        await applyRecordingSettings()
        _ = try await store.saveImage(png, original: blocks.map(\.original).joined(separator: "\n\n"),
            translation: blocks.map(\.translation).joined(separator: "\n\n"), source: source, target: target)
        await refresh()
    }
    func shareURL(_ id: UUID) async -> URL? {
        do { return try await store.copyAudio(id, into: temporary) }
        catch { self.error = error.localizedDescription; return nil }
    }
    func play(_ entry: HistoryEntry) async {
        await play(entry) { try await self.store.copyAudio(entry.id, into: self.temporary) }
    }
    func play(_ entry: HistoryEntry, copy: () async throws -> URL) async {
        if playingID == entry.id { stopPlayback(); return }
        stopPlayback()
        let id = generation
        playingID = entry.id
        do {
            // A later click can stop playback or start another row during the copy.
            // Neither the old file nor a late error belongs to that new selection.
            let url = try await copy()
            guard generation == id else { try? FileManager.default.removeItem(at: url); return }
            playbackURL = url
            try Task.checkCancellation()
        #if os(iOS)
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        #endif
        #if os(iOS)
            try AVAudioSession.sharedInstance().setActive(true)
        #endif
            let player = try AVAudioPlayer(contentsOf: url); player.delegate = self
            player.enableRate = true; player.rate = Float(playbackSpeed.rawValue)
            self.player = player
            guard player.play() else { throw PipelineError.invalidAudio }
        } catch {
            guard generation == id else { return }
            if !Task.isCancelled && !(error is CancellationError) { self.error = error.localizedDescription }
            stopPlayback()
        }
    }
    func stopPlayback() {
        isPaused = false
        generation += 1; player?.stop(); player = nil
        if let playbackURL { try? FileManager.default.removeItem(at: playbackURL) }
        playbackURL = nil
        #if os(iOS)
        if playingID != nil { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
        #endif
        playingID = nil
    }
    func togglePause() {
        guard let player else { return }
        if isPaused {
            guard player.play() else { error = PipelineError.invalidAudio.localizedDescription; stopPlayback(); return }
            isPaused = false
        } else { player.pause(); isPaused = true }
    }
    func setPlaybackSpeed(_ speed: PlaybackSpeed) {
        playbackSpeed = speed; player?.rate = Float(speed.rawValue)
    }
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            guard let self, self.player === player else { return }
            if !flag { self.error = PipelineError.invalidAudio.localizedDescription }
            self.stopPlayback()
        }
    }
    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        audioPlayerDidFinishPlaying(player, successfully: false)
    }
}
struct SharedAudio: Identifiable { let id = UUID(); let url: URL }
#if os(iOS)
struct AudioShareSheet: UIViewControllerRepresentable {
    let item: SharedAudio
    let done: () -> Void
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [item.url], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in done() }
        return controller
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

#endif
