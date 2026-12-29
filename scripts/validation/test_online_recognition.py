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
    picker = (apple / "Conversation/LanguagePairPicker.swift").read_text()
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
enum TranslationModel {{ case index9B, voxNexus }}
enum ModelDescriptor {{ enum turbo {{ static let id = "whisper" }} }}
enum TinySpeech {{ static var available = true }}
typealias LanguageSelection = Model.Selection
enum RecognitionCatalog {{
    // The full language and installation matrix is exercised in RecognitionRoutingTests.
    static var installed: RecognitionPreference?
    static func installedPreference(for selection: LanguageSelection, whisperReady: Bool,
                                    omnilingualReady: Bool, directories: [String:String]) -> RecognitionPreference? {{
        selection.candidateReady ?? installed
    }}
}}
struct LanguageSetup {{
    static let omnilingualID = "meta"
    var automaticLanguage = false
    var checked = Set<String>()
    mutating func reuseInstalledRecognition(_ installed: Set<String>, requested: RecognitionPreference) {{
        precondition(recognition && requested == .automatic && TinySpeech.available)
        checked = installed
    }}
    struct Lang {{ var whisperCode: String? = "ru" }}
    var recognition = true
    var twoWay: Bool?
    var targetIDs = ["en"]
    var compactRecognition: Bool?
    var recognitionRoute: RecognitionPreference = .automatic {{
        didSet {{ compactRecognition = recognitionRoute == .tinyASR }}
    }}
    var languages = [Lang()]
}}
struct DefaultsFixture {{
    static let standard = DefaultsFixture()
    static var flags = [String:Bool]()
    func boolPreference(_ key: String, fallback: Bool) -> Bool {{ Self.flags[key] ?? fallback }}
    func string(forKey key: String) -> String? {{ key == "translationSource" ? "de" : "ja" }}
}}
struct Packages {{
    var requestedRecognition: RecognitionPreference
    var selectedTranslation: TranslationModel
    var autoTranslation = false
    var languageSetup = LanguageSetup()
    var prefersWhisper = false
    struct Recognition {{
        var compactDirectories = [String:String]()
        var directories: [String:String] {{ compactDirectories }}
        var hasCompact: Bool {{ !compactDirectories.isEmpty }}
    }}
    var omnilingualDirectory: String?
    var recognition = Recognition()
    struct Whisper {{ var installedURL: String? }}
    var whisper = Whisper()
    struct Batch {{ var ids = Set<String>() }}
    var currentBatch = Batch()
{method(setup, 'private func useCompact')}
{method(setup, 'private func reuseInstalledRecognition').replace("#if os(iOS)", "#if TEST_IOS")}
{method(setup, 'func recognitionPlan')}
{method(setup, 'func effectiveRecognition(for')}
{method(setup, 'var effectiveRecognition: RecognitionPreference')}
{method(setup, 'var activeDownloadSetup').replace("UserDefaults", "DefaultsFixture").replace("#if os(iOS)", "#if TEST_IOS")}
}}
struct Model {{
    struct Router {{ var access: TranslationAccess }}
    struct Account {{ var router: Router }}
    var chatAccount: Account
    var packages: Packages
    struct Pair: Equatable {{ var canDetectVoice: Bool }}
    struct Selection {{ var pair: Pair?; var candidateReady: RecognitionPreference? }}
    var languages = Selection()
    var whisperDialog: Pair?
{method(app, 'var onlineVoice: Bool')}
{preference}
}}
struct Picker {{
    let app: Model
    var packages: Packages {{ app.packages }}
{method(picker, 'private func recognitionLookup()').replace('#if os(iOS)', '#if TEST_IOS').replace('private func', 'func')}
}}
for (quality, available) in [(true,true), (true,false), (false,true), (false,false)] {{
    TinySpeech.available = available
    for access in TranslationAccess.allCases {{
        let online = access == .online
        precondition(access.onlineMicrophone == online)
        for mt in [TranslationModel.index9B, .voxNexus] {{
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
                    precondition(plan.recognitionRoute == expected)
                    var noVoice = packages
                    noVoice.languageSetup.recognition = false
                    let active = noVoice.activeDownloadSetup
                    precondition(active.recognitionRoute == expected && !active.recognition)
                    precondition(active.targetIDs == ["en", "de", "ja"] && active.twoWay == true)
                    var ready = packages
                    ready.whisper.installedURL = "installed"
                    ready.omnilingualDirectory = "installed"
                    ready.recognition.compactDirectories["latin"] = "installed"
                    #if TEST_IOS
                    let check: Set<String> = available && choice == .automatic ? ["whisper", "meta", "latin"] : []
                    #else
                    let check = Set<String>()
                    #endif
                    precondition(ready.recognitionPlan(LanguageSetup(), requested: choice).checked == check)
                    precondition(ready.activeDownloadSetup.checked == check)
                    let lookup = Picker(app: model).recognitionLookup()
                    for installed in [RecognitionPreference.automatic, .tinyASR] {{
                        let candidate = LanguageSelection(candidateReady: installed)
                        RecognitionCatalog.installed = installed
                        #if TEST_IOS
                        let routed = choice == .automatic && available ? installed : expected
                        precondition(model.recognitionPreference == routed)
                        #else
                        let routed = expected
                        precondition(model.recognitionPreference == expected)
                        #endif
                        RecognitionCatalog.installed = nil
                        precondition(lookup(candidate) == routed)
                    }}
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
DefaultsFixture.flags = ["automaticLanguage": true]
var detection = Packages(requestedRecognition: .automatic, selectedTranslation: .voxNexus)
#if TEST_IOS
precondition(detection.activeDownloadSetup.automaticLanguage)
DefaultsFixture.flags["downloadAllPending"] = true
precondition(!detection.activeDownloadSetup.automaticLanguage)
detection.currentBatch.ids.insert("whisper")
precondition(detection.activeDownloadSetup.automaticLanguage)
#else
precondition(!detection.activeDownloadSetup.automaticLanguage)
#endif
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
