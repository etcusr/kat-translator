import Foundation
import Darwin
import os
import OfflineCore
import Metal
import MetalPerformanceShaders

/// First-run device check, 3–5 s and no downloads. Index decoding streams every weight once per
/// token, so sustained memory read bandwidth (CPU, and the GPU through Metal) predicts tokens/s.
/// The mobile thermal margin mirrors Android; the Mac result is used without it.
struct DeviceProbeResult: Codable, Equatable, Sendable {
    var cpuGbps: Double
    var gpuGbps: Double
    var estimate9B: Double
    var strong: Bool
    var projectionGFLOPS: Double? = nil
    var hardwareClass: String? = nil
}

enum DeviceProbe {
    static let index9BGigabytes = 5.78
    #if os(iOS)
    static let thermalMargin = 0.7
    #else
    static let thermalMargin = 1.0
    #endif
    /// Calibrated with llama.cpp Metal Index 9B decoding on Mac M3 Pro (23 tokens/s).
    static let gpuEfficiency = 1.0
    static let cpuEfficiency = 0.8
    /// iPhone decodes 9B with MTP, which the bandwidth estimate leaves out; the user chose a lower
    /// bar so iPhone 17 Pro (7.0 tokens/s with the margin) counts as strong.
    #if os(iOS)
    static let strongTokensPerSecond = 6.0
    #else
    static let strongTokensPerSecond = 8.0
    #endif
    static let strongMemoryBytes: UInt64 = 11_500_000_000
    private static let key = "deviceProbeResult"

    private static let hardwareClass: String = {
        let p = ProcessInfo.processInfo
        return "2/\(p.physicalMemory)/\(p.processorCount)/\(MTLCreateSystemDefaultDevice()?.name ?? "cpu")/\(p.operatingSystemVersion.majorVersion)"
    }()

    static var saved: DeviceProbeResult? {
        // The class is re-derived so a threshold change applies to results saved by older builds.
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(DeviceProbeResult.self, from: $0) }
            .flatMap { cached -> DeviceProbeResult? in
                guard cached.hardwareClass == nil || cached.hardwareClass == hardwareClass else { return nil }
                var result = cached
                result.strong = isStrong(result.estimate9B)
                return result
            }
    }

    /// Only a complete, saved profile of the current mobile hardware qualifies.
    static var accuracySwitchEligible: Bool {
        guard let profile = saved, profile.hardwareClass == hardwareClass, profile.strong,
              profile.cpuGbps > 0, profile.gpuGbps > 0,
              let speech = profile.projectionGFLOPS, speech > 0 else { return false }
        return true
    }

    static func isStrong(_ estimate9B: Double) -> Bool {
        estimate9B >= strongTokensPerSecond && ProcessInfo.processInfo.physicalMemory >= strongMemoryBytes
    }

    /// A failed pass (GPU work is refused while the app is in the background) must not be saved: a CPU-only
    /// estimate would mark a strong iPhone weak until the check is re-run (audit 22.10, iOS M10).
    static func shouldSave(cpuGbps: Double, gpuGbps: Double, hasGPU: Bool) -> Bool { cpuGbps > 0 && (gpuGbps > 0 || !hasGPU) }

    enum Stage: Int, CaseIterable, Sendable { case memory, translation, speech }

    static func run(progress: @MainActor @Sendable (Stage) -> Void = { _ in }) async -> DeviceProbeResult {
        await progress(.memory)
        let cpu = await Task.detached(priority: .userInitiated) {
            kat_apple_read_bandwidth_gbps(4, 32 << 20, 1.0)
        }.value
        await progress(.translation)
        let gpu = await Task.detached(priority: .userInitiated) { metalReadBandwidth(seconds: 1.35) }.value
        await progress(.speech)
        let rate = await Task.detached(priority: .userInitiated) { projectionSpeed() }.value
        let best = max(gpu > 0 ? gpuEfficiency * gpu : 0, cpu > 0 ? cpuEfficiency * cpu : 0)
        let estimate = thermalMargin * best / index9BGigabytes
        let result = DeviceProbeResult(cpuGbps: cpu, gpuGbps: gpu, estimate9B: estimate,
            strong: isStrong(estimate), projectionGFLOPS: rate, hardwareClass: hardwareClass)
        let hasGPU = MTLCreateSystemDefaultDevice() != nil
        if !Task.isCancelled, ProcessInfo.processInfo.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue,
           shouldSave(cpuGbps: cpu, gpuGbps: gpu, hasGPU: hasGPU), rate != nil || !hasGPU,
           let data = try? JSONEncoder().encode(result) { UserDefaults.standard.set(data, forKey: key) }
        return result
    }

    /// Median of five warmed FP16 batches on the GPU used for speech.
    /// Small, deterministic buffers, never microphone input or a model download.
    static func projectionSpeed() -> Double? {
        guard let device = MTLCreateSystemDefaultDevice(), MPSSupportsMTLDevice(device),
              let queue = device.makeCommandQueue() else { return nil }
        let width = 1280, frames = 512, repeats = 6
        func matrix(_ rows: Int) -> MPSMatrix? {
            let layout = MPSMatrixDescriptor(rows: rows, columns: width, rowBytes: width * 2, dataType: .float16)
            guard let buffer = device.makeBuffer(length: rows * width * 2, options: .storageModeShared) else { return nil }
            let values = buffer.contents().bindMemory(to: UInt16.self, capacity: rows * width)
            values.initialize(repeating: 0x2400, count: rows * width) // FP16 1/64
            return MPSMatrix(buffer: buffer, descriptor: layout)
        }
        guard let input = matrix(frames), let weights = matrix(width), let output = matrix(frames) else { return nil }
        let multiply = MPSMatrixMultiplication(device: device, transposeLeft: false, transposeRight: false,
            resultRows: frames, resultColumns: width, interiorColumns: width, alpha: 1, beta: 0)
        var samples = [Double]()
        for batch in 0...5 {
            guard let buffer = queue.makeCommandBuffer() else { return nil }
            for _ in 0..<repeats {
                multiply.encode(commandBuffer: buffer, leftMatrix: input, rightMatrix: weights, resultMatrix: output)
            }
            buffer.commit()
            buffer.waitUntilCompleted()
            let elapsed = buffer.gpuEndTime - buffer.gpuStartTime
            guard buffer.status == .completed, elapsed.isFinite, elapsed > 0 else { return nil }
            if batch > 0 { samples.append(elapsed) }
        }
        let seconds = samples.sorted()[2]
        return Double(2 * frames * width * width * repeats) / seconds / 1e9
    }

    /// Reads a 128 MB private buffer repeatedly with a simple compute kernel; GPU time is taken
    /// from command buffer timestamps, so CPU scheduling does not count.
    static func metalReadBandwidth(seconds: Double) -> Double {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return -1 }
        let source = """
        #include <metal_stdlib>
        using namespace metal;
        kernel void readsum(device const float4 *src [[buffer(0)]], device float *out [[buffer(1)]],
                            constant uint &count [[buffer(2)]], uint gid [[thread_position_in_grid]],
                            uint grid [[threads_per_grid]]) {
            float4 acc = 0;
            for (uint i = gid; i < count; i += grid) acc += src[i];
            out[gid] = acc.x + acc.y + acc.z + acc.w;
        }
        """
        guard let library = try? device.makeLibrary(source: source, options: nil),
              let function = library.makeFunction(name: "readsum"),
              let pipeline = try? device.makeComputePipelineState(function: function) else { return -1 }
        let bytes = 128 << 20, threads = 65_536
        guard let input = device.makeBuffer(length: bytes, options: .storageModePrivate),
              let output = device.makeBuffer(length: threads * 4, options: .storageModePrivate) else { return -1 }
        var count = UInt32(bytes / 16)
        func pass(_ repeats: Int) -> Double {
            guard let buffer = queue.makeCommandBuffer(), let encoder = buffer.makeComputeCommandEncoder() else { return -1 }
            encoder.setComputePipelineState(pipeline)
            encoder.setBuffer(input, offset: 0, index: 0); encoder.setBuffer(output, offset: 0, index: 1)
            encoder.setBytes(&count, length: 4, index: 2)
            for _ in 0..<repeats {
                encoder.dispatchThreads(MTLSize(width: threads, height: 1, depth: 1),
                    threadsPerThreadgroup: MTLSize(width: min(256, pipeline.maxTotalThreadsPerThreadgroup), height: 1, depth: 1))
            }
            encoder.endEncoding(); buffer.commit(); buffer.waitUntilCompleted()
            return buffer.gpuEndTime - buffer.gpuStartTime
        }
        _ = pass(1) // warm-up: page residency and pipeline
        var total = 0.0, read = 0.0
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            let elapsed = pass(8)
            guard elapsed > 0 else { return -1 }
            total += elapsed; read += Double(bytes * 8)
        }
        return total > 0 ? read / total / 1e9 : -1
    }
}

/// App-specific admission and cache for the conservative adaptive complete-audio route.
@MainActor enum AppleAdaptiveASR {
    private static let hardwareClass: String = {
        var machine = utsname(); uname(&machine)
        let size = MemoryLayout.size(ofValue: machine.machine)
        let hardware = withUnsafePointer(to: &machine.machine) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: size) { String(cString: $0) }
        }
        let info = ProcessInfo.processInfo
        #if os(iOS)
        let platform = "ios"
        #else
        let platform = "mac"
        #endif
        #if targetEnvironment(simulator)
        let execution = "sim"
        #else
        let execution = "native"
        #endif
        let gpu = MTLCreateSystemDefaultDevice()?.name ?? "cpu"
        return "\(platform)/\(execution)/\(hardware)/\(gpu)/\(info.physicalMemory)/\(info.processorCount)/\(info.operatingSystemVersionString)"
    }()
    private static let appVersion = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
        + "/" + (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "")
    static func key(language: SpeechLanguage) -> AdaptiveASRKey {
        AdaptiveASRKey(language: language, platformClass: hardwareClass, appVersion: appVersion,
                       settingsIdentity: "fixed-short/whisper-repair=\(WhisperDateTimeRepair.isEnabled())")
    }
    static func memoryHeadroom() -> UInt64 {
        #if os(iOS)
        return UInt64(os_proc_available_memory())
        #else
        var pages = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let capacity = Int(count)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &pages) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        var pageSize: vm_size_t = 0
        guard result == KERN_SUCCESS, host_page_size(host, &pageSize) == KERN_SUCCESS else { return 0 }
        // Count only actually free pages, not an optimistic reclaimable cache.
        return UInt64(pages.free_count) * UInt64(pageSize)
        #endif
    }
    static func admitted() -> Bool {
        #if targetEnvironment(simulator) || !arch(arm64)
        return false
        #else
        let info = ProcessInfo.processInfo
        #if os(iOS)
        let minimum: UInt64 = 8_000_000_000, headroom: UInt64 = 3_500_000_000
        #else
        let minimum: UInt64 = 16_000_000_000, headroom: UInt64 = 4_000_000_000
        #endif
        return info.physicalMemory >= minimum && memoryHeadroom() >= headroom && info.thermalState == .nominal
            && !info.isLowPowerModeEnabled && !UserDefaults.standard.bool(forKey: "memorySaving")
            && AppPlatform.isActive
        #endif
    }
    private static func storageKey(_ key: AdaptiveASRKey) -> String { "adaptiveASR.complete." + key.language.rawValue }
    static func saved(_ key: AdaptiveASRKey, defaults: UserDefaults = .standard) -> AdaptiveASRProfile? {
        guard let data = defaults.data(forKey: storageKey(key)),
              let value = try? JSONDecoder().decode(AdaptiveASRProfile.self, from: data),
              value.complete, value.key == key else { return nil }
        return value
    }
    static func save(_ value: AdaptiveASRProfile, expected: AdaptiveASRKey, defaults: UserDefaults = .standard) {
        guard value.complete, value.key == expected, let data = try? JSONEncoder().encode(value) else { return }
        defaults.set(data, forKey: storageKey(expected))
    }
    static func qualifiedPrior(_ language: SpeechLanguage) -> [AdaptiveASREngine: Double]? {
        #if os(macOS) && arch(arm64)
        return !WhisperDateTimeRepair.isEnabled() ? AdaptiveASRPolicy.macPrior(language) : nil
        #else
        // Exact Apple Q8/Tiny physical comparison has not passed the product gate.
        return nil
        #endif
    }
}
