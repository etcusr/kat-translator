import Foundation
import Darwin
enum E06SourceError: Error { case inference }
private struct E06AppMemorySample: Codable, Sendable {
    let uptime: Double
    let pid: Int32
    let footprintBytes: UInt64
    let residentBytes: UInt64
    let lifetimeFootprintPeakBytes: UInt64
    let lifetimeResidentPeakBytes: UInt64
    let thermalState: Int

    static func capture() throws -> Self {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let capacity = Int(count)
        let code = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard code == KERN_SUCCESS else { throw E06SourceError.inference }
        return Self(uptime: ProcessInfo.processInfo.systemUptime,
            pid: ProcessInfo.processInfo.processIdentifier,
            footprintBytes: info.phys_footprint, residentBytes: info.resident_size,
            lifetimeFootprintPeakBytes: UInt64(max(0, info.ledger_phys_footprint_peak)),
            lifetimeResidentPeakBytes: info.resident_size_peak,
            thermalState: ProcessInfo.processInfo.thermalState.rawValue)
    }
}

/// One owned task samples the hosted app; the actor bounds and isolates its buffer.
private actor E06AppMemorySampler {
    private var values: [E06AppMemorySample] = []
    private var failure: String?
    func capture() throws -> E06AppMemorySample {
        guard values.count < 4096 else { throw E06SourceError.inference }
        let value = try E06AppMemorySample.capture()
        values.append(value)
        return value
    }
    func run() async {
        while !Task.isCancelled {
            do {
                _ = try capture()
                try await Task.sleep(nanoseconds: 100_000_000)
            } catch is CancellationError { return }
            catch { failure = String(describing: error); return }
        }
    }
    func between(_ start: Double, _ end: Double) -> [E06AppMemorySample] {
        values.filter { $0.uptime >= start && $0.uptime <= end }
    }
    func finish() throws -> [E06AppMemorySample] {
        guard failure == nil else { throw E06SourceError.inference }
        return values
    }
}
