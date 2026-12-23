"""Run the iOS capture permission gate with simulated AVFoundation responses."""
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]


@unittest.skipUnless(shutil.which("swiftc"), "Swift compiler required")
class CameraPermissionTests(unittest.TestCase):
    def test_only_first_use_prompts(self):
        source = (ROOT / "apps/ios/Camera/CameraCapture.swift").read_text()
        start = source.index("switch AVCaptureDevice.authorizationStatus")
        gate = source[start:source.index("try await withCheckedThrowingContinuation", start)]
        probe = """
enum CameraError: Error { case cameraDenied, cameraUnavailable }
enum Media { case video }
enum Access { case authorized, notDetermined, denied, restricted }
@MainActor enum AVCaptureDevice {
    static var status = Access.notDetermined
    static var requests = 0
    static var accept = false
    static func authorizationStatus(for: Media) -> Access { status }
    static func requestAccess(for: Media) async -> Bool {
        requests += 1
        status = accept ? .authorized : .denied
        return accept
    }
}
@main @MainActor struct Probe {
    static func start() async throws {
        """ + gate + """
    }
    static func check(_ expected: CameraError?, requests: Int) async {
        do { try await start(); precondition(expected == nil) }
        catch { precondition(error as? CameraError == expected) }
        precondition(AVCaptureDevice.requests == requests)
    }
    static func main() async {
        await check(.cameraDenied, requests: 1)
        await check(.cameraDenied, requests: 1)
        AVCaptureDevice.status = .authorized
        await check(nil, requests: 1)
        AVCaptureDevice.status = .restricted
        await check(.cameraUnavailable, requests: 1)
        AVCaptureDevice.status = .notDetermined
        AVCaptureDevice.accept = true
        await check(nil, requests: 2)
        await check(nil, requests: 2)
    }
}
"""
        with tempfile.TemporaryDirectory(prefix="kat-camera-access-") as tmp:
            work = Path(tmp)
            (work / "probe.swift").write_text(probe)
            subprocess.run(["swiftc", "-module-cache-path", str(work / "cache"),
                            "-parse-as-library", "probe.swift", "-o", "probe"],
                           cwd=work, check=True, timeout=60)
            subprocess.run([str(work / "probe")], check=True, timeout=10)


if __name__ == "__main__":
    unittest.main()
