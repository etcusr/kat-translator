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
    private var largeText: Bool { typeSize.isAccessibilitySize && availableSize.height < 550 }
    @ObservedObject private var verification = ModelVerificationStatus.shared

    private var panelWidth: CGFloat {
        if availableSize.width < 600 { return max(0, availableSize.width - 48) }
        return min(max(0, availableSize.width - 48), max(300, availableSize.width * 0.62), 900)
    }
    private var catWidth: CGFloat {
        min(160, max(72, min(panelWidth * 0.18, availableSize.height * 0.25)))
    }

    var body: some View {
        VStack(spacing: max(18, catWidth * 0.16)) {
            Text(checking ? L10n.text("Проверка моделей") : L10n.text("Подготовка моделей"))
                .font(.system(size: max(20, min(26, catWidth * 0.17)), weight: .semibold))
            if !largeText && availableSize.height >= (canCancel ? 380 : 290) {
                WinterLoadingView(active: true, heightLimit: min(panelWidth * 0.54, availableSize.height * 0.49))
            }
            HStack(spacing: 10) {
                PreparationSpinner().accessibilityHidden(true)
                Text(status)
                    .font(.system(size: max(15, min(19, catWidth * 0.12))))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("models.preparation")
            }
            if checking && verification.active {
                Text(L10n.text("Проверка моделей обычно занимает около 30 секунд. При следующих запусках неизменённые файлы будут проверяться быстрее."))
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("models.firstVerificationHint")
            }
            if canCancel {
                Button(role: .cancel, action: cancel) {
                    Text(L10n.text("Отменить")).font(.system(size: 16))
                        .frame(minWidth: 88, minHeight: 30)
                }.buttonStyle(.bordered).controlSize(.large)
            }
        }.multilineTextAlignment(.center).frame(width: panelWidth).padding(24)
            .background(KatTheme.background)
    }
}

private struct PreparationSpinner: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @State private var spinning = false

    var body: some View {
        if reduceMotion {
            Image(systemName: "hourglass").foregroundStyle(.secondary)
        } else {
            Circle().trim(from: 0.08, to: 0.83)
                .stroke(KatTheme.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .frame(width: 14, height: 14)
                .rotationEffect(.degrees(spinning ? 360 : 0))
                .onChange(of: phase, initial: true) { _, value in
                    if value == .active {
                        withAnimation(.linear(duration: 1).repeatForever(autoreverses: false)) { spinning = true }
                    } else { spinning = false }
                }
                .onDisappear { spinning = false }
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
