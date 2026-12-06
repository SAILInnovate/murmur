import Foundation
import CoreGraphics
import AppKit

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate_icon.swift <output_iconset_dir>\n", stderr)
    exit(1)
}

let iconsetDir = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: iconsetDir, withIntermediateDirectories: true)

func renderIcon(pixelSize: Int) -> NSImage {
    let size = CGFloat(pixelSize)
    let image = NSImage(size: NSSize(width: size, height: size))
    image.lockFocus()
    guard let ctx = NSGraphicsContext.current?.cgContext else {
        image.unlockFocus()
        return image
    }

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    let pad = size * 0.09
    let rect = CGRect(x: pad, y: pad, width: size - pad * 2, height: size - pad * 2)
    let radius = rect.width * 0.225
    let squircle = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

    // Soft ambient shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -size * 0.02), blur: size * 0.05, color: NSColor.black.withAlphaComponent(0.38).cgColor)
    ctx.addPath(squircle)
    ctx.setFillColor(NSColor(calibratedRed: 0.06, green: 0.08, blue: 0.14, alpha: 1).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to squircle
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()

    let colorSpace = CGColorSpaceCreateDeviceRGB()

    // Deep liquid-glass backdrop gradient
    if let bgGrad = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            NSColor(calibratedRed: 0.12, green: 0.17, blue: 0.30, alpha: 1).cgColor,
            NSColor(calibratedRed: 0.06, green: 0.09, blue: 0.16, alpha: 1).cgColor,
            NSColor(calibratedRed: 0.09, green: 0.08, blue: 0.19, alpha: 1).cgColor
        ] as CFArray,
        locations: [0.0, 0.55, 1.0]
    ) {
        ctx.drawLinearGradient(
            bgGrad,
            start: CGPoint(x: rect.minX, y: rect.maxY),
            end: CGPoint(x: rect.maxX, y: rect.minY),
            options: []
        )
    }

    // Luminous azure-violet refraction glow
    if let orbGrad = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            NSColor(calibratedRed: 0.38, green: 0.82, blue: 1.0, alpha: 0.65).cgColor,
            NSColor(calibratedRed: 0.48, green: 0.48, blue: 1.0, alpha: 0.26).cgColor,
            NSColor(calibratedRed: 0.48, green: 0.48, blue: 1.0, alpha: 0.0).cgColor
        ] as CFArray,
        locations: [0.0, 0.48, 1.0]
    ) {
        ctx.drawRadialGradient(
            orbGrad,
            startCenter: CGPoint(x: size * 0.42, y: size * 0.62),
            startRadius: 0,
            endCenter: CGPoint(x: size * 0.5, y: size * 0.5),
            endRadius: size * 0.46,
            options: []
        )
    }

    // Top liquid glass specular sheen
    if let sheenGrad = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            NSColor.white.withAlphaComponent(0.32).cgColor,
            NSColor.white.withAlphaComponent(0.06).cgColor,
            NSColor.white.withAlphaComponent(0.0).cgColor
        ] as CFArray,
        locations: [0.0, 0.42, 1.0]
    ) {
        ctx.drawLinearGradient(
            sheenGrad,
            start: CGPoint(x: size * 0.5, y: rect.maxY),
            end: CGPoint(x: size * 0.5, y: rect.midY - size * 0.04),
            options: []
        )
    }

    // Inner glass circle lens
    let lensDiameter = rect.width * 0.56
    let lensRect = CGRect(
        x: (size - lensDiameter) / 2,
        y: (size - lensDiameter) / 2,
        width: lensDiameter,
        height: lensDiameter
    )
    ctx.setFillColor(NSColor.white.withAlphaComponent(0.10).cgColor)
    ctx.fillEllipse(in: lensRect)
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.34).cgColor)
    ctx.setLineWidth(max(1, size * 0.008))
    ctx.strokeEllipse(in: lensRect)

    // Crisp 3-bar Murmur acoustic glyph
    let barWidth = rect.width * 0.072
    let gap = rect.width * 0.068
    let heights: [CGFloat] = [rect.height * 0.21, rect.height * 0.36, rect.height * 0.21]
    let totalW = barWidth * 3 + gap * 2
    let startX = (size - totalW) / 2

    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: size * 0.035, color: NSColor(calibratedRed: 0.45, green: 0.85, blue: 1.0, alpha: 0.8).cgColor)
    for (i, h) in heights.enumerated() {
        let bx = startX + CGFloat(i) * (barWidth + gap)
        let by = (size - h) / 2
        let barRect = CGRect(x: bx, y: by, width: barWidth, height: h)
        let barPath = CGPath(roundedRect: barRect, cornerWidth: barWidth / 2, cornerHeight: barWidth / 2, transform: nil)
        ctx.addPath(barPath)
        ctx.setFillColor(NSColor.white.withAlphaComponent(i == 1 ? 0.98 : 0.88).cgColor)
        ctx.fillPath()
    }
    ctx.restoreGState()

    ctx.restoreGState()

    // Specular outer rim around squircle
    ctx.addPath(squircle)
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.38).cgColor)
    ctx.setLineWidth(max(1, size * 0.012))
    ctx.strokePath()

    image.unlockFocus()
    return image
}

let entries: [(name: String, size: Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

for entry in entries {
    let img = renderIcon(pixelSize: entry.size)
    guard
        let tiff = img.tiffRepresentation,
        let rep = NSBitmapImageRep(data: tiff),
        let png = rep.representation(using: .png, properties: [:])
    else {
        continue
    }
    let outURL = iconsetDir.appendingPathComponent(entry.name)
    try png.write(to: outURL)
}
