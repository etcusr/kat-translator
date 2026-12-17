"""Compile the app's microphone selection for both Apple platforms without signing in."""
from pathlib import Path
import subprocess
import tempfile
import unittest

if __package__:
    from .test_recording_lifecycle import method
else:
    from test_recording_lifecycle import method

ROOT = Path(__file__).resolve().parents[2]


def probe(root):
    apple = root / "shared/apple"
    app = (apple / "Conversation/AppModel.swift").read_text()
    chat = (apple / "Translation/ChatPlanPanel.swift").read_text()
    setup = (apple / "Models/LanguageSetupDownloads.swift").read_text()
    # Exercise both branches on the build host, including the actual platform guard.
    access = method(chat, "var onlineMicrophone: Bool").replace("#if os(iOS)", "#if TEST_IOS")
    preference = method(app, "var recognitionPreference: RecognitionPreference").replace("#if os(macOS)", "#if TEST_MACOS")
    return f"""
import Foundation
enum TranslationAccess: CaseIterable {{
    case offline, automatic, online
{access}
}}
enum RecognitionPreference: CaseIterable {{
    case automatic, whisper, ultra, tinyASR, psy2Metal, psy2Split
}}
enum TranslationModel {{ case index9B, opusTiny, voxNexus }}
enum TinySpeech {{ static var available = true }}
struct LanguageSetup {{
    struct Lang {{ var whisperCode: String? = "ru" }}
    var compactRecognition: Bool?
    var languages = [Lang()]
}}
struct Packages {{
    var requestedRecognition: RecognitionPreference
    var selectedTranslation: TranslationModel
    var autoTranslation = false
    var languageSetup = LanguageSetup()
    var prefersWhisper = false
    struct Recognition {{ var compactDirectories = [String:String]() }}
    var recognition = Recognition()
    struct Whisper {{ var installedURL: String? }}
    var whisper = Whisper()
{method(setup, 'private func useCompact')}
{method(setup, 'func recognitionPlan')}
{method(setup, 'var effectiveRecognition: RecognitionPreference')}
}}
struct Model {{
    struct Router {{ var access: TranslationAccess }}
    struct Account {{ var router: Router }}
    var chatAccount: Account
    var packages: Packages
    struct Pair: Equatable {{ var canDetectVoice: Bool }}
    struct Selection {{ var pair: Pair? }}
    var languages = Selection()
    var whisperDialog: Pair?
{method(app, 'var onlineVoice: Bool')}
{preference}
}}
for (quality, available) in [(true,true), (true,false), (false,true), (false,false)] {{
    TinySpeech.available = available
    for access in TranslationAccess.allCases {{
        let online = access == .online
        precondition(access.onlineMicrophone == online)
        for mt in [TranslationModel.index9B, .opusTiny, .voxNexus] {{
            for automaticMT in [false, true] {{
                for choice in RecognitionPreference.allCases {{
                    let packages = Packages(requestedRecognition: choice, selectedTranslation: mt,
                                            autoTranslation: automaticMT, prefersWhisper: quality)
                    let model = Model(chatAccount: .init(router: .init(access: access)), packages: packages)
                    let expected: RecognitionPreference
                    if choice == .automatic {{
                        expected = !quality && available ? .tinyASR : .automatic
                    }} else {{
                        expected = !available && choice == .tinyASR ? .automatic : choice
                    }}
                    let plan = packages.recognitionPlan(LanguageSetup(), requested: choice)
                    precondition(plan.compactRecognition == (expected == .tinyASR))
                    if choice == .automatic && available {{
                        var old = packages
                        old.recognition.compactDirectories["east"] = "installed"
                        old.languageSetup.compactRecognition = true
                        precondition(old.effectiveRecognition == .tinyASR)
                        old.recognition.compactDirectories = [:]
                        old.whisper.installedURL = "installed"
                        old.languageSetup.compactRecognition = nil
                        precondition(old.effectiveRecognition == .automatic)
                    }}
                    if available && (choice == .tinyASR || choice == .automatic) {{
                        var dialog = model
                        dialog.packages.languageSetup.languages.append(.init(whisperCode: nil))
                        dialog.packages.recognition.compactDirectories["east"] = "installed"
                        dialog.languages.pair = .init(canDetectVoice: true)
                        precondition(dialog.recognitionPreference == .tinyASR)
                        dialog.packages.whisper.installedURL = "installed"
                        #if TEST_MACOS
                        let useAutomatic = choice == .automatic && quality
                        precondition(dialog.recognitionPreference == (useAutomatic ? .automatic : .tinyASR))
                        dialog.whisperDialog = dialog.languages.pair
                        precondition(dialog.recognitionPreference == .whisper)
                        dialog.languages.pair = .init(canDetectVoice: false)
                        precondition(dialog.recognitionPreference == .tinyASR)
                        #else
                        precondition(dialog.recognitionPreference == .tinyASR)
                        #endif
                        precondition(dialog.packages.requestedRecognition == choice)
                    }}
                    let actual = model.recognitionPreference
                    if actual != expected {{
                        print("access", access, "choice", choice, "expected", expected, "got", actual)
                        exit(1)
                    }}
                }}
            }}
        }}
    }}
}}
"""


class OnlineRecognitionTests(unittest.TestCase):
    def test_microphone_preferences(self):
        with tempfile.TemporaryDirectory(prefix="kat-asr-") as directory:
            source = Path(directory) / "main.swift"
            binary = Path(directory) / "probe"
            source.write_text(probe(ROOT))
            for platform in ("IOS", "MACOS"):
                with self.subTest(platform=platform):
                    subprocess.run(["swiftc", "-D", f"TEST_{platform}", source, "-o", binary], check=True)
                    subprocess.run([binary], check=True)


if __name__ == "__main__":
    unittest.main()
