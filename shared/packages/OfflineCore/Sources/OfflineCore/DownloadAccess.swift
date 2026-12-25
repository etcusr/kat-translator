import Foundation

public enum DownloadNetworkState: Sendable, Equatable {
    case unknown, offline, wifi, wired, cellular, expensive
    public var requiresConfirmation: Bool { self != .wifi && self != .wired }
    public func canDownload(allowCellular: Bool) -> Bool {
        switch self {
        case .unknown, .offline: false
        case .wifi, .wired: true
        case .cellular, .expensive: allowCellular
        }
    }
}

public struct DownloadAccessItem: Sendable {
    public let id: String
    public let bytes: Int64
    public let phase: TransferPhase
    public let installed: Bool
    public let localResource: Bool
    public init(id: String, bytes: Int64, phase: TransferPhase, installed: Bool, localResource: Bool = false) {
        self.id = id; self.bytes = bytes; self.phase = phase; self.installed = installed; self.localResource = localResource
    }
    /// An upper bound: a resumed request may need to restart when its network
    /// permission changes or the server no longer accepts its resume data.
    public static func maximumDownloadBytes(_ items: [Self]) -> Int64 {
        var seen = Set<String>()
        return items.filter { !$0.localResource && !$0.installed && ![.installed, .checking, .downloading].contains($0.phase) && seen.insert($0.id).inserted }
            .reduce(0) { $0 + max(0, $1.bytes) }
    }
    public static func canResume(previousCellular: Bool?, allowCellular: Bool) -> Bool {
        previousCellular == allowCellular
    }
}

public enum DownloadInitiation: Sendable { case automaticWiFiOnly, userConfirmed }

/// An eager transfer is a one-time request for a freshly selected missing
/// asset, not a way to undo Pause/Cancel/Remove or silently retry failure.
public enum RequiredDownloadPolicy {
    public static func canStart(fresh: Bool, allLocal: Bool, includesUncachedODR: Bool,
                                approved: Bool, network: DownloadNetworkState) -> Bool {
        guard fresh else { return false }
        if allLocal { return true }
        return approved && !includesUncachedODR && (network == .wifi || network == .wired)
    }

    /// Keep a previously automatic request Wi-Fi-only through queue restoration
    /// and relaunch. Only a later explicit user-confirmed transfer may change it.
    public static func wiFiOnly(previous: Bool, initiation: DownloadInitiation?) -> Bool {
        switch initiation {
        case .automaticWiFiOnly: true
        case .userConfirmed: false
        case nil: previous
        }
    }
}
