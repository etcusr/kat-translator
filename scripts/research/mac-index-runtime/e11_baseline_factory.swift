// Factory for fresh reconstructions of the frozen pre-E05 B0/Bn configuration.
// Uses only the old router initializer; actual capacity1 follows the historical source.
// Pin the accepted default chunk/glossary profile without changing persistent defaults.
private func e11MakeTranslation(worker: OpusGPUTranslationBackend, trace: E11Trace) -> E11TranslationFixture {
    let index = MLXTranslationBackend(glossaryEnabled: { false }, chunkingEnabled: { true })
    let router = RoutedTranslationBackend(llama: index, opus: worker)
    return E11TranslationFixture(backend: E11CommonTranslation(real: router, trace: trace), diagnostics: nil)
}
