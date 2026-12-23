// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Draw each scale directly. No display server, fonts or source images required.
import CoreGraphics
import Foundation
import ImageIO

let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func render(points: Int, scale: Int) throws {
    let side = points * scale
    let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                            bytesPerRow: side * 4, space: space,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let unit = CGFloat(side) / 1024
    context.scaleBy(x: unit, y: unit)
    let tile = CGRect(x: 88, y: 88, width: 848, height: 848)
    let path = CGPath(roundedRect: tile, cornerWidth: 190, cornerHeight: 190, transform: nil)
    context.addPath(path)
    context.clip()
    // A single color per scanline avoids a dithered, oversized ICNS file.
    for row in 0..<side {
        let t = CGFloat(row) / CGFloat(side - 1)
        context.setFillColor(red: 0.04, green: 0.11 + t * 0.45, blue: 0.24 + t * 0.36, alpha: 1)
        context.fill(CGRect(x: 0, y: CGFloat(row) / unit, width: 1024, height: 1 / unit))
    }
    context.setLineCap(.round)
    context.setLineJoin(.round)
    context.setLineWidth(points < 32 ? 108 : 94)
    let middle = CGPoint(x: 512, y: 566)
    context.setStrokeColor(red: 1, green: 1, blue: 1, alpha: 1)
    context.strokeLineSegmentsBetween(CGPoint(x: 226, y: 684), CGPoint(x: 384, y: 320), middle)
    context.setStrokeColor(red: 0.35, green: 1, blue: 0.83, alpha: 1)
    context.strokeLineSegmentsBetween(middle, CGPoint(x: 640, y: 320), CGPoint(x: 798, y: 684))

    let suffix = scale == 1 ? "" : "@2x"
    let file = output.appendingPathComponent("icon_\(points)x\(points)\(suffix).png")
    guard let image = context.makeImage(),
          let writer = CGImageDestinationCreateWithURL(file as CFURL, "public.png" as CFString, 1, nil)
    else { throw CocoaError(.fileWriteUnknown) }
    CGImageDestinationAddImage(writer, image, nil)
    guard CGImageDestinationFinalize(writer) else { throw CocoaError(.fileWriteUnknown) }
}

private extension CGContext {
    func strokeLineSegmentsBetween(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint) {
        move(to: a)
        addLine(to: b)
        addLine(to: c)
        strokePath()
    }
}

for points in [16, 32, 128, 256, 512] {
    for scale in 1...2 { try render(points: points, scale: scale) }
}
