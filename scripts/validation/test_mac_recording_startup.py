"""Probe the production startup wrapper with a slow fake, no audio device."""
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]


class MacRecordingStartupTests(unittest.TestCase):
    def test_prepare_and_start_do_not_block_main_actor(self):
        source = (ROOT / "shared/apple/Audio/AudioRecorder.swift").read_text()
        start = source.index("private struct RecordingEngineStartup")
        end = source.index("\n#if os(iOS)", start)
        wrapper = source[start:end]
        fixture = r'''
import Foundation

@MainActor enum RecordingStopTrace {
    nonisolated static let enabled = false
    static func mark(_ event: String, at time: Double? = nil) {}
}
final class AVAudioEngine: @unchecked Sendable {
    private let lock = NSLock()
    private var phases: [(String,Bool)] = []
    private func mark(_ phase: String) {
        lock.lock(); phases.append((phase,Thread.isMainThread)); lock.unlock()
    }
    func snapshot() -> [(String,Bool)] {
        lock.lock(); defer { lock.unlock() }; return phases
    }
    func prepare() { mark("prepare"); Thread.sleep(forTimeInterval: 0.30); mark("prepared") }
    func start() throws { mark("start"); Thread.sleep(forTimeInterval: 0.30); mark("started") }
}
''' + wrapper + r'''
@main struct Probe {
    @MainActor static func main() async throws {
        let engine = AVAudioEngine()
        var ticks = 0
        let tick = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 20_000_000)
                if !Task.isCancelled { ticks += 1 }
            }
        }
        try await RecordingEngineStartup(engine: engine).start()
        tick.cancel()
        let phases = engine.snapshot()
        guard phases.map({ $0.0 }) == ["prepare","prepared","start","started"],
              phases.allSatisfy({ !$0.1 }), ticks >= 3 else {
            fatalError("startup was not an exclusive responsive off-main operation: \(phases), ticks=\(ticks)")
        }
        print("MAC_RECORDING_STARTUP_PASS ticks=\(ticks)")
    }
}
'''
        with tempfile.TemporaryDirectory(prefix="kat-mac-startup-") as directory:
            swift, binary = Path(directory) / "probe.swift", Path(directory) / "probe"
            swift.write_text(fixture)
            build = subprocess.run(["swiftc", "-parse-as-library", str(swift), "-o", str(binary)], capture_output=True, text=True)
            self.assertEqual(build.returncode, 0, build.stderr)
            run = subprocess.run([str(binary)], capture_output=True, text=True, timeout=10)
            self.assertEqual(run.returncode, 0, run.stdout + run.stderr)
            self.assertIn("MAC_RECORDING_STARTUP_PASS", run.stdout)
            print(run.stdout.strip())


if __name__ == "__main__":
    unittest.main()
