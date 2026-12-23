import UIKit
import ImageIO
import OfflineCore

@MainActor enum CameraOverlay {
    /// Photos with an overlay are saved and shared as JPEG: PNG of a 3072 px photo was 10+ MB and slow to encode.
    /// 0.9 keeps overlay text sharp; Mac screen captures stay PNG (audit 22.10, owner decision O18).
    nonisolated static let photoQuality: CGFloat = 0.9
    /// Keep a small sRGB map of the unmodified screenshot. Sample just above
    /// and below each text box so its own glyphs cannot tint the replacement.
    private struct Background {
        let scale: CGFloat
        let width: Int, height: Int
        let pixels: [UInt8]

        init?(_ image: CGImage) {
            let ratio = min(1.0, 512.0 / CGFloat(max(image.width, image.height)))
            let w = max(1, Int(CGFloat(image.width) * ratio)), h = max(1, Int(CGFloat(image.height) * ratio))
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                        bytesPerRow: 4 * w, space: space,
                        bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue),
                  let data = context.data else { return nil }
            context.interpolationQuality = .low
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            pixels = Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: 4*w*h))
            width = w
            height = h
            scale = ratio
        }

        func colors(around rect: CGRect) -> (fill: UIColor, ink: UIColor)? {
            var samples = [[Int]]()
            for y in [Int(rect.minY * scale) - 1, Int(rect.maxY * scale) + 1] where y >= 0 && y < height {
                for step in 1...9 {
                    let x = Int((rect.minX + rect.width * CGFloat(step) / 10) * scale)
                    guard x >= 0, x < width else { continue }
                    let offset = 4 * (y * width + x)
                    if pixels[offset+3] == 255 { samples.append((0..<3).map { Int(pixels[offset+$0]) }) }
                }
            }
            guard samples.count >= 8 else { return nil }
            let median = (0..<3).map { channel in samples.map { $0[channel] }.sorted()[samples.count / 2] }
            let matching = samples.filter { pixel in (0..<3).allSatisfy { abs(pixel[$0] - median[$0]) <= 10 } }
            guard matching.count * 5 >= samples.count * 4 else { return nil }
            let rgb = median.map { CGFloat($0) / 255 }
            let linear = rgb.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            let luminance = 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
            return (UIColor(red: rgb[0], green: rgb[1], blue: rgb[2], alpha: 1), luminance > 0.18 ? .black : .white)
        }
    }

    /// This exact raster is used over the preview and composited into saved images.
    /// Renderers, fonts and string drawing are thread-safe; callers render off the main actor (audit 22.10, iOS C2).
    nonisolated static func render(size: CGSize, blocks: [TranslatedImageBlock], screenshot: CGImage? = nil) -> UIImage {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let unit = max(1, size.width / 720)
            let background = screenshot.flatMap(Background.init)
            for block in blocks {
                let b = block.box
                let rect = CGRect(x: b.x*size.width, y: b.y*size.height, width: b.width*size.width, height: b.height*size.height).insetBy(dx: -2*unit, dy: -2*unit).intersection(CGRect(origin: .zero, size: size))
                guard rect.width > 4*unit, rect.height > 4*unit else { continue }
                let colors = background?.colors(around: rect)
                let paragraph = NSMutableParagraphStyle(); paragraph.lineBreakMode = .byWordWrapping
                func attributes(_ value: CGFloat) -> [NSAttributedString.Key: Any] { [.font: UIFont.systemFont(ofSize: value, weight: .medium), .foregroundColor: colors?.ink ?? UIColor.white, .paragraphStyle: paragraph] }
                let fontSize = fittingSize(start: min(32*unit, max(8*unit, rect.height * (screenshot == nil ? 0.65 : 0.82))), step: 0.5*unit, floor: 3*unit) { value in
                    (block.translation as NSString).boundingRect(with: CGSize(width: rect.width-4*unit, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin,.usesFontLeading], attributes: attributes(value), context: nil).height <= rect.height-4*unit
                }
                // Translucent masks let the original glyphs show through a
                // screenshot. Keep the existing transparency for live video.
                let backdrop = colors?.fill ?? (screenshot != nil ? UIColor(white: 0.075, alpha: 1) : UIColor.black.withAlphaComponent(0.85))
                renderer.cgContext.setFillColor(backdrop.cgColor)
                renderer.cgContext.fill(rect)
                var content = rect.insetBy(dx: 2*unit, dy: 2*unit)
                let string = block.translation as NSString
                let options: NSStringDrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
                let style = attributes(fontSize)
                if screenshot != nil {
                    let bounds = string.boundingRect(with: CGSize(width: content.width, height: .greatestFiniteMagnitude),
                                                     options: options, attributes: style, context: nil)
                    let offset = max(0, floor((content.height - bounds.height) / 2))
                    content.origin.y += offset
                    content.size.height -= offset
                }
                string.draw(with: content, options: options, attributes: style, context: nil)
            }
        }
    }
    /// The size the former linear search chose: the first of start, start-step, … (same repeated subtraction)
    /// that fits, or the first at or below floor. Text height only shrinks with the font, so a binary search
    /// finds it with ~6 measurements instead of up to ~58 per block (audit 22.10, iOS C2).
    nonisolated static func fittingSize(start: CGFloat, step: CGFloat, floor: CGFloat, fits: (CGFloat) -> Bool) -> CGFloat {
        var sizes = [start]
        while let last = sizes.last, last > floor { sizes.append(last - step) }
        var low = 0, high = sizes.count - 1 // sizes[high] is at or below floor: chosen without measuring
        while low < high {
            let middle = (low + high) / 2
            if fits(sizes[middle]) { high = middle } else { low = middle + 1 }
        }
        return sizes[low]
    }
    nonisolated static func composite(_ image: CGImage, overlay: UIImage) -> UIImage {
        let size = CGSize(width: image.width, height: image.height)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            UIImage(cgImage: image).draw(in: CGRect(origin: .zero, size: size)); overlay.draw(in: CGRect(origin: .zero, size: size))
        }
    }
    nonisolated static func decode(_ data: Data, maximumSize: Int = 3072) throws -> CGImage {
        guard data.count <= 50*1024*1024, let source = CGImageSourceCreateWithData(data as CFData,nil) else { throw CameraError.image }
        return try downsample(source, maximumSize: maximumSize)
    }
    /// A picked photo is read from its file, so panoramas and ProRAW files above the 50 MB in-memory limit
    /// are only downsampled, never loaded whole (audit 22.10, iOS C5).
    nonisolated static func decode(file: URL, maximumSize: Int = 3072) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { throw CameraError.image }
        return try downsample(source, maximumSize: maximumSize)
    }
    nonisolated private static func downsample(_ source: CGImageSource, maximumSize: Int) throws -> CGImage {
        guard let image = CGImageSourceCreateThumbnailAtIndex(source,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:maximumSize,kCGImageSourceShouldCacheImmediately:true] as CFDictionary) else { throw CameraError.image }
        return image
    }
    nonisolated static func signature(_ image: CGImage) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: 256)
        pixels.withUnsafeMutableBytes { memory in
            if let context = CGContext(data: memory.baseAddress, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 16, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) { context.draw(image,in:CGRect(x:0,y:0,width:16,height:16)) }
        }
        return pixels
    }
    nonisolated static func distance(_ a: [UInt8], _ b: [UInt8]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 1 }
        return zip(a,b).reduce(0) { $0 + abs(Double($1.0)-Double($1.1)) } / Double(a.count) / 255
    }
}
