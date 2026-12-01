#!/usr/bin/env swift
import AppKit
import Foundation

let width: CGFloat = 660
let height: CGFloat = 480
let scale = 2
let pixelWidth = Int(width) * scale
let pixelHeight = Int(height) * scale

let scriptURL = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
let repoRoot = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
let iconURL = repoRoot.appendingPathComponent("resources/MacZestKit.icns")
let outputURL = repoRoot.appendingPathComponent("resources/dmg-background.png")

guard let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: pixelWidth,
    pixelsHigh: pixelHeight,
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
) else {
    fputs("Failed to allocate bitmap image rep.\n", stderr)
    exit(1)
}
rep.size = NSSize(width: width, height: height)

guard let baseContext = NSGraphicsContext(bitmapImageRep: rep) else {
    fputs("Failed to create graphics context.\n", stderr)
    exit(1)
}

let cg = baseContext.cgContext
cg.translateBy(x: 0, y: height)
cg.scaleBy(x: 1, y: -1)

let context = NSGraphicsContext(cgContext: cg, flipped: true)
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = context

func color(_ hex: UInt32, alpha: CGFloat = 1.0) -> NSColor {
    let r = CGFloat((hex >> 16) & 0xFF) / 255.0
    let g = CGFloat((hex >> 8) & 0xFF) / 255.0
    let b = CGFloat(hex & 0xFF) / 255.0
    return NSColor(srgbRed: r, green: g, blue: b, alpha: alpha)
}

// 1. Base warm off-white canvas + subtle top radial glow
let canvasRect = NSRect(x: 0, y: 0, width: width, height: height)
color(0xF7F8FA).setFill()
canvasRect.fill()

if let radial = NSGradient(colors: [color(0xEDF3FC, alpha: 0.9), color(0xF7F8FA, alpha: 0.0)]) {
    radial.draw(
        fromCenter: NSPoint(x: width * 0.5, y: 50),
        radius: 0,
        toCenter: NSPoint(x: width * 0.5, y: 80),
        radius: 360,
        options: []
    )
}

// 2. Bottom layered translucent waves (flowing across y ≈ 265..480)
let backWave = NSBezierPath()
backWave.move(to: NSPoint(x: -10, y: 345))
backWave.curve(
    to: NSPoint(x: 350, y: 372),
    controlPoint1: NSPoint(x: 120, y: 404),
    controlPoint2: NSPoint(x: 245, y: 398)
)
backWave.curve(
    to: NSPoint(x: width + 10, y: 250),
    controlPoint1: NSPoint(x: 490, y: 338),
    controlPoint2: NSPoint(x: 575, y: 278)
)
backWave.line(to: NSPoint(x: width + 10, y: height + 10))
backWave.line(to: NSPoint(x: -10, y: height + 10))
backWave.close()

if let backGrad = NSGradient(colorsAndLocations:
    (color(0x0069C8, alpha: 0.34), 0.0),
    (color(0x7C6CF6, alpha: 0.30), 0.52),
    (color(0xE07A9F, alpha: 0.28), 1.0)
) {
    backGrad.draw(in: backWave, angle: 0)
}

let frontWave = NSBezierPath()
frontWave.move(to: NSPoint(x: -10, y: 368))
frontWave.curve(
    to: NSPoint(x: 340, y: 342),
    controlPoint1: NSPoint(x: 120, y: 348),
    controlPoint2: NSPoint(x: 230, y: 326)
)
frontWave.curve(
    to: NSPoint(x: width + 10, y: 372),
    controlPoint1: NSPoint(x: 465, y: 358),
    controlPoint2: NSPoint(x: 565, y: 378)
)
frontWave.line(to: NSPoint(x: width + 10, y: height + 10))
frontWave.line(to: NSPoint(x: -10, y: height + 10))
frontWave.close()

if let frontGrad = NSGradient(colorsAndLocations:
    (color(0x34D99A, alpha: 0.25), 0.0),
    (color(0x3B82F6, alpha: 0.28), 0.45),
    (color(0xA78BFA, alpha: 0.26), 1.0)
) {
    frontGrad.draw(in: frontWave, angle: 0)
}

// 3. Top-center brand lockup (MacZestKit icon + wordmark + subtitle)
let iconSize: CGFloat = 60
let gap: CGFloat = 15
let titleText = "MacZestKit" as NSString
let baseTitleFont = NSFont.systemFont(ofSize: 38, weight: .bold)
let titleFont: NSFont = {
    if let descriptor = baseTitleFont.fontDescriptor.withDesign(.rounded),
       let rounded = NSFont(descriptor: descriptor, size: 38) {
        return rounded
    }
    return baseTitleFont
}()
let titleAttrs: [NSAttributedString.Key: Any] = [
    .font: titleFont,
    .foregroundColor: color(0x1D2433),
    .kern: -0.6
]
let titleSize = titleText.size(withAttributes: titleAttrs)
let totalLockupWidth = iconSize + gap + titleSize.width
let startX = (width - totalLockupWidth) * 0.5
let iconY: CGFloat = 46

if let iconImage = NSImage(contentsOf: iconURL) {
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = color(0x04255B, alpha: 0.16)
    shadow.shadowOffset = NSSize(width: 0, height: -4)
    shadow.shadowBlurRadius = 10
    shadow.set()
    iconImage.draw(
        in: NSRect(x: startX, y: iconY, width: iconSize, height: iconSize),
        from: .zero,
        operation: .sourceOver,
        fraction: 1.0,
        respectFlipped: true,
        hints: [.interpolation: NSImageInterpolation.high]
    )
    NSGraphicsContext.restoreGraphicsState()
}

let titleY = iconY + (iconSize - titleSize.height) * 0.5 - 1
titleText.draw(at: NSPoint(x: startX + iconSize + gap, y: titleY), withAttributes: titleAttrs)

let subtitleText = "Drag MacZestKit into Applications to install" as NSString
let subtitleAttrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 13, weight: .medium),
    .foregroundColor: color(0x5B687C)
]
let subtitleSize = subtitleText.size(withAttributes: subtitleAttrs)
subtitleText.draw(
    at: NSPoint(x: (width - subtitleSize.width) * 0.5, y: iconY + iconSize + 12),
    withAttributes: subtitleAttrs
)

// 4. Curved tapered drag-to-Applications arrow between x=185 and x=475 (y ≈ 175..234)
let arrow = NSBezierPath()
arrow.move(to: NSPoint(x: 248, y: 226))
arrow.curve(
    to: NSPoint(x: 392, y: 206),
    controlPoint1: NSPoint(x: 284, y: 168),
    controlPoint2: NSPoint(x: 356, y: 168)
)
arrow.line(to: NSPoint(x: 401, y: 193))
arrow.line(to: NSPoint(x: 414, y: 229))
arrow.line(to: NSPoint(x: 376, y: 226))
arrow.line(to: NSPoint(x: 384, y: 215))
arrow.curve(
    to: NSPoint(x: 248, y: 226),
    controlPoint1: NSPoint(x: 350, y: 184),
    controlPoint2: NSPoint(x: 288, y: 186)
)
arrow.close()

if let arrowGrad = NSGradient(colors: [color(0x3B82F6, alpha: 0.52), color(0x8B5CF6, alpha: 0.65)]) {
    arrowGrad.draw(in: arrow, angle: 0)
}

NSGraphicsContext.restoreGraphicsState()

guard let pngData = rep.representation(using: .png, properties: [:]) else {
    fputs("Failed to encode PNG.\n", stderr)
    exit(1)
}
try pngData.write(to: outputURL)
print("Generated \(outputURL.path) (\(pixelWidth)x\(pixelHeight) px @ 2x Retina)")
