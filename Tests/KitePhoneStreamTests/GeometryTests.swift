// Coordinate mapping, scrolls, the flex display size, the phone-size aspect.
import CoreGraphics
import Testing
@testable import KitePhoneStream

@Suite struct GeometryTests {
    init() { TestHome.setUp() }

    @Test func fitRectLetterboxes() {
        // a 1080×2400 frame in a 500×800 view: height leads (scale 1/3)
        let r = Geometry.fitRect(frame: CGSize(width: 1080, height: 2400), in: CGSize(width: 500, height: 800))
        #expect(abs(r.width - 360) < 0.001 && abs(r.height - 800) < 0.001)
        #expect(abs(r.minX - 70) < 0.001 && r.minY == 0)
    }

    @Test func framePoint() {
        let view = CGSize(width: 540, height: 1200), frame = CGSize(width: 1080, height: 2400)
        let p = Geometry.framePoint(CGPoint(x: 270, y: 600), viewSize: view, frameSize: frame)
        #expect(p.x == 540 && p.y == 1200)
        let corner = Geometry.framePoint(CGPoint(x: 0, y: 0), viewSize: view, frameSize: frame)
        #expect(corner.x == 0 && corner.y == 0)
        // in the letterbox: outside the frame (the server drops it)
        let side = Geometry.framePoint(CGPoint(x: 10, y: 400), viewSize: CGSize(width: 500, height: 800), frameSize: frame)
        #expect(side.x < 0)
    }

    @Test func position() {
        let pos = Geometry.position(CGPoint(x: 100, y: 50), viewSize: CGSize(width: 200, height: 100), frameWidth: 400,
                                    frameHeight: 200)
        #expect(pos == ControlPosition(x: 200, y: 100, width: 400, height: 200))
        #expect(Geometry.position(.zero, viewSize: CGSize(width: 1, height: 1), frameWidth: 0, frameHeight: 0) == nil)
    }

    @Test func scroll() {
        let wheel = Geometry.scrollAmount(deltaX: 0, deltaY: 1, precise: false)
        #expect(wheel.h == 0 && wheel.v == 1)
        let pad = Geometry.scrollAmount(deltaX: 32, deltaY: -64, precise: true)
        #expect(pad.h == -0.5 && pad.v == -1)
        let huge = Geometry.scrollAmount(deltaX: 0, deltaY: 100, precise: false)
        #expect(huge.v == 16)
    }

    @Test func displayPixels() {
        let px = Geometry.displayPixels(points: CGSize(width: 400, height: 820), scale: 2)
        #expect(px?.width == 800 && px?.height == 1640)
        #expect(Geometry.displayPixels(points: .zero, scale: 2) == nil)
        // full screen on a 15-inch MacBook Air at 1.4: 2058×1292 shrinks to 1920×1206, keeping its shape
        let full = Geometry.displayPixels(points: CGSize(width: 1470, height: 923), scale: 1.4)
        #expect(full?.width == 1920 && full?.height == 1206)
    }

    @Test func keepAspect() {
        let aspect = CGSize(width: 1080, height: 2400)
        let current = CGSize(width: 360, height: 800)
        // dragging the side: width leads
        let a = Geometry.keepAspect(CGSize(width: 450, height: 800), current: current, aspect: aspect, minWidth: 240)
        #expect(a == CGSize(width: 450, height: 1000))
        // dragging the bottom: height leads
        let b = Geometry.keepAspect(CGSize(width: 360, height: 1000), current: current, aspect: aspect, minWidth: 240)
        #expect(b == CGSize(width: 450, height: 1000))
        // never under the smallest width
        let c = Geometry.keepAspect(CGSize(width: 100, height: 800), current: current, aspect: aspect, minWidth: 240)
        #expect(c.width == 240)
    }

    @Test func scrollAxisLock() {
        var lock = ScrollAxisLock()
        // a sideways swipe with a little vertical drift: held back until 3 points, then horizontal only
        #expect(lock.filter(dx: 1, dy: 0.5, began: true, precise: true) == (0, 0))
        let first = lock.filter(dx: 2, dy: 0.5, began: false, precise: true)
        #expect(first.dx == 3 && first.dy == 0 && lock.axis == .horizontal)
        #expect(lock.filter(dx: 4, dy: 2, began: false, precise: true) == (4, 0))
        // momentum after the fingers lift keeps the axis
        #expect(lock.filter(dx: 1, dy: 1.5, began: false, precise: true) == (1, 0))
        // the next gesture decides again
        #expect(lock.filter(dx: 0.5, dy: 5, began: true, precise: true) == (0, 5))
        #expect(lock.axis == .vertical)
        // a mouse wheel passes as it is
        #expect(lock.filter(dx: 1, dy: 1, began: false, precise: false) == (1, 1))
    }
}
