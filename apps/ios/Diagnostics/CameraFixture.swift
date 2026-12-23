#if targetEnvironment(simulator) && KAT_CAMERA_FIXTURE
import AppIntents
import OfflineCore
import UIKit

/// Dedicated simulator only. Never substitutes model readiness, OCR or translation.
@MainActor enum CameraFixture {
    static let mode = ProcessInfo.processInfo.environment["KAT_CAMERA_CASE"]
    static var enabled: Bool { mode == "screen" || mode == "denied" || mode == "preview" }

    static func installVox() async {
        let pack = CompactPack.vox
        let store = PackageDownloadCoordinator.shared.vox.store
        do {
            if try await store.installedURL(for: pack.descriptor) != nil { return }
            let source = Bundle.main.bundleURL.appendingPathComponent(pack.filename)
            let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: copy) }
            try FileManager.default.copyItem(at: source, to: copy)
            _ = try await store.verifyAndInstall(stagingURL: copy, model: pack.descriptor)
        } catch { preconditionFailure("Vox fixture installation failed: \(error)") }
    }

    static func submitScreen() async {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 540, height: 180))
        let png = renderer.pngData { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 540, height: 180))
            ("Good morning" as NSString).draw(at: CGPoint(x: 55, y: 55),
                withAttributes: [.font: UIFont.systemFont(ofSize: 56), .foregroundColor: UIColor.black])
        }
        let action = TranslateScreenImage()
        action.screenshot = IntentFile(data: png, filename: "morning.png", type: .png)
        do { _ = try await action.perform() }
        catch { preconditionFailure("Screen fixture failed: \(error)") }
    }
}
#endif
