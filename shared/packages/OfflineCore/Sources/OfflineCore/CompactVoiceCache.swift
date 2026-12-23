import Foundation

/// A queue-owned two-slot LRU. The caller owns native resources and must destroy
/// exactly the resources returned by replacement, eviction or explicit drain.
/// This value does not synchronize access or implicitly free native pointers.
public struct CompactVoiceCache<Key: Hashable, Resource> {
    private var entries: [Key: Resource] = [:]
    private var order: [Key] = []
    public init() {}
    public var count: Int { entries.count }

    public mutating func reuse(_ key: Key) -> Resource? {
        guard let value = entries[key] else { return nil }
        order.removeAll { $0 == key }
        order.append(key)
        return value
    }

    /// The inserted resource must be newly owned, not already present in the cache.
    public mutating func insert(_ resource: Resource, for key: Key) -> [Resource] {
        var evicted: [Resource] = []
        if let prior = entries.updateValue(resource, forKey: key) { evicted.append(prior) }
        order.removeAll { $0 == key }
        order.append(key)
        while entries.count > 2 {
            let oldest = order.removeFirst()
            if let value = entries.removeValue(forKey: oldest) { evicted.append(value) }
        }
        return evicted
    }

    /// On a memory warning keep only the context currently in use, or drain all.
    public mutating func discard(except active: Key? = nil) -> [Resource] {
        let retired = order.filter { $0 != active }
        let resources = retired.compactMap { entries.removeValue(forKey: $0) }
        order = order.filter { entries[$0] != nil }
        return resources
    }
}

public enum CompactVoiceResidencyPolicy {
    public static let maximumModelBytes = 128_000_000
    public static func allows(physicalMemory: UInt64, memorySaving: Bool, lowPower: Bool,
                              thermalHeadroom: Bool, secondsSinceMemoryPressure: Double) -> Bool {
        physicalMemory >= 16_000_000_000 && !memorySaving && !lowPower &&
            thermalHeadroom && secondsSinceMemoryPressure >= 120
    }
}
