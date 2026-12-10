// A phone app's PNG icon (the companion's 128 px) as a Mac .icns for its window app (Launchers), with ImageIO:
// every size from 16 to 512 (and their @2x) that the PNG is big enough for, never scaled up.
import CoreGraphics
import Foundation
import ImageIO

enum Icns {
    /// The artwork's share of the icon's square: Apple's icon grid draws the body 824 of 1024 px, leaving a margin
    /// that phone icons (edge to edge) lack, so they looked too large beside Mac apps (owner, 2026-12-11).
    static let body: Double = 824.0 / 1024.0
    /// Changes when the drawing changes, so window apps made before are rewritten (Launchers' icon stamp).
    static let style = "squircle2"

    /// (pixels, dpi): 72 dpi = 1x, 144 dpi = the @2x of half the size.
    static let sizes: [(px: Int, dpi: Double)] = [
        (16, 72), (32, 144), (32, 72), (64, 144), (128, 72), (256, 144), (256, 72), (512, 144), (512, 72), (1024, 144),
    ]

    /// The sizes a picture of SIDE pixels allows.
    static func sizes(for side: Int) -> [(px: Int, dpi: Double)] { sizes.filter { $0.px <= side } }

    /// The .icns, or nil when the PNG cannot be read (or is smaller than 16 px).
    static func make(png: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(png as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let side = min(image.width, image.height)
        let wanted = sizes(for: side)
        guard !wanted.isEmpty else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out as CFMutableData, "com.apple.icns" as CFString,
                                                          wanted.count, nil) else { return nil }
        for (px, dpi) in wanted {
            guard let scaled = scale(image, px) else { return nil }
            let props: [CFString: Any] = [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi]
            CGImageDestinationAddImage(dest, scaled, props as CFDictionary)
        }
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }

    /// The picture as a Mac-shaped icon in a PX square: a rounded square ("squircle") of the icon grid's body size.
    /// macOS 27 frames icons of other shapes in a grey tile, and phone icons are round (owner, 2026-12-11):
    /// - a square picture (opaque corners) fills the squircle, clipped to it;
    /// - a round one with one colour all round its edge (Facebook's blue) fills it too, the corners
    ///   painted that colour, so it reads as one shape;
    /// - anything else (gradients, pictures) sits at 80 % on a white squircle.
    private static func scale(_ image: CGImage, _ px: Int) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        let side = Double(px) * body
        let tile = CGRect(x: (Double(px) - side) / 2, y: (Double(px) - side) / 2, width: side, height: side)
        let shape = squircle(tile)
        let look = Look(image)
        ctx.addPath(shape)
        ctx.clip()
        ctx.setFillColor(look.background)
        ctx.fill(tile)
        let k = look.fills ? 1.0 : 0.8
        let w = side * k * Double(image.width) / Double(max(image.width, image.height))
        let h = side * k * Double(image.height) / Double(max(image.width, image.height))
        ctx.draw(image, in: CGRect(x: tile.midX - w / 2, y: tile.midY - h / 2, width: w, height: h))
        return ctx.makeImage()
    }

    /// Apple's continuous-corner rounded square, as a superellipse |x|^5 + |y|^5 = 1 (close to the icon grid's shape).
    static func squircle(_ r: CGRect) -> CGPath {
        let path = CGMutablePath()
        let n = 5.0, steps = 256
        for i in 0...steps {
            let t = Double(i) / Double(steps) * 2 * .pi
            let c = cos(t), s = sin(t)
            let x = (c >= 0 ? 1 : -1) * pow(abs(c), 2 / n)
            let y = (s >= 0 ? 1 : -1) * pow(abs(s), 2 / n)
            let p = CGPoint(x: r.midX + x * r.width / 2, y: r.midY + y * r.height / 2)
            if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        path.closeSubpath()
        return path
    }

    /// How a phone icon is laid on the squircle.
    struct Look {
        var background: CGColor
        /// The picture fills the squircle (square, or round with one edge colour) rather than sitting at 80 %.
        var fills: Bool

        static let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)

        init(_ image: CGImage) {
            background = Self.white
            fills = false
            let w = image.width, h = image.height
            guard w >= 16, h >= 16,
                  let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                  let data = ctx.data else { return }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            let px = data.bindMemory(to: UInt8.self, capacity: w * h * 4)
            func at(_ fx: Double, _ fy: Double) -> (r: Double, g: Double, b: Double, a: Double) {
                let x = min(w - 1, max(0, Int(fx * Double(w)))), y = min(h - 1, max(0, Int(fy * Double(h))))
                let o = (y * w + x) * 4
                let a = Double(px[o + 3]) / 255
                guard a > 0 else { return (0, 0, 0, 0) }
                return (Double(px[o]) / 255 / a, Double(px[o + 1]) / 255 / a, Double(px[o + 2]) / 255 / a, a)
            }
            // a square picture: its corners are opaque
            let corners = [at(0.02, 0.02), at(0.98, 0.02), at(0.02, 0.98), at(0.98, 0.98)]
            if corners.allSatisfy({ $0.a > 0.95 }) {
                fills = true
                let c = corners[0]
                background = CGColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: 1)
                return
            }
            // a round one: the colour just inside its edge, all round
            let edge = [at(0.5, 0.05), at(0.5, 0.95), at(0.05, 0.5), at(0.95, 0.5),
                        at(0.19, 0.19), at(0.81, 0.19), at(0.19, 0.81), at(0.81, 0.81)]
            // seven of the eight points one colour is enough (Facebook's "f" reaches its bottom edge)
            func near(_ p: (r: Double, g: Double, b: Double, a: Double), _ q: (r: Double, g: Double, b: Double, a: Double)) -> Bool {
                p.a > 0.95 && q.a > 0.95 && abs(p.r - q.r) + abs(p.g - q.g) + abs(p.b - q.b) < 0.12
            }
            guard let best = edge.max(by: { a, b in edge.filter { near(a, $0) }.count < edge.filter { near(b, $0) }.count }),
                  edge.filter({ near(best, $0) }).count >= 7 else { return }
            let same = edge.filter { near(best, $0) }
            let n = Double(same.count)
            fills = true
            background = CGColor(srgbRed: same.map(\.r).reduce(0, +) / n, green: same.map(\.g).reduce(0, +) / n,
                                 blue: same.map(\.b).reduce(0, +) / n, alpha: 1)
        }
    }
}
