import Foundation

/// Revisions are part of the receipt. The payload is a gzip-compressed TZF file.
public enum TinyASRPack: String, CaseIterable, Sendable {
    case east = "en-ru-uk"
    case latin = "en-es-it-pt"
    case west = "fr-de"
    case central = "pl-cs-sk"
    case steppe = "kk-ky"

    case arabic = "ar"
    case balkan = "bg-sr-hr-bs-sl-mk"
    case greek = "el"
    case persian = "en-fa"
    case khmer = "en-km"
    case indic = "gu-bn-pa-si-or-as"
    case hebrew = "he"
    case hindi = "hi-mr-ur"
    case uralic = "hu-fi-et"
    case malay = "id-ms"
    case japanese = "ja"
    case caucasus = "ka-hy"
    case korean = "ko"
    case kurdish = "ku"
    case baltic = "lt-lv"
    case mongolian = "mn"
    case burmese = "my"
    case germanic = "nl-sv-no-da-is-af"
    case romanian = "ro-sq"
    case dravidian = "ta-te-kn-ml"
    case tajik = "tg"
    case thai = "th-lo"
    case turkish = "tr-az"
    case tatar = "tt-ba"
    case uzbek = "uz"
    case vietnamese = "vi"
    case cantonese = "yue"
    case chinese = "zh"

    public static let revision = "70ba462fabf7683f1da0252f8223a94396aca4f6"
    public var modelRevision: String {
        switch self {
        case .east, .latin, .west, .central, .steppe: return Self.revision
        default: return "525b2b7746dc7d08d89227741956cae111c31232"
        }
    }
    public var id: String { "asr-tinyasr-" + rawValue + "-v8" }
    public var title: String { "tinyasr · " + languages.map { $0.rawValue.uppercased() }.joined(separator: " / ") }

    // Filenames omit some supported scripts, dialects and the English decoder in uz.
    private static let supported: [Self: [SpeechLanguage]] = Dictionary(uniqueKeysWithValues: allCases.map { pack in
        var codes = pack.rawValue.split(separator: "-").map(String.init)
        switch pack {
        case .arabic: codes += ["arz", "ary", "apc"]
        case .balkan: codes.append("sr-Latn")
        case .germanic: codes.append("nn")
        case .kurdish: codes.append("ckb")
        case .uzbek: codes += ["uz-Cyrl", "en"]
        default: break
        }
        return (pack, codes.map { SpeechLanguage(rawValue: $0)! })
    })
    public var languages: [SpeechLanguage] { Self.supported[self]! }

    /// The C API silently ignores unknown codes. Use the exact name from the model header.
    public func decoderCode(for language: SpeechLanguage) -> String? {
        guard languages.contains(language) else { return nil }
        switch language {
        case .chinese: return "zh-Hans"
        case .lang_ku: return "kmr"
        case .lang_no: return "no-Bokmål"
        case .lang_nn: return "no-Nynorsk"
        case .lang_uz: return "uz-Latn"
        case .lang_sr_Latn: return "sr_latn"
        case .lang_arz: return "ar-EG"
        case .lang_ary: return "ar-MA"
        case .lang_apc: return "ar-Levantine"
        default: return language.rawValue
        }
    }

    public var bytes: Int64 { metadata.0 }
    public var sha256: String { metadata.1 }
    public var expandedBytes: Int { metadata.2 }
    public var remoteURL: URL {
        URL(string: "https://raw.githubusercontent.com/dkaraush/tinyasr/\(modelRevision)/models/\(rawValue).tzf.gz")!
    }
    private var metadata: (Int64, String, Int) {
        switch self {
        case .east: return (33400935, "5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53", 38257705)
        case .latin: return (32201841, "7f2dcfcf16abd076769291aff538afa48ae08697c1ec69b90c7b9896f28b2e20", 36923569)
        case .west: return (32274593, "bad824503ae2250abab9004e36e863746e540209e01200a2294314e185a6b226", 37013290)
        case .central: return (31813790, "571550b959e5214de3d8426db75cf108eda63bb532795200c32f0838fbb91849", 39697123)
        case .steppe: return (37758501, "9c24610d0ca9d413e818aadb44b9b0c478e5b8ed8dda276ebc942b4b1b5d02fe", 42249396)
        case .arabic: return (31288207, "5fe1ead077de58c3ad899b9ca8f25bf64797872ca8f8a380d41a8ed927e8cbb4", 47732701)
        case .balkan: return (36792926, "633afa5ce0d5f8395bf340c40d74135e8c688e9039d7a29b2f3793ceb1fe55a9", 41178617)
        case .greek: return (35845004, "d3f8672c1908d2bcc34c92ee33b32ea89deea0c0e94559b923d5b4a7f3cc2361", 40113843)
        case .persian: return (30111631, "026ec5da9f9eede7619f2c18e1fe2766a389dd6368f998572d2edc7cb9e36411", 34619127)
        case .khmer: return (30127841, "3c967ecf85208ef859f8610084df306b844f01a82f072aeda1413f960774d590", 34618350)
        case .indic: return (38290793, "5199fb8981ed019731d7baa1b078043607814b9c10ee76f0ef741a4583d9c83d", 42788832)
        case .hebrew: return (37799563, "dcda824d137c690816796803af6dfccaab82beb3a1d9387e446803b12aa2d365", 42249722)
        case .hindi: return (31845599, "5f537351717b1770462a9d5b5c073e02a8f861b7610afcf517f7b7127cff3840", 42916681)
        case .uralic: return (37774766, "1a9748a89206e1dd0d34111d36e9c26e6ce81118da9258287601adcaaebca353", 42240304)
        case .malay: return (31307751, "6182c427226c7ac59e92690fb86cde8414eba8ecb41af1d048bfb19d0e552756", 37020915)
        case .japanese: return (38764152, "a45ae9ceefd835f445129186d305162ee40a2c7603b2c8bd762e4a51cbb303d7", 43302166)
        case .caucasus: return (36813389, "28977ea8f4dae34968e1bc8f717dc8c34773fdbad97e5991c4fa369e22e5d73b", 41183471)
        case .korean: return (37771646, "90628502ceb88b0d06f7d47a0d01f2a2c5be7ff5df940050c8a58837396a24f0", 42241406)
        case .kurdish: return (36824880, "01b0e37117b6f226abdae3251ce822bee8b8712c7da948efef850e506589ad92", 41178335)
        case .baltic: return (36807639, "908d833e27a77289c20ff114b9567e45836d33eb7b79af037df649906b7d6991", 41175992)
        case .mongolian: return (36715471, "4ad0c074a4996f2e7de27a96504b5967fb53dc218b1c701c7c7b34d87f50f295", 41184009)
        case .burmese: return (35838550, "d0deec7b8c745e5f66424c3b98e745d300b0c5f881372a040216dfcbdffda7ce", 40117529)
        case .germanic: return (38278216, "f3953e13b986071c11fc333ae6d9ca973fc0a67e9364fb5203e4ac7082e8d234", 42774575)
        case .romanian: return (36809390, "3ded1e7a2330cf38ebabbf1521d90f91ab6f3c32fbf01be009910fc190546d91", 41175750)
        case .dravidian: return (38749394, "650a602c38c3472f0edc7aed79419fa059dc1b8887dc2e49e2333503add04853", 43324246)
        case .tajik: return (36748510, "70b151607b2b147cbc57ef090e41d405efb3c267391cea839e61987c9772ded9", 41182427)
        case .thai: return (36804890, "eb8454822468b5d6b84846cd51ad92b1714278d435cefb818f8b43de68916e5c", 41183271)
        case .turkish: return (31313514, "84120b4649fa4d0d44888ef149d03cac9e4cdfd895d3dd17739f07cc63c85f67", 37020527)
        case .tatar: return (37754690, "ef115fb5378a2dfed47504c39383fb64a57561fdc417044e1732a2959b7feb7c", 42248672)
        case .uzbek: return (34192850, "525696fb30a35ca5adb5615faec55553f451b9c2aa5401b33fa15bec2ae833b6", 39151265)
        case .vietnamese: return (36794081, "3181dd5e2382c447fb09e204b90dd43f5cf93d44dab32ee20bb2b162cee139bb", 41179177)
        case .cantonese: return (39728127, "8e7cce5aed5c546930259bb7f0eb5073b72194c2a403775b5b30e00c32fec29e", 44359429)
        case .chinese: return (37248441, "5c381dab6ed388ac485c957835e3fe0d67edaebf00c98163b0666dabab478eea", 49852403)
        }
    }

    private static let byLanguage = Dictionary(grouping: allCases.flatMap { pack in
        pack.languages.map { ($0, pack) }
    }, by: { $0.0 }).mapValues { $0.map { $0.1 } }

    public static func pack(for language: SpeechLanguage?) -> Self? {
        guard let language else { return nil } // Auto-detection still needs a multilingual recognizer.
        return byLanguage[language]?.first
    }

    /// Keep the same deterministic order when checking readiness and starting recognition.
    public static func installedURL(for language: SpeechLanguage, in directories: [String: URL]) -> URL? {
        guard let candidates = byLanguage[language] else { return nil }
        for pack in candidates {
            let id = pack.id
            if let url = directories[id], url.lastPathComponent == id { return url }
        }
        return nil
    }

    public static func packs(for languages: [SpeechLanguage], installed: Set<String> = []) -> Set<Self> {
        var packs = Set(languages.filter { $0 != .english }.compactMap { pack(for: $0) })
        // English can share any of five packs. Reuse an existing one for other pairs.
        if languages.contains(.english), !packs.contains(where: { $0.languages.contains(.english) }) {
            let ready = byLanguage[.english]?.first { installed.contains($0.id) }
            packs.insert(ready ?? .east)
        }
        return packs
    }

    public static func preference(_ value: RecognitionPreference, available: Bool,
                                  translations: [TranslationModel], compactDevice: Bool = false) -> RecognitionPreference {
        if value == .tinyASR && !available { return .automatic }
        guard value == .automatic, available else { return value }
        if compactDevice { return .tinyASR }
        return translations.contains(.voxNexus) ? .tinyASR : .automatic
    }
}

extension TinyASRPack {
    /// Give the endpoint detector 300 ms of silence before the first sound.
    /// The lead-in is internal to the decoder. Never add it to the saved recording.
    public static let leadSamples = 4_800
    public static func decoderSamples(_ samples: [Float], compactEnglish: Bool) -> [Float] {
        let tail = compactEnglish && samples.count <= 30 * 16_000 ? leadSamples : 0
        var pcm = [Float]()
        pcm.reserveCapacity(leadSamples + samples.count + tail)
        pcm.append(contentsOf: repeatElement(Float.zero, count: leadSamples))
        pcm.append(contentsOf: samples)
        pcm.append(contentsOf: repeatElement(Float.zero, count: tail))
        return pcm
    }
}
