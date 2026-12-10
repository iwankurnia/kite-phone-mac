// KiteOS kite-phone PhoneArt and QRCode (Windows UI/PhoneArt.cs), drawn with SwiftUI and CoreImage.
import AppKit
import CoreImage
import SwiftUI
import KitePhoneCore

/// The phone, drawn as Phone Link shows one: a rounded frame and its screen showing the phone's own wallpaper
/// while it is connected (the accent colour until the wallpaper has been read), dark while it is away.
struct PhoneArt: View {
    let connected: Bool
    let wallpaper: String

    // KiteOS: pw, ph = 88, 172 inside a 96 x 176 area (Windows 96 x 180, 88 x 176)
    static let width: CGFloat = 96, height: CGFloat = 180
    static let phoneWidth: CGFloat = 88, phoneHeight: CGFloat = 176
    static let frameRadius: CGFloat = 16, screenRadius: CGFloat = 12

    private let wallBox = State<NSImage?>(initialValue: nil)

    var body: some View {
        let accent = NSColor.controlAccentColor.usingColorSpace(.deviceRGB) ?? .systemBlue
        let dark = NSColor(deviceRed: accent.redComponent * 0.55, green: accent.greenComponent * 0.55,
                           blue: accent.blueComponent * 0.75, alpha: 1)
        ZStack {
            RoundedRectangle(cornerRadius: Self.frameRadius, style: .continuous)
                .fill(Color.primary.opacity(0.85))
                .frame(width: Self.phoneWidth, height: Self.phoneHeight)
            Group {
                if connected, let img = wallBox.wrappedValue {
                    // the wallpaper fills the screen, its middle shown (as the phone's home screen shows it)
                    Image(nsImage: img)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFill()
                } else if connected {
                    LinearGradient(colors: [Color(nsColor: accent), Color(nsColor: dark)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                } else {
                    Color(red: 0x29 / 255.0, green: 0x29 / 255.0, blue: 0x2E / 255.0)
                }
            }
            .frame(width: Self.phoneWidth - 8, height: Self.phoneHeight - 8)
            .clipShape(RoundedRectangle(cornerRadius: Self.screenRadius, style: .continuous))
            // the camera
            Circle()
                .fill(Color.black.opacity(0.85))
                .frame(width: 5.6, height: 5.6)
                .offset(y: -Self.phoneHeight / 2 + 12)
        }
        .frame(width: Self.width, height: Self.height)
        .task(id: wallpaper) {
            // KiteOS PhoneArt.set_wallpaper: read again only when the file changed (Images keys on its time)
            wallBox.wrappedValue = wallpaper.isEmpty ? nil : await Images.load(wallpaper, px: Int(Self.phoneHeight * 2))
        }
    }
}

/// The pairing QR code: black on white even in dark mode (phones read dark on light), with a quiet zone of four
/// modules (KiteOS QRCode, border 2; Windows four, for cameras that need more). CoreImage's CIQRCodeGenerator.
struct QRCodeView: View {
    let text: String
    var side: CGFloat = 232

    static func matrix(_ text: String) -> CGImage? {
        guard !text.isEmpty, let f = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        f.setValue(Data(text.utf8), forKey: "inputMessage")
        f.setValue("M", forKey: "inputCorrectionLevel")
        guard let out = f.outputImage else { return nil }
        return CIContext(options: [.useSoftwareRenderer: false]).createCGImage(out, from: out.extent)
    }

    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
            guard let img = Self.matrix(text) else { return }
            // CIQRCodeGenerator's image has a one-module margin of its own
            let modules = CGFloat(img.width) - 2 + 8
            let cell = (min(size.width, size.height) / modules).rounded(.down)
            guard cell > 0 else { return }
            let drawn = cell * CGFloat(img.width)
            let origin = CGPoint(x: ((size.width - drawn) / 2).rounded(), y: ((size.height - drawn) / 2).rounded())
            let resolved = ctx.resolve(Image(decorative: img, scale: 1).interpolation(.none))
            ctx.draw(resolved, in: CGRect(origin: origin, size: CGSize(width: drawn, height: drawn)))
        }
        .frame(width: side, height: side)
        .environment(\.colorScheme, .light)
        .accessibilityLabel("Pairing code to scan with the phone")
    }
}
