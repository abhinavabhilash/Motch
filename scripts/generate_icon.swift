import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Generates a crisp 1024x1024 macOS app icon PNG set and compiles `AppIcon.icns` via `iconutil`.
let rootURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let resourcesURL = rootURL.appendingPathComponent("Resources", isDirectory: true)
let iconsetURL = rootURL.appendingPathComponent("build/AppIcon.iconset", isDirectory: true)
let icnsURL = resourcesURL.appendingPathComponent("AppIcon.icns")

try? FileManager.default.removeItem(at: iconsetURL)
try FileManager.default.createDirectory(at: resourcesURL, withIntermediateDirectories: true)
try FileManager.default.createDirectory(at: iconsetURL, withIntermediateDirectories: true)

func renderIcon(size: Int) -> Data {
    let s = CGFloat(size)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    // macOS standard rounded-square icon margin (~10% inset on each side)
    let inset = s * 0.095
    let cardRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let cardRadius = s * 0.22
    let cardPath = CGPath(roundedRect: cardRect, cornerWidth: cardRadius, cornerHeight: cardRadius, transform: nil)

    // Subtle dark graphite gradient background
    ctx.saveGState()
    ctx.addPath(cardPath)
    ctx.clip()

    let bgColors = [
        CGColor(red: 0.14, green: 0.14, blue: 0.16, alpha: 1.0),
        CGColor(red: 0.07, green: 0.07, blue: 0.085, alpha: 1.0)
    ] as CFArray
    let gradient = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 1.0])!
    ctx.drawLinearGradient(
        gradient,
        start: CGPoint(x: cardRect.midX, y: cardRect.maxY),
        end: CGPoint(x: cardRect.midX, y: cardRect.minY),
        options: []
    )

    // Soft top screen strip hinting at a macOS menu bar
    let barHeight = cardRect.height * 0.22
    let barRect = CGRect(x: cardRect.minX, y: cardRect.maxY - barHeight, width: cardRect.width, height: barHeight)
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.06))
    ctx.fill(barRect)

    // Pure black notch island attached flush to the top center edge
    let islandW = cardRect.width * 0.56
    let islandH = cardRect.height * 0.25
    let islandR = islandH * 0.44
    let islandX = cardRect.midX - islandW / 2
    let islandY = cardRect.maxY - islandH

    let islandPath = CGMutablePath()
    islandPath.move(to: CGPoint(x: islandX, y: cardRect.maxY + 2))
    islandPath.addLine(to: CGPoint(x: islandX, y: islandY + islandR))
    islandPath.addQuadCurve(to: CGPoint(x: islandX + islandR, y: islandY), control: CGPoint(x: islandX, y: islandY))
    islandPath.addLine(to: CGPoint(x: islandX + islandW - islandR, y: islandY))
    islandPath.addQuadCurve(to: CGPoint(x: islandX + islandW, y: islandY + islandR), control: CGPoint(x: islandX + islandW, y: islandY))
    islandPath.addLine(to: CGPoint(x: islandX + islandW, y: cardRect.maxY + 2))
    islandPath.closeSubpath()

    ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
    ctx.addPath(islandPath)
    ctx.fillPath()

    // Glowing minimal rim around the bottom of the notch island
    let rimPath = CGMutablePath()
    rimPath.move(to: CGPoint(x: islandX, y: cardRect.maxY))
    rimPath.addLine(to: CGPoint(x: islandX, y: islandY + islandR))
    rimPath.addQuadCurve(to: CGPoint(x: islandX + islandR, y: islandY), control: CGPoint(x: islandX, y: islandY))
    rimPath.addLine(to: CGPoint(x: islandX + islandW - islandR, y: islandY))
    rimPath.addQuadCurve(to: CGPoint(x: islandX + islandW, y: islandY + islandR), control: CGPoint(x: islandX + islandW, y: islandY))
    rimPath.addLine(to: CGPoint(x: islandX + islandW, y: cardRect.maxY))

    ctx.saveGState()
    ctx.setStrokeColor(CGColor(red: 0.30, green: 0.72, blue: 1.0, alpha: 0.55))
    ctx.setLineWidth(max(1.5, s * 0.022))
    ctx.setLineCap(.round)
    ctx.addPath(rimPath)
    ctx.strokePath()
    ctx.restoreGState()

    ctx.setStrokeColor(CGColor(red: 0.92, green: 0.96, blue: 1.0, alpha: 0.95))
    ctx.setLineWidth(max(1.0, s * 0.010))
    ctx.setLineCap(.round)
    ctx.addPath(rimPath)
    ctx.strokePath()

    // Two subtle indicator dots inside the island (representing compact left/right wings)
    let dotRadius = islandH * 0.14
    let dotY = islandY + islandH * 0.42
    ctx.setFillColor(CGColor(red: 0.30, green: 0.88, blue: 0.56, alpha: 1.0))
    ctx.fillEllipse(in: CGRect(x: islandX + islandW * 0.18 - dotRadius, y: dotY - dotRadius, width: dotRadius * 2, height: dotRadius * 2))

    ctx.setFillColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.85))
    let barW = islandW * 0.22
    let barH = islandH * 0.16
    let pillRect = CGRect(x: islandX + islandW * 0.82 - barW, y: dotY - barH / 2, width: barW, height: barH)
    let pillPath = CGPath(roundedRect: pillRect, cornerWidth: barH / 2, cornerHeight: barH / 2, transform: nil)
    ctx.addPath(pillPath)
    ctx.fillPath()

    // Minimalist rounded Shelf card silhouette in the lower center
    let shelfW = cardRect.width * 0.62
    let shelfH = cardRect.height * 0.30
    let shelfRect = CGRect(x: cardRect.midX - shelfW / 2, y: cardRect.minY + cardRect.height * 0.20, width: shelfW, height: shelfH)
    let shelfR = shelfH * 0.22
    let shelfPath = CGPath(roundedRect: shelfRect, cornerWidth: shelfR, cornerHeight: shelfR, transform: nil)
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.08))
    ctx.addPath(shelfPath)
    ctx.fillPath()
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.18))
    ctx.setLineWidth(max(1.0, s * 0.008))
    ctx.addPath(shelfPath)
    ctx.strokePath()

    // Three subtle tile bars inside the shelf silhouette
    let tileGap = shelfW * 0.06
    let tileW = (shelfW - tileGap * 4) / 3
    let tileH = shelfH * 0.56
    let tileY = shelfRect.midY - tileH / 2
    for idx in 0..<3 {
        let tx = shelfRect.minX + tileGap + CGFloat(idx) * (tileW + tileGap)
        let tileRect = CGRect(x: tx, y: tileY, width: tileW, height: tileH)
        let tPath = CGPath(roundedRect: tileRect, cornerWidth: tileW * 0.22, cornerHeight: tileW * 0.22, transform: nil)
        let alpha: CGFloat = idx == 0 ? 0.85 : (idx == 1 ? 0.40 : 0.22)
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: alpha))
        ctx.addPath(tPath)
        ctx.fillPath()
    }

    ctx.restoreGState()

    // Crisp outer rim stroke on the icon card
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.16))
    ctx.setLineWidth(max(1.0, s * 0.008))
    ctx.addPath(cardPath)
    ctx.strokePath()

    let cgImage = ctx.makeImage()!
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, cgImage, [
        kCGImagePropertyDPIWidth: 72,
        kCGImagePropertyDPIHeight: 72
    ] as CFDictionary)
    CGImageDestinationFinalize(destination)
    return data as Data
}

// Pack PNG representations directly into a valid Apple `.icns` container
// (avoids `iconutil` XPC restrictions in sandboxed environments).
let icnsEntries: [(String, Int)] = [
    ("icp4", 16),   // 16x16
    ("icp5", 32),   // 32x32
    ("icp6", 64),   // 64x64
    ("ic07", 128),  // 128x128
    ("ic08", 256),  // 256x256
    ("ic09", 512),  // 512x512
    ("ic10", 1024), // 512x512@2x
    ("ic11", 32),   // 16x16@2x
    ("ic12", 64),   // 32x32@2x
    ("ic13", 256),  // 128x128@2x
    ("ic14", 512)   // 256x256@2x
]

var chunks = Data()
var pngCache: [Int: Data] = [:]
for (typeCode, size) in icnsEntries {
    let png = pngCache[size] ?? renderIcon(size: size)
    pngCache[size] = png
    let chunkLength = UInt32(8 + png.count).bigEndian
    chunks.append(contentsOf: typeCode.utf8)
    withUnsafeBytes(of: chunkLength) { chunks.append(contentsOf: $0) }
    chunks.append(png)
}

var icnsData = Data()
icnsData.append(contentsOf: "icns".utf8)
let totalLength = UInt32(8 + chunks.count).bigEndian
withUnsafeBytes(of: totalLength) { icnsData.append(contentsOf: $0) }
icnsData.append(chunks)

try icnsData.write(to: icnsURL, options: .atomic)
try? FileManager.default.removeItem(at: iconsetURL)
print("Generated \(icnsURL.path) (\(icnsData.count) bytes)")
