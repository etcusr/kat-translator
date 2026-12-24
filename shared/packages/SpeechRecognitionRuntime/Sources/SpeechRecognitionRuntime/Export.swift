@_exported import FluidAudio

/// Kat's own verified packages are the only source of ASR/TTS weights.
public enum KatFluidAudio {
    private static let localOnly: Void = { ModelHub.offlineMode = true }()
    public static func ensureLocalOnly() { _ = localOnly }
}
