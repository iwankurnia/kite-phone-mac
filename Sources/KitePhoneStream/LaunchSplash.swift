// KiteOS kite-phone-splash (kite-phone 1.3.10; the Windows edition's Win/LaunchSplash.cs; owner, 2026-12-15: "show
// loading only with app icon"): what a phone app shows at once, while the phone starts it: only the app's icon on a
// round backdrop, with a ring turning round it, and no window around it. Its own borderless window, clear round the
// disc and without a shadow of the Mac's own, so no frame, title bar, edge or line shows (KiteOS 2026-12-15 fixed a
// 1 px line its hidden title bar drew; here there is no title bar at all). It lives in the phone app's own window app
// (KitePhoneWindow), so the Dock shows the app's icon from the start; the app's window waits out of sight behind it,
// centred on it (StreamFrame), and takes its place with the first picture.
//
// Battery: the ring turns at 30 frames a second, 15 in Low Power Mode, for the second or two it is up; nothing runs
// once it is closed.
import AppKit
import KitePhoneCore

/// The disc, the ring and the icon (KiteOS Splash.draw), for the splash window and for the frame's own splash.
@MainActor
final class SplashDiscView: NSView {
    var icon: NSImage? { didSet { needsDisplay = true } }
    /// Off: the disc and the icon only (the failure's words under it).
    private(set) var turning = false
    private var timer: Timer?
    private var started = ProcessInfo.processInfo.systemUptime

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = .clear
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    /// The ring turns, FPS frames a second (SplashLook.frameRate), until stop().
    func start(framesPerSecond fps: Int) {
        stop()
        turning = true
        started = ProcessInfo.processInfo.systemUptime
        let t = Timer(timeInterval: 1.0 / Double(max(1, fps)), repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.needsDisplay = true }
        }
        t.tolerance = 0.25 / Double(max(1, fps))
        RunLoop.main.add(t, forMode: .common)          // also while a menu is open or a window is dragged
        timer = t
        needsDisplay = true
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        if turning {
            turning = false
            needsDisplay = true
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true                            // light or dark mode changed
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let angle = turning ? SplashLook.arcStart(elapsed: ProcessInfo.processInfo.systemUptime - started) : nil
        SplashArt.draw(ctx, centre: CGPoint(x: bounds.midX, y: bounds.midY), icon: icon, arcStart: angle,
                       colours: SplashArt.colours(effectiveAppearance))
    }
}

/// The splash window: borderless, clear, no shadow of its own, never key (the app's window, out of sight behind it,
/// takes the keys: ⌘W closes the app as usual).
@MainActor
final class LaunchSplash {
    let window: NSWindow
    private let disc: SplashDiscView

    init(icon: NSImage) {
        let side = SplashLook.side
        disc = SplashDiscView(frame: NSRect(x: 0, y: 0, width: side, height: side))
        disc.icon = icon
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: side, height: side), styleMask: [.borderless],
                          backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false                       // the disc draws its own soft one
        window.animationBehavior = .none
        window.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        window.contentView = disc
    }

    func start(framesPerSecond fps: Int) { disc.start(framesPerSecond: fps) }

    func close() {
        disc.stop()
        window.orderOut(nil)
        window.close()
    }
}

/// KiteOS draw: a soft shadow, the disc in the theme's base colour, the ring's faint track, the turning arc in the
/// accent colour, and the icon. In a y-down space (a flipped view), as cairo.
@MainActor
enum SplashArt {
    struct Colours {
        var base: CGColor
        var text: CGColor
        var accent: CGColor
    }

    /// The colours as APPEARANCE (light or dark) gives them: the text background (KiteOS theme_base_color), the
    /// label colour and the accent colour.
    static func colours(_ appearance: NSAppearance) -> Colours {
        var c = Colours(base: CGColor(gray: 1, alpha: 1), text: CGColor(gray: 0.1, alpha: 1),
                        accent: CGColor(red: 0, green: 0.37, blue: 0.72, alpha: 1))
        appearance.performAsCurrentDrawingAppearance {
            c = Colours(base: NSColor.textBackgroundColor.cgColor, text: NSColor.labelColor.cgColor,
                        accent: NSColor.controlAccentColor.cgColor)
        }
        return c
    }

    static func circle(_ c: CGPoint, _ r: CGFloat) -> CGRect { CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r) }

    /// ARCSTART nil: no ring (stopped). NSGraphicsContext.current must be CTX's, flipped (for the icon).
    static func draw(_ ctx: CGContext, centre c: CGPoint, icon: NSImage?, arcStart: Double?, colours: Colours) {
        ctx.saveGState()
        for i in stride(from: SplashLook.shadow, through: 1, by: -1) {
            let s = SplashLook.shadowRing(i)
            ctx.setFillColor(CGColor(gray: 0, alpha: s.opacity))
            ctx.fillEllipse(in: circle(CGPoint(x: c.x, y: c.y + SplashLook.shadowDrop), s.radius))
        }
        ctx.setFillColor(colours.base.copy(alpha: SplashLook.discOpacity) ?? colours.base)
        ctx.fillEllipse(in: circle(c, SplashLook.disc))
        if let start = arcStart {
            ctx.setLineWidth(SplashLook.line)
            ctx.setStrokeColor(colours.text.copy(alpha: SplashLook.trackOpacity) ?? colours.text)
            ctx.strokeEllipse(in: circle(c, SplashLook.ring))
            // y down: from START by ARC with the angle growing, clockwise on screen (cairo's arc)
            ctx.setLineCap(.round)
            ctx.setStrokeColor(colours.accent)
            ctx.addArc(center: c, radius: SplashLook.ring, startAngle: CGFloat(start),
                       endAngle: CGFloat(start + SplashLook.arc), clockwise: false)
            ctx.strokePath()
        }
        ctx.restoreGState()
        if let icon {
            let r = CGRect(x: c.x - SplashLook.icon / 2, y: c.y - SplashLook.icon / 2, width: SplashLook.icon,
                           height: SplashLook.icon)
            icon.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true,
                      hints: [.interpolation: NSImageInterpolation.high.rawValue])
        }
    }
}

/// `KitePhoneWindow --splash-preview OUT_DIR [ICON]` (for build.sh; not for people): the splash drawn off screen, no
/// window shown, with the ring part-way round, on a plain light and a plain dark backdrop as light and dark mode give
/// it: OUT_DIR/splash-preview-light.png and -dark.png, at 2x (as the Windows edition's). 0 when both are written;
/// else 1, with the reason on standard error.
@MainActor
public enum SplashPreview {
    public static let room: CGFloat = 240
    public static let scale = 2

    public static func write(to outDir: String, iconPath: String) -> Int32 {
        do {
            try FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
            let icon = iconPath.isEmpty ? FrameImages.genericPhone()
                : (NSImage(contentsOfFile: iconPath) ?? FrameImages.genericPhone())
            for (name, appearanceName, back) in [
                ("light", NSAppearance.Name.aqua, CGColor(red: 0xC9 / 255.0, green: 0xD6 / 255.0, blue: 0xE3 / 255.0, alpha: 1)),
                ("dark", NSAppearance.Name.darkAqua, CGColor(red: 0x20 / 255.0, green: 0x2A / 255.0, blue: 0x36 / 255.0, alpha: 1)),
            ] {
                guard let appearance = NSAppearance(named: appearanceName) else { throw PreviewError("no \(name) appearance") }
                let png = try picture(icon: icon, appearance: appearance, backdrop: back)
                try png.write(to: URL(fileURLWithPath: (outDir as NSString).appendingPathComponent("splash-preview-\(name).png")))
            }
            return 0
        } catch {
            FileHandle.standardError.write(Data("splash preview: \(error)\n".utf8))
            return 1
        }
    }

    struct PreviewError: Error, CustomStringConvertible {
        let description: String
        init(_ d: String) { description = d }
    }

    /// One picture: ROOM × ROOM points at SCALE, the splash in the middle, the ring a third of a turn on.
    static func picture(icon: NSImage, appearance: NSAppearance, backdrop: CGColor) throws -> Data {
        let px = Int(room) * scale
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw PreviewError("no bitmap")
        }
        ctx.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        ctx.setFillColor(backdrop)
        ctx.fill(CGRect(x: 0, y: 0, width: room, height: room))
        // y down, as the view
        ctx.translateBy(x: 0, y: room)
        ctx.scaleBy(x: 1, y: -1)
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        appearance.performAsCurrentDrawingAppearance {
            SplashArt.draw(ctx, centre: CGPoint(x: room / 2, y: room / 2), icon: icon,
                           arcStart: SplashLook.arcStart(elapsed: SplashLook.turnSeconds / 3),
                           colours: SplashArt.colours(appearance))
        }
        NSGraphicsContext.current = previous
        guard let image = ctx.makeImage(),
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw PreviewError("no PNG")
        }
        return data
    }
}
