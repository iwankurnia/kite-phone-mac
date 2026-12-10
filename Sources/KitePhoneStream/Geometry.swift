// Where things are: the picture in its view, a view point as a frame pixel (scrcpy screen.c
// sc_screen_convert_window_to_frame_coords), wheel and trackpad scrolls as scrcpy's scroll amounts, and the
// window's picture area as the size the flex display is asked for.
import CoreGraphics
import Foundation
import KitePhoneCore

public enum Geometry {
    /// The picture's rectangle in a view of `bounds` (top-left origin): the frame scaled to fit, centred
    /// (scrcpy's letterbox render fit; AVLayerVideoGravity.resizeAspect).
    public static func fitRect(frame: CGSize, in bounds: CGSize) -> CGRect {
        guard frame.width > 0, frame.height > 0, bounds.width > 0, bounds.height > 0 else {
            return CGRect(origin: .zero, size: bounds)
        }
        let scale = min(bounds.width / frame.width, bounds.height / frame.height)
        let w = frame.width * scale, h = frame.height * scale
        return CGRect(x: (bounds.width - w) / 2, y: (bounds.height - h) / 2, width: w, height: h)
    }

    /// A point in the view (top-left origin, points) as a pixel of the video frame. Points outside the picture
    /// map outside the frame (the server ignores them), as scrcpy does.
    public static func framePoint(_ p: CGPoint, viewSize: CGSize, frameSize: CGSize) -> (x: Int32, y: Int32) {
        let r = fitRect(frame: frameSize, in: viewSize)
        guard r.width > 0, r.height > 0 else { return (0, 0) }
        let x = (p.x - r.minX) * frameSize.width / r.width
        let y = (p.y - r.minY) * frameSize.height / r.height
        return (Int32(clamping: Int((x).rounded(.down))), Int32(clamping: Int((y).rounded(.down))))
    }

    /// The position message for a view point, or nil before the frame size is known.
    public static func position(_ p: CGPoint, viewSize: CGSize, frameWidth: Int, frameHeight: Int) -> ControlPosition? {
        guard frameWidth > 0, frameHeight > 0, frameWidth <= 0xFFFF, frameHeight <= 0xFFFF else { return nil }
        let (x, y) = framePoint(p, viewSize: viewSize, frameSize: CGSize(width: frameWidth, height: frameHeight))
        return ControlPosition(x: x, y: y, width: UInt16(frameWidth), height: UInt16(frameHeight))
    }

    /// NSEvent scrolling deltas as scrcpy's scroll amounts (SDL's wheel event as scrcpy reads it: x is the
    /// negated horizontal delta, y the vertical one; one unit = one notch). A mouse wheel's deltas are notches
    /// already. A trackpad's precise deltas are points: SDL takes ten points as a notch, but Android scrolls a
    /// notch by its vertical scroll factor (64 dp on most phones), so content ran about six times faster than the
    /// fingers ("scroll moves the screen too much", owner, 2026-12-11). With one dp a point (follow mode), a
    /// point / 64 keeps the page under the fingers. (96 felt too short once the Mac's momentum was dropped.)
    public static let trackpadPointsPerNotch: CGFloat = 64

    /// The share of the Mac's momentum (the glide after the fingers lift) sent on to the phone.
    public static let momentumShare: CGFloat = 0.4

    public static func scrollAmount(deltaX: CGFloat, deltaY: CGFloat, precise: Bool) -> (h: Float, v: Float) {
        let k: CGFloat = precise ? 1 / trackpadPointsPerNotch : 1
        func clamp(_ v: CGFloat) -> Float { Float(min(max(v, -16), 16)) }
        return (clamp(-deltaX * k), clamp(deltaY * k))
    }

    /// The picture area in points as the display size asked for in pixels (Windows/KiteOS follow_display:
    /// one dp a point at the screen's scale, so pixels = points × backingScaleFactor).
    /// Both sides shrink together so the long one is at most MAXSIDE: the display keeps the window's shape.
    public static func displayPixels(points: CGSize, scale: CGFloat,
                                     maxSide: Int = PhoneResolution.maxSide) -> (width: UInt16, height: UInt16)? {
        var fw = points.width * scale, fh = points.height * scale
        let long = max(fw, fh)
        if maxSide > 0, long > CGFloat(maxSide) {
            let k = CGFloat(maxSide) / long
            fw *= k
            fh *= k
        }
        let w = Int(fw.rounded()), h = Int(fh.rounded())
        guard w >= 1, h >= 1 else { return nil }
        return (UInt16(min(w, 0xFFFF)), UInt16(min(h, 0xFFFF)))
    }

    /// A picture area kept at the picture's aspect ratio as the window is resized (phone-size mode): the side
    /// the person drags more leads, the other follows.
    public static func keepAspect(_ proposed: CGSize, current: CGSize, aspect: CGSize, minWidth: CGFloat) -> CGSize {
        guard aspect.width > 0, aspect.height > 0 else { return proposed }
        let ratio = aspect.height / aspect.width
        let dw = abs(proposed.width - current.width), dh = abs(proposed.height - current.height)
        var w = dw >= dh ? proposed.width : proposed.height / ratio
        w = max(w, minWidth)
        return CGSize(width: w.rounded(), height: (w * ratio).rounded())
    }
}

/// One direction per trackpad gesture: the first few points of a gesture decide vertical or horizontal, and the
/// rest of it (and its momentum) moves only that way, so a sideways swipe no longer scrolls up or down too
/// (owner, 2026-12-11). A new gesture (its phase "began" or "may begin") decides again. Mouse wheels pass as they are.
public struct ScrollAxisLock: Equatable, Sendable {
    public enum Axis: Equatable, Sendable { case undecided, horizontal, vertical }

    /// Points of travel (both axes together) before the direction is decided; until then nothing is sent.
    public static let decideAfter: CGFloat = 3

    public private(set) var axis: Axis = .undecided
    private var sumX: CGFloat = 0
    private var sumY: CGFloat = 0

    public init() {}

    public mutating func filter(dx: CGFloat, dy: CGFloat, began: Bool, precise: Bool) -> (dx: CGFloat, dy: CGFloat) {
        guard precise else { return (dx, dy) }
        if began { self = ScrollAxisLock() }
        if axis == .undecided {
            sumX += dx
            sumY += dy
            guard abs(sumX) + abs(sumY) >= Self.decideAfter else { return (0, 0) }
            axis = abs(sumX) > abs(sumY) ? .horizontal : .vertical
            // what was held back while deciding goes with this step
            let (x, y) = (sumX, sumY)
            return axis == .horizontal ? (x, 0) : (0, y)
        }
        return axis == .horizontal ? (dx, 0) : (0, dy)
    }
}
