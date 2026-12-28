import CoreGraphics

/// A conservative visual hint for a full-width portrait iPhone alphabetic keyboard.
/// No screenshot leaves the caller. A negative result also covers ambiguous layouts.
nonisolated enum ChatKeyboardDetector {
    static func isVisible(_ image: CGImage) -> Bool {
        let scale = Double(image.height) / Double(image.width)
        guard image.width >= 360, (1.7...2.35).contains(scale) else { return false }
        let height = image.width * 4 / 5
        let rect = CGRect(x: 0, y: image.height - height, width: image.width, height: height)
        guard let bottom = image.cropping(to: rect) else { return false }
        var pixels = [UInt8](repeating: 0, count: 400 * 320)
        return pixels.withUnsafeMutableBytes { bytes in
            guard let canvas = CGContext(data: bytes.baseAddress, width: 400, height: 320,
                    bitsPerComponent: 8, bytesPerRow: 400, space: CGColorSpaceCreateDeviceGray(),
                    bitmapInfo: 0) else { return false }
            canvas.interpolationQuality = .medium
            canvas.draw(bottom, in: CGRect(x: 0, y: 0, width: 400, height: 320))
            return matches(UnsafeRawBufferPointer(bytes))
        }
    }

    private static func matches(_ pixels: UnsafeRawBufferPointer) -> Bool {
        // Coordinates measured from the lower edge after normalising width to 400.
        func level(_ x: Int, _ y: Int) -> Int { Int(pixels[(320 - y) * 400 + x]) }
        // In both appearances, each gap is darker than the faces on either side.
        func gap(_ x: Int, _ y: Int) -> Bool {
            let middle = min(level(x - 1, y), level(x, y), level(x + 1, y))
            return min(level(x - 6, y), level(x + 6, y)) - middle >= 10
        }
        func hasInk(_ x: Int, _ y: Int, radius: Int = 9) -> Bool {
            let face = level(x - 12, y)
            for dy in stride(from: -8, through: 8, by: 3) {
                for dx in stride(from: -radius, through: radius, by: 2) {
                    if abs(level(x + dx, y + dy) - face) > 85 { return true }
                }
            }
            return false
        }
        func row(_ y: Int, pitch: Double, count: Int) -> Bool {
            let first = 200.0 - Double(count - 1) * pitch / 2
            var gaps = 0
            for i in 1..<count {
                let x = Int((first + (Double(i) - 0.5) * pitch).rounded())
                if gap(x, y) && (gap(x, y - 10) || gap(x, y + 10)) { gaps += 1 }
            }
            guard gaps >= count - 2 else { return false }
            var letters = 0
            for i in 0..<count {
                if hasInk(Int((first + Double(i) * pitch).rounded()), y) { letters += 1 }
            }
            return letters >= count - 2
        }
        // A wide unlabelled space bar flanked by symbol and return keys, then
        // three regularly spaced rows. The English middle rows are staggered.
        for space in stride(from: 76, through: 112, by: 2) {
            guard gap(102, space), hasInk(28, space, radius: 16) else { continue }
            // Search and Send can have a tinted or disabled background. The
            // gap matches the one on the left even if the glyph is low contrast.
            let plainReturn = gap(298, space) && hasInk(347, space, radius: 14)
            let tintedReturn = abs(level(298, space) - level(102, space)) <= 14
                && level(292, space) - level(298, space) >= 10
                && abs(level(292, space) - level(304, space)) >= 30
                && abs(level(304, space) - level(320, space)) <= 14
            guard plainReturn || tintedReturn else { continue }
            let center = level(200, space)
            guard stride(from: 122, through: 278, by: 4).allSatisfy({
                abs(level($0, space) - center) < 40
            }) else { continue }
            for step in stride(from: 46, through: 60, by: 2) {
                for columns in [10, 11] {
                    let pitch = 392.0 / Double(columns)
                    if row(space + 3 * step, pitch: pitch, count: columns),
                       row(space + 2 * step, pitch: pitch, count: columns == 10 ? 9 : 11),
                       row(space + step, pitch: pitch, count: columns == 10 ? 7 : 9) {
                        return true
                    }
                }
            }
        }
        return false
    }
}
