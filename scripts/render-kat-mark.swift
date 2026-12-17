#!/usr/bin/env swift
// Run from the repository root on macOS. One set of Bézier paths for all three clients.
import AppKit
import Foundation

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let ios = "apps/ios/Resources/Assets.xcassets/"
let android = "apps/android/app/src/main/res/drawable/"
let board = "1024"
let lime = "C6F432"
// Preserve the original speech-bubble silhouette and facial expression. Round caps
// and joins keep the eyes, mouth and ear tips legible at small launcher sizes.
let drawing: [(String, CGFloat)] = [
    ("M 161 481 Q 161 366 251 305 L 289 165 C 295 142 317 138 333 158 L 427 266 L 597 266 L 691 158 C 707 138 729 142 735 165 L 773 305 Q 863 366 863 481 L 863 543 C 863 674 760 766 623 766 L 456 766 L 260 885 Q 241 895 246 873 L 287 740 Q 161 673 161 543 Z", 42),
    ("M 407 469 L 407 521 M 617 469 L 617 521", 78),
    ("M 463 604 Q 486 639 512 606 Q 538 639 561 604", 22)
]

func build(_ commands: String) -> CGPath {
    let path = CGMutablePath()
    var fields = commands.split(separator: " ").makeIterator()
    func point() -> CGPoint {
        CGPoint(x: Double(fields.next()!)!, y: Double(fields.next()!)!)
    }
    while let command = fields.next() {
        switch command {
        case "M": path.move(to: point())
        case "L": path.addLine(to: point())
        case "Q":
            let control = point()
            path.addQuadCurve(to: point(), control: control)
        case "C":
            let a = point(), b = point()
            path.addCurve(to: point(), control1: a, control2: b)
        case "Z": path.closeSubpath()
        default: preconditionFailure("Unknown path instruction")
        }
    }
    return path
}

let space = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ hex: String, mono: Bool) -> CGColor {
    let value = Int(hex, radix: 16)!
    let components = [16,8,0].map { CGFloat((value >> $0) & 255) / 255 }
    let gray = 0.21 * components[0] + 0.72 * components[1] + 0.07 * components[2]
    return CGColor(colorSpace: space, components: (mono ? [gray,gray,gray] : components) + [1])!
}
enum Style { case standard, dark, tinted, mac, mark }
func render(_ style: Style, size: Int) -> Data {
    let transparent = style == .mark || style == .mac
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size*4, space: space,
        bitmapInfo: (transparent ? CGImageAlphaInfo.premultipliedLast : CGImageAlphaInfo.noneSkipLast).rawValue)!
    let scale = CGFloat(size)/1024
    ctx.translateBy(x: 0, y: CGFloat(size))
    ctx.scaleBy(x: scale, y: -scale)
    if style == .mac {
        ctx.translateBy(x: 100, y: 100)
        ctx.scaleBy(x: 824/1024, y: 824/1024)
        ctx.addPath(CGPath(roundedRect: CGRect(x: 0,y: 0,width: 1024,height: 1024), cornerWidth: 223, cornerHeight: 223, transform: nil))
        ctx.clip()
    }
    if style != .mark {
        let stops = style == .standard || style == .mac ? ["292734", "14131B", "09090D"] : ["111113", "060607", "000000"]
        let background = CGGradient(colorsSpace: space, colors: stops.map { color($0,mono:style == .tinted) } as CFArray, locations: [0,0.65,1])!
        ctx.drawLinearGradient(background, start: CGPoint(x:310,y:0), end: CGPoint(x:700,y:1024),
                               options: [.drawsBeforeStartLocation,.drawsAfterEndLocation])
    }
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.setStrokeColor(color(lime, mono: style == .tinted))
    for (commands, width) in drawing {
        ctx.setLineWidth(width)
        ctx.addPath(build(commands))
        ctx.strokePath()
    }
    return NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using:.png,properties:[:])!
}

let output: URL
if let index = CommandLine.arguments.firstIndex(of: "--output") {
    output = URL(fileURLWithPath: CommandLine.arguments[index + 1])
} else { output = root }
func write(_ file: String, _ data: Data) throws {
    let dst = output.appendingPathComponent(file)
    try FileManager.default.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: dst, options: .atomic)
}
for (style, suffix) in [(Style.standard,""),(.dark,"-dark"),(.tinted,"-tinted")] {
    try write(ios + "AppIcon.appiconset/AppIcon\(suffix).png", render(style, size: 1024))
}
let mark = ios + "KatLaunch.imageset/"
var variants = [[String:String]]()
for scale in 1...3 {
    let filename = "KatLaunch@\(scale)x.png"
    try write(mark + filename, render(.mark, size: 144 * scale))
    variants.append(["filename":filename, "idiom":"universal", "scale":"\(scale)x"])
}
let contents: [String:Any] = ["images":variants,"info":["author":"xcode","version":1]]
try write(mark + "Contents.json", JSONSerialization.data(withJSONObject:contents, options:[.prettyPrinted,.sortedKeys]))
let black = """
{
  "colors": [
    { "idiom": "universal", "color": { "color-space": "srgb", "components": { "red": "0", "green": "0", "blue": "0", "alpha": "1" } } }
  ],
  "info": { "author": "xcode", "version": 1 }
}

"""
try write(ios + "KatLaunchBackground.colorset/Contents.json", Data(black.utf8))

let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".iconset")
try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tmp) }
for size in [16,32,128,256,512] {
    for scale in [1,2] {
        let filename = "icon_\(size)x\(size)" + (scale == 1 ? "" : "@2x") + ".png"
        try render(.mac, size:size * scale).write(to:tmp.appendingPathComponent(filename))
    }
}
let appIcon = output.appendingPathComponent("apps/macos/KatIcon.icns")
try FileManager.default.createDirectory(at:appIcon.deletingLastPathComponent(),withIntermediateDirectories:true)
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath:"/usr/bin/iconutil")
iconutil.arguments = ["-c","icns",tmp.path,"-o",appIcon.path]
try iconutil.run()
iconutil.waitUntilExit()
precondition(iconutil.terminationStatus == 0)

func drawable(scale: String, width: Int) -> Data {
    let shapes = drawing.map { path, stroke in
        "        <path android:strokeColor=\"#\(lime)\" android:strokeWidth=\"\(stroke)\" android:strokeLineCap=\"round\" android:strokeLineJoin=\"round\" android:pathData=\"\(path)\"/>"
    }.joined(separator:"\n")
    return Data("""
    <?xml version="1.0" encoding="utf-8"?>
    <!-- Generated by scripts/render-kat-mark.swift -->
    <vector xmlns:android="http://schemas.android.com/apk/res/android"
        android:width="\(width)dp" android:height="\(width)dp"
        android:viewportWidth="\(board)" android:viewportHeight="\(board)">
        <group android:pivotX="512" android:pivotY="512" android:scaleX="\(scale)" android:scaleY="\(scale)">
    \(shapes)
        </group>
    </vector>

    """.utf8)
}
try write(android + "kat_launcher_foreground.xml", drawable(scale:"0.68", width:108))
try write(android + "kat_launch.xml", drawable(scale:"1.0", width:144))
