import Foundation

/// Language scope is independent of shared model files. Both directions use the same set.
public struct LanguageSetup: Codable, Equatable, Sendable {
    public static let omnilingualID = "omnilingual-300m-int8"
    public var primaryID: String
    public var targetIDs: [String]
    public var recognition: Bool
    public var speech: Bool
    /// Optional so setups saved before compact speech support decode unchanged.
    public var compactRecognition: Bool?
    public var twoWay: Bool?
    // The current picker or the saved global preference supplies this on each
    // download plan. Do not persist a second, potentially stale manual choice.
    private enum CodingKeys: String, CodingKey {
        case primaryID, targetIDs, recognition, speech, compactRecognition, twoWay
    }
    private var manualRecognition: RecognitionPreference?
    /// Only the active pair can require detection. The setup editor resets it.
    public var automaticLanguage = false
    public var recognitionRoute: RecognitionPreference {
        get { manualRecognition ?? (compactRecognition == true ? .tinyASR : .automatic) }
        set {
            compactRecognition = newValue == .tinyASR
            manualRecognition = newValue == .automatic || newValue == .tinyASR ? nil : newValue
        }
    }
    public init(primaryID: String = "ru", targetIDs: [String] = ["en"], recognition: Bool = true, speech: Bool = true) {
        self.primaryID = primaryID; self.targetIDs = targetIDs; self.recognition = recognition; self.speech = speech
    }
    /// Before the first explicit choice, use a supported device language.
    /// The last translation, the detector and Kat's UI language are separate preferences.
    public static func initial(preferredLanguages: [String]) -> LanguageSetup {
        for identifier in preferredLanguages {
            let locale = Locale.Language(identifier: identifier)
            guard let code = locale.languageCode?.identifier else { continue }
            let base = ["nb": "no", "fil": "tl"][code] ?? code
            let variant = locale.script.map { base + "-" + $0.identifier }
            for id in [variant, base].compactMap({ $0 }) {
                guard let language = SpeechLanguage(rawValue: id), language.isEnabled else { continue }
                let setup = LanguageSetup(primaryID: id, targetIDs: [id == "en" ? "ru" : "en"])
                if setup.isValid { return setup }
            }
        }
        return LanguageSetup(primaryID: "en", targetIDs: ["ru"])
    }

    /// Promoting a target swaps it with the old primary in place. In particular,
    /// changing the only target into the primary still leaves a usable setup.
    public mutating func selectPrimary(_ id: String) {
        guard id != primaryID, let language = SpeechLanguage(rawValue: id), language.isEnabled,
              TranslationModel.selectable.contains(where: { TranslationLanguage.details(language).connected(to: $0) })
        else { return }
        var seen = Set([id])
        targetIDs = targetIDs.map { $0 == id ? primaryID : $0 }.filter { seen.insert($0).inserted }
        primaryID = id
    }

    public var languages: [SpeechLanguage] {
        var seen = Set<String>()
        return ([primaryID] + targetIDs).filter { seen.insert($0).inserted }.compactMap(SpeechLanguage.init(rawValue:))
    }
    /// Keep the persisted order stable when planning both directions.
    public var directions: [(SpeechLanguage, SpeechLanguage)] {
        guard let primary = SpeechLanguage(rawValue: primaryID) else { return [] }
        return languages.filter { $0 != primary }.flatMap { item in
            twoWay == true ? [(primary, item), (item, primary)] : [(primary, item)]
        }
    }
    public var isValid: Bool { SpeechLanguage(rawValue: primaryID) != nil && languages.count >= 2 && languages.allSatisfy { language in TranslationModel.selectable.contains { TranslationLanguage.details(language).connected(to: $0) } } }
    public var recommendedTranslation: TranslationModel { recommendedTranslation(strongDevice: false) }
    /// The coordinator refines this baseline with package availability for each direction.
    public func recommendedTranslation(strongDevice _: Bool) -> TranslationModel {
        if isValid && VoxNexus.coversAny(self) { return .voxNexus }
        return .index9B
    }
    public var recognitionIDs: Set<String> { recognitionIDs(installed: []) }
    /// When both profiles work, preserve the device recommendation. Only a
    /// complete installed alternative may supersede it in automatic mode.
    public mutating func reuseInstalledRecognition(_ installed: Set<String>, requested: RecognitionPreference) {
        guard recognition, requested == .automatic, !installed.isEmpty,
              !recognitionIDs(installed: installed).isSubset(of: installed) else { return }
        var alternative = self
        alternative.recognitionRoute = recognitionRoute == .tinyASR ? .automatic : .tinyASR
        let ids = alternative.recognitionIDs(installed: installed)
        guard !ids.isEmpty, ids.isSubset(of: installed), alternative.missingRecognition.isEmpty else { return }
        // Whisper and Meta may cover two individual languages without
        // supporting a dialog between them. Keep both compact microphones.
        if alternative.recognitionRoute == .automatic, twoWay == true,
           directions.contains(where: { source, target in
               guard let pair = LanguagePair(source, target) else { return false }
               return pair.hasTwoMicrophones && !pair.canDetectVoice
           }) { return }
        recognitionRoute = alternative.recognitionRoute
    }

    public func recognitionIDs(installed: Set<String>) -> Set<String> {
        guard recognition else { return [] }
        let route = recognitionRoute
        let packs = route == .tinyASR ? TinyASRPack.packs(for: languages, installed: installed) : []
        var ids = Set(packs.map(\.id))
        if automaticLanguage {
            switch RecognitionCatalog.package(for: nil, preference: route) {
            case .whisper: ids.insert(ModelDescriptor.turbo.id)
            case .ultra: ids.insert(RecognitionCatalog.ultraID)
            default: break
            }
        }
        for language in languages where !packs.contains(where: { $0.languages.contains(language) }) {
            switch RecognitionCatalog.package(for: language, preference: route) {
            case .whisper: ids.insert(ModelDescriptor.turbo.id)
            case .omnilingual: ids.insert(Self.omnilingualID)
            case .ultra: ids.insert(RecognitionCatalog.ultraID)
            case .psy2Metal, .psy2Split, .tinyASR, nil: break // Local-only, already handled or unsupported.
            }
        }
        return ids
    }
    public var voiceLanguages: [SpeechLanguage] { speech ? languages.filter(\.hasVoice) : [] }
    public var missingRecognition: [SpeechLanguage] {
        recognition ? languages.filter { RecognitionCatalog.package(for: $0, preference: recognitionRoute) == nil } : []
    }
    public var missingSpeech: [SpeechLanguage] { speech ? languages.filter { !$0.hasVoice } : [] }
}
public struct DownloadRequirement: Sendable {
    public let id: String
    public let bytes: Int64
    public let installed: Bool
    public init(id: String, bytes: Int64, installed: Bool) { self.id = id; self.bytes = bytes; self.installed = installed }
    public static func missingBytes(_ files: [Self]) -> Int64 {
        var seen = Set<String>()
        let installed = Set(files.filter(\.installed).map(\.id))
        return files.filter { !installed.contains($0.id) && seen.insert($0.id).inserted }.reduce(0) { $0 + $1.bytes }
    }
}
