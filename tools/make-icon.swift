// Draws KiteOS Phone's icon (Resources/AppIcon.icns and Resources/AppIcon.png): a white circle with one bold
// gradient phone glyph, the look of the app icon family (Files, Gallery, Weather, Music, Video), the same
// drawing as the Windows edition's tools/make-icon.ps1. Run once after changing the drawing:
//   swift tools/make-icon.swift && iconutil -c icns /tmp/AppIcon.iconset -o Resources/AppIcon.icns
import AppKit

func draw(_ size: Int) -> Data {
    let s = CGFloat(size) / 256
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let g = NSGraphicsContext.current!.cgContext
    // flip so the numbers read top-down as in the Windows drawing
    g.translateBy(x: 0, y: CGFloat(size)); g.scaleBy(x: 1, y: -1)
    let circle = CGRect(x: 6 * s, y: 6 * s, width: 244 * s, height: 244 * s)
    g.setFillColor(.white); g.fillEllipse(in: circle)
    g.setStrokeColor(CGColor(gray: 0, alpha: 40.0 / 255)); g.setLineWidth(max(1, 2 * s)); g.strokeEllipse(in: circle)
    let x = 84 * s, y = 46 * s, w = 88 * s, h = 164 * s, r = 22 * s
    let body = CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r, transform: nil)
    g.saveGState(); g.addPath(body); g.clip()
    let blue = CGColor(srgbRed: 0, green: 120.0 / 255, blue: 212.0 / 255, alpha: 1)
    let violet = CGColor(srgbRed: 122.0 / 255, green: 76.0 / 255, blue: 230.0 / 255, alpha: 1)
    let grad = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [blue, violet] as CFArray, locations: [0, 1])!
    g.drawLinearGradient(grad, start: CGPoint(x: x, y: y), end: CGPoint(x: x + w, y: y + h), options: [])
    g.restoreGState()
    let sx = x + 10 * s, sy = y + 22 * s, sw = w - 20 * s, sh = h - 44 * s
    g.setFillColor(.white); g.fill(CGRect(x: sx, y: sy, width: sw, height: sh))
    if size >= 32 {
        let dot = 8 * s
        g.fillEllipse(in: CGRect(x: x + w / 2 - dot / 2, y: y + 8 * s, width: dot, height: dot))
        g.setFillColor(blue); g.fill(CGRect(x: sx + 10 * s, y: sy + 22 * s, width: sw - 20 * s, height: 12 * s))
        g.setFillColor(CGColor(srgbRed: 0, green: 120.0 / 255, blue: 212.0 / 255, alpha: 70.0 / 255))
        g.fill(CGRect(x: sx + 10 * s, y: sy + 34 * s, width: sw - 20 * s, height: 50 * s))
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let set = URL(fileURLWithPath: "/tmp/AppIcon.iconset")
try? FileManager.default.removeItem(at: set)
try! FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try! draw(base).write(to: set.appendingPathComponent("icon_\(base)x\(base).png"))
    try! draw(base * 2).write(to: set.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
try! draw(256).write(to: URL(fileURLWithPath: "Resources/AppIcon.png"))
print("wrote /tmp/AppIcon.iconset and Resources/AppIcon.png")
