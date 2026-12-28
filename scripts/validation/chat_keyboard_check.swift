import Foundation
import CoreGraphics
import ImageIO

// swiftc -O apps/ios/ChatKeyboardDetector.swift scripts/validation/chat_keyboard_check.swift -o .build/keyboard-lab/check
// .build/keyboard-lab/check .build/keyboard-lab/*.png
// Positive fixtures end with -on, -nocorrect or -caps. Other fixtures are negatives.
@main enum KeyboardCheck {
    static func main() {
        guard CommandLine.arguments.count > 1 else {
            print("Usage: check <screenshots...>")
            exit(2)
        }
        var failures = 0
        var durations = [Double]()
        for path in CommandLine.arguments.dropFirst() {
            let url = URL(fileURLWithPath: path)
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(src, 0,
                    [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else { fatalError(path) }
            let label = url.deletingPathExtension().lastPathComponent.split(separator: "-").last ?? ""
            let expected = ["on", "nocorrect", "caps"].contains(String(label))
            let result = ChatKeyboardDetector.isVisible(image)
            if result != expected { failures += 1 }
            print(url.lastPathComponent, result, result == expected ? "pass" : "FAIL")
            for _ in 0..<8 {
                let start = ProcessInfo.processInfo.systemUptime
                precondition(ChatKeyboardDetector.isVisible(image) == result)
                durations.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
            }
        }
        durations.sort()
        print("failed", failures, "median (ms)", durations[durations.count / 2],
              "p95 (ms)", durations[durations.count * 95 / 100])
        if failures > 0 { exit(1) }
    }
}
