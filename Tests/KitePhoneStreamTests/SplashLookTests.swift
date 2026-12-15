// The launch splash's measures (KiteOS kite-phone-splash's numbers; the Windows edition's SplashLook tests) and its
// off-screen picture (build.sh's splash preview).
import AppKit
import Foundation
import Testing
@testable import KitePhoneStream

@Suite struct SplashLookTests {
    init() { TestHome.setUp() }

    @Test func kiteOSNumbers() {
        #expect(SplashLook.icon == 96 && SplashLook.ring == 62 && SplashLook.line == 3.5)
        #expect(SplashLook.disc == 71 && SplashLook.shadow == 8)
        #expect(SplashLook.side == 162)                              // 2 × (71 + 8 + 2)
        #expect(SplashLook.turnSeconds == 1.1 && abs(SplashLook.arc - 0.6 * Double.pi) < 1e-12)
        #expect(SplashLook.discOpacity == 0.96 && SplashLook.trackOpacity == 0.14)
        // the shadow and the disc fit in the square, the drop included
        let outer = SplashLook.shadowRing(SplashLook.shadow).radius + SplashLook.shadowDrop
        #expect(outer <= SplashLook.side / 2)
    }

    @Test func thirtyFramesASecondFifteenInLowPowerMode() {
        #expect(SplashLook.frameRate(lowPower: false) == 30)
        #expect(SplashLook.frameRate(lowPower: true) == 15)
    }

    @Test func shadowDarkensInwards() {
        let outside = SplashLook.shadowRing(SplashLook.shadow), inside = SplashLook.shadowRing(1)
        #expect(outside.radius == 79 && inside.radius == 72)
        #expect(abs(outside.opacity - 0.0055) < 1e-9 && abs(inside.opacity - 0.044) < 1e-9)
        #expect(outside.opacity < inside.opacity)
    }

    /// The same angle, a whole turn apart or not.
    private func near(_ a: Double, _ b: Double) -> Bool {
        let d = abs(a - b).truncatingRemainder(dividingBy: 2 * Double.pi)
        return min(d, 2 * Double.pi - d) < 1e-9
    }

    @Test func arcTurnsOnceInATurnFromTheTop() {
        let top = -Double.pi / 2
        #expect(near(SplashLook.arcStart(elapsed: 0), top))
        #expect(near(SplashLook.arcStart(elapsed: SplashLook.turnSeconds), top))
        #expect(near(SplashLook.arcStart(elapsed: SplashLook.turnSeconds / 4), 0))           // a quarter: the right
        #expect(near(SplashLook.arcStart(elapsed: SplashLook.turnSeconds / 2), Double.pi / 2))
        for t in stride(from: 0.0, through: 10, by: 0.37) {
            let a = SplashLook.arcStart(elapsed: t)
            #expect(a >= 0 && a < 2 * Double.pi)
        }
        #expect(near(SplashLook.arcStart(elapsed: -3), top))                                 // never before it came
    }

    @Test func splashCentredOnThePictureArea() {
        // a 410 × 928 pt window (900 of picture under a 28 pt bar) at (100, 50): the picture's centre is
        // (305, 50 + 450) in AppKit's y-up screen points
        let o = SplashLook.origin(windowFrame: CGRect(x: 100, y: 50, width: 410, height: 928), bar: 28)
        #expect(o == CGPoint(x: 305 - 81, y: 500 - 81))
        #expect(SplashLook.origin(windowFrame: CGRect(x: 0, y: 0, width: 300, height: 10), bar: 28)
                == CGPoint(x: 150 - 81, y: -81))
        // half points are rounded: no blurred edge
        let odd = SplashLook.origin(windowFrame: CGRect(x: 0.5, y: 0, width: 301, height: 529), bar: 28)
        #expect(odd.x == odd.x.rounded() && odd.y == odd.y.rounded())
    }

    @MainActor @Test func previewPicturesLightAndDark() throws {
        let dir = (TestHome.path as NSString).appendingPathComponent("splash-\(UUID().uuidString)")
        #expect(SplashPreview.write(to: dir, iconPath: "") == 0)
        for name in ["light", "dark"] {
            let path = (dir as NSString).appendingPathComponent("splash-preview-\(name).png")
            let rep = try #require(NSBitmapImageRep(data: try Data(contentsOf: URL(fileURLWithPath: path))))
            #expect(rep.pixelsWide == 480 && rep.pixelsHigh == 480)            // 240 pt at 2x
        }
        try? FileManager.default.removeItem(atPath: dir)
    }
}
