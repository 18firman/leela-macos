#!/usr/bin/env swift
// Generates the Leela "LE" app icon (AppIcon.iconset) using CoreGraphics/CoreText.
//
// Usage:
//   swift Scripts/make_icon.swift [output-iconset-dir]
//   iconutil -c icns AppIcon.iconset -o "Leela.app/Contents/Resources/AppIcon.icns"

import AppKit
import CoreGraphics
import CoreText
import ImageIO
import UniformTypeIdentifiers

struct IconError: Error, CustomStringConvertible {
    let description: String
}

func renderIcon(pixelSize: Int) -> CGImage? {
    let s = CGFloat(pixelSize)
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    guard let ctx = CGContext(
        data: nil,
        width: pixelSize,
        height: pixelSize,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }

    ctx.interpolationQuality = .high
    ctx.setShouldAntialias(true)

    // macOS icon grid: an 824pt tile centered in a 1024pt canvas.
    let inset = s * (100.0 / 1024.0)
    let body = CGRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let radius = body.width * (185.4 / 824.0)
    let bodyPath = CGPath(roundedRect: body, cornerWidth: radius, cornerHeight: radius, transform: nil)

    func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
        CGColor(colorSpace: colorSpace, components: [r, g, b, a])!
    }

    // 1. Soft drop shadow under the tile.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.03, color: rgb(0, 0, 0, 0.35))
    ctx.addPath(bodyPath)
    ctx.setFillColor(rgb(0.05, 0.08, 0.16))
    ctx.fillPath()
    ctx.restoreGState()

    // Everything else is clipped to the rounded tile.
    ctx.saveGState()
    ctx.addPath(bodyPath)
    ctx.clip()

    // 2. Base gradient: luminous blue -> deep indigo -> near-black navy.
    if let bg = CGGradient(
        colorsSpace: colorSpace,
        colors: [rgb(0.16, 0.28, 0.62), rgb(0.07, 0.13, 0.34), rgb(0.03, 0.06, 0.16)] as CFArray,
        locations: [0, 0.55, 1]
    ) {
        ctx.drawLinearGradient(
            bg,
            start: CGPoint(x: body.midX, y: body.maxY),
            end: CGPoint(x: body.midX, y: body.minY),
            options: []
        )
    }

    // Radial light source (upper-left) for a glassy feel.
    if let glow = CGGradient(
        colorsSpace: colorSpace,
        colors: [rgb(0.45, 0.78, 1.0, 0.55), rgb(0.45, 0.78, 1.0, 0.0)] as CFArray,
        locations: [0, 1]
    ) {
        let center = CGPoint(x: body.minX + body.width * 0.28, y: body.maxY - body.height * 0.18)
        ctx.drawRadialGradient(glow, startCenter: center, startRadius: 0, endCenter: center, endRadius: body.width * 0.75, options: [])
    }

    // Teal accent glow (lower-right).
    if let teal = CGGradient(
        colorsSpace: colorSpace,
        colors: [rgb(0.18, 0.85, 0.78, 0.45), rgb(0.18, 0.85, 0.78, 0.0)] as CFArray,
        locations: [0, 1]
    ) {
        let center = CGPoint(x: body.maxX - body.width * 0.20, y: body.minY + body.height * 0.18)
        ctx.drawRadialGradient(teal, startCenter: center, startRadius: 0, endCenter: center, endRadius: body.width * 0.70, options: [])
    }

    // 3. "ME" monogram in a heavy rounded system face.
    let fontSize = body.width * 0.40
    let baseFont = NSFont.systemFont(ofSize: fontSize, weight: .heavy)
    let descriptor = baseFont.fontDescriptor.withDesign(.rounded) ?? baseFont.fontDescriptor
    let nsFont = NSFont(descriptor: descriptor, size: fontSize) ?? baseFont
    let ctFont = nsFont as CTFont

    let attributed = NSAttributedString(string: "LE", attributes: [
        .font: ctFont,
        .foregroundColor: NSColor.white,
        .kern: fontSize * 0.02,
    ])
    let line = CTLineCreateWithAttributedString(attributed as CFAttributedString)
    let glyphBounds = CTLineGetBoundsWithOptions(line, [.useGlyphPathBounds])
    let textX = body.midX - glyphBounds.midX
    // Nudge up slightly so the monogram + underline accent sit visually centered.
    let textY = body.midY - glyphBounds.midY + body.height * 0.055

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.03, color: rgb(0, 0, 0, 0.45))
    ctx.textMatrix = .identity
    ctx.textPosition = CGPoint(x: textX, y: textY)
    CTLineDraw(line, ctx)
    ctx.restoreGState()

    // Underline accent bar (teal -> periwinkle).
    let barWidth = glyphBounds.width * 0.62
    let barHeight = max(1.5, s * 0.022)
    let barRect = CGRect(
        x: body.midX - barWidth / 2,
        y: textY + glyphBounds.minY - barHeight * 3.2,
        width: barWidth,
        height: barHeight
    )
    let barPath = CGPath(roundedRect: barRect, cornerWidth: barHeight / 2, cornerHeight: barHeight / 2, transform: nil)
    ctx.saveGState()
    ctx.addPath(barPath)
    ctx.clip()
    if let barGrad = CGGradient(
        colorsSpace: colorSpace,
        colors: [rgb(0.42, 0.93, 0.88, 0.95), rgb(0.55, 0.72, 1.0, 0.95)] as CFArray,
        locations: [0, 1]
    ) {
        ctx.drawLinearGradient(
            barGrad,
            start: CGPoint(x: barRect.minX, y: barRect.midY),
            end: CGPoint(x: barRect.maxX, y: barRect.midY),
            options: []
        )
    }
    ctx.restoreGState()

    // 4. Top rim highlight (light catching the upper edge of the glass).
    let rimHeight = body.height * 0.42
    if let rim = CGGradient(
        colorsSpace: colorSpace,
        colors: [rgb(1, 1, 1, 0.30), rgb(1, 1, 1, 0.06), rgb(1, 1, 1, 0.0)] as CFArray,
        locations: [0, 0.35, 1]
    ) {
        ctx.drawLinearGradient(
            rim,
            start: CGPoint(x: body.midX, y: body.maxY),
            end: CGPoint(x: body.midX, y: body.maxY - rimHeight),
            options: []
        )
    }

    // Bottom inner shadow for depth.
    let bottomHeight = body.height * 0.25
    if let bottom = CGGradient(
        colorsSpace: colorSpace,
        colors: [rgb(0, 0, 0, 0.0), rgb(0, 0, 0, 0.28)] as CFArray,
        locations: [0, 1]
    ) {
        ctx.drawLinearGradient(
            bottom,
            start: CGPoint(x: body.midX, y: body.minY + bottomHeight),
            end: CGPoint(x: body.midX, y: body.minY),
            options: []
        )
    }
    ctx.restoreGState()

    // 5. Subtle inner glass border.
    let borderInset = max(0.75, s * 0.006)
    let borderRect = body.insetBy(dx: borderInset, dy: borderInset)
    let borderPath = CGPath(roundedRect: borderRect, cornerWidth: radius - borderInset, cornerHeight: radius - borderInset, transform: nil)
    ctx.addPath(borderPath)
    ctx.setLineWidth(max(1, s * 0.008))
    ctx.setStrokeColor(rgb(1, 1, 1, 0.22))
    ctx.strokePath()

    return ctx.makeImage()
}

@MainActor
func generateIcon(into iconset: URL) throws {
    let entries: [(name: String, pixels: Int)] = [
        ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
        ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
        ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
        ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
        ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024),
    ]

    try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

    for entry in entries {
        guard let image = renderIcon(pixelSize: entry.pixels) else {
            throw IconError(description: "Could not render \(entry.name)")
        }
        let url = iconset.appendingPathComponent(entry.name)
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw IconError(description: "Could not create destination for \(url.path)")
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else {
            throw IconError(description: "Could not write \(url.path)")
        }
        print("  wrote \(entry.name) (\(entry.pixels)px)")
    }
}

let outputPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset"
let outputURL = URL(fileURLWithPath: outputPath, isDirectory: true)

do {
    print("Generating LE app icon into \(outputURL.path)")
    try MainActor.assumeIsolated {
        try generateIcon(into: outputURL)
    }
    print("Done.")
} catch {
    FileHandle.standardError.write(Data("Icon generation failed: \(error)\n".utf8))
    exit(1)
}
