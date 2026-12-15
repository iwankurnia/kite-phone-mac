// The phone window's title bar and splash, as KiteOS's kite-decor and kite-phone-splash draw them and the
// Windows edition's Win/AppFrames.cs ports them, in the Mac's look:
//
//   title bar: [● ● ●] [Back] [icon] Title ............. [Quality] [Keys] [Fit] [Full screen]
//     The Mac's own close, minimise and zoom sit where they always are, at the left; Back follows them
//     (kite-decor: Back at the bar's left edge), then the app's icon (16 pt) and its name. At the right the
//     fit switch (not on the phone's own screen), then full screen (kite-decor: "a phone window's full screen
//     comes left of minimise, its fit switch last" — the Mac keeps minimise at the left). Keys (a keyboard, filled
//     while mapped keys are on) opens a small menu: Mapped Keys ⌃⌘K, Edit Keys… (KeyEditorView). Quality (a gauge,
//     left of Keys, as kite-decor) opens the picture quality menu: 100 % to 50 %, the window's own ticked.
//   splash: KiteOS's icon-only splash (owner, 2026-12-15): the app's icon (96 pt, or the generic phone) on a round
//     backdrop with a ring turning round it, no name; at first in a window of its own (LaunchSplash.swift) while this
//     window waits out of sight, here when the stream starts again in a window in sight. After LONGEST_S (20 s)
//     without a picture, "Could not open <name>." and a Close button.
import AppKit

@MainActor
final class TitleBarView: NSView {
    let back = TitleBarView.button(symbol: "arrow.left", fallback: "‹", tip: "Back")
    let fit = TitleBarView.button(symbol: "iphone", fallback: "▯", tip: "Phone size")
    let full = TitleBarView.button(symbol: "arrow.up.left.and.arrow.down.right", fallback: "⤢", tip: "Full screen")
    let keys = TitleBarView.button(symbol: "keyboard", fallback: "⌨", tip: "Keys")
    let quality = TitleBarView.button(symbol: "gauge.with.dots.needle.67percent", fallback: "◔", tip: "Picture quality")
    let icon = NSImageView()
    let title = NSTextField(labelWithString: "")
    /// Room left for the traffic lights (measured from the window's own buttons).
    var leading: CGFloat = 78 { didSet { needsLayout = true } }
    var showsFit = true { didSet { fit.isHidden = !showsFit; needsLayout = true } }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        icon.imageScaling = .scaleProportionallyUpOrDown
        title.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        title.lineBreakMode = .byTruncatingTail
        title.cell?.truncatesLastVisibleLine = true
        title.textColor = .labelColor
        for v in [back, icon, title, quality, keys, fit, full] as [NSView] { addSubview(v) }
        setAccessibilityRole(.toolbar)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        var colour = CGColor.black
        effectiveAppearance.performAsCurrentDrawingAppearance { colour = NSColor.windowBackgroundColor.cgColor }
        layer?.backgroundColor = colour
    }

    // the bar moves the window, like the Mac's own title bar
    override var mouseDownCanMoveWindow: Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            // the person's choice in System Settings › Desktop & Dock: zoom or minimise
            let action = UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") ?? "Maximize"
            if action == "Minimize" { window?.performMiniaturize(nil) } else if action != "None" { window?.performZoom(nil) }
        } else {
            window?.performDrag(with: event)
        }
    }

    static func button(symbol: String, fallback: String, tip: String) -> NSButton {
        let b: NSButton
        if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip) {
            b = NSButton(image: image, target: nil, action: nil)
            b.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
        } else {
            b = NSButton(title: fallback, target: nil, action: nil)
        }
        b.bezelStyle = .accessoryBarAction
        b.showsBorderOnlyWhileMouseInside = true
        b.toolTip = tip
        b.setAccessibilityLabel(tip)
        b.refusesFirstResponder = true
        b.contentTintColor = .secondaryLabelColor
        return b
    }

    func setSymbol(_ b: NSButton, symbol: String, tip: String) {
        if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip) { b.image = image }
        b.toolTip = tip
        b.setAccessibilityLabel(tip)
    }

    private var active = true
    /// Mapped keys on: the keyboard button filled, in the accent colour.
    var keysOn = false { didSet { showKeys() } }

    /// Active window: full-strength text; inactive: the quieter colour (kite-decor / Windows OnActive).
    func setActive(_ active: Bool) {
        self.active = active
        title.textColor = active ? .labelColor : .tertiaryLabelColor
        for b in [back, quality, fit, full] { b.contentTintColor = active ? .secondaryLabelColor : .tertiaryLabelColor }
        icon.alphaValue = active ? 1 : 0.6
        showKeys()
    }

    private func showKeys() {
        let tip = keysOn ? "Keys: mapped keys are on" : "Keys: mapped keys are off"
        setSymbol(keys, symbol: keysOn ? "keyboard.fill" : "keyboard", tip: tip)
        keys.contentTintColor = keysOn ? (active ? .controlAccentColor : .tertiaryLabelColor)
            : (active ? .secondaryLabelColor : .tertiaryLabelColor)
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        let bw: CGFloat = 28, bh: CGFloat = 22
        var x = leading
        back.frame = CGRect(x: x, y: (h - bh) / 2, width: bw, height: bh)
        x += bw + 6
        icon.frame = CGRect(x: x, y: (h - 16) / 2, width: 16, height: 16)
        x += 16 + 8
        var right = bounds.width - 8
        full.frame = CGRect(x: right - bw, y: (h - bh) / 2, width: bw, height: bh)
        right -= bw + 2
        if showsFit {
            fit.frame = CGRect(x: right - bw, y: (h - bh) / 2, width: bw, height: bh)
            right -= bw + 2
        }
        keys.frame = CGRect(x: right - bw, y: (h - bh) / 2, width: bw, height: bh)
        right -= bw + 2
        quality.frame = CGRect(x: right - bw, y: (h - bh) / 2, width: bw, height: bh)
        right -= bw + 2
        let th = title.intrinsicContentSize.height
        title.frame = CGRect(x: x, y: (h - th) / 2, width: max(0, right - 6 - x), height: th)
    }
}

@MainActor
final class SplashView: NSView {
    /// KiteOS's icon-only splash (LaunchSplash.swift's disc), for a window already in sight: when the stream starts
    /// again in it (another fit, quality or codec) and when it could not open.
    let disc = SplashDiscView(frame: NSRect(x: 0, y: 0, width: SplashLook.side, height: SplashLook.side))
    let failure = NSTextField(wrappingLabelWithString: "")
    let close = NSButton(title: "Close", target: nil, action: nil)
    private(set) var failed = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        failure.alignment = .center
        failure.textColor = .secondaryLabelColor
        failure.isHidden = true
        close.bezelStyle = .push
        close.isHidden = true
        close.keyEquivalent = "\r"
        for v in [disc, failure, close] as [NSView] { addSubview(v) }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        var colour = CGColor.black
        effectiveAppearance.performAsCurrentDrawingAppearance { colour = NSColor.windowBackgroundColor.cgColor }
        layer?.backgroundColor = colour
    }

    /// The icon, the ring not turning yet (the window is out of sight behind the launch splash).
    func prepare(image: NSImage) {
        failed = false
        disc.stop()
        disc.icon = image
        failure.isHidden = true
        close.isHidden = true
        needsLayout = true
    }

    /// In sight: the icon with the ring turning (FPS frames a second).
    func reset(image: NSImage, framesPerSecond fps: Int) {
        prepare(image: image)
        disc.start(framesPerSecond: fps)
    }

    /// kite-phone-splash after LONGEST_S: the icon without its ring, "Could not open <name>." and Close.
    func showFailure(title: String) {
        failed = true
        disc.stop()
        failure.stringValue = "Could not open \(title)."
        failure.isHidden = false
        close.isHidden = false
        needsLayout = true
    }

    func stop() { disc.stop() }

    override func layout() {
        super.layout()
        let w = bounds.width, side = SplashLook.side
        let failH: CGFloat = failed ? failure.cell?.cellSize(forBounds: CGRect(x: 0, y: 0, width: max(40, w - 40),
                                                                              height: 400)).height ?? 18 : 0
        let parts = side + (failed ? 12 + failH + 16 + 30 : 0)
        var y = max(0, (bounds.height - parts) / 2)
        disc.frame = CGRect(x: ((w - side) / 2).rounded(), y: y.rounded(), width: side, height: side)
        y += side
        if failed {
            y += 12
            failure.frame = CGRect(x: 20, y: y, width: max(0, w - 40), height: failH)
            y += failH + 16
            let cw = max(96, close.intrinsicContentSize.width + 24)
            close.frame = CGRect(x: (w - cw) / 2, y: y, width: cw, height: 30)
        }
    }
}

enum FrameImages {
    /// The app's icon from its PNG, or the generic phone (KiteOS/Windows GenericPhone).
    @MainActor
    static func appIcon(_ png: String) -> NSImage {
        if !png.isEmpty, let image = NSImage(contentsOfFile: png), image.isValid { return image }
        return genericPhone()
    }

    @MainActor
    static func genericPhone() -> NSImage {
        let config = NSImage.SymbolConfiguration(pointSize: 72, weight: .light)
            .applying(.init(hierarchicalColor: .secondaryLabelColor))
        if let symbol = NSImage(systemSymbolName: "iphone", accessibilityDescription: "Phone")?
            .withSymbolConfiguration(config) {
            return symbol
        }
        return NSImage(size: NSSize(width: 96, height: 96))
    }
}
