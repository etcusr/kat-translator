import SwiftUI
import AVFoundation
import OfflineCore

struct ModelPreparationView: View {
    let checking: Bool
    let status: String
    let canCancel: Bool
    let cancel: () -> Void
    var availableSize = CGSize(width: 420, height: 360)
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var verification = ModelVerificationStatus.shared
    @State private var longWait = false

    private var compact: Bool { availableSize.height < 450 || typeSize.isAccessibilitySize }
    private var sceneHeight: CGFloat {
        min(max(0, availableSize.width - 56) * 9 / 16, min(242, availableSize.height * 0.30))
    }

    var body: some View {
        VStack(spacing: compact ? 12 : 20) {
            if !typeSize.isAccessibilitySize || availableSize.height > 420 {
                ZStack {
                    if longWait && !compact && sceneHeight >= 130 {
                        WinterLoadingView(active: true, heightLimit: sceneHeight)
                            .transition(.opacity)
                    } else {
                        ZStack {
                            Color.clear.frame(width: 0, height: 0).background {
                                RadialGradient(colors: [KatTheme.accent.opacity(0.10), .clear],
                                               center: .center, startRadius: 2, endRadius: compact ? 72 : 136)
                                    .frame(width: 272, height: 272)
                            }
                            #if os(iOS)
                            Image("KatLaunch").resizable().scaledToFit()
                                .frame(width: compact ? 86 : 144, height: compact ? 86 : 144)
                            #else
                            Image(nsImage: NSApp.applicationIconImage).resizable().scaledToFit()
                                .frame(width: compact ? 104 : 172, height: compact ? 104 : 172)
                            #endif
                        }
                        .transition(.opacity)
                    }
                }
                .frame(height: compact ? 92 : (longWait ? max(144, sceneHeight) : 144))
                .accessibilityHidden(true)
            }
            VStack(spacing: compact ? 8 : 13) {
                Text(verbatim: "Kat")
                    .font(.system(size: compact ? 32 : 46, weight: .bold, design: .rounded))
                    .tracking(-1.6).foregroundStyle(.white).accessibilityHidden(true)
                HStack(spacing: 10) {
                    PreparationWave().accessibilityHidden(true)
                    Text(status.isEmpty ? L10n.text("Подготовка моделей") : status)
                        .font(.subheadline.weight(.medium)).foregroundStyle(.white.opacity(0.78))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("models.preparation")
                }
                if checking && verification.active {
                    Text(L10n.text("Проверка моделей обычно занимает около 30 секунд. При следующих запусках неизменённые файлы будут проверяться быстрее."))
                        .font(.footnote).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 340).accessibilityIdentifier("models.firstVerificationHint")
                }
            }
            if canCancel {
                Button(role: .cancel, action: cancel) {
                    Text(L10n.text("Отменить")).font(.subheadline.weight(.medium))
                        .frame(minWidth: 108, minHeight: 44)
                        .background(.white.opacity(0.085), in: Capsule())
                }.buttonStyle(.plain).foregroundStyle(.white.opacity(0.88))
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: min(520, max(0, availableSize.width - 48)))
        .padding(24)
        .task {
            // Decorate a long wait only. Finishing the load removes this view immediately.
            do { try await Task.sleep(for: .milliseconds(1500)) } catch { return }
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.30)) { longWait = true }
        }
    }
}

private struct PreparationWave: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase

    var body: some View {
        let paused = reduceMotion || phase != .active
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: paused)) { tick in
            let time = paused ? 0 : tick.date.timeIntervalSinceReferenceDate
            HStack(spacing: 3) {
                ForEach(0..<5, id: \.self) { i in
                    let amplitude = 0.5 + 0.5 * sin(time * 5 + Double(i) * 0.95)
                    Capsule().fill(KatTheme.accent).frame(width: 3, height: 5 + 13 * CGFloat(amplitude))
                }
            }.frame(height: 20)
        }
    }
}

// Seven silent, pre-rendered clips share their first frame within each setting.
// The poster is also the entire reduced-motion view. No web view, audio session,
// network request or download callback is needed for the animation.
@MainActor
private final class WinterPlayback: ObservableObject {
    private static let key = "kat.winter.previousClip"
    private static var series = WinterStories(previous:
        (UserDefaults.standard.object(forKey: key) as? Int).flatMap(WinterStories.Clip.init(rawValue:)))

    // Standalone SwiftPM image files need their bundle URL on macOS.
    private static var posters: [Int: Image] = [:]
    static func poster(for clip: WinterStories.Clip) -> Image? {
        if let cached = posters[clip.setting] { return cached }
        guard let url = clip.still else { return nil }
        #if os(iOS)
        guard let bitmap = UIImage(contentsOfFile: url.path) else { return nil }
        let image = Image(uiImage: bitmap)
        #elseif os(macOS)
        guard let bitmap = NSImage(contentsOf: url) else { return nil }
        let image = Image(nsImage: bitmap)
        #endif
        posters[clip.setting] = image
        return image
    }

    @Published private(set) var clip: WinterStories.Clip = .star
    @Published private(set) var player: AVPlayer?
    private var selected = false

    func update(visible: Bool, moving: Bool, advance: Bool = false) {
        guard visible else { stop(); return }
        if !selected || advance {
            clip = Self.series.next()
            selected = true
            UserDefaults.standard.set(clip.rawValue, forKey: Self.key)
        }
        guard moving, let url = clip.movie else { stop(); return }
        if player == nil {
            let video = AVPlayer()
            video.isMuted = true
            video.allowsExternalPlayback = false
            video.preventsDisplaySleepDuringVideoPlayback = false
            video.actionAtItemEnd = .pause
            player = video
        }
        if advance || player?.currentItem == nil {
            player?.replaceCurrentItem(with: AVPlayerItem(url: url))
        }
        player?.play()
    }

    func stop() {
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
    }
}

#if os(iOS)
private struct WinterLayer: UIViewRepresentable {
    final class Surface: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
    }
    let player: AVPlayer
    func makeUIView(context: Context) -> Surface {
        let surface = Surface()
        surface.isOpaque = false
        surface.isUserInteractionEnabled = false
        return surface
    }
    func updateUIView(_ surface: Surface, context: Context) {
        let layer = surface.layer as? AVPlayerLayer
        layer?.videoGravity = .resizeAspect
        if layer?.player !== player { layer?.player = player }
    }
    static func dismantleUIView(_ surface: Surface, coordinator: ()) {
        (surface.layer as? AVPlayerLayer)?.player = nil
    }
}
#elseif os(macOS)
private struct WinterLayer: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> NSView {
        let surface = NSView()
        surface.layer = AVPlayerLayer()
        surface.wantsLayer = true
        return surface
    }
    func updateNSView(_ surface: NSView, context: Context) {
        let layer = surface.layer as? AVPlayerLayer
        layer?.videoGravity = .resizeAspect
        if layer?.player !== player { layer?.player = player }
    }
    static func dismantleNSView(_ surface: NSView, coordinator: ()) {
        (surface.layer as? AVPlayerLayer)?.player = nil
    }
}
#endif

struct WinterLoadingView: View {
    var active: Bool
    var heightLimit: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @StateObject private var playback = WinterPlayback()
    @State private var visible = false
    private var engaged: Bool { visible && phase == .active }
    private var moving: Bool { engaged && active && !reduceMotion }

    var body: some View {
        Color.clear.aspectRatio(16.0 / 9.0, contentMode: .fit)
            .overlay {
                if let cover = WinterPlayback.poster(for: playback.clip) {
                    cover.resizable().aspectRatio(contentMode: .fit)
                }
            }
            .overlay {
                if let player = playback.player, moving { WinterLayer(player: player) }
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .frame(maxWidth: heightLimit * 16 / 9)
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)
            .allowsHitTesting(false)
            .onAppear { visible = true }
            .onChange(of: [engaged, moving], initial: true) { _, _ in
                playback.update(visible: engaged, moving: moving)
            }
            .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification)) { event in
                guard moving, let finished = event.object as? AVPlayerItem,
                      finished === playback.player?.currentItem else { return }
                playback.update(visible: true, moving: true, advance: true)
            }
            .onDisappear {
                visible = false
                playback.stop()
            }
    }
}
