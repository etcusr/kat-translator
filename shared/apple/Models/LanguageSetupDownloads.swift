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
    var effectiveRecognition: RecognitionPreference { effectiveRecognition(for: nil) }
    func effectiveRecognition(for selection: LanguageSelection?) -> RecognitionPreference {
        let request = requestedRecognition
        guard request == .automatic else {
            return request == .tinyASR && !TinySpeech.available ? .automatic : request
        }
        guard TinySpeech.available else { return .automatic }
        if let selection, let ready = RecognitionCatalog.installedPreference(for: selection,
            whisperReady: whisper.installedURL != nil, omnilingualReady: omnilingualDirectory != nil,
            directories: recognition.directories) { return ready }
        let setup = languageSetup
        if whisper.installedURL == nil, recognition.hasCompact,
           setup.compactRecognition != false { return .tinyASR }
        if whisper.installedURL != nil, !recognition.hasCompact,
           setup.compactRecognition != true { return .automatic }
        return useCompact(setup) ? .tinyASR : .automatic
    }

    private func useCompact(_ setup: LanguageSetup) -> Bool {
        TinySpeech.available && (!prefersWhisper || setup.languages.contains { $0.whisperCode == nil })
    }

    private func reuseInstalledRecognition(_ setup: inout LanguageSetup, requested: RecognitionPreference) {
        #if os(iOS)
        guard setup.recognition, requested == .automatic, TinySpeech.available else { return }
        var installed = Set(recognition.directories.keys)
        if whisper.installedURL != nil { installed.insert(ModelDescriptor.turbo.id) }
        if omnilingualDirectory != nil { installed.insert(LanguageSetup.omnilingualID) }
        setup.reuseInstalledRecognition(installed, requested: requested)
        #endif
    }

    func recognitionPlan(_ setup: LanguageSetup, requested: RecognitionPreference) -> LanguageSetup {
        var result = setup
        if requested == .automatic { result.recognitionRoute = useCompact(setup) ? .tinyASR : .automatic }
        else { result.recognitionRoute = requested == .tinyASR && !TinySpeech.available ? .automatic : requested }
        reuseInstalledRecognition(&result, requested: requested)
        return result
    }

    var savedLanguageSetup: LanguageSetup? {
        guard let data = UserDefaults.standard.data(forKey: "languageSetup"),
              let value = try? JSONDecoder().decode(LanguageSetup.self, from: data), value.isValid else { return nil }
        return value
    }
    var languageSetup: LanguageSetup {
        savedLanguageSetup ?? .initial(preferredLanguages: Locale.preferredLanguages)
    }
    /// A language-only change never applies a pending package plan or changes the live pair.
    func savePrimaryLanguage(_ id: String) {
        var value = languageSetup
        value.selectPrimary(id)
        guard value.primaryID == id else { return }
        saveLanguageSetup(value)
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
        return plan.flatMap { translationURL(for: $0) != nil ? [] : translationFiles($0) }
    }
    func setupTranslationReady(_ setup: LanguageSetup, model: TranslationModel, automatic: Bool? = nil) -> Bool {
        guard automatic ?? autoTranslation else { return translationURL(for: model) != nil }
        let plan = autoPlan(setup)
        return plan.allSatisfy { translationURL(for: $0) != nil }
    }
    func recognitionIDs(for setup: LanguageSetup) -> Set<String> {
        setup.recognitionIDs(installed: Set(recognition.directories.keys))
    }
    func setupFiles(_ setup: LanguageSetup, model: TranslationModel, automatic: Bool? = nil) -> [ModelDownloader] {
        #if os(iOS) && targetEnvironment(simulator) && KAT_LOOPBACK_TRANSFER
        // Pair fixture owns two local ASR files only. Never submit real translator or voice requests.
        if LoopbackPackage.recognitionPair != nil { return [] }
        #endif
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
    /// One snapshot for both labels. Only Vox can be prepared from the bundle.
    /// Keep a full-size estimate for unverified files, including resumable ones.
    func setupDownloadEstimate(_ setup: LanguageSetup, model: TranslationModel,
                               automatic: Bool? = nil) -> (network: Int64, local: Int64) {
        let requirements = setupRequirements(setup, model: model, automatic: automatic)
        let total = DownloadRequirement.missingBytes(requirements)
        guard total > 0 else { return (0, 0) }
        let voxID = vox.model.id
        let compact = DownloadRequirement.missingBytes(requirements.filter { $0.id == voxID })
        guard compact > 0, vox.compactPack?.bundledURL != nil else { return (total, 0) }
        return (total - compact, compact)
    }
    func setupProgress(_ setup: LanguageSetup, model: TranslationModel, automatic: Bool? = nil) -> DownloadProgress {
        let files = Dictionary(downloaders.map { ($0.model.id, $0) }, uniquingKeysWith: { first, _ in first })
        // A verified part waiting for another file is complete for progress.
        // Only a fully downloaded voice can actually be awaiting assembly.
        let partialVoices = Set(setupVoices(setup).flatMap { voice -> [String] in
            let parts = components(voice)
            guard parts.contains(where: { $0.installedURL == nil }) else { return [] }
            return parts.compactMap { $0.installedURL == nil ? nil : $0.model.id }
        })
        return DownloadProgress(setupRequirements(setup, model: model, automatic: automatic).compactMap { requirement in
            guard let item = files[requirement.id] else { return nil }
            return .init(id: item.model.id, expected: item.model.byteCount,
                         received: item.state.receivedBytes, phase: item.state.phase,
                         ready: partialVoices.contains(requirement.id) || downloadReady(item),
                         packageFailed: downloadPackageFailed(item))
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
        setup.recognitionRoute = effectiveRecognition
        setup.twoWay = UserDefaults.standard.boolPreference("twoWayTranslation", fallback: true)
        setup.targetIDs += [UserDefaults.standard.string(forKey: "translationSource"), UserDefaults.standard.string(forKey: "translationTarget")].compactMap { $0 }
        #if os(iOS)
        // Never add a new Whisper transfer when resuming an older batch.
        let defaults = UserDefaults.standard
        setup.automaticLanguage = defaults.boolPreference("automaticLanguage", fallback: false) &&
            (!defaults.boolPreference("downloadAllPending", fallback: false) ||
             currentBatch.ids.contains(ModelDescriptor.turbo.id) || whisper.installedURL != nil)
        #endif
        reuseInstalledRecognition(&setup, requested: requestedRecognition)
        return setup
    }
}
