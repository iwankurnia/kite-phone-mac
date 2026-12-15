// The launch splash's measures (KiteOS kite-phone-splash, kite-phone 1.3.10; the Windows edition's Core/SplashLook.cs;
// owner, 2026-12-15: "show loading only with app icon"): while the phone starts an app, only its icon on a round
// backdrop with a ring turning round it, and no window around it. Pure numbers here (the tests check them);
// LaunchSplash.swift draws them.
import CoreGraphics
import Foundation

public enum SplashLook {
    /// The icon, in points (KiteOS ICON).
    public static let icon: CGFloat = 96
    /// The ring's radius round the icon, and its width (KiteOS RING, LINE).
    public static let ring: CGFloat = 62
    public static let line: CGFloat = 3.5
    /// The round backdrop, so the icon reads on any window or wallpaper (KiteOS DISC = RING + 9).
    public static let disc: CGFloat = ring + 9
    /// Its soft shadow, in rings of one point (KiteOS SHADOW), drawn this far below the disc.
    public static let shadow = 8
    public static let shadowDrop: CGFloat = 1.5
    /// The square the splash takes: the disc, its shadow and 2 pt to spare (KiteOS SIDE).
    public static let side: CGFloat = 2 * (disc + CGFloat(shadow) + 2)
    /// One turn of the ring, in seconds (KiteOS TURN_S).
    public static let turnSeconds = 1.1
    /// The turning part of the ring, in radians (KiteOS ARC: 0.6 π).
    public static let arc = Double.pi * 0.6
    /// The disc in the theme's base colour at 96 %, the ring's track in the text colour at 14 %.
    public static let discOpacity: CGFloat = 0.96
    public static let trackOpacity: CGFloat = 0.14

    /// KiteOS frame_ms: 30 frames a second, 15 in Battery saver (on the Mac: Low Power Mode); it is up a second or
    /// two.
    public static func frameRate(lowPower: Bool) -> Int { lowPower ? 15 : 30 }

    /// The shadow's ring I (shadow down to 1): its radius and how dark it is (black at that opacity), drawn from the
    /// outside in (KiteOS draw).
    public static func shadowRing(_ i: Int) -> (radius: CGFloat, opacity: CGFloat) {
        (disc + CGFloat(i), 0.044 * CGFloat(shadow - i + 1) / CGFloat(shadow))
    }

    /// Where the turning arc starts ELAPSED seconds after the splash came, in radians, with y growing downwards (as
    /// cairo's angles): from the top of the ring, one turn in turnSeconds, clockwise; the arc ends `arc` further on.
    /// Kept within 0..<2π.
    public static func arcStart(elapsed: Double) -> Double {
        let turns = max(0, elapsed) / turnSeconds
        let a = (turns - turns.rounded(.down)) * 2 * Double.pi - Double.pi / 2
        return a < 0 ? a + 2 * Double.pi : a
    }

    /// Where the splash goes (its bottom-left corner, AppKit's screen points, y up) so that the app's window opens
    /// centred on its icon: the centre of the picture area of a window whose FRAME has a title bar of BAR at its top.
    public static func origin(windowFrame f: CGRect, bar: CGFloat) -> CGPoint {
        let cx = f.midX
        let cy = f.minY + max(0, f.height - bar) / 2
        return CGPoint(x: (cx - side / 2).rounded(), y: (cy - side / 2).rounded())
    }
}
