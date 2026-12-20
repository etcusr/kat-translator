import Foundation

public enum TranslationModel: String, CaseIterable, Codable, Sendable, Identifiable {
    case voxNexus = "voxnexus-mt-06b-q4-0"
    // Historical records only. Never load a retired engine.
    case opusTiny = "opus-mt-tiny-en-ru-int8"
    case opusBig = "opus-mt-big-en-zle-int8"
    case gemma4B = "translategemma-4b-q4km"
    case index9B = "index-translate-9b-q4km"
    // Kept only for decoding history and cleaning up old installations.
    case index2B = "index-translate-2b-q4km"
    case opusDirections = "opus-tc-big-directions"
    case qwen9B = "qwen35-9b-q4km"
    case mil4B = "mil-mmt46-4b-v1-q4km"
    case mil12B = "mil-mmt46-12b-v1-q4km"
    public static func restoredSelection(_ rawValue: String?) -> Self {
        if rawValue == index2B.rawValue || rawValue.map(RetiredTranslationModels.isLegacyPackage) == true { return .voxNexus }
        let model = Self(rawValue: rawValue ?? "") ?? .index9B
        return selectable.contains(model) ? model : .index9B
    }
    // Keep retired IDs decodable for existing history and benchmark exports.
    public static var selectable: [Self] { [.voxNexus, .index9B] }
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .voxNexus: return "VoxNexus · 0.6B"
        case .opusTiny: return "OPUS Tiny"
        case .opusBig: return "OPUS Big"
        case .gemma4B: return "TranslateGemma 4B"
        case .index9B:
            #if os(macOS)
            return "Index-Translate 9B · MLX + MTP2"
            #elseif os(iOS)
            return "Index-Translate 9B · MTP2"
            #else
            return "Index-Translate 9B"
            #endif
        case .index2B: return "Index-Translate 2B"
        case .opusDirections: return "OPUS Big"
        case .qwen9B: return "Qwen3.5 9B"
        case .mil4B: return "MiLMMT-46 4B"
        case .mil12B: return "MiLMMT-46 12B"
        }
    }
    public func supports(source: SpeechLanguage, target: SpeechLanguage) -> Bool {
        TranslationLanguage.details(source).connected(to: self) && TranslationLanguage.details(target).connected(to: self)
    }
    public var defersRecognitionLoading: Bool { self == .index9B || self == .qwen9B || self == .mil12B }
    public var requiresGemmaTerms: Bool { self == .voxNexus || self == .gemma4B || usesRawCompletion }
    private var usesRawCompletion: Bool { self == .mil4B || self == .mil12B }
    public var revision: String {
        switch self {
        case .voxNexus: return "a61ddc99b6387b86324195b47aae6de5e6f3f857"
        case .opusTiny, .opusBig, .opusDirections: return ""
        case .gemma4B: return "35a7486e128b19642cdc72d7b91b21ba388aaf42"
        case .index9B:
            #if os(macOS)
            return "60fdfb05568b8a370cf0d95b0959fd8ac9877533"
            #else
            return "d01404384ba429b93f5f63d43573812d103b5bcd"
            #endif
        case .index2B: return "3a0eca6ce931d88d00614d427ab3ed8ff0743902"
        case .qwen9B: return "3885219b6810b007914f3a7950a8d1b469d598a5"
        case .mil4B: return "765aa350dc9aa28c41e2a9e34e1b25d56c0d3911"
        case .mil12B: return "d19a3282cf4dc9e629023795449469efd92fa5b5"
        }
    }
    public var modelCardURL: URL? {
        let path: String
        switch self {
        case .opusTiny, .opusBig, .opusDirections: return nil
        case .voxNexus: path = "voxnexusai/VoxNexus-MT-0.6B-GGUF"
        case .gemma4B: path = "google/translategemma-4b-it"
        case .index9B:
            #if os(macOS)
            path = "rariruluis/Index-Translate-9B-MLX-4bit-MTP"
            #else
            path = "IndexTeam/Index-Translate-9B"
            #endif
        case .index2B: path = "IndexTeam/Index-Translate-2B"
        case .qwen9B: path = "Qwen/Qwen3.5-9B"
        case .mil4B: path = "xiaomi-research/MiLMMT-46-4B-v1.0"
        case .mil12B: path = "xiaomi-research/MiLMMT-46-12B-v1.0"
        }
        return URL(string: "https://huggingface.co/" + path)
    }
    // MiL's whole completion is literal content: no BOS/control parsing or split token boundary.
    public func request(text: String, source: SpeechLanguage, target: SpeechLanguage) -> (prefix: String, text: String, suffix: String) {
        let prefix = prefix(source: source, target: target)
        if usesRawCompletion { return ("", prefix + text + "\n" + milName(target) + ":", "") }
        return (prefix, text, suffix)
    }
    public func prefix(source: SpeechLanguage, target: SpeechLanguage) -> String {
        if self == .gemma4B { return TranslationPrompt.prefix(source: source, target: target) }
        if self == .qwen9B {
            return "<|im_start|>user\nTranslate the following text from \(source.englishName) into \(target.englishName). Output only the translation, without explanations.\n\n"
        }
        if usesRawCompletion {
            return "Translate this from \(milName(source)) to \(milName(target)):\n\(milName(source)): "
        }
        let name = TranslationLanguage.details(target).indexName ?? target.englishName
        return "<|im_start|>user\n请将以下文本翻译为\(name)，直接输出翻译结果，不要进行任何解释。\n\n"
    }
    private func milName(_ language: SpeechLanguage) -> String {
        if language == .chinese { return "Chinese (Simplified)" }
        if language.rawValue == "tl" { return "Tagalog" }
        if language.rawValue == "no" { return "Norwegian" }
        return language.englishName
    }
    public var suffix: String {
        if usesRawCompletion { return "" }
        return self == .gemma4B ? TranslationPrompt.suffix : "<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n"
    }
}
