// One window per phone app (or the phone's own screen): KiteOS's kite-phone-splash + kite-decor's phone
// buttons + kite-phone-keys, the Windows edition's Win/AppFrames.cs and PhoneKeys.cs, with the picture and
// the input of our own scrcpy client (StreamSession) instead of an adopted scrcpy window.
//
// Input (scrcpy's defaults, input_manager.c, mouse_sdk.c, keyboard_sdk.c with --raw-key-events):
//   left button      the mouse pointer (SC_POINTER_ID_MOUSE), down / move / up; hover moves when no button
//   right button     BACK_OR_SCREEN_ON          middle button   HOME
//   button 4         APP_SWITCH                 button 5        expand the notification panel
//   wheel/trackpad   INJECT_SCROLL_EVENT
//   keys             INJECT_KEYCODE with the meta state, every key (PhoneKeymap decides the exceptions:
//                    ↑/↓ one wheel step, ⌥↑/⌥↓ the arrows, ⌘[ Back, ⌘C/⌘X/⌘A the phone's Ctrl+C/X/A, ⌘V the Mac's text pasted
//                    (SET_CLIPBOARD paste=true, scrcpy's MOD+v), other ⌘ keys the Mac's own, ⌘W closes)
//   mapped keys      first, while on (Keymap, KeyPlanner, TouchPlayer): a mapped key without ⌘/⌃/⌥ plays its
//                    touches and goes no further; ⌃⌘K switches them on and off; the title bar's keyboard button
//                    has the switch and Edit Keys… (KeyEditorView over the picture)
import AppKit
import AVFoundation
import KitePhoneCore

@MainActor
final class StreamFrame: NSObject, AppFrame, NSWindowDelegate, PictureInput {
    /// kite-phone-splash LONGEST_S
    static let longestSeconds: TimeInterval = 20
    /// The flex display follows the window ~200 ms after the resizing stops (the server debounces too).
    static let resizeDebounce: TimeInterval = 0.2
    static let minFollowWidth: CGFloat = 320
    static let minPhoneWidth: CGFloat = 240

    private(set) var request: StreamRequest
    let window: NSWindow
    private let root = FrameRootView()
    private let bar = TitleBarView()
    private let picture = PictureView()
    private let splash = SplashView()
    private var session: StreamSession?
    private var barHeight: CGFloat = 28
    private var fitIsPhone: Bool
    private var closed = false
    private var programmaticClose = false
    private var started = false
    private var fullScreen = false
    private var splashTimer: Timer?
    private var resizeTimer: Timer?
    private var backTimer: Timer?                       // BackCheck, once, a moment after the last Back
    /// The icon-only launch splash in this window's place, while the window waits out of sight for its first picture.
    private var launch: LaunchSplash?
    private var lastResize: (UInt16, UInt16)?
    private var frameW = 0
    private var frameH = 0

    // input state
    private var mouseButtons: UInt32 = 0
    private var heldKeys: [UInt16: UInt32] = [:]        // Mac key code → Android key code sent down
    private var repeatCounts: [UInt16: UInt32] = [:]
    private var consumedKeys: Set<UInt16> = []          // handled at key-down (⌘ shortcuts, Back): no key-up
    private var wheelKey: UInt16?
    private var wheelTimer: Timer?
    private var axisLock = ScrollAxisLock()

    // mapped keys
    private var planner = KeyPlanner()
    private lazy var player: TouchPlayer = {
        let p = TouchPlayer(send: { [weak self] msg in
            guard let self, self.started, !self.closed else { return }
            self.session?.send(msg)
        }, frameSize: { [weak self] in self?.session?.frameSize ?? (0, 0) })
        p.onMacroFinished = { [weak self] i in self?.planner.macroFinished(i) }
        return p
    }()
    private var editor: KeyEditorView?
    private let note = KeyNoteView()
    /// The keymap's name: the app's package, or the phone's own screen.
    private var keysKey: String { request.package ?? KeymapStore.screenKey }

    var appId: String { request.appId }
    var isOpen: Bool { !closed }
    var onStarted: (@MainActor () -> Void)?
    var onFps: (@MainActor (Int) -> Void)?
    var onEnded: (@MainActor (StreamEnd) -> Void)?
    var onFitPressed: (@MainActor () -> Void)?
    var onQualityChosen: (@MainActor (Int) -> Void)?
    var onDisplayId: (@MainActor (Int) -> Void)?

    init(request: StreamRequest, screen: NSScreen?) {
        self.request = request
        self.fitIsPhone = request.fitIsPhone
        window = FrameWindow(contentRect: NSRect(x: 0, y: 0, width: max(1, request.windowWidth), height: max(1, request.windowHeight)),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        super.init()
        window.isReleasedWhenClosed = false
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.title = request.title              // the Window menu, Mission Control, the Dock's window list
        window.identifier = NSUserInterfaceItemIdentifier(request.appId)
        window.tabbingMode = .disallowed
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.backgroundColor = .windowBackgroundColor
        window.delegate = self
        window.contentView = root
        root.bar = bar
        root.picture = picture
        root.splash = splash
        root.addSubview(picture)
        root.addSubview(splash)
        root.addSubview(bar)
        root.addSubview(note)
        picture.input = self

        bar.back.target = self; bar.back.action = #selector(backPressed)
        bar.fit.target = self; bar.fit.action = #selector(fitPressed)
        bar.full.target = self; bar.full.action = #selector(fullPressed)
        bar.keys.target = self; bar.keys.action = #selector(keysPressed)
        bar.quality.target = self; bar.quality.action = #selector(qualityPressed)
        splash.close.target = self; splash.close.action = #selector(closeByUser)
        applyTitle()
        bar.showsFit = request.showFit
        showFit()
        showQuality()
        measureBar()
        place(on: screen)
        loadKeys()
        window.makeFirstResponder(picture)
        Log.write("stream", "\(request.appId): window \(request.windowWidth)x\(request.windowHeight) pt" +
                  "\(request.flex ? ", follows the window" : ", phone size")")
    }

    // ---------------------------------------------------------------- opening

    /// The Mac's title bar height (traffic lights centred in it): our bar takes the same band.
    private func measureBar() {
        let total = window.frame.height
        let layout = window.contentLayoutRect.height
        let h = total - layout
        barHeight = h > 10 && h < 80 ? h.rounded() : 28
        root.barHeight = barHeight
        (window as? FrameWindow)?.titleBarHeight = barHeight
        if let zoom = window.standardWindowButton(.zoomButton) {
            bar.leading = zoom.frame.maxX + 12
        }
    }

    /// The asked-for picture size plus the bar, centred on the screen's visible frame (scaled down to fit).
    private func place(on screen: NSScreen?) {
        let visible = (screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var w = CGFloat(max(1, request.windowWidth)), h = CGFloat(max(1, request.windowHeight))
        let room = CGSize(width: visible.width, height: visible.height - barHeight)
        if w > room.width || h > room.height {
            let k = min(room.width / w, room.height / h)
            w = (w * k).rounded(.down); h = (h * k).rounded(.down)
        }
        let minW = request.flex ? Self.minFollowWidth : Self.minPhoneWidth
        window.contentMinSize = NSSize(width: min(minW, w), height: barHeight + 160)
        window.setContentSize(NSSize(width: w, height: h + barHeight))
        let size = window.frame.size
        window.setFrameOrigin(NSPoint(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2))
    }

    /// KiteOS kite-phone-splash (owner, 2026-12-15: "show loading only with app icon"): the window comes in out of
    /// sight (fully transparent, clicks passing through, but placed, key and drawn, so ⌘W and the Dock work as
    /// always and the picture starts as usual), and the icon-only splash stands in for it, centred where the picture
    /// will be: the window opens centred on the icon. The first picture (or giving up) brings the window into sight.
    func show() {
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.makeKeyAndOrderFront(nil)
        showLaunchSplash()
        startSession()
    }

    private var splashFps: Int { SplashLook.frameRate(lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled) }

    private func showLaunchSplash() {
        let ls = LaunchSplash(icon: FrameImages.appIcon(request.iconPng))
        ls.window.setFrameOrigin(SplashLook.origin(windowFrame: window.frame, bar: barHeight))
        // a child window: always just above this one, and moved with it
        window.addChildWindow(ls.window, ordered: .above)
        ls.start(framesPerSecond: splashFps)
        launch = ls
    }

    /// The window takes the splash's place: in sight (where it was put, centred on the icon) and the splash goes.
    private func reveal() {
        guard let ls = launch else { return }
        launch = nil
        window.removeChildWindow(ls.window)
        ls.close()
        window.ignoresMouseEvents = false
        window.alphaValue = 1
    }

    private func startSession() {
        backTimer?.invalidate(); backTimer = nil
        started = false
        lastResize = nil
        frameW = 0; frameH = 0
        if launch != nil {
            // out of sight behind the launch splash: nothing turns here
            splash.isHidden = true
            splash.prepare(image: FrameImages.appIcon(request.iconPng))
        } else {
            splash.isHidden = false
            splash.reset(image: FrameImages.appIcon(request.iconPng), framesPerSecond: splashFps)
        }
        picture.displayLayer.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil)
        splashTimer?.invalidate()
        splashTimer = Timer.scheduledTimer(withTimeInterval: Self.longestSeconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.splashTimedOut() }
        }
        var cb = StreamSession.Callbacks()
        cb.onStarted = { [weak self] in self?.streamStarted() }
        cb.onFps = { [weak self] n in if self?.closed == false { self?.onFps?(n) } }
        cb.onEnded = { [weak self] log, started in self?.streamEnded(log: log, started: started) }
        cb.onDisplayId = { [weak self] n in if self?.closed == false { self?.onDisplayId?(n) } }
        cb.onFrameSize = { [weak self] w, h in self?.frameSizeChanged(w, h) }
        let s = StreamSession(request: request, layer: picture.displayLayer, callbacks: cb)
        session = s
        s.start()
    }

    // ---------------------------------------------------------------- AppFrame

    func activate() {
        guard !closed else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func close() {
        guard !closed else { return }
        programmaticClose = true
        window.close()                           // windowWillClose ends the stream, no closedByUser
    }

    func restart(_ request: StreamRequest) {
        guard !closed else { return }
        Log.write("stream", "\(request.appId): restarting")
        if let editor { closeEditor(editor.keymap) }
        releaseInput()
        session?.stop()
        session = nil
        self.request = request
        fitIsPhone = request.fitIsPhone
        bar.showsFit = request.showFit
        applyTitle()
        showFit()
        showQuality()
        let minW = request.flex ? Self.minFollowWidth : Self.minPhoneWidth
        window.contentMinSize = NSSize(width: minW, height: barHeight + 160)
        loadKeys()
        startSession()
    }

    func setFit(_ fitIsPhone: Bool) {
        self.fitIsPhone = fitIsPhone
        showFit()
    }

    // ---------------------------------------------------------------- the stream's events

    private func streamStarted() {
        guard !closed, session != nil else { return }
        started = true
        splashTimer?.invalidate()
        splashTimer = nil
        splash.stop()
        splash.isHidden = true
        reveal()
        focusInput()
        // a resize made while connecting reaches the display now
        if request.flex { scheduleResize(delay: 0) }
        onStarted?()
    }

    private func streamEnded(log: String, started: Bool) {
        guard !closed else { return }
        Log.write("stream", "\(request.appId): stream ended (\(started ? "after" : "before") the first picture)")
        session = nil
        releaseInput()
        splashTimer?.invalidate()
        splashTimer = nil
        // the agent closes the window or restarts it; until then the window says what happened. Still out of sight
        // (it ended before the first picture): the launch splash stays for the agent's retry, and gives up as usual
        // after LONGEST_S if nothing comes
        if launch != nil {
            splashTimer = Timer.scheduledTimer(withTimeInterval: Self.longestSeconds, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.splashTimedOut() }
            }
        } else {
            splash.isHidden = false
            splash.showFailure(title: request.title)
        }
        onEnded?(.ended(log: log, started: started))
    }

    private func splashTimedOut() {
        splashTimer = nil
        guard !closed, !started else { return }
        Log.write("stream", "\(request.appId): no picture after \(Int(Self.longestSeconds)) s")
        // the window comes into sight with the words, in the splash's place
        reveal()
        splash.isHidden = false
        splash.showFailure(title: request.title)
    }

    private func frameSizeChanged(_ w: Int, _ h: Int) {
        guard !closed else { return }
        frameW = w; frameH = h
        editor?.frameSize = CGSize(width: w, height: h)
        // phone-size mode: the window takes the picture's shape (exactly, and turned round on a rotation),
        // keeping its width (its height when turned) and its top-left corner
        if !request.flex && !fullScreen && !window.inLiveResize && w > 0 && h > 0 {
            let area = picture.bounds.size
            guard area.width > 0, area.height > 0 else { return }
            let turned = (w > h) != (area.width > area.height)
            let width = turned ? area.height : area.width
            var size = CGSize(width: width, height: (width * CGFloat(h) / CGFloat(w)).rounded())
            if let visible = window.screen?.visibleFrame, size.height + barHeight > visible.height {
                let k = (visible.height - barHeight) / size.height
                size = CGSize(width: (size.width * k).rounded(), height: (size.height * k).rounded())
            }
            if abs(size.width - area.width) >= 1 || abs(size.height - area.height) >= 1 {
                let old = window.frame
                window.setContentSize(NSSize(width: size.width, height: size.height + barHeight))
                let f = window.frame
                window.setFrameOrigin(NSPoint(x: old.minX, y: old.maxY - f.height))
            }
        }
    }

    // ---------------------------------------------------------------- title bar

    private func applyTitle() {
        window.title = request.title
        bar.title.stringValue = request.title
        bar.icon.image = FrameImages.appIcon(request.iconPng)
    }

    /// kite-decor's fit switch shows what a click does: kept at the phone's size → "Fit to the window";
    /// following the window → "Phone size".
    private func showFit() {
        if fitIsPhone {
            bar.setSymbol(bar.fit, symbol: "arrow.up.left.and.down.right.and.arrow.up.right.and.down.left",
                          tip: "Fit to the window")
        } else {
            bar.setSymbol(bar.fit, symbol: "iphone", tip: "Phone size")
        }
    }

    @objc private func backPressed() {
        sendBack()
        window.makeFirstResponder(picture)
    }

    @objc private func fitPressed() {
        onFitPressed?()
    }

    private func showQuality() {
        bar.quality.toolTip = "Picture quality: \(request.quality) %"
        bar.quality.setAccessibilityLabel(bar.quality.toolTip)
    }

    @objc private func qualityPressed() {
        showQualityMenu()
    }

    /// KiteOS quality_menu: "Picture quality", then the steps with the window's own ticked; another step goes to
    /// the agent, which opens the window again at it (about a second).
    func showQualityMenu() {
        guard !closed else { return }
        let menu = NSMenu()
        menu.autoenablesItems = false
        let head = NSMenuItem(title: "Picture quality", action: nil, keyEquivalent: "")
        head.isEnabled = false
        menu.addItem(head)
        for q in PhoneResolution.qualitySteps {
            let item = NSMenuItem(title: "\(q) %", action: #selector(qualityItem(_:)), keyEquivalent: "")
            item.target = self
            item.tag = q
            item.state = q == request.quality ? .on : .off
            menu.addItem(item)
        }
        let b = bar.quality
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: b.isFlipped ? b.bounds.height + 4 : -4), in: b)
        window.makeFirstResponder(picture)
    }

    @objc private func qualityItem(_ item: NSMenuItem) {
        guard item.tag != request.quality, PhoneResolution.isStep(item.tag) else { return }
        Log.write("stream", "\(request.appId): picture quality \(item.tag) %")
        onQualityChosen?(item.tag)
    }

    @objc private func fullPressed() {
        window.toggleFullScreen(nil)
    }

    @objc private func closeByUser() {
        window.performClose(nil)
    }

    // ---------------------------------------------------------------- NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        guard !closed else { return }
        if let editor { closeEditor(editor.keymap) }
        closed = true
        releaseInput()
        splashTimer?.invalidate(); splashTimer = nil
        resizeTimer?.invalidate(); resizeTimer = nil
        backTimer?.invalidate(); backTimer = nil
        if let ls = launch {
            launch = nil
            window.removeChildWindow(ls.window)
            ls.close()
        }
        splash.stop()
        session?.stop()
        session = nil
        Log.write("stream", "\(request.appId): window closed\(programmaticClose ? "" : " by the person")")
        if !programmaticClose { onEnded?(.closedByUser) }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        bar.setActive(true)
        focusInput()
    }

    func windowDidResignKey(_ notification: Notification) {
        bar.setActive(false)
        releaseInput()
    }

    /// Zoom (a double-click on the title bar, the green button with ⌥): the whole visible screen when the app
    /// follows the window; the largest size of the picture's shape when it keeps the phone's.
    func windowWillUseStandardFrame(_ window: NSWindow, defaultFrame: NSRect) -> NSRect {
        guard !request.flex else { return defaultFrame }
        let aspect = frameW > 0 && frameH > 0 ? CGSize(width: frameW, height: frameH)
            : CGSize(width: request.windowWidth, height: request.windowHeight)
        guard aspect.width > 0, aspect.height > 0 else { return defaultFrame }
        let room = CGSize(width: defaultFrame.width, height: defaultFrame.height - barHeight)
        let k = min(room.width / aspect.width, room.height / aspect.height)
        let size = CGSize(width: (aspect.width * k).rounded(), height: (aspect.height * k).rounded() + barHeight)
        return NSRect(x: defaultFrame.midX - size.width / 2, y: defaultFrame.maxY - size.height,
                      width: size.width, height: size.height)
    }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        guard !request.flex, !fullScreen else { return frameSize }
        let aspect = frameW > 0 && frameH > 0 ? CGSize(width: frameW, height: frameH)
            : CGSize(width: request.windowWidth, height: request.windowHeight)
        let current = CGSize(width: sender.frame.width, height: sender.frame.height - barHeight)
        let proposed = CGSize(width: frameSize.width, height: frameSize.height - barHeight)
        let kept = Geometry.keepAspect(proposed, current: current, aspect: aspect, minWidth: Self.minPhoneWidth)
        return NSSize(width: kept.width, height: kept.height + barHeight)
    }

    func windowWillEnterFullScreen(_ notification: Notification) {
        fullScreen = true
        root.barHidden = true
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        fullScreen = false
        root.barHidden = false
        focusInput()
    }

    func windowDidChangeScreen(_ notification: Notification) {
        if request.flex { scheduleResize(delay: Self.resizeDebounce) }
    }

    // ---------------------------------------------------------------- flex display

    func pictureResized() {
        guard request.flex, !closed else { return }
        scheduleResize(delay: Self.resizeDebounce)
    }

    private func scheduleResize(delay: TimeInterval) {
        resizeTimer?.invalidate()
        resizeTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.sendResize() }
        }
    }

    /// RESIZE_DISPLAY with the picture area in pixels (points × the screen's scale × the window's quality).
    private func sendResize() {
        resizeTimer = nil
        guard request.flex, started, let session, !closed else { return }
        let scale = CGFloat(PhoneResolution.scale(Double(window.backingScaleFactor), quality: request.quality))
        guard let px = Geometry.displayPixels(points: picture.bounds.size, scale: scale) else { return }
        if let last = lastResize, last == px { return }
        lastResize = px
        Log.write("stream", "\(request.appId): resize display \(px.width)x\(px.height)")
        session.send(.resizeDisplay(width: px.width, height: px.height))
    }

    // ---------------------------------------------------------------- mouse

    private func position(_ p: CGPoint) -> ControlPosition? {
        guard let session else { return nil }
        let size = session.frameSize
        return Geometry.position(p, viewSize: picture.bounds.size, frameWidth: size.width, frameHeight: size.height)
    }

    func pictureMouse(_ event: NSEvent, kind: PictureView.MouseKind, at point: CGPoint) {
        guard let session, started else { return }
        switch kind {
        case .down, .dragged, .up, .moved:
            guard let pos = position(point) else { return }
            let msg: ControlMessage
            switch kind {
            case .down:
                mouseButtons |= MotionButton.primary
                msg = .injectTouch(action: .down, pointerId: ControlMessage.pointerIdMouse, position: pos, pressure: 1,
                                   actionButton: MotionButton.primary, buttons: mouseButtons)
            case .up:
                mouseButtons &= ~MotionButton.primary
                msg = .injectTouch(action: .up, pointerId: ControlMessage.pointerIdMouse, position: pos, pressure: 0,
                                   actionButton: MotionButton.primary, buttons: mouseButtons)
            case .dragged:
                msg = .injectTouch(action: .move, pointerId: ControlMessage.pointerIdMouse, position: pos, pressure: 1,
                                   actionButton: 0, buttons: mouseButtons)
            default:
                guard mouseButtons == 0 else { return }
                msg = .injectTouch(action: .hoverMove, pointerId: ControlMessage.pointerIdMouse, position: pos,
                                   pressure: 1, actionButton: 0, buttons: 0)
            }
            session.send(msg)
        case .rightDown:
            session.send(.backOrScreenOn(action: .down))
        case .rightUp:
            session.send(.backOrScreenOn(action: .up))
            backCheckSoon()
        case .otherDown, .otherUp:
            let action: KeyAction = kind == .otherDown ? .down : .up
            switch event.buttonNumber {
            case 2: session.send(.injectKeycode(action: action, keycode: AndroidKey.home, repeatCount: 0, metaState: 0))
            case 3: session.send(.injectKeycode(action: action, keycode: AndroidKey.appSwitch, repeatCount: 0, metaState: 0))
            case 4: if action == .down { session.send(.expandNotificationPanel) }
            default: break
            }
        }
    }

    func pictureScroll(_ event: NSEvent, at point: CGPoint) {
        guard let session, started, let pos = position(point) else { return }
        // a little momentum: the Mac's glide after the fingers leave the trackpad at a fraction of its strength
        // (all of it ran on; none felt abrupt; owner, 2026-12-11)
        let k: CGFloat = event.momentumPhase.isEmpty ? 1 : Geometry.momentumShare
        // one direction a gesture: vertical or horizontal, never both (owner, 2026-12-11)
        let began = event.phase.contains(.began) || event.phase.contains(.mayBegin)
        let locked = axisLock.filter(dx: event.scrollingDeltaX * k, dy: event.scrollingDeltaY * k, began: began,
                                     precise: event.hasPreciseScrollingDeltas)
        let (h, v) = Geometry.scrollAmount(deltaX: locked.dx, deltaY: locked.dy, precise: event.hasPreciseScrollingDeltas)
        guard h != 0 || v != 0 else { return }
        session.send(.injectScroll(position: pos, hScroll: h, vScroll: v, buttons: mouseButtons))
    }

    // ---------------------------------------------------------------- keys

    private func flags(_ event: NSEvent) -> UInt { event.modifierFlags.rawValue }

    func pictureKeyDown(_ event: NSEvent) -> Bool {
        let f = event.modifierFlags
        let mapped = planner.keyDown(event.keyCode, command: f.contains(.command), control: f.contains(.control),
                                     option: f.contains(.option), isRepeat: event.isARepeat, aspect: pictureAspect)
        if mapped.consumed {
            if !mapped.steps.isEmpty, let i = planner.keymap.index(of: event.keyCode) {
                Log.write("keys", "\(keysKey): \(KeyNames.label(event.keyCode)) \(planner.keymap.bindings[i].kind.rawValue)")
            }
            player.run(mapped.steps, macro: mapped.macro)
            return true
        }
        let decision = PhoneKeymap.decide(keyCode: event.keyCode, command: f.contains(.command), option: f.contains(.option),
                                          control: f.contains(.control), shift: f.contains(.shift),
                                          characters: event.charactersIgnoringModifiers ?? "")
        switch decision {
        case .mac:
            return false
        case .back:
            if !event.isARepeat { sendBack() }
            consumedKeys.insert(event.keyCode)
            return true
        case .wheelUp, .wheelDown:
            consumedKeys.remove(event.keyCode)
            if !event.isARepeat { startWheel(key: event.keyCode, up: decision == .wheelUp) }
            return true
        case .arrowWithoutOption:
            consumedKeys.remove(event.keyCode)
            sendKey(event, down: true)
            return true
        case .pass:
            if f.contains(.command) {
                if !event.isARepeat { commandShortcut(event) }
                consumedKeys.insert(event.keyCode)
                return true
            }
            // a key-up never seen after a ⌘ shortcut must not swallow this key's own up
            consumedKeys.remove(event.keyCode)
            sendKey(event, down: true)
            return true
        }
    }

    func pictureKeyUp(_ event: NSEvent) {
        let mapped = planner.keyUp(event.keyCode, aspect: pictureAspect)
        if mapped.consumed { player.run(mapped.steps); return }
        if consumedKeys.remove(event.keyCode) != nil { return }
        if wheelKey == event.keyCode { stopWheel(); return }
        sendKey(event, down: false)
    }

    func pictureFlagsChanged(_ event: NSEvent) {
        let code = event.keyCode
        guard KeyMapping.sentModifierCodes.contains(code), let key = KeyMapping.table[code], let session, started else { return }
        let down = KeyMapping.modifierIsDown(keyCode: code, flags: flags(event))
        if down == (heldKeys[code] != nil) { return }
        if down { heldKeys[code] = key } else { heldKeys[code] = nil }
        session.send(.injectKeycode(action: down ? .down : .up, keycode: key, repeatCount: 0,
                                    metaState: KeyMapping.metaState(flags: flags(event))))
    }

    func pictureKeyEquivalent(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown else { return false }
        let f = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        // ⌘W closes the window (the Mac's own, handled here so it works without a menu)
        if event.keyCode == 0x0D && f == .command { window.performClose(nil); return true }
        // ⌃⌘F full screen
        if event.keyCode == 0x03 && f == [.command, .control] { window.toggleFullScreen(nil); return true }
        // ⌃⌘K mapped keys on / off
        if event.keyCode == 0x28 && f == [.command, .control] { if !event.isARepeat { toggleKeys() }; return true }
        // keys without ⌘ (Control combos, function keys) come to keyDown next
        guard f.contains(.command) else { return false }
        let decision = PhoneKeymap.decide(keyCode: event.keyCode, command: f.contains(.command), option: f.contains(.option),
                                          control: f.contains(.control), shift: f.contains(.shift),
                                          characters: event.charactersIgnoringModifiers ?? "")
        switch decision {
        case .pass, .back:
            return pictureKeyDown(event)
        default:
            return false
        }
    }

    /// One key down or up as a hardware keyboard's (keyboard_sdk.c with raw key events).
    private func sendKey(_ event: NSEvent, down: Bool) {
        guard let session, started else { return }
        let code = event.keyCode
        // ⌥↑ / ⌥↓ are the plain arrows (plain ↑ / ↓ are the wheel): Option is not sent with them
        var flags = self.flags(event)
        if code == PhoneKeymap.keyUp || code == PhoneKeymap.keyDown {
            flags &= ~(NSEvent.ModifierFlags.option.rawValue | KeyMapping.deviceLeftOption | KeyMapping.deviceRightOption)
        }
        if down {
            guard let key = KeyMapping.androidKeycode(keyCode: code, charactersIgnoringModifiers: event.charactersIgnoringModifiers)
            else { return }
            let count: UInt32 = event.isARepeat ? (repeatCounts[code] ?? 0) + 1 : 0
            repeatCounts[code] = count
            heldKeys[code] = key
            session.send(.injectKeycode(action: .down, keycode: key, repeatCount: count,
                                        metaState: KeyMapping.metaState(flags: flags,
                                                                        keypad: KeyMapping.keypadCodes.contains(code))))
        } else {
            guard let key = heldKeys.removeValue(forKey: code) else { return }
            repeatCounts[code] = nil
            session.send(.injectKeycode(action: .up, keycode: key, repeatCount: 0,
                                        metaState: KeyMapping.metaState(flags: flags,
                                                                        keypad: KeyMapping.keypadCodes.contains(code))))
        }
    }

    /// ⌘C / ⌘X / ⌘A: the phone's Ctrl+C / X / A. ⌘V: the Mac's text set on the phone and pasted (scrcpy MOD+v);
    /// with no text on the Mac's clipboard, the phone's Ctrl+V pastes what the phone has.
    private func commandShortcut(_ event: NSEvent) {
        guard let session, started else { return }
        let ch = (event.charactersIgnoringModifiers ?? "").lowercased()
        if ch == "v", let text = NSPasteboard.general.string(forType: .string), !text.isEmpty {
            session.send(.setClipboard(sequence: 0, text: text, paste: true))
            return
        }
        guard let key = KeyMapping.androidKeycode(keyCode: event.keyCode, charactersIgnoringModifiers: ch) else { return }
        let meta = KeyMapping.metaState(flags: flags(event), commandAsControl: true)
        session.send(.injectKeycode(action: .down, keycode: key, repeatCount: 0, metaState: meta))
        session.send(.injectKeycode(action: .up, keycode: key, repeatCount: 0, metaState: meta))
    }

    /// Android's Back: what scrcpy's right click sends (kite-decor BACK → kite-phone-keys send_back).
    private func sendBack() {
        guard let session, started else { return }
        session.send(.backOrScreenOn(action: .down))
        session.send(.backOrScreenOn(action: .up))
        backCheckSoon()
    }

    /// Back at the app's first screen must not leave the window empty (KiteOS back_check_soon; owner, 2026-12-15):
    /// the phone is asked once, BackCheck.delay after the last Back (Android's closing animation first); a Back
    /// meanwhile moves the check later. Nothing runs otherwise; the phone's own screen is never checked.
    private func backCheckSoon() {
        guard request.package != nil, !closed else { return }
        backTimer?.invalidate()
        backTimer = Timer.scheduledTimer(withTimeInterval: BackCheck.delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.backTimer = nil
                guard !self.closed, self.started, let session = self.session else { return }
                session.checkAfterBack()
            }
        }
    }

    /// kite-phone-keys wheel(): one notch over the picture's middle, again after 400 ms, then every 120 ms.
    private func startWheel(key: UInt16, up: Bool) {
        stopWheel()
        wheelKey = key
        wheelStep(up: up)
        wheelTimer = Timer.scheduledTimer(withTimeInterval: Double(PhoneKeymap.firstRepeatMs) / 1000, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.wheelKey == key else { return }
                self.wheelStep(up: up)
                self.wheelTimer = Timer.scheduledTimer(withTimeInterval: Double(PhoneKeymap.wheelRepeatMs) / 1000,
                                                       repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { self?.wheelStep(up: up) }
                }
            }
        }
    }

    private func wheelStep(up: Bool) {
        let b = picture.bounds
        guard let session, started, let pos = position(CGPoint(x: b.midX, y: b.midY)) else { return }
        session.send(.injectScroll(position: pos, hScroll: 0, vScroll: up ? 1 : -1, buttons: 0))
    }

    private func stopWheel() {
        wheelTimer?.invalidate()
        wheelTimer = nil
        wheelKey = nil
    }

    /// Keys and the button let go when the window loses the keys, so nothing stays held on the phone.
    private func releaseInput() {
        stopWheel()
        player.releaseAll()
        planner.releaseAll()
        if let session, started {
            for (_, key) in heldKeys {
                session.send(.injectKeycode(action: .up, keycode: key, repeatCount: 0, metaState: 0))
            }
            if mouseButtons != 0 {
                let b = picture.bounds
                if let pos = position(CGPoint(x: b.midX, y: b.midY)) {
                    session.send(.injectTouch(action: .up, pointerId: ControlMessage.pointerIdMouse, position: pos,
                                              pressure: 0, actionButton: MotionButton.primary, buttons: 0))
                }
            }
        }
        heldKeys.removeAll()
        repeatCounts.removeAll()
        consumedKeys.removeAll()
        mouseButtons = 0
    }
}

// ---------------------------------------------------------------- mapped keys

extension StreamFrame {
    /// The picture's width / height (a joystick's circle stays round).
    fileprivate var pictureAspect: Double {
        let size: (width: Int, height: Int) = session?.frameSize ?? (0, 0)
        if size.width > 0, size.height > 0 { return Double(size.width) / Double(size.height) }
        let b = picture.bounds.size
        return b.height > 0 ? Double(b.width / b.height) : 1
    }

    /// The picture takes the keys, or the editor while it is open.
    fileprivate func focusInput() {
        window.makeFirstResponder(editor ?? picture)
    }

    /// The app's keymap: its file, its preset (copied into its file), or none.
    fileprivate func loadKeys() {
        let map = KeymapStore.load(keysKey)
        player.releaseAll()
        planner.setKeymap(map)
        bar.keysOn = planner.active
        Log.write("keys", "\(keysKey): \(map.bindings.count) mapped, \(map.enabled ? "on" : "off")" +
                  (map.preset.map { " (preset \($0))" } ?? ""))
    }

    fileprivate func saveKeys(_ map: Keymap) {
        do { try KeymapStore.save(map, keysKey) } catch {
            Log.write("keys", "\(keysKey): could not save the keys: \(error.localizedDescription)")
        }
    }

    /// The keyboard button: a small menu with the switch (⌃⌘K) and the editor.
    @objc fileprivate func keysPressed() {
        let menu = NSMenu()
        if planner.keymap.bindings.isEmpty {
            let none = NSMenuItem(title: "No keys mapped in this app", action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
        }
        let on = NSMenuItem(title: "Mapped Keys", action: #selector(toggleKeysItem), keyEquivalent: "k")
        on.keyEquivalentModifierMask = [.control, .command]
        on.target = self
        on.state = planner.keymap.enabled ? .on : .off
        menu.addItem(on)
        let edit = NSMenuItem(title: "Edit Keys…", action: #selector(editKeysItem), keyEquivalent: "")
        edit.target = self
        edit.isEnabled = editor == nil
        menu.addItem(edit)
        menu.autoenablesItems = false
        let b = bar.keys
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: b.isFlipped ? b.bounds.height + 4 : -4), in: b)
    }

    @objc fileprivate func toggleKeysItem() { toggleKeys() }
    @objc fileprivate func editKeysItem() { openEditor() }

    /// ⌃⌘K: mapped keys on or off for this app (remembered in its keymap).
    fileprivate func toggleKeys() {
        guard editor == nil else { return }
        var map = planner.keymap
        map.enabled.toggle()
        player.releaseAll()
        planner.setKeymap(map)
        saveKeys(map)
        bar.keysOn = planner.active
        let text = !map.enabled ? "Keys off" : map.bindings.isEmpty ? "Keys on: none mapped yet (Edit Keys…)" : "Keys on"
        note.show(text, in: picture.frame)
        Log.write("keys", "\(keysKey): \(map.enabled ? "on" : "off")")
    }

    fileprivate func openEditor() {
        guard editor == nil, !closed else { return }
        player.releaseAll()
        planner.releaseAll()
        let size: (width: Int, height: Int) = session?.frameSize ?? (0, 0)
        let ed = KeyEditorView(keymap: planner.keymap, frameSize: CGSize(width: size.width, height: size.height),
                               preset: KeymapPresets.preset(for: keysKey))
        ed.onDone = { [weak self] map in self?.closeEditor(map) }
        editor = ed
        root.editor = ed
        root.addSubview(ed, positioned: .above, relativeTo: splash)
        root.needsLayout = true
        window.makeFirstResponder(ed)
        Log.write("keys", "\(keysKey): editing")
    }

    /// Leaves the editor and saves what it made.
    fileprivate func closeEditor(_ map: Keymap) {
        guard let ed = editor else { return }
        editor = nil
        root.editor = nil
        ed.onDone = nil
        ed.removeFromSuperview()
        planner.setKeymap(map)
        saveKeys(map)
        bar.keysOn = planner.active
        if !closed { window.makeFirstResponder(picture) }
        Log.write("keys", "\(keysKey): saved \(map.bindings.count) mapped, \(map.enabled ? "on" : "off")")
    }
}

/// The window's content: the bar at the top (the Mac's title bar band), the picture and splash below it.
@MainActor
final class FrameRootView: NSView {
    weak var bar: TitleBarView?
    weak var picture: PictureView?
    weak var splash: SplashView?
    weak var editor: NSView?
    var barHeight: CGFloat = 28 { didSet { needsLayout = true } }
    var barHidden = false { didSet { bar?.isHidden = barHidden; needsLayout = true } }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        let top = barHidden ? 0 : barHeight
        bar?.frame = CGRect(x: 0, y: 0, width: bounds.width, height: barHeight)
        let area = CGRect(x: 0, y: top, width: bounds.width, height: max(0, bounds.height - top))
        picture?.frame = area
        splash?.frame = area
        editor?.frame = area
    }
}


/// The phone window. A double-click anywhere on the title bar except its buttons does what System Settings ›
/// Desktop & Dock says (zoom to fill the screen by default, or minimise). Caught here, before the views: with a
/// transparent title bar the click lands in AppKit's own title-bar view or ours depending on where it falls, and
/// a double-click on the bar did nothing (owner, 2026-12-11).
final class FrameWindow: NSWindow {
    var titleBarHeight: CGFloat = 28

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, event.clickCount == 2, let content = contentView,
           !styleMask.contains(.fullScreen) {
            let p = content.convert(event.locationInWindow, from: nil)
            let inBar = content.isFlipped ? p.y <= titleBarHeight : p.y >= content.bounds.height - titleBarHeight
            let hit = content.superview.flatMap { content.hitTest($0.convert(event.locationInWindow, from: nil)) }
            if inBar, !(hit is NSButton), !isOverStandardButton(event.locationInWindow) {
                switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") ?? "Maximize" {
                case "Minimize": performMiniaturize(nil)
                case "None": break
                default: performZoom(nil)
                }
                return
            }
        }
        super.sendEvent(event)
    }

    private func isOverStandardButton(_ point: NSPoint) -> Bool {
        for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            if let b = standardWindowButton(kind), let sv = b.superview,
               b.frame.contains(sv.convert(point, from: nil)) { return true }
        }
        return false
    }
}
