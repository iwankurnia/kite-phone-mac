// Pictures the demo draws for itself (no phone, nothing downloaded): a wallpaper, app icons and photo thumbnails,
// written as files because the agent hands the window paths.
import AppKit
import ImageIO
import UniformTypeIdentifiers

enum Assets {
    static let folder = "/tmp/kitephone-ui/assets"

    static func make(_ size: NSSize, _ draw: (CGContext, NSSize) -> Void) -> CGImage? {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        draw(ctx.cgContext, size)
        NSGraphicsContext.restoreGraphicsState()
        return rep.cgImage
    }

    static func write(_ img: CGImage?, _ path: String, jpeg: Bool) {
        guard let img else { return }
        let type = (jpeg ? UTType.jpeg : UTType.png).identifier as CFString
        guard let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, type, 1, nil) else { return }
        CGImageDestinationAddImage(dest, img, jpeg ? [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary : nil)
        CGImageDestinationFinalize(dest)
    }

    static func colour(_ hue: CGFloat, _ s: CGFloat = 0.65, _ b: CGFloat = 0.85) -> CGColor {
        NSColor(calibratedHue: hue.truncatingRemainder(dividingBy: 1), saturation: s, brightness: b, alpha: 1).cgColor
    }

    static func gradient(_ ctx: CGContext, _ size: NSSize, _ a: CGColor, _ b: CGColor) {
        let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [a, b] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(g, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
    }

    /// A wallpaper: a dusk sky with hills and a sun.
    static func wallpaper() -> String {
        let path = folder + "/wallpaper.jpg"
        if FileManager.default.fileExists(atPath: path) { return path }
        let img = make(NSSize(width: 540, height: 1170)) { ctx, size in
            gradient(ctx, size, colour(0.62, 0.7, 0.35), colour(0.05, 0.6, 0.95))
            ctx.setFillColor(colour(0.11, 0.5, 1))
            ctx.fillEllipse(in: CGRect(x: 300, y: 520, width: 150, height: 150))
            for (i, hue) in [0.78, 0.72, 0.66].enumerated() {
                ctx.setFillColor(colour(hue, 0.45, 0.25 + Double(i) * 0.1))
                let y = 420 - CGFloat(i) * 130
                ctx.beginPath()
                ctx.move(to: CGPoint(x: 0, y: 0))
                ctx.addLine(to: CGPoint(x: 0, y: y))
                ctx.addCurve(to: CGPoint(x: 540, y: y - 40), control1: CGPoint(x: 180, y: y + 120),
                             control2: CGPoint(x: 360, y: y - 140))
                ctx.addLine(to: CGPoint(x: 540, y: 0))
                ctx.fillPath()
            }
        }
        write(img, path, jpeg: true)
        return path
    }

    /// An app icon: a rounded square in its own colour with its first letter.
    static func icon(_ name: String, hue: CGFloat) -> String {
        let path = folder + "/icon-\(name.replacingOccurrences(of: " ", with: "_")).png"
        if FileManager.default.fileExists(atPath: path) { return path }
        let img = make(NSSize(width: 128, height: 128)) { ctx, size in
            let r = CGRect(x: 6, y: 6, width: 116, height: 116)
            ctx.addPath(CGPath(roundedRect: r, cornerWidth: 30, cornerHeight: 30, transform: nil))
            ctx.clip()
            gradient(ctx, size, colour(hue, 0.55, 1), colour(hue + 0.06, 0.8, 0.7))
            let letter = String(name.prefix(1)) as NSString
            let font = NSFont.systemFont(ofSize: 64, weight: .bold)
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white]
            let s = letter.size(withAttributes: attrs)
            letter.draw(at: NSPoint(x: (128 - s.width) / 2, y: (128 - s.height) / 2), withAttributes: attrs)
        }
        write(img, path, jpeg: false)
        return path
    }

    /// A photo thumbnail: a little landscape in a colour of its own.
    static func thumb(_ i: Int) -> String {
        let path = folder + "/thumb-\(i).jpg"
        if FileManager.default.fileExists(atPath: path) { return path }
        let hue = CGFloat(i * 37 % 100) / 100
        let tall = i % 5 == 0
        let size = tall ? NSSize(width: 198, height: 264) : NSSize(width: 264, height: 198)
        let img = make(size) { ctx, size in
            gradient(ctx, size, colour(hue, 0.35, 0.95), colour(hue + 0.1, 0.6, 0.6))
            ctx.setFillColor(colour(hue + 0.5, 0.3, 1))
            ctx.fillEllipse(in: CGRect(x: size.width * 0.6, y: size.height * 0.55, width: 46, height: 46))
            ctx.setFillColor(colour(hue + 0.3, 0.5, 0.4))
            ctx.fill(CGRect(x: 0, y: 0, width: size.width, height: size.height * 0.3))
        }
        write(img, path, jpeg: true)
        return path
    }
}
