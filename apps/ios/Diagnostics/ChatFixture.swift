#if targetEnvironment(simulator) && KAT_CHAT_SHORTCUT
import AppIntents
import OfflineCore
import UIKit

/// Only run on a disposable simulator with synthetic screenshots. Exercise the
/// actual IntentFile decoding path, source selection, inference and preview.
@MainActor enum ChatFixture {
    static func run() async {
        let docs = URL.documentsDirectory
        let log = docs.appendingPathComponent("chat-check.txt")
        var lines = [String]()
        func record(_ line: String) {
            lines.append(line)
            try? lines.joined(separator: "\n").write(to: log, atomically: true, encoding: .utf8)
        }
        do {
            record("start")
            if ProcessInfo.processInfo.environment["KAT_RU_FIXTURE"] == "1" {
                let expected = ProcessInfo.processInfo.environment["KAT_EXPECT_ASR"]
                let selected = try await RussianDictation.selectedModel()
                if let expected, selected.id != expected { record("FAIL model " + selected.id); return }
                record("model " + selected.id)
                do {
                    _ = try await RussianDictation.selectedModel(root: docs.appendingPathComponent("missing-pack"))
                    record("FAIL missing model")
                    return
                } catch RecognitionError.downloadRequired { record("rejected missing model") }
                for i in 0..<10 {
                    let url = docs.appendingPathComponent("\(i).wav")
                    let action = RussianDictation()
                    action.audio = IntentFile(data: try Data(contentsOf: url), filename: "sample.wav", type: .wav)
                    let started = ProcessInfo.processInfo.systemUptime
                    guard let reply = try await action.perform().value, !reply.isEmpty else {
                        record("FAIL empty transcription")
                        return
                    }
                    record("elapsed \(ProcessInfo.processInfo.systemUptime - started)")
                    record("ru \(i) \(reply)")
                }
                for name in ["silent", "long"] {
                    let action = RussianDictation()
                    action.audio = IntentFile(data: try Data(contentsOf: docs.appendingPathComponent(name + ".wav")),
                                              filename: "sample.wav", type: .wav)
                    do { _ = try await action.perform(); record("FAIL accepted " + name); return }
                    catch PipelineError.noSpeech where name == "silent" { record("rejected silence") }
                    catch AudioFileImportError.tooLong where name == "long" { record("rejected long recording") }
                }
                record("PASS")
                return
            }
            let pack = CompactPack.vox
            let store = PackageDownloadCoordinator.shared.vox.store
            if try await store.installedURL(for: pack.descriptor) == nil {
                let source = Bundle.main.bundleURL.appendingPathComponent(pack.filename)
                let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                defer { try? FileManager.default.removeItem(at: temp) }
                try FileManager.default.copyItem(at: source, to: temp)
                _ = try await store.verifyAndInstall(stagingURL: temp, model: pack.descriptor)
            }
            record("model")
            if ProcessInfo.processInfo.environment["KAT_LIVE_CHAT_TEST"] == "1" {
                guard #available(iOS 26.0, *) else { record("FAIL requires iOS 26"); return }
                if let expected = ProcessInfo.processInfo.environment["KAT_EXPECT_ASR"] {
                    let actual = try await RussianDictation.selectedModel()
                    guard actual.id == expected else { record("FAIL model " + actual.id); return }
                }
                let metrics = try await ChatRecording.testLive()
                record(metrics)
                record("PASS")
                return
            }
            if ProcessInfo.processInfo.environment["KAT_CHAT_REPLY_FIXTURE"] == "1" {
                let selected = try await RussianDictation.selectedModel()
                guard selected.id == ProcessInfo.processInfo.environment["KAT_EXPECT_ASR"] else {
                    record("FAIL model " + selected.id)
                    return
                }
                record("recognizer " + selected.id)
                let dictation = RussianDictation()
                let audio = try Data(contentsOf: docs.appendingPathComponent("reply.m4a"))
                dictation.audio = IntentFile(data: audio, filename: "reply.m4a", type: .mpeg4Audio)
                guard let transcript = try await dictation.perform().value, !transcript.isEmpty else {
                    record("FAIL empty transcription")
                    return
                }
                let translate = ChatTranslateReply()
                translate.text = transcript
                guard let answer = try await translate.perform().value,
                      !answer.isEmpty, answer != transcript else {
                    record("FAIL translation")
                    return
                }
                record("transcript " + transcript)
                record("translation " + answer)
            }
            for (file, expected) in [("en-light-on",true), ("ru-dark-on",true), ("en-light-off",false), ("en-light-grid",false)] {
                let action = ChatKeyboardVisible()
                let png = try Data(contentsOf: docs.appendingPathComponent(file + ".png"))
                action.screenshot = IntentFile(data: png, filename: "input.png", type: .png)
                let value = try await action.perform().value
                guard value == expected else { record("FAIL " + file); return }
                record(file)
            }
            let reverse = try ChatTranslateReply.destination(.init(sourceID: "es", targetID: "ru"))
            guard reverse.rawValue == "es" else { record("FAIL direction"); return }
            // The input budget counts UTF-8 bytes. Cross it by one after a Russian transcript.
            let invalid: [(String, PipelineError)] = [
                ("  \n", .noSpeech), ("a\u{0}b", .unsupportedText),
                (String(repeating: "\u{044F}", count: 32 * 1024) + "!", .tooLong)
            ]
            for (bad, expected) in invalid {
                let action = ChatTranslateReply()
                action.text = bad
                do { _ = try await action.perform(); record("FAIL validation"); return }
                catch let error as PipelineError where error == expected { record("rejected \(error)") }
            }
            let reply = ChatTranslateReply()
            reply.text = try String(contentsOf: docs.appendingPathComponent("sample.txt"), encoding: .utf8)
            let start = ProcessInfo.processInfo.systemUptime
            guard let output = try await reply.perform().value, !output.isEmpty else { record("FAIL output"); return }
            record("reply \(ProcessInfo.processInfo.systemUptime - start)s \(output)")
            let greeting = ProcessInfo.processInfo.environment["KAT_PREVIEW_SAMPLE"] ?? "Good morning"
            let renderer = UIGraphicsImageRenderer(size: CGSize(width: 540, height: 180))
            let png = renderer.pngData { context in
                UIColor.white.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 540, height: 180))
                (greeting as NSString).draw(at: CGPoint(x: 55, y: 55),
                    withAttributes: [.font: UIFont.systemFont(ofSize: 56), .foregroundColor: UIColor.black])
            }
            let preview = QuickScreenTranslation()
            preview.screenshot = IntentFile(data: png, filename: "morning.png", type: .png)
            guard let outputImage = try await preview.perform().value, UIImage(data: outputImage.data) != nil,
                outputImage.data != png else { record("FAIL preview"); return }
            try outputImage.data.write(to: docs.appendingPathComponent("chat-preview.png"))
            record("PASS")
        } catch { record("FAIL \(error)") }
    }
}
#endif
