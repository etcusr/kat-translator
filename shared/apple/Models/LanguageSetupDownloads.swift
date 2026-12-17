import Foundation
import OfflineCore

extension PackageDownloadCoordinator {
    var requestedRecognition: RecognitionPreference {
        RecognitionPreference.restoredSelection(UserDefaults.standard.string(forKey: "recognitionPreference"),
            includeExperimental: Psy2NativeAPI.bundledBinary != nil)
    }

    var prefersWhisper: Bool {
        let probe = DeviceProbe.saved
        return SpeechProfile.prefersWhisper(memory: ProcessInfo.processInfo.physicalMemory,
            estimate: probe?.estimate9B, memorySaving: UserDefaults.standard.bool(forKey: "memorySaving"),
            projectionGFLOPS: probe?.projectionGFLOPS)
    }

    /// A translator change must not change the selected microphone. A previous
    /// installation can keep working until a new setup has actually downloaded.
    var effectiveRecognition: RecognitionPreference {
        let request = requestedRecognition
        guard request == .automatic else {
            return request == .tinyASR && !TinySpeech.available ? .automatic : request
        }
        let setup = languageSetup
        guard TinySpeech.available else { return .automatic }
        if whisper.installedURL == nil, !recognition.compactDirectories.isEmpty,
           setup.compactRecognition != false { return .tinyASR }
        if whisper.installedURL != nil, recognition.compactDirectories.isEmpty,
           setup.compactRecognition != true { return .automatic }
        return useCompact(setup) ? .tinyASR : .automatic
    }

    private func useCompact(_ setup: LanguageSetup) -> Bool {
        TinySpeech.available && (!prefersWhisper || setup.languages.contains { $0.whisperCode == nil })
    }

    func recognitionPlan(_ setup: LanguageSetup, requested: RecognitionPreference) -> LanguageSetup {
        var result = setup
        result.compactRecognition = requested == .automatic ? useCompact(setup) : (requested == .tinyASR && TinySpeech.available)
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
        setup.twoWay = UserDefaults.standard.object(forKey: "twoWayTranslation") as? Bool ?? true
        setup.targetIDs += [UserDefaults.standard.string(forKey: "translationSource"), UserDefaults.standard.string(forKey: "translationTarget")].compactMap { $0 }
        return setup
    }
}
