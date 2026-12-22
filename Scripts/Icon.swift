// SPDX-License-Identifier: GPL-3.0-only OR LicenseRef-Tenon-Commercial
import AppKit
import SwiftUI

func color(_ rgb: Int) -> NSColor {
    .init(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
          blue: CGFloat(rgb & 255) / 255, alpha: 1)
}

func capsule(_ rect: CGRect) -> NSBezierPath {
    NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2)
}

func stroke(_ path: NSBezierPath, width: CGFloat, ink: NSColor) {
    ink.setStroke()
    path.lineCapStyle = .round
    path.lineJoinStyle = .round
    path.lineWidth = width
    path.stroke()
}

func tick(_ x: CGFloat, _ y: CGFloat, size: CGFloat, width: CGFloat, ink: NSColor) {
    let mark = NSBezierPath()
    mark.move(to: .init(x: x - 0.50 * size, y: y))
    mark.line(to: .init(x: x - 0.15 * size, y: y + 0.32 * size))
    mark.line(to: .init(x: x + 0.50 * size, y: y - 0.37 * size))
    stroke(mark, width: width, ink: ink)
}

func surface(_ a: Int, _ b: Int) {
    let rect = CGRect(x: 0, y: 0, width: 100, height: 100)
    let mask = RoundedRectangle(cornerRadius: 22.4, style: .continuous).path(in: rect)
    NSGraphicsContext.current!.cgContext.addPath(mask.cgPath)
    NSGraphicsContext.current!.cgContext.clip()
    NSGradient(starting: color(a), ending: color(b))!.draw(from: .init(x: 22, y: 0),
            to: .init(x: 75, y: 100), options: [.drawsBeforeStartingLocation, .drawsAfterEndingLocation])
}

func drawDrive(small: Bool) {
    surface(0x303442, 0x12141C)
    let disk = NSBezierPath()
    disk.move(to: .init(x: 18.5, y: 61))
    disk.line(to: .init(x: 27.8, y: 32.5))
    disk.curve(to: .init(x: 38.3, y: 25), controlPoint1: .init(x: 29.5, y: 27.3), controlPoint2: .init(x: 32.8, y: 25))
    disk.line(to: .init(x: 61.7, y: 25))
    disk.curve(to: .init(x: 72.2, y: 32.5), controlPoint1: .init(x: 67.2, y: 25), controlPoint2: .init(x: 70.5, y: 27.3))
    disk.line(to: .init(x: 81.5, y: 61))
    disk.curve(to: .init(x: 71, y: 75), controlPoint1: .init(x: 83.8, y: 68.4), controlPoint2: .init(x: 78.6, y: 75))
    disk.line(to: .init(x: 29, y: 75))
    disk.curve(to: .init(x: 18.5, y: 61), controlPoint1: .init(x: 21.4, y: 75), controlPoint2: .init(x: 16.2, y: 68.4))
    disk.close()
    NSColor.white.setFill()
    disk.fill()
    let ink = color(0x1D202A)
    ink.setFill()
    capsule(.init(x: 22.5, y: 58, width: 55, height: 12.5)).fill()
    color(0x58F4BC).setFill()
    NSBezierPath(ovalIn: .init(x: 66.4, y: 61.6, width: 5.4, height: 5.4)).fill()
    tick(50, 42, size: 17.5, width: small ? 6.2 : 4.8, ink: ink)
}

// Draw the same artwork at every native size. Only the two smallest levels need
// optically thicker strokes to keep the contours clean on 1x displays.
let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in 1...2 {
        let w = size * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: w,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        let context = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.current = context
        let inset = size == 16 ? CGFloat(scale) : (CGFloat(w) * 100 / 1024).rounded()
        let factor = (CGFloat(w) - inset * 2) / 100
        context.cgContext.translateBy(x: inset, y: CGFloat(w) - inset)
        context.cgContext.scaleBy(x: factor, y: -factor)
        drawDrive(small: w <= 32)
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try rep.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(name))
    }
}
