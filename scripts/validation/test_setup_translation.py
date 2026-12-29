"""Compile the production setup and pair routes against mutable installation receipts."""
from pathlib import Path
import subprocess
import tempfile
import unittest

if __package__:
    from .test_recording_lifecycle import method
else:
    from test_recording_lifecycle import method

ROOT = Path(__file__).resolve().parents[2]


def probe():
    models = ROOT / "shared/apple/Models"
    core = ROOT / "shared/packages/OfflineCore/Sources/OfflineCore"
    coordinator = (models / "PackageDownloadCoordinator.swift").read_text()
    downloads = (models / "LanguageSetupDownloads.swift").read_text()
    requirements = (core / "LanguageSetup.swift").read_text()
    vox = (core / "VoxNexus.swift").read_text()
    return f"""
import Foundation
enum SpeechLanguage: String {{ case ru, en, fi }}
struct LanguageSetup {{
    let primaryID = "ru"
    var targetIDs = ["en"]
    var languages: [SpeechLanguage] {{ ([primaryID] + targetIDs).compactMap(SpeechLanguage.init(rawValue:)) }}
}}
enum TranslationModel {{
    case voxNexus, index9B
    static let selectable: [Self] = [.voxNexus, .index9B]
    func supports(source: SpeechLanguage, target: SpeechLanguage) -> Bool {{
        TranslationLanguage.details(source).connected(to:self) && TranslationLanguage.details(target).connected(to:self)
    }}
}}
enum TranslationLanguage {{ static func details(_ value: SpeechLanguage) -> SpeechLanguage {{ value }} }}
extension SpeechLanguage {{
    func connected(to model: TranslationModel) -> Bool {{ model == .index9B || VoxNexus.languages.contains(rawValue) }}
}}
{requirements[requirements.index('public struct DownloadRequirement'):]}
{vox[vox.index('public enum VoxNexus'):vox.index('    public static var binary')].replace('public ', '')}
}}
{vox[vox.index('public enum AutoTranslation'):vox.index('private final class VoxLibrary')].replace('public ', '')}
struct ModelDownloader {{
    struct File {{ let id: String; let bytes: Int64 }}
    struct Pack {{ var bundledURL: URL? }}
    let model: File
    var compactPack: Pack?
}}
final class Packages {{
    var autoTranslation = true
    var autoPrefersVox = true
    var prefersVox = true
    var selectedTranslation = TranslationModel.voxNexus
    var installed: Set<TranslationModel> = []
    var vox = ModelDownloader(model: .init(id: "vox", bytes: VoxNexus.bytes))
    let index = ModelDownloader(model: .init(id: "index", bytes: 5_800_000_000))
    var additional: [DownloadRequirement] = []
    var calls = 0
    func translationURL(for model: TranslationModel) -> URL? {{
        installed.contains(model) ? URL(fileURLWithPath: "/fixture") : nil
    }}
    func translationFiles(_ model: TranslationModel) -> [ModelDownloader] {{ [model == .voxNexus ? vox : index] }}
    func availableForSetup(_ model: TranslationModel) -> Bool {{ model == .index9B || autoPrefersVox }}
    func setupRequirements(_ setup: LanguageSetup, model: TranslationModel, automatic: Bool?) -> [DownloadRequirement] {{
        calls += 1
        return setupTranslationFiles(setup, model: model, automatic: automatic).map {{
            DownloadRequirement(id: $0.model.id, bytes: $0.model.bytes, installed: false)
        }} + additional
    }}
{method(coordinator, 'func autoPlan').replace('#if os(iOS)', '#if TEST_IOS')}
{method(coordinator, 'func modelForPair')}
{method(downloads, 'func setupTranslationFiles')}
{method(downloads, 'func setupTranslationReady')}
{method(downloads, 'func setupDownloadEstimate')}
}}
let p = Packages()
let basic = LanguageSetup(), mixed = LanguageSetup(targetIDs: ["en", "fi"])
let other = LanguageSetup(targetIDs: ["fi"])
func check(_ setup: LanguageSetup, _ model: TranslationModel, auto: Bool = true,
           network: Int64 = 0, local: Int64 = 0, ready: Bool = true) {{
    let previous = p.calls
    let size = p.setupDownloadEstimate(setup, model: model, automatic: auto)
    precondition(p.calls == previous + 1 && size == (network, local))
    precondition(p.setupTranslationReady(setup, model: model, automatic: auto) == ready)
}}
check(basic, .index9B, network: VoxNexus.bytes, ready: false)
check(mixed, .index9B, network: VoxNexus.bytes, ready: false)
check(other, .voxNexus, network: p.index.model.bytes, ready: false)
p.installed = [.index9B]
precondition(p.modelForPair(source: .ru, target: .en) == .index9B)
#if TEST_IOS
check(basic, .voxNexus)
check(mixed, .voxNexus)
#else
check(basic, .voxNexus, network: VoxNexus.bytes, ready: false)
#endif
check(other, .voxNexus)
check(basic, .voxNexus, auto: false, network: VoxNexus.bytes, ready: false)
p.installed.insert(.voxNexus)
precondition(p.autoPlan(basic) == [.voxNexus] && p.modelForPair(source: .ru, target: .en) == .voxNexus)
check(basic, .index9B)
p.installed.remove(.index9B)
check(basic, .index9B, auto: false, network: p.index.model.bytes, ready: false)
p.installed = []
p.vox.compactPack = .init(bundledURL: URL(fileURLWithPath: "/local"))
check(basic, .index9B, local: VoxNexus.bytes, ready: false)
p.additional = [.init(id: "a", bytes: 10, installed: false), .init(id: "a", bytes: 10, installed: false),
                .init(id: "b", bytes: 20, installed: false), .init(id: "b", bytes: 20, installed: true)]
check(basic, .index9B, network: 10, local: VoxNexus.bytes, ready: false)
p.vox.compactPack = nil
check(basic, .index9B, network: VoxNexus.bytes + 10, ready: false)
p.autoPrefersVox = false
check(basic, .voxNexus, network: p.index.model.bytes + 10, ready: false)
"""


class SetupTranslationTests(unittest.TestCase):
    def test_setup_follows_installations_and_preserves_manual_choice(self):
        with tempfile.TemporaryDirectory(prefix="kat-setup-") as directory:
            source, binary = Path(directory) / "main.swift", Path(directory) / "probe"
            source.write_text(probe())
            for platform in ("IOS", "MACOS"):
                with self.subTest(platform=platform):
                    subprocess.run(["swiftc", "-D", f"TEST_{platform}", source, "-o", binary], check=True)
                    subprocess.run([binary], check=True)


if __name__ == "__main__":
    unittest.main()
