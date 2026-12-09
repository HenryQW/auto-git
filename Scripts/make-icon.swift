// Render Packaging/AppIcon.icns on Apple's 1024 px grid: swift Scripts/make-icon.swift (D43). Run it from the repo root.
// A purple tile (the colour of "merged") with a white merge graph whose merged node is a green check.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

func rgb(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

/// The context is the 120 pt tile with the y axis down. `small` is true at 16 and 32 px: thicker strokes, bigger nodes.
func drawMark(_ ctx: CGContext, small: Bool) {
    let white = rgb(0xFFFFFF)
    func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ color: CGColor) {
        ctx.setFillColor(color)
        ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
    }
    // The graph spans x 29 to 91, so it sits in the middle of the tile.
    ctx.setStrokeColor(white)
    ctx.setLineWidth(small ? 10 : 7)
    ctx.setLineCap(.round)
    ctx.move(to: CGPoint(x: 38, y: 32)); ctx.addLine(to: CGPoint(x: 38, y: 88)); ctx.strokePath()
    ctx.move(to: CGPoint(x: 38, y: 36)); ctx.addQuadCurve(to: CGPoint(x: 72, y: 72), control: CGPoint(x: 38, y: 72)); ctx.strokePath()
    dot(38, 32, small ? 11 : 9, white)
    dot(38, 88, small ? 11 : 9, white)
    // The merged node: a green check.
    let x: CGFloat = 76, y: CGFloat = 72, size: CGFloat = small ? 18 : 16
    dot(x, y, small ? 17 : 15, rgb(0x34C759))
    ctx.setLineWidth(small ? 5 : 4)
    ctx.setLineJoin(.round)
    ctx.move(to: CGPoint(x: x - size * 0.45, y: y + size * 0.02))
    ctx.addLine(to: CGPoint(x: x - size * 0.12, y: y + size * 0.32))
    ctx.addLine(to: CGPoint(x: x + size * 0.48, y: y - size * 0.3))
    ctx.strokePath()
}

/// Drawn in a 120 pt tile with the y axis down, scaled onto the 824 px body of the 1024 px grid.
func render(_ px: Int, small: Bool = false) -> Data {
    let k = CGFloat(px) / 1024
    let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.translateBy(x: 100 * k, y: CGFloat(px) - 100 * k)
    ctx.scaleBy(x: 824 * k / 120, y: -824 * k / 120)
    let tile = CGPath(roundedRect: CGRect(x: 0, y: 0, width: 120, height: 120), cornerWidth: 27, cornerHeight: 27, transform: nil)
    ctx.saveGState()
    ctx.addPath(tile)
    ctx.clip()
    let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [rgb(0x8E5CF7), rgb(0x5B2FC4)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: 120), options: [])
    ctx.restoreGState()

    drawMark(ctx, small: small)

    let data = NSMutableData()
    let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
    CGImageDestinationFinalize(dest)
    return data as Data
}

let set = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: set)
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try render(size, small: size <= 32).write(to: set.appendingPathComponent("icon_\(size)x\(size).png"))
    try render(size * 2, small: size == 16).write(to: set.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", set.path, "-o", "Packaging/AppIcon.icns"]
try iconutil.run()
iconutil.waitUntilExit()
try FileManager.default.removeItem(at: set)
exit(iconutil.terminationStatus)
