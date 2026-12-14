import Foundation
import OfflineCore

enum AdditionalVoiceCatalog {
    static let catalog: VoicePackageCatalog = {
        guard let url = Bundle.main.url(forResource: "additional-voices", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let definitions = try? JSONDecoder().decode([VoicePackageDefinition].self, from: data),
              let catalog = try? VoicePackageCatalog(definitions + [PocketVoiceCatalog.definition]) else {
            preconditionFailure("Invalid bundled voice catalog")
        }
        return catalog
    }()
}


/// Apple-only optional voice. Do not append these parts to the Android catalog.
enum PocketVoiceCatalog {
    static let id = "pocket-tts-2m-en"
    static let fallbackIDs = [SharedModelAssets.englishVoice.id, SharedModelAssets.lessacVoice.id]
    private static let base = "https://huggingface.co/FluidInference/pocket-tts-coreml/resolve/c2e998e269e4d4b51f74061faddb8450cd8f9a9a/v4/english_2m_2026-10/"
    static let definition = VoicePackageDefinition(id: id, language: "en", title: "Pocket TTS 2M · Alba",
        license: "Kyutai / Alba MacKenna · CC BY 4.0; Core ML: FluidInference",
        sourceURL: URL(string: "https://huggingface.co/FluidInference/pocket-tts-coreml/tree/c2e998e269e4d4b51f74061faddb8450cd8f9a9a/v4/english_2m_2026-10")!,
        kind: .files, parts: [
        .init(id: "pocket-tts-2m-en", path: "arch.json", remoteURL: URL(string: base + "arch.json" + "?download=true")!, byteCount: 638, sha256: "30750687830c9bd2e33646b51e11afbdd41cfec32fa262ba93cb97e9748e9cde"),
        .init(id: "pocket-tts-2m-en-02", path: "constants_bin/alba.safetensors", remoteURL: URL(string: base + "constants_bin/alba.safetensors" + "?download=true")!, byteCount: 522632, sha256: "d255da4fe63e9501e19bedb9dddae8788d0ea080515c101e1f3e2ebdf68e3fea"),
        .init(id: "pocket-tts-2m-en-03", path: "constants_bin/bos_before_voice.bin", remoteURL: URL(string: base + "constants_bin/bos_before_voice.bin" + "?download=true")!, byteCount: 448, sha256: "f7fa06f49dcc265c2c730c07647e557b75c9c84ac4360583b53e26087303c2ac"),
        .init(id: "pocket-tts-2m-en-04", path: "constants_bin/bos_emb.bin", remoteURL: URL(string: base + "constants_bin/bos_emb.bin" + "?download=true")!, byteCount: 128, sha256: "9fe6bfb3f8aedfea5eed1edf8dafb212b81cbdb62796bede8edb8b4e49e39e24"),
        .init(id: "pocket-tts-2m-en-05", path: "constants_bin/speaker_proj_weight.bin", remoteURL: URL(string: base + "constants_bin/speaker_proj_weight.bin" + "?download=true")!, byteCount: 14336, sha256: "db9bc080bde936616b6c205335511edaf7ca7761cc6b57331bfe706f0bceb982"),
        .init(id: "pocket-tts-2m-en-06", path: "constants_bin/text_embed_table.bin", remoteURL: URL(string: base + "constants_bin/text_embed_table.bin" + "?download=true")!, byteCount: 1792448, sha256: "2cb71478d26d7081b28f7f3ae5f6096136bcb9cf5d77cc49a8afc75693b90431"),
        .init(id: "pocket-tts-2m-en-07", path: "constants_bin/tokenizer.model", remoteURL: URL(string: base + "constants_bin/tokenizer.model" + "?download=true")!, byteCount: 59339, sha256: "d461765ae179566678c93091c5fa6f2984c31bbe990bf1aa62d92c64d91bc3f6"),
        .init(id: "pocket-tts-2m-en-08", path: "manifest.json", remoteURL: URL(string: base + "manifest.json" + "?download=true")!, byteCount: 7015, sha256: "d289f5a380a6af79ec9422452247133731415c39eba890cadbb1e0fa48684bdd"),
        .init(id: "pocket-tts-2m-en-09", path: "mimi_decoder.mlmodelc/analytics/coremldata.bin", remoteURL: URL(string: base + "mimi_decoder.mlmodelc/analytics/coremldata.bin" + "?download=true")!, byteCount: 243, sha256: "c5a41700e64d54f07e5304717b1871334d9d38eb949319e1df632130ddaf8fe3"),
        .init(id: "pocket-tts-2m-en-10", path: "mimi_decoder.mlmodelc/coremldata.bin", remoteURL: URL(string: base + "mimi_decoder.mlmodelc/coremldata.bin" + "?download=true")!, byteCount: 2460, sha256: "a951acd1b5006c22a060efb00b5ca7b76bfbc14d72953c51c72f7fb5abdcb8ff"),
        .init(id: "pocket-tts-2m-en-11", path: "mimi_decoder.mlmodelc/model.mil", remoteURL: URL(string: base + "mimi_decoder.mlmodelc/model.mil" + "?download=true")!, byteCount: 136426, sha256: "a5a6a4efe07c60ee553eaa77f536cd1ea9cbf453d1d75648f2f04b05345d9222"),
        .init(id: "pocket-tts-2m-en-12", path: "mimi_decoder.mlmodelc/weights/weight.bin", remoteURL: URL(string: base + "mimi_decoder.mlmodelc/weights/weight.bin" + "?download=true")!, byteCount: 4393504, sha256: "642ae89f4c24dd0efa8c8a8af107d0531113e3364dfaf6d351df738f6cd98edc"),
        .init(id: "pocket-tts-2m-en-13", path: "pocket_state.json", remoteURL: URL(string: base + "pocket_state.json" + "?download=true")!, byteCount: 3588, sha256: "59040af82af21f9cd7b5a63e4fcafb3b11d6647be1faf915fb56319edf4a1b33"),
        .init(id: "pocket-tts-2m-en-14", path: "pocket_state.mlmodelc/analytics/coremldata.bin", remoteURL: URL(string: base + "pocket_state.mlmodelc/analytics/coremldata.bin" + "?download=true")!, byteCount: 243, sha256: "213b6f0a1620d6520cdbf18db1ebc01083bd2331bf1b501b372e7712a72fb666"),
        .init(id: "pocket-tts-2m-en-15", path: "pocket_state.mlmodelc/coremldata.bin", remoteURL: URL(string: base + "pocket_state.mlmodelc/coremldata.bin" + "?download=true")!, byteCount: 3492, sha256: "ba716c9d4930b603f227b2f3a6b5c64b54be38698072a871f66c4b9218f67ed9"),
        .init(id: "pocket-tts-2m-en-16", path: "pocket_state.mlmodelc/model.mil", remoteURL: URL(string: base + "pocket_state.mlmodelc/model.mil" + "?download=true")!, byteCount: 744220, sha256: "028f32aa63d7917703e52aed2cdf01a1d18246d72c484fe1c9dc3f74d10aab23"),
        .init(id: "pocket-tts-2m-en-17", path: "pocket_state.mlmodelc/weights/weight.bin", remoteURL: URL(string: base + "pocket_state.mlmodelc/weights/weight.bin" + "?download=true")!, byteCount: 3769744, sha256: "9df8937f5392995c46bd8462cdc2ec48da8e64b3ac0574f86ee6cc023a86e9e2")
    ])
    static let manifest = ModelPackage(id: id, archiveRoot: "", files: definition.parts.map {
        PackageFile(path: $0.path, byteCount: $0.byteCount, sha256: $0.sha256)
    })

    static func fallbackID(for directory: URL) -> String? {
        guard directory.lastPathComponent == id, let fragment = directory.fragment,
              fragment.hasPrefix("pocket:"), fallbackIDs.contains(String(fragment.dropFirst(7))) else { return nil }
        return String(fragment.dropFirst(7))
    }
    /// Recheck a newly assembled package with fresh URL metadata. A transient
    /// verification miss is never treated as success, and no receipt is forged.
    static func verifiedDirectory(root: URL, package: ModelPackage) async throws -> URL? {
        for attempt in 0..<4 {
            try Task.checkCancellation()
            let store = PackageStore(root: URL(fileURLWithPath: root.path, isDirectory: true))
            if let directory = try await store.readyDirectory(for: package) { return directory }
            guard FileManager.default.fileExists(atPath: root.appendingPathComponent(package.id).path) else { return nil }
            if attempt < 3 { try await Task.sleep(nanoseconds: [50_000_000, 150_000_000, 400_000_000][attempt]) }
        }
        return nil
    }
    static func manifests() throws -> [ModelPackage] {
        guard let url = Bundle.main.url(forResource: "voice-manifests", withExtension: "json") else { throw PackageError.incomplete }
        return try JSONDecoder().decode([ModelPackage].self, from: Data(contentsOf: url))
    }
}
