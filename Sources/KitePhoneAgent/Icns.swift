// A phone app's PNG icon (the companion's 128 px) as a Mac .icns for its window app (Launchers), with ImageIO:
// every size from 16 to 512 (and their @2x) that the PNG is big enough for, never scaled up.
import CoreGraphics
import Foundation
import ImageIO

enum Icns {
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

    private static func scale(_ image: CGImage, _ px: Int) -> CGImage? {
        if image.width == px && image.height == px { return image }
        guard let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        // a picture that is not square keeps its shape, centred
        let k = Double(px) / Double(max(image.width, image.height))
        let w = Double(image.width) * k, h = Double(image.height) * k
        ctx.draw(image, in: CGRect(x: (Double(px) - w) / 2, y: (Double(px) - h) / 2, width: w, height: h))
        return ctx.makeImage()
    }
}
