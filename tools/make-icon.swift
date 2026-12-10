// Draws KiteOS Phone's icon (Resources/AppIcon.icns and Resources/AppIcon.png) in the Mac's own shape: a rounded
// square ("squircle", the icon grid's 824 of 1024 px, with its soft shadow) in a blue-to-violet gradient, holding a
// white phone whose screen shows a grid of app tiles: the phone's apps, on the Mac (owner, 2026-12-11: "make it
// more match macOS"; the white circle of the app family looked out of place in the Dock). Run once after changing
// the drawing:
//   swift tools/make-icon.swift && iconutil -c icns /tmp/AppIcon.iconset -o Resources/AppIcon.icns
import AppKit

/// Apple's continuous-corner rounded square, as a superellipse |x|^5 + |y|^5 = 1 (as Sources/KitePhoneAgent/Icns.swift).
func squircle(_ r: CGRect) -> CGPath {
    let path = CGMutablePath()
    let n = 5.0, steps = 512
    for i in 0...steps {
        let t = Double(i) / Double(steps) * 2 * .pi
        let c = cos(t), s = sin(t)
        let x = (c >= 0 ? 1 : -1) * pow(abs(c), 2 / n), y = (s >= 0 ? 1 : -1) * pow(abs(s), 2 / n)
        let p = CGPoint(x: r.midX + x * r.width / 2, y: r.midY + y * r.height / 2)
        if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
    }
    path.closeSubpath()
    return path
}

func rgb(_ r: Int, _ g: Int, _ b: Int, _ a: Double = 1) -> CGColor {
    CGColor(srgbRed: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255, alpha: a)
}

func draw(_ size: Int) -> Data {
    let k = CGFloat(size) / 1024
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let g = NSGraphicsContext.current!.cgContext
    // numbers read top-down on a 1024 canvas
    g.translateBy(x: 0, y: CGFloat(size)); g.scaleBy(x: k, y: -k)
    let space = CGColorSpace(name: CGColorSpace.sRGB)!

    // the body, with the soft shadow Mac icons sit on
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = squircle(body)
    g.saveGState()
    // shadows are in the bitmap's own space (y up, pixels), not the flipped 1024 one
    g.setShadow(offset: CGSize(width: 0, height: -12 * k), blur: 28 * k, color: rgb(0, 0, 0, 0.35))
    g.addPath(shape); g.setFillColor(rgb(40, 80, 200)); g.fillPath()
    g.restoreGState()

    g.saveGState()
    g.addPath(shape); g.clip()
    let bg = CGGradient(colorsSpace: space, colors: [rgb(64, 156, 255), rgb(10, 110, 240), rgb(124, 77, 235)] as CFArray,
                        locations: [0, 0.45, 1])!
    g.drawLinearGradient(bg, start: CGPoint(x: 260, y: 100), end: CGPoint(x: 764, y: 924),
                         options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    // a gentle light from the top
    let shine = CGGradient(colorsSpace: space, colors: [rgb(255, 255, 255, 0.22), rgb(255, 255, 255, 0)] as CFArray,
                           locations: [0, 1])!
    g.drawLinearGradient(shine, start: CGPoint(x: 512, y: 100), end: CGPoint(x: 512, y: 560), options: [])
    g.restoreGState()

    // the phone: white frame, dark screen, a grid of app tiles
    let phone = CGRect(x: 352, y: 226, width: 320, height: 572)
    g.saveGState()
    g.setShadow(offset: CGSize(width: 0, height: -18 * k), blur: 36 * k, color: rgb(10, 20, 80, 0.45))
    g.addPath(CGPath(roundedRect: phone, cornerWidth: 64, cornerHeight: 64, transform: nil))
    g.setFillColor(.white); g.fillPath()
    g.restoreGState()
    let screen = phone.insetBy(dx: 20, dy: 20)
    g.saveGState()
    g.addPath(CGPath(roundedRect: screen, cornerWidth: 46, cornerHeight: 46, transform: nil)); g.clip()
    let sg = CGGradient(colorsSpace: space, colors: [rgb(30, 36, 72), rgb(18, 22, 48)] as CFArray, locations: [0, 1])!
    g.drawLinearGradient(sg, start: CGPoint(x: screen.midX, y: screen.minY), end: CGPoint(x: screen.midX, y: screen.maxY), options: [])
    g.restoreGState()
    // the camera
    g.setFillColor(rgb(18, 22, 48)); g.fillEllipse(in: CGRect(x: 512 - 9, y: screen.minY + 16, width: 18, height: 18))
    if size >= 32 {
        let colours = [rgb(255, 95, 87), rgb(255, 189, 46), rgb(40, 201, 64),
                       rgb(52, 170, 255), rgb(175, 110, 255), rgb(255, 120, 180),
                       rgb(90, 220, 200), rgb(255, 150, 60), rgb(120, 140, 255)]
        let tile: CGFloat = 64, gap: CGFloat = 22
        let gridW = tile * 3 + gap * 2
        let x0 = screen.midX - gridW / 2, y0 = screen.minY + 74
        for row in 0..<3 {
            for col in 0..<3 {
                let r = CGRect(x: x0 + CGFloat(col) * (tile + gap), y: y0 + CGFloat(row) * (tile + gap), width: tile, height: tile)
                g.addPath(CGPath(roundedRect: r, cornerWidth: 18, cornerHeight: 18, transform: nil))
                g.setFillColor(colours[row * 3 + col]); g.fillPath()
            }
        }
        // the dock row at the bottom of the phone's screen
        let dock = CGRect(x: screen.minX + 24, y: screen.maxY - 112, width: screen.width - 48, height: 84)
        g.addPath(CGPath(roundedRect: dock, cornerWidth: 30, cornerHeight: 30, transform: nil))
        g.setFillColor(rgb(255, 255, 255, 0.16)); g.fillPath()
        for i in 0..<3 {
            let r = CGRect(x: x0 + CGFloat(i) * (tile + gap), y: dock.midY - tile / 2, width: tile, height: tile)
            g.addPath(CGPath(roundedRect: r, cornerWidth: 18, cornerHeight: 18, transform: nil))
            g.setFillColor(rgb(255, 255, 255, 0.85)); g.fillPath()
        }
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
