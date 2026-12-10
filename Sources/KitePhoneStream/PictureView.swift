// The picture area of a phone window: an AVSampleBufferDisplayLayer (hardware decode and display) and the
// mouse, trackpad and keyboard events over it, handed to the frame (which speaks scrcpy's control protocol).
import AppKit
import AVFoundation

@MainActor
protocol PictureInput: AnyObject {
    func pictureMouse(_ event: NSEvent, kind: PictureView.MouseKind, at point: CGPoint)
    func pictureScroll(_ event: NSEvent, at point: CGPoint)
    func pictureKeyDown(_ event: NSEvent) -> Bool
    func pictureKeyUp(_ event: NSEvent)
    func pictureFlagsChanged(_ event: NSEvent)
    /// A ⌘ key equivalent while the picture has the keys: true when used.
    func pictureKeyEquivalent(_ event: NSEvent) -> Bool
    func pictureResized()
}

final class PictureView: NSView {
    enum MouseKind { case down, dragged, up, moved, rightDown, rightUp, otherDown, otherUp }

    let displayLayer = AVSampleBufferDisplayLayer()
    weak var input: PictureInput?
    private var tracking: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        displayLayer.videoGravity = .resizeAspect
        displayLayer.backgroundColor = CGColor.clear
        // no implicit animations when the window is resized
        displayLayer.actions = ["bounds": NSNull(), "position": NSNull(), "frame": NSNull(), "contents": NSNull()]
        layer?.addSublayer(displayLayer)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Phone app")
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        // the window's own background around the picture (Windows: SolidBackgroundFillColorBase)
        var colour = CGColor.black
        effectiveAppearance.performAsCurrentDrawingAppearance {
            colour = NSColor.windowBackgroundColor.cgColor
        }
        layer?.backgroundColor = colour
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        displayLayer.frame = bounds
        CATransaction.commit()
    }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize != frame.size
        super.setFrameSize(newSize)
        if changed { input?.pictureResized() }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        displayLayer.contentsScale = window?.backingScaleFactor ?? 2
        input?.pictureResized()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self,
                               userInfo: nil)
        addTrackingArea(t)
        tracking = t
    }

    private func point(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        input?.pictureMouse(event, kind: .down, at: point(event))
    }
    override func mouseDragged(with event: NSEvent) { input?.pictureMouse(event, kind: .dragged, at: point(event)) }
    override func mouseUp(with event: NSEvent) { input?.pictureMouse(event, kind: .up, at: point(event)) }
    override func mouseMoved(with event: NSEvent) { input?.pictureMouse(event, kind: .moved, at: point(event)) }
    override func rightMouseDown(with event: NSEvent) { input?.pictureMouse(event, kind: .rightDown, at: point(event)) }
    override func rightMouseUp(with event: NSEvent) { input?.pictureMouse(event, kind: .rightUp, at: point(event)) }
    override func otherMouseDown(with event: NSEvent) { input?.pictureMouse(event, kind: .otherDown, at: point(event)) }
    override func otherMouseUp(with event: NSEvent) { input?.pictureMouse(event, kind: .otherUp, at: point(event)) }
    override func scrollWheel(with event: NSEvent) { input?.pictureScroll(event, at: point(event)) }
    override func keyDown(with event: NSEvent) {
        if input?.pictureKeyDown(event) != true { super.keyDown(with: event) }
    }
    override func keyUp(with event: NSEvent) { input?.pictureKeyUp(event) }
    override func flagsChanged(with event: NSEvent) { input?.pictureFlagsChanged(event) }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if window?.firstResponder === self, input?.pictureKeyEquivalent(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }
    // a right click is Android's Back, never a context menu
    override func menu(for event: NSEvent) -> NSMenu? { nil }
}
