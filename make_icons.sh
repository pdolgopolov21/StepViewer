#!/usr/bin/env bash
set -euo pipefail

SRC="${1:-icon_source.png}"
[[ -f "$SRC" ]] || { echo "File not found: $SRC"; exit 1; }

ICONSET="AppIcon.iconset"
APPICONSET="StepViewer/Assets.xcassets/AppIcon.appiconset"
CROPPED="/tmp/stepviewer_icon_1024.png"

swift - "$SRC" "$CROPPED" << 'SWIFT'
import AppKit
import CoreGraphics
import Foundation

let srcPath = CommandLine.arguments[1]
let dstPath = CommandLine.arguments[2]

guard let nsImage = NSImage(contentsOfFile: srcPath),
      let tiff = nsImage.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let cgImg = rep.cgImage else {
    fputs("Failed to load image\n", stderr)
    exit(1)
}

let w = cgImg.width
let h = cgImg.height
var minX = w, minY = h, maxX = 0, maxY = 0

// Находим границы тёмного сквиркла исходника
for y in 0..<h {
    for x in 0..<w {
        if let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) {
            if c.alphaComponent > 0.5 && c.redComponent < 0.65 && c.greenComponent < 0.65 && c.blueComponent < 0.65 {
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                if y > maxY { maxY = y }
            }
        }
    }
}

let cropRect: CGRect
if maxX > minX && maxY > minY {
    let side = max(maxX - minX + 1, maxY - minY + 1)
    let cx = (minX + maxX) / 2
    let cy = (minY + maxY) / 2
    cropRect = CGRect(
        x: max(0, cx - side / 2),
        y: max(0, cy - side / 2),
        width: min(w, side),
        height: min(h, side)
    )
} else {
    cropRect = CGRect(x: 0, y: 0, width: w, height: h)
}

guard let croppedCG = cgImg.cropping(to: cropRect) else { exit(1) }

let size = 1024
let outerPad: CGFloat = 24
let outerSide = CGFloat(size) - outerPad * 2
let outerRadius = outerSide * 0.2237

// Толщина светлой металлической/белой рамки как в системных иконках macOS
let borderThickness: CGFloat = 46
let innerPad = outerPad + borderThickness
let innerSide = CGFloat(size) - innerPad * 2
let innerRadius = max(20, outerRadius - borderThickness * 0.85)

let colorSpace = CGColorSpaceCreateDeviceRGB()
guard let ctx = CGContext(
    data: nil,
    width: size,
    height: size,
    bitsPerComponent: 8,
    bytesPerRow: 0,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else { exit(1) }

ctx.interpolationQuality = .high

// 1. Внешний сквиркл с мягким светло-серебристым градиентом (как в Activity Monitor)
let outerRect = CGRect(x: outerPad, y: outerPad, width: outerSide, height: outerSide)
let outerPath = CGPath(roundedRect: outerRect, cornerWidth: outerRadius, cornerHeight: outerRadius, transform: nil)

ctx.saveGState()
ctx.addPath(outerPath)
ctx.clip()

let gradientColors = [
    CGColor(colorSpace: colorSpace, components: [0.98, 0.98, 0.99, 1.0])!,
    CGColor(colorSpace: colorSpace, components: [0.85, 0.86, 0.89, 1.0])!
] as CFArray
if let grad = CGGradient(colorsSpace: colorSpace, colors: gradientColors, locations: [0.0, 1.0]) {
    ctx.drawLinearGradient(
        grad,
        start: CGPoint(x: 0, y: CGFloat(size) - outerPad),
        end: CGPoint(x: 0, y: outerPad),
        options: []
    )
}
ctx.restoreGState()

// Тонкий блик по внешнему краю рамки
ctx.saveGState()
ctx.addPath(outerPath)
ctx.setStrokeColor(CGColor(colorSpace: colorSpace, components: [1.0, 1.0, 1.0, 0.75])!)
ctx.setLineWidth(3.0)
ctx.strokePath()
ctx.restoreGState()

// 2. Внутренний тёмный экран с вашей иконкой
let innerRect = CGRect(x: innerPad, y: innerPad, width: innerSide, height: innerSide)
let innerPath = CGPath(roundedRect: innerRect, cornerWidth: innerRadius, cornerHeight: innerRadius, transform: nil)

ctx.saveGState()
ctx.addPath(innerPath)
ctx.clip()
ctx.draw(croppedCG, in: innerRect)
ctx.restoreGState()

// 3. Тонкая тёмная каёмка-разделитель между светлой рамкой и внутренним экраном
ctx.saveGState()
ctx.addPath(innerPath)
ctx.setStrokeColor(CGColor(colorSpace: colorSpace, components: [0.08, 0.09, 0.11, 0.85])!)
ctx.setLineWidth(4.0)
ctx.strokePath()
ctx.restoreGState()

guard let outCG = ctx.makeImage() else { exit(1) }
let outRep = NSBitmapImageRep(cgImage: outCG)
guard let pngData = outRep.representation(using: .png, properties: [:]) else { exit(1) }
try pngData.write(to: URL(fileURLWithPath: dstPath))
SWIFT

rm -rf "$ICONSET"
mkdir -p "$ICONSET"

sizes=(
  "16:icon_16x16.png"
  "32:icon_16x16@2x.png"
  "32:icon_32x32.png"
  "64:icon_32x32@2x.png"
  "128:icon_128x128.png"
  "256:icon_128x128@2x.png"
  "256:icon_256x256.png"
  "512:icon_256x256@2x.png"
  "512:icon_512x512.png"
  "1024:icon_512x512@2x.png"
)

for entry in "${sizes[@]}"; do
  px="${entry%%:*}"
  name="${entry##*:}"
  sips -z "$px" "$px" "$CROPPED" --out "$ICONSET/$name" >/dev/null
done

iconutil -c icns "$ICONSET" -o AppIcon.icns
echo "==> Created AppIcon.icns"

if [[ -d "$APPICONSET" ]]; then
  cp "$ICONSET"/*.png "$APPICONSET/"
  cat << 'JSON' > "$APPICONSET/Contents.json"
{
  "images" : [
    { "filename" : "icon_16x16.png", "idiom" : "mac", "scale" : "1x", "size" : "16x16" },
    { "filename" : "icon_16x16@2x.png", "idiom" : "mac", "scale" : "2x", "size" : "16x16" },
    { "filename" : "icon_32x32.png", "idiom" : "mac", "scale" : "1x", "size" : "32x32" },
    { "filename" : "icon_32x32@2x.png", "idiom" : "mac", "scale" : "2x", "size" : "32x32" },
    { "filename" : "icon_128x128.png", "idiom" : "mac", "scale" : "1x", "size" : "128x128" },
    { "filename" : "icon_128x128@2x.png", "idiom" : "mac", "scale" : "2x", "size" : "128x128" },
    { "filename" : "icon_256x256.png", "idiom" : "mac", "scale" : "1x", "size" : "256x256" },
    { "filename" : "icon_256x256@2x.png", "idiom" : "mac", "scale" : "2x", "size" : "256x256" },
    { "filename" : "icon_512x512.png", "idiom" : "mac", "scale" : "1x", "size" : "512x512" },
    { "filename" : "icon_512x512@2x.png", "idiom" : "mac", "scale" : "2x", "size" : "512x512" }
  ],
  "info" : { "author" : "xcode", "version" : 1 }
}
JSON
  echo "==> Updated $APPICONSET"
fi

rm -rf "$ICONSET" "$CROPPED"
