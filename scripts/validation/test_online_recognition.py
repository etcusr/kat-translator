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
    tiny = (root / "shared/packages/OfflineCore/Sources/OfflineCore/TinyASRPack.swift").read_text()
    # Exercise both branches on the build host, including the actual platform guard.
    access = method(chat, "var onlineMicrophone: Bool").replace("#if os(iOS)", "#if TEST_IOS")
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
enum TinyASRPack {{
{method(tiny, 'public static func preference').replace('public static', 'static')}
}}
struct DeviceProbe {{ var strong = true; static let saved: Self? = nil }}
struct Packages {{
    var requestedRecognition: RecognitionPreference
    var selectedTranslation: TranslationModel
    var autoTranslation = false
    var languageSetup = Setup()
    struct Setup {{ var compactRecognition: Bool? }}
    struct Whisper {{ var installedURL: String? }}
    var whisper = Whisper()
    func autoPlan(_ setup: Setup) -> Plan {{ Plan(models: [selectedTranslation]) }}
    struct Plan {{ let models: [TranslationModel] }}
{method(setup, 'var effectiveRecognition: RecognitionPreference')}
}}
struct Model {{
    struct Router {{ var access: TranslationAccess }}
    struct Account {{ var router: Router }}
    var chatAccount: Account
    var packages: Packages
{method(app, 'var onlineVoice: Bool')}
{method(app, 'var recognitionPreference: RecognitionPreference')}
}}
for available in [true, false] {{
    TinySpeech.available = available
    for access in TranslationAccess.allCases {{
        #if TEST_IOS
        let online = access == .online
        #else
        let online = false
        #endif
        precondition(access.onlineMicrophone == online)
        for mt in [TranslationModel.index9B, .opusTiny, .voxNexus] {{
            for automaticMT in [false, true] {{
                for choice in RecognitionPreference.allCases {{
                    let packages = Packages(requestedRecognition: choice, selectedTranslation: mt,
                                            autoTranslation: automaticMT)
                    let model = Model(chatAccount: .init(router: .init(access: access)), packages: packages)
                    let expected: RecognitionPreference
                    if choice == .automatic {{
                        expected = available && (online || mt != .index9B) ? .tinyASR : .automatic
                    }} else {{
                        expected = !available && choice == .tinyASR ? .automatic : choice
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
