import Foundation

/// One eager preparation per practical foreground/selection opportunity. A
/// failure or user cancel is not a request for a retry loop; a successful load
/// permits a subsequent real unload/return to be prepared again. Actual user
/// actions are independent of this eager warm-up throttle.
public struct AutomaticPreparationGate: Sendable {
    private var attempted = false
    private var inFlight = false
    public init() {}

    public mutating func begin(needed: Bool) -> Bool {
        guard needed, !attempted, !inFlight else { return false }
        attempted = true
        inFlight = true
        return true
    }
    public mutating func finish(ready: Bool) {
        inFlight = false
        if ready { attempted = false }
    }
    public mutating func newOpportunity() { attempted = false }
    public mutating func suppress() { attempted = true }
}

/// Retry one interrupted eager model initialization at reduced memory, but do
/// not crash/relaunch-loop when even that recovery failed before completion.
public enum AutomaticPreparationRecovery: Sendable, Equatable {
    case normal, reducedMemory, deferUntilUserAction

    public static func decision(model: String, unfinished: String?, retriedWithLessMemory: String?) -> Self {
        guard unfinished == model else { return .normal }
        return retriedWithLessMemory == model ? .deferUntilUserAction : .reducedMemory
    }
}
