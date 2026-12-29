import Foundation

public enum RecognitionCatalog {
    public static let ultraID = "asr-parakeet-ultra"
    public static let psy2MetalID = "asr-psy2-06b-metal-q8"
    public static let psy2SplitID = "asr-psy2-06b-split15"
    // The local experimental route is intentionally limited to the two
    // languages covered by our physical-device acceptance. No Auto route.
    public static func supportsPsy2(_ language: SpeechLanguage?) -> Bool {
        language == .english || language == .russian
    }
    // Exact upstream Ultra language set; no inferred dialect/script aliases.
    public static let ultraLanguages: Set<String> = ["en", "de", "fr", "es", "it", "pt", "ru", "uk", "hr", "sl", "lv", "lt", "et", "fi", "sv", "da", "nl", "pl", "cs", "sk", "hu", "ro", "bg", "el", "mt"]
    // Ultra can infer the source from its multilingual output when no language is forced.
    public static func prefersUltra(_ language: SpeechLanguage?) -> Bool {
        language.map { ultraLanguages.contains($0.rawValue) } ?? true
    }

    // Exact language/script matches from Meta's language list; no inferred dialect fallbacks.
    public static let omnilingualCodes: [String: String] = [
        "anp": "anp_Deva",
        "apc": "apc_Arab",
        "ars": "ars_Arab",
        "ary": "ary_Arab",
        "arz": "arz_Arab",
        "ast": "ast_Latn",
        "ban": "ban_Latn",
        "bew": "bew_Latn",
        "ceb": "ceb_Latn",
        "ckb": "ckb_Arab",
        "cnh": "cnh_Latn",
        "cv": "chv_Cyrl",
        "dv": "div_Thaa",
        "eo": "epo_Latn",
        "fy": "fry_Latn",
        "ga": "gle_Latn",
        "hif": "hif_Latn",
        "hil": "hil_Latn",
        "hsb": "hsb_Latn",
        "hyw": "hyw_Armn",
        "ig": "ibo_Latn",
        "ku": "kmr_Latn",
        "ky": "kir_Cyrl",
        "lus": "lus_Latn",
        "nap": "nap_Latn",
        "ny": "nya_Latn",
        "or": "ory_Orya",
        "os": "oss_Cyrl",
        "pap": "pap_Latn",
        "rn": "run_Latn",
        "rw": "kin_Latn",
        "sah": "sah_Cyrl",
        "sm": "smo_Latn",
        "ti": "tir_Ethi",
        "ug": "uig_Arab",
        "ur-Latn": "urd_Latn",
        "xh": "xho_Latn",
        "zh-Hant": "cmn_Hant",
        "zu": "zul_Latn",
    ]
}
extension SpeechLanguage {
    public var supportsRecognition: Bool { whisperCode != nil || RecognitionCatalog.omnilingualCodes[rawValue] != nil }
}
public enum RecognitionPreference: String, CaseIterable, Sendable {
    case automatic, tinyASR, ultra, whisper, psy2Metal, psy2Split
    public var experimentalPsy2: Bool { self == .psy2Metal || self == .psy2Split }
    public var psy2PackageID: String? {
        switch self {
        case .psy2Metal: return RecognitionCatalog.psy2MetalID
        case .psy2Split: return RecognitionCatalog.psy2SplitID
        default: return nil
        }
    }
    public static func available(includeExperimental: Bool, includeTinyASR: Bool = false) -> [Self] {
        allCases.filter { (includeTinyASR || $0 != .tinyASR) && (includeExperimental || !$0.experimentalPsy2) }
    }

    public static func restoredSelection(_ value: String?, includeExperimental: Bool = false) -> Self {
        // Preserve explicit Whisper selection when migrating away from retired experimental engines.
        if value == "whisperKit" || value == "apple" { return .whisper }
        let selected = value.flatMap(Self.init(rawValue:)) ?? .automatic
        return selected.experimentalPsy2 && !includeExperimental ? .automatic : selected
    }
}

/// The package a recognition route reads; lets a "download recognition" hint start that exact package.
public enum RecognitionPackageKind: Hashable, Sendable {
    case tinyASR(TinyASRPack)
    case whisper, ultra, omnilingual, psy2Metal, psy2Split
    public var localPsy2ID: String? {
        switch self {
        case .psy2Metal: return RecognitionCatalog.psy2MetalID
        case .psy2Split: return RecognitionCatalog.psy2SplitID
        default: return nil
        }
    }
}
extension RecognitionCatalog {
    /// For an automatic microphone, prefer an installed route for the current
    /// selection. Leave ties to the saved setup and device profile. Automatic
    /// language detection uses Whisper in either profile.
    public static func installedPreference(for selection: LanguageSelection, whisperReady: Bool,
                                           omnilingualReady: Bool, directories: [String: URL]) -> RecognitionPreference? {
        guard !selection.automaticRequested, let source = selection.runtimeSource else { return nil }
        func compactReady(_ language: SpeechLanguage) -> Bool {
            TinyASRPack.installedURL(for: language, in: directories) != nil
        }
        let tiny: Bool, classic: Bool
        if let pair = selection.pair, pair.canDetectVoice || pair.hasTwoMicrophones {
            // A single TinyASR pack for just one side cannot replace a working
            // two-way Whisper session. Some script variants require two buttons.
            guard pair.canDetectVoice else { return .tinyASR }
            let firstReady = pair.hasTwoMicrophones && compactReady(pair.first)
            let secondReady = pair.hasTwoMicrophones && compactReady(pair.second)
            // With no Whisper, keep the installed button and offer only the
            // missing compact pack for the other speaker.
            if !whisperReady && (firstReady || secondReady) { return .tinyASR }
            tiny = firstReady && secondReady
            classic = whisperReady
        } else {
            guard TinyASRPack.pack(for: source) != nil else { return nil }
            tiny = compactReady(source)
            switch package(for: source, preference: .automatic) {
            case .whisper: classic = whisperReady
            case .omnilingual: classic = omnilingualReady
            default: return .tinyASR
            }
        }
        guard tiny != classic else { return nil }
        return tiny ? .tinyASR : .automatic
    }

    /// Same routing as `PipelineFiles.recognitionURL(for:)`; nil when voice input is unavailable for the language.
    public static func package(for language: SpeechLanguage?, preference: RecognitionPreference) -> RecognitionPackageKind? {
        switch preference {
        case .tinyASR:
            if let pack = TinyASRPack.pack(for: language) { return .tinyASR(pack) }
            return package(for: language, preference: .automatic)
        case .whisper: return language == nil || language?.whisperCode != nil ? .whisper : nil
        case .ultra: return prefersUltra(language) ? .ultra : nil
        case .psy2Metal: return supportsPsy2(language) ? .psy2Metal : nil
        case .psy2Split: return supportsPsy2(language) ? .psy2Split : nil
        case .automatic:
            guard let language, language.whisperCode == nil else { return .whisper }
            return omnilingualCodes[language.rawValue] != nil ? .omnilingual : nil
        }
    }
}

public enum RecognitionError: LocalizedError {
    case downloadRequired, localPackageRequired
    public var errorDescription: String? {
        switch self {
        case .downloadRequired: return L10n.text("Скачайте распознавание для выбранного языка в разделе «Модели».")
        case .localPackageRequired: return L10n.text("Импортируйте локальный проверенный пакет Psy2. Автоматической загрузки нет.")
        }
    }
}
