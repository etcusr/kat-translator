import Foundation
import OfflineCore

extension PackageDownloadCoordinator {
    var requestedRecognition: RecognitionPreference {
        RecognitionPreference.restoredSelection(UserDefaults.standard.string(forKey: "recognitionPreference"),
            includeExperimental: Psy2NativeAPI.bundledBinary != nil)
    }

    /// Keep a manual engine choice independent of MT. In Auto use the same
    /// compact plan that the wizard displayed, including multi-target plans.
    var effectiveRecognition: RecognitionPreference {
        let request = requestedRecognition
        guard request == .automatic && autoTranslation else {
            return TinyASRPack.preference(request, available: TinySpeech.available, translations: [selectedTranslation])
        }
        let setup = languageSetup
        // Previously configured users keep working offline until they revisit setup.
        if setup.compactRecognition == nil && whisper.installedURL != nil { return .automatic }
        return TinyASRPack.preference(request, available: TinySpeech.available, translations: autoPlan(setup).models,
                                      compactDevice: setup.compactRecognition == true && DeviceProbe.saved?.strong == false)
    }

    func recognitionPlan(_ setup: LanguageSetup, translations: [TranslationModel],
                         requested: RecognitionPreference, automaticTranslation: Bool = false) -> LanguageSetup {
        var result = setup
        // The small-device first-run plan also covers OPUS directions and Index 2B pairs.
        result.compactRecognition = TinyASRPack.preference(
            requested, available: TinySpeech.available, translations: translations,
            compactDevice: automaticTranslation && DeviceProbe.saved?.strong == false
        ) == .tinyASR
        return result
    }

    var languageSetup: LanguageSetup {
        guard let data = UserDefaults.standard.data(forKey: "languageSetup"),
              let value = try? JSONDecoder().decode(LanguageSetup.self, from: data), value.isValid else {
            return LanguageSetup(primaryID: UserDefaults.standard.string(forKey: "translationSource") ?? "ru",
                                 targetIDs: [UserDefaults.standard.string(forKey: "translationTarget") ?? "en"])
        }
        return value
    }
    func saveLanguageSetup(_ value: LanguageSetup) {
        guard value.isValid, let data = try? JSONEncoder().encode(value) else { return }
        UserDefaults.standard.set(data, forKey: "languageSetup")
        objectWillChange.send()
    }
    func setupVoices(_ setup: LanguageSetup) -> [ModelDownloader] {
        var seen = Set<String>()
        return setup.voiceLanguages.map { selectedVoice($0) }.filter { seen.insert($0.model.id).inserted }
    }
    /// Auto assembles translation per pair; an explicit choice downloads that one model.
    func setupTranslationFiles(_ setup: LanguageSetup, model: TranslationModel, automatic: Bool? = nil) -> [ModelDownloader] {
        guard automatic ?? autoTranslation else { return translationURL(for: model) != nil ? [] : translationFiles(model) }
        let plan = autoPlan(setup)
        return plan.models.flatMap { translationURL(for: $0) != nil ? [] : translationFiles($0) }
            + plan.directions.filter { $0.directory == nil }.flatMap(\.downloaders)
    }
    func setupTranslationReady(_ setup: LanguageSetup, model: TranslationModel, automatic: Bool? = nil) -> Bool {
        guard automatic ?? autoTranslation else { return translationURL(for: model) != nil }
        let plan = autoPlan(setup)
        return plan.models.allSatisfy { translationURL(for: $0) != nil } && plan.directions.allSatisfy { $0.directory != nil }
    }
    func recognitionIDs(for setup: LanguageSetup) -> Set<String> {
        setup.recognitionIDs(installed: Set(recognition.directories.keys))
    }
    func setupFiles(_ setup: LanguageSetup, model: TranslationModel, automatic: Bool? = nil) -> [ModelDownloader] {
        var result = setupTranslationFiles(setup, model: model, automatic: automatic)
        let ids = recognitionIDs(for: setup)
        if ids.contains(ModelDescriptor.turbo.id) { result += [whisper] }
        if ids.contains(LanguageSetup.omnilingualID) { result += [omnilingual] }
        result += setup.voiceLanguages.flatMap { components(selectedVoice($0)) }
        var seen = Set<String>()
        return result.filter { seen.insert($0.model.id).inserted }
    }
    func setupDownloadFiles(_ setup: LanguageSetup, model: TranslationModel, automatic: Bool? = nil) -> [ModelDownloader] {
        let ids = recognitionIDs(for: setup)
        return setupFiles(setup, model: model, automatic: automatic) + RecognitionPackages.definitions
            .filter { ids.contains($0.id) && recognition.directories[$0.id] == nil }
            .flatMap { recognition.parts($0) }
    }
    func setupRequirements(_ setup: LanguageSetup, model: TranslationModel, automatic: Bool? = nil) -> [DownloadRequirement] {
        var files = setupFiles(setup, model: model, automatic: automatic).map {
            DownloadRequirement(id: $0.model.id, bytes: $0.model.byteCount,
                                installed: $0.installedURL != nil || voiceDirectories[$0.model.id] != nil)
        }
        let ids = recognitionIDs(for: setup)
        for definition in RecognitionPackages.definitions where ids.contains(definition.id) {
            files += recognition.parts(definition).map {
                DownloadRequirement(id: $0.model.id, bytes: $0.model.byteCount,
                    installed: recognition.directories[definition.id] != nil || $0.installedURL != nil)
            }
        }
        return files
    }
    func setupBytes(_ setup: LanguageSetup, model: TranslationModel, automatic: Bool? = nil) -> Int64 {
        DownloadRequirement.missingBytes(setupRequirements(setup, model: model, automatic: automatic))
    }
    func setupProgress(_ setup: LanguageSetup, model: TranslationModel, automatic: Bool? = nil) -> DownloadProgress {
        let files = Dictionary(downloaders.map { ($0.model.id, $0) }, uniquingKeysWith: { first, _ in first })
        return DownloadProgress(setupRequirements(setup, model: model, automatic: automatic).compactMap { requirement in
            guard let item = files[requirement.id] else { return nil }
            return .init(id: item.model.id, expected: item.model.byteCount,
                         received: item.state.receivedBytes, phase: item.state.phase,
                         ready: downloadReady(item), packageFailed: downloadPackageFailed(item))
        })
    }
    func setupReady(_ setup: LanguageSetup, model: TranslationModel, automatic: Bool? = nil) -> Bool {
        guard setupTranslationReady(setup, model: model, automatic: automatic) else { return false }
        for id in recognitionIDs(for: setup) {
            if id == LanguageSetup.omnilingualID { if omnilingualDirectory == nil { return false } }
            else if id == ModelDescriptor.turbo.id { if whisper.installedURL == nil { return false } }
            else if recognition.directories[id] == nil { return false }
        }
        return setup.voiceLanguages.allSatisfy { canSpeak($0) }
    }
    /// Include the active pair when the user later selects a language outside the initial scope.
    var activeDownloadSetup: LanguageSetup {
        var setup = languageSetup
        setup.compactRecognition = effectiveRecognition == .tinyASR
        setup.targetIDs += [UserDefaults.standard.string(forKey: "translationSource"), UserDefaults.standard.string(forKey: "translationTarget")].compactMap { $0 }
        return setup
    }
}
