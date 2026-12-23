#!/bin/bash
# Run only on a fresh simulator, never on a paired device or an existing simulator.
set -euo pipefail
cd "$(dirname "$0")/../.."
test -s Dependencies/build/voxnexus/iphonesimulator/KatVoxRuntime
test -s Dependencies/build/compact-translation/VoxNexus-MT-0.6B-Q4_0.gguf
mkdir -p .build
D=$(mktemp -d "$PWD/.build/camera-access.XXXXXXXX")
export CLANG_MODULE_CACHE_PATH="$D/modules" SWIFTPM_MODULECACHE_OVERRIDE="$D/swift" XDG_CACHE_HOME="$D/cache"
KAT_IOS_PROJECT_DIR="$D" python3 scripts/generate-project.py
cat > "$D/morning.swift" <<'SWIFT'
import AppKit
let image = NSImage(size: NSSize(width: 1080, height: 360))
image.lockFocus()
NSColor.white.setFill()
NSRect(x: 0, y: 0, width: 1080, height: 360).fill()
("Good morning" as NSString).draw(at: NSPoint(x: 110, y: 110),
    withAttributes: [.font: NSFont.systemFont(ofSize: 112), .foregroundColor: NSColor.black])
image.unlockFocus()
let png = NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!
try png.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
SWIFT
xcrun swift -module-cache-path "$D/fixture-cache" "$D/morning.swift" "$D/morning.png"
sim=$(xcrun simctl create "Kat camera ${D##*/}" com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro \
    "${KAT_CAMERA_RUNTIME:-com.apple.CoreSimulator.SimRuntime.iOS-27-2}")
trap 'xcrun simctl shutdown "$sim" || true' EXIT
xcrun simctl boot "$sim"
xcrun simctl bootstatus "$sim" -b
xcrun simctl addmedia "$sim" "$D/morning.png"
xcodebuild -project "$D/OfflineTranslator.xcodeproj" -scheme OfflineTranslator \
    -destination "id=$sim" -configuration Debug -derivedDataPath "$D/dd" \
    -clonedSourcePackagesDirPath "$D/spm" -packageCachePath "$D/packages" \
    -jobs 4 -parallel-testing-enabled NO \
    -only-testing:TranslatorUITests/TranslatorUITests/testPickScreenshotWithoutCameraOrShortcut \
    -only-testing:TranslatorUITests/TranslatorUITests/testCameraGalleryWithVox \
    -only-testing:TranslatorUITests/TranslatorUITests/testKatScreenWithVox \
    ARCHS=arm64 ENABLE_ON_DEMAND_RESOURCES=NO \
    'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) KAT_CAMERA_FIXTURE' test
