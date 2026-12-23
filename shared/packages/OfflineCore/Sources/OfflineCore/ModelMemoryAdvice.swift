import Foundation

/// Total device RAM, not model allocation. Rounded tiers allow for memory reserved by iOS.
public enum ModelMemoryAdvice {
    public static func recommended(_ model: TranslationModel, physicalMemory: UInt64, compactAvailable: Bool = false) -> Bool {
        guard TranslationModel.selectable.contains(model) else { return false }
        if compactAvailable { return model == .voxNexus }
        return physicalMemory >= 10_500_000_000 && model == .index9B
    }
    public static func approximateRAM(_ model: TranslationModel) -> String {
        switch model {
        case .opusTiny, .opusBig, .opusDirections: return ""
        case .voxNexus: return L10n.text("Меньше расход памяти, чем у моделей 4B–9B")
        case .index2B: return L10n.text("Меньше памяти, чем у 9B")
        case .index9B, .qwen9B: return L10n.text("RAM устройства: от 12 ГБ (ориентир)")
        case .gemma4B, .mil4B: return L10n.text("RAM устройства: от 8 ГБ (ориентир)")
        case .mil12B: return L10n.text("RAM устройства: от 16 ГБ — оценка, не проверено")
        }
    }
}

/// Shared policy for the optional quality switch. It never downloads a model,
/// changes the selected language pair, or enables the switch from an unverified probe.
public struct TranslationQualitySwitch: Equatable, Sendable {
    public let visible: Bool
    public let checked: Bool
    public let enabled: Bool

    public init(desktop: Bool, mobileProbePassed: Bool, indexSelected: Bool, indexReady: Bool,
                compactReady: Bool, online: Bool, busy: Bool) {
        visible = desktop || mobileProbePassed
        checked = indexSelected
        enabled = visible && indexReady && compactReady && !online && !busy
    }
    public var selection: TranslationModel { checked ? .index9B : .voxNexus }
}
