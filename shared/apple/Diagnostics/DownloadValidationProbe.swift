#if DOWNLOAD_VALIDATION
import Foundation
import UIKit
import ActivityKit
import OfflineCore

/// Opt-in integration fixture. Never included in normal generated projects.
@MainActor enum DownloadValidationProbe {
    static var items: [ModelDownloader] = []
    static func run(progress: @escaping (String) -> Void) async {
        var report: [String: Any] = [:]
        let output = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("download-validation.json")
        func save() { if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) { try? data.write(to: output, options: .atomic) } }
        do {
            let parts = RecognitionPackages.definitions.first { $0.id == RecognitionCatalog.ultraID }!.parts.filter { ["Decoder.mlmodelc/weights/weight.bin", "JointDecisionv3.mlmodelc/weights/weight.bin"].contains($0.path) }
            var descriptors = parts.map { ModelDescriptor(id: $0.id, title: $0.path, remoteURL: $0.remoteURL, byteCount: $0.byteCount, sha256: $0.sha256) }
            let mode = ProcessInfo.processInfo.environment["OT_DOWNLOAD_VALIDATION"] ?? "1"
            if mode.contains("voice") { descriptors[0] = ModelCatalog.russianVoice }
            items = descriptors.enumerated().map { index, part in
                ModelDownloader(model: ModelDescriptor(id: "download-validation-\(mode.contains("voice") ? "voice-" : "")\(index)", title: "Download validation \(index + 1)", remoteURL: part.remoteURL, byteCount: part.byteCount, sha256: part.sha256))
            }
            report["sources"] = descriptors.map { $0.id }
            if mode.hasPrefix("cleanup") {
                let legacy = parts.enumerated().map { index, part in
                    ModelDownloader(model: ModelDescriptor(id: "download-validation-\(index)", title: part.path, remoteURL: part.remoteURL, byteCount: part.byteCount, sha256: part.sha256))
                }
                for item in items + legacy {
                    await item.restore(); await item.cancel()
                    try await item.store.remove(item.model)
                    try? FileManager.default.removeItem(at: item.transferRoot)
                }
                for activity in Activity<DownloadActivityAttributes>.activities {
                    await activity.end(nil, dismissalPolicy: .immediate)
                }
                UserDefaults.standard.removeObject(forKey: "liveDownloadIDs")
                report["cleaned"] = true; save()
                progress("download-probe-cleaned")
                return
            }
            for item in items {
                await item.restore(); await item.cancel()
                if item.installedURL != nil { await item.remove() }
                try? await item.store.remove(item.model)
                await item.clearInstalledReference()
            }
            let first = items[0]
            first.start()
            let until = Date().addingTimeInterval(90)
            while first.state.receivedBytes < 262_144 && first.state.phase == .downloading && Date() < until { try await Task.sleep(for: .milliseconds(25)) }
            report["beforePauseBytes"] = first.state.receivedBytes
            await first.pause()
            report["pausePhase"] = first.state.phase.rawValue
            guard first.state.phase == .paused else { throw NSError(domain: "DownloadProbe", code: 1, userInfo: [NSLocalizedDescriptionKey: "Resume data unavailable or transfer already finished"]) }
            let received = first.state.receivedBytes
            first.start(resuming: true)
            report["resumePreservedBytes"] = first.state.receivedBytes == received
            items[1].start()
            report["activityCount"] = Activity<DownloadActivityAttributes>.activities.count
            if #available(iOS 26.0, *) { report["systemTaskStarted"] = DownloadContinuedTask.ownsPresentation }
            progress("download-probe-running"); save()
            let deadline = Date().addingTimeInterval(180)
            while items.contains(where: { $0.installedURL == nil }) && Date() < deadline {
                if items.contains(where: { [.failed, .restartRequired].contains($0.state.phase) }) { throw NSError(domain: "DownloadProbe", code: 2, userInfo: [NSLocalizedDescriptionKey: "Transfer failed"]) }
                try await Task.sleep(for: .milliseconds(200))
            }
            report["verifiedFiles"] = items.filter { $0.installedURL != nil }.count
            report["finishedInBackground"] = UIApplication.shared.applicationState == .background
            report["phases"] = items.map { $0.state.phase.rawValue }
            report["bytes"] = items.map { $0.state.receivedBytes }
            report["expectedBytes"] = items.map { $0.model.byteCount }
            report["fileBytes"] = try items.map { item -> Int64 in
                guard let url = item.installedURL else { return 0 }
                return Int64(try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
            }
            await DownloadLiveActivity.flush()
            if #available(iOS 26.0, *) { report["systemTaskCompleted"] = !DownloadContinuedTask.ownsPresentation }
            save()
            progress("download-probe-complete")
        } catch { report["error"] = error.localizedDescription; save(); progress("download-probe-error") }
    }
}
#endif

#if os(iOS) && targetEnvironment(simulator) && KAT_LOOPBACK_TRANSFER
import Foundation
import OfflineCore

/// An extra package for the disposable simulator only. Only the port and route vary.
@MainActor enum LoopbackPackage {
    static let item: ModelDownloader? = {
        let environment = ProcessInfo.processInfo.environment
        guard let port = UInt16(environment["KAT_TEST_PORT"] ?? ""), port > 1023,
              let route = UUID(uuidString: environment["KAT_TEST_ROUTE"] ?? ""),
              let mode = environment["KAT_TEST_TRANSFER"], ["cancel", "drop", "pause"].contains(mode),
              let url = URL(string: "http://127.0.0.1:\(port)/\(route.uuidString)") else { return nil }
        return ModelDownloader(model: ModelDescriptor(id: "kat-loopback-" + mode, title: "Kat · Loopback",
            remoteURL: url, byteCount: 1_048_576,
            sha256: "fbbab289f7f94b25736c58be46a994c441fd02552cc6022352e3d86d2fab7c83"))
    }()

    // Exercise the real RU + ES selection on the compact build. No playable model or remote URL.
    static let recognitionPair: [RecognitionPackage]? = {
        let env = ProcessInfo.processInfo.environment
        guard TinySpeech.available, ["setup", "manual", "parallel"].contains(env["KAT_TEST_ASR_PAIR"] ?? ""),
              let port = UInt16(env["KAT_TEST_PORT"] ?? ""), port > 1023,
              let route = UUID(uuidString: env["KAT_TEST_ROUTE_recognition"] ?? ""),
              let root = URL(string: "http://127.0.0.1:\(port)/\(route.uuidString)") else { return nil }
        return [(TinyASRPack.east, "east"), (.latin, "latin")].map { pack, name in
            let part = VoicePackagePart(id: "kat-loopback-" + name, path: "test.bin",
                remoteURL: root.appendingPathComponent(name), byteCount: 1_048_576,
                sha256: "fbbab289f7f94b25736c58be46a994c441fd02552cc6022352e3d86d2fab7c83")
            return RecognitionPackage(id: pack.id, title: pack.title, license: "Loopback",
                developmentFolder: "kat-loopback-" + name, sourceURL: root, parts: [part])
        }
    }()

    /// A tinyasr-style compressed file and one independent, resumable part.
    static let recognition: RecognitionPackage? = {
        let env = ProcessInfo.processInfo.environment
        guard let port = UInt16(env["KAT_TEST_PORT"] ?? ""), port > 1023,
              let route = UUID(uuidString: env["KAT_TEST_ROUTE_recognition"] ?? ""),
              let root = URL(string: "http://127.0.0.1:\(port)/\(route.uuidString)"),
              let size = Int64(env["KAT_TEST_GZIP_SIZE"] ?? ""), (1...65536).contains(size),
              let hash = env["KAT_TEST_GZIP_HASH"], hash.count == 64, hash.allSatisfy(\.isHexDigit) else { return nil }
        return RecognitionPackage(id: "kat-loopback-asr", title: "Kat · ASR", license: "Loopback",
            developmentFolder: "kat-loopback-asr", sourceURL: root, parts: [
                VoicePackagePart(id: "kat-loopback-asr-weights", path: "model.tzf.gz",
                    remoteURL: root.appendingPathComponent("weights"), byteCount: size, sha256: hash),
                VoicePackagePart(id: "kat-loopback-asr-tokens", path: "tokens.bin",
                    remoteURL: root.appendingPathComponent("tokens"), byteCount: 1_048_576,
                    sha256: "fbbab289f7f94b25736c58be46a994c441fd02552cc6022352e3d86d2fab7c83")
            ])
    }()
}
#endif
