// Draws the application icon at every size iconutil asks for: a lens over two component tiles.
// Usage: swift packaging/icon.swift <out.iconset>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func color(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func draw(_ pixels: Int) throws -> Data {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    guard let c = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw CocoaError(.fileWriteUnknown) }
    c.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    // The 824-point body with a margin is Apple's macOS icon grid.
    c.saveGState()
    c.addPath(CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 185, cornerHeight: 185, transform: nil))
    c.clip()
    let background = CGGradient(colorsSpace: space, colors: [color(0x1B2A4A), color(0x3D5AFE)] as CFArray, locations: [0, 1])!
    c.drawLinearGradient(background, start: CGPoint(x: 100, y: 100), end: CGPoint(x: 924, y: 924), options: [])
    c.restoreGState()
    for (rect, fill) in [(CGRect(x: 236, y: 560, width: 330, height: 200), color(0xFFFFFF, 0.92)), (CGRect(x: 236, y: 400, width: 250, height: 110), color(0x8EA6FF, 0.95))] {
        c.addPath(CGPath(roundedRect: rect, cornerWidth: 44, cornerHeight: 44, transform: nil))
        c.setFillColor(fill)
        c.fillPath()
    }
    let lens = CGRect(x: 420, y: 350, width: 300, height: 300)
    c.setFillColor(color(0x7CE0D3, 0.45))
    c.fillEllipse(in: lens)
    c.setStrokeColor(color(0xFFFFFF))
    c.setLineWidth(46)
    c.setLineCap(.round)
    c.strokeEllipse(in: lens)
    c.move(to: CGPoint(x: 694, y: 376))
    c.addLine(to: CGPoint(x: 790, y: 280))
    c.strokePath()
    guard let image = c.makeImage(), let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
    return png
}

for points in [16, 32, 128, 256, 512] {
    try draw(points).write(to: out.appendingPathComponent("icon_\(points)x\(points).png"))
    try draw(points * 2).write(to: out.appendingPathComponent("icon_\(points)x\(points)@2x.png"))
}
