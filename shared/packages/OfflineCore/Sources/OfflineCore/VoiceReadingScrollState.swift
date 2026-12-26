import Observation

/// Hides the floating recording control when reading further down a result.
/// Passive layout changes and automatic scroll-to-result must not count as gestures.
public struct VoiceReadingScrollState: Equatable, Sendable {
    public private(set) var isHidden = false
    private var lastOffset: Double?
    private var travel: Double = 0

    public init() {}

    public mutating func update(offset: Double, userScrolling: Bool) {
        defer { lastOffset = offset }
        guard userScrolling, let lastOffset else { travel = 0; return }
        if offset <= 2 { isHidden = false; travel = 0; return }
        let delta = offset - lastOffset
        // Do not drop every subpixel step: on a high-refresh display a
        // slow deliberate drag may never reach 0.5 pt in a single frame.
        // Travel still requires one direction and the existing hysteresis.
        guard delta != 0 else { return }
        if delta * travel < 0 { travel = 0 }
        travel += delta
        if travel >= 18 { isHidden = true; travel = 0 }
        else if travel <= -28 { isHidden = false; travel = 0 }
    }
}

/// Keeps high-frequency scroll bookkeeping out of SwiftUI's observation graph.
/// Only an actual change in visibility invalidates views reading this object.
@Observable
public final class VoiceReadingScrollPresentation {
    @ObservationIgnored private var state = VoiceReadingScrollState()
    @ObservationIgnored private var interacting = false
    public private(set) var isHidden = false

    public init() {}

    public func setInteracting(_ value: Bool) {
        interacting = value
    }

    public func update(offset: Double, hasResults: Bool) {
        state.update(offset: offset, userScrolling: interacting && hasResults)
        if isHidden != state.isHidden { isHidden = state.isHidden }
    }

    public func reset() {
        state = VoiceReadingScrollState()
        interacting = false
        if isHidden { isHidden = false }
    }
}
