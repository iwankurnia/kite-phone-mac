// The key editor: an overlay on a phone window's picture (Edit Keys… from the title bar's keyboard button). The
// mapped keys are drawn where they touch, as labelled round markers: swipes as arrows, a joystick as its circle with
// its four keys, a hold with a second ring, a macro with a ▶ badge. A floating strip at the top chooses the mode
// (Tap · Swipe · Hold · Joystick · Macro) and has Record/Stop, Reset to Preset, Clear All and Done.
//
//   Tap, Hold   press the key, then click where it touches (Tap: double-click for a double tap)
//   Swipe       press the key, then drag the swipe on the picture
//   Joystick    drag from its centre outwards (the size), then press its keys for up, left, down and right
//   Macro       press the key, Record, tap and swipe on the picture (recorded with their timing, nothing reaches
//               the phone), Stop
//
// Drag a marker to move it (a swipe's arrow head moves its end only); right-click it to change its key or delete it.
// A key already used is taken from what had it (the strip says so). Escape or Done leaves the editor; the frame saves.
import AppKit
import KitePhoneCore

@MainActor
final class KeyEditorView: NSView {
    enum Mode: Int, CaseIterable {
        case tap, swipe, hold, joystick, macro
        var title: String { ["Tap", "Swipe", "Hold", "Joystick", "Macro"][rawValue] }
    }

    private enum Step: Equatable {
        case pickKey
        case place(UInt16)
        case stickKeys(centre: KeyPoint, radius: Double, keys: [UInt16], replacing: Int?)
        case recording(UInt16)
        case changeKey(Int)
    }

    private enum Part { case body, swipeEnd }

    nonisolated static let markerRadius: CGFloat = 15
    nonisolated static let recordMoveEveryMs = 12

    private(set) var keymap: Keymap
    var frameSize: CGSize { didSet { needsDisplay = true } }
    private let preset: Keymap?
    var onDone: ((Keymap) -> Void)?

    private var mode: Mode = .tap
    private var step: Step = .pickKey
    private var dragStart: CGPoint?
    private var dragNow: CGPoint?
    private var moving: (index: Int, part: Part, last: CGPoint)?
    private var lastPlaced: Int?
    private var recorded: [MacroStep] = []
    private var recordStart: TimeInterval?
    private var recordPath: [CGPoint] = []

    private let strip = NSVisualEffectView()
    private let modes = NSSegmentedControl(labels: Mode.allCases.map(\.title), trackingMode: .selectOne, target: nil,
                                           action: nil)
    private let status = NSTextField(wrappingLabelWithString: "")
    private let record = NSButton(title: "Record", target: nil, action: nil)
    private let reset = NSButton(title: "Reset to Preset", target: nil, action: nil)
    private let clear = NSButton(title: "Clear All", target: nil, action: nil)
    private let done = NSButton(title: "Done", target: nil, action: nil)

    init(keymap: Keymap, frameSize: CGSize, preset: Keymap?) {
        self.keymap = keymap
        self.frameSize = frameSize
        self.preset = preset
        super.init(frame: .zero)
        wantsLayer = true
        strip.material = .hudWindow
        strip.blendingMode = .withinWindow
        strip.state = .active
        strip.wantsLayer = true
        strip.layer?.cornerRadius = 10
        strip.layer?.masksToBounds = true
        modes.segmentStyle = .rounded
        modes.controlSize = .small
        modes.selectedSegment = 0
        modes.target = self; modes.action = #selector(modeChosen)
        status.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        status.textColor = .labelColor
        status.alignment = .center
        for (b, sel) in [(record, #selector(recordPressed)), (reset, #selector(resetPressed)),
                         (clear, #selector(clearPressed)), (done, #selector(donePressed))] {
            b.bezelStyle = .push
            b.controlSize = .small
            b.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            b.target = self; b.action = sel
            b.refusesFirstResponder = true
        }
        done.keyEquivalent = "\r"
        modes.refusesFirstResponder = true
        for v in [modes, status, record, reset, clear, done] as [NSView] { strip.addSubview(v) }
        addSubview(strip)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Key editor")
        showStatus()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    // ------------------------------------------------------------------ layout

    override func layout() {
        super.layout()
        let w = min(bounds.width - 16, 460)
        let inner = w - 16
        let segW = min(inner, modes.intrinsicContentSize.width)
        let statusH = status.cell?.cellSize(forBounds: CGRect(x: 0, y: 0, width: inner, height: 200)).height ?? 30
        var visible: [NSButton] = []
        record.isHidden = mode != .macro
        reset.isHidden = preset == nil
        for b in [record, reset, clear, done] where !b.isHidden { visible.append(b) }
        let h = 8 + 22 + 6 + statusH + 6 + 22 + 8
        strip.frame = CGRect(x: (bounds.width - w) / 2, y: 8, width: w, height: h)
        modes.frame = CGRect(x: (w - segW) / 2, y: h - 8 - 22, width: segW, height: 22)   // the strip is not flipped
        status.frame = CGRect(x: 8, y: 8 + 22 + 6, width: inner, height: statusH)
        let widths = visible.map { $0.intrinsicContentSize.width + 4 }
        var x = (w - (widths.reduce(0, +) + CGFloat(max(0, widths.count - 1)) * 6)) / 2
        for (b, bw) in zip(visible, widths) {
            b.frame = CGRect(x: x, y: 8, width: bw, height: 22)
            x += bw + 6
        }
    }

    private var pictureRect: CGRect {
        guard frameSize.width > 0, frameSize.height > 0 else { return bounds }
        return Geometry.fitRect(frame: frameSize, in: bounds.size)
    }
    private var effectiveFrame: CGSize { frameSize.width > 0 && frameSize.height > 0 ? frameSize : bounds.size }

    private func fraction(_ p: CGPoint) -> KeyPoint {
        Geometry.fraction(p, viewSize: bounds.size, frameSize: effectiveFrame)
    }
    private func point(_ f: KeyPoint) -> CGPoint {
        Geometry.viewPoint(f, viewSize: bounds.size, frameSize: effectiveFrame)
    }
    private var shortSide: CGFloat { min(pictureRect.width, pictureRect.height) }

    // ------------------------------------------------------------------ the strip

    private func say(_ text: String) {
        status.stringValue = text
        needsLayout = true
    }

    private func showStatus(_ prefix: String = "") {
        let lead = prefix.isEmpty ? "" : prefix + " "
        record.title = "Record"
        record.isEnabled = false
        switch step {
        case .pickKey:
            var text: String
            switch mode {
            case .tap: text = "Tap: press a key, then click where it taps (double-click for a double tap)."
            case .swipe: text = "Swipe: press a key, then drag the swipe on the picture."
            case .hold: text = "Hold: press a key, then click where the finger holds while the key is down."
            case .joystick: text = "Joystick: drag from its centre outwards, then press its keys for up, left, down and right."
            case .macro: text = "Macro: press a key, then Record, tap and swipe on the picture, and Stop."
            }
            if !keymap.bindings.isEmpty { text += " Drag a key to move it; right-click it for more." }
            say(lead + text)
        case .place(let k):
            let name = KeyNames.label(k)
            let note = keymap.index(of: k).map { " (\(name) \(Self.describe(keymap.bindings[$0])) now: it will be replaced)" } ?? ""
            switch mode {
            case .tap: say(lead + "Click where \(name) taps\(note).")
            case .hold: say(lead + "Click where \(name) holds\(note).")
            case .swipe: say(lead + "Drag the swipe for \(name)\(note).")
            case .macro:
                record.isEnabled = true
                say(lead + "Press Record, then tap and swipe for \(name)\(note).")
            case .joystick: say(lead)
            }
        case .stickKeys(_, _, let keys, _):
            let dir = ["up", "left", "down", "right"][min(keys.count, 3)]
            let sofar = keys.isEmpty ? "" : " (" + keys.map(KeyNames.label).joined(separator: " ") + ")"
            say(lead + "Press the key for \(dir)\(sofar).")
        case .recording(let k):
            record.title = "Stop"
            record.isEnabled = true
            say(lead + "Recording \(KeyNames.label(k)): tap and swipe on the picture, then Stop. Nothing reaches the phone.")
        case .changeKey(let i):
            let b = keymap.bindings[i]
            say(lead + "Press the new key for what \(KeyNames.label(b.keys.first ?? 0)) does.")
        }
        needsLayout = true
        needsDisplay = true
    }

    static func describe(_ b: KeyBinding) -> String {
        switch b.kind {
        case .tap: return b.tapCount == 2 ? "double-taps" : "taps"
        case .swipe: return "swipes"
        case .hold: return "holds"
        case .joystick: return "moves a joystick"
        case .macro: return "plays a macro"
        }
    }

    static func describePast(_ b: KeyBinding) -> String {
        switch b.kind {
        case .tap: return b.tapCount == 2 ? "double-tapped" : "tapped"
        case .swipe: return "swiped"
        case .hold: return "held"
        case .joystick: return "was a joystick"
        case .macro: return "played a macro"
        }
    }

    @objc private func modeChosen() {
        mode = Mode(rawValue: modes.selectedSegment) ?? .tap
        cancelStep()
        showStatus()
    }

    @objc private func recordPressed() {
        switch step {
        case .place(let k) where mode == .macro:
            step = .recording(k)
            recorded = []; recordStart = nil; recordPath = []
            showStatus()
        case .recording(let k):
            stopRecording(k)
        default: break
        }
    }

    private func stopRecording(_ k: UInt16) {
        if let last = recorded.last, last.phase != .up {
            recorded.append(MacroStep(t: last.t, phase: .up, x: last.x, y: last.y))
        }
        let steps = recorded
        recorded = []; recordStart = nil; recordPath = []
        guard !steps.isEmpty, let b = KeyBinding.macro(k, steps: steps).sanitised else {
            step = .place(k)
            showStatus("Nothing was recorded.")
            return
        }
        commit(b)
    }

    @objc private func resetPressed() {
        guard let preset else { return }
        cancelStep()
        keymap.bindings = preset.bindings
        keymap.preset = preset.preset
        showStatus("Back to the \(preset.preset ?? "preset") keys.")
    }

    @objc private func clearPressed() {
        cancelStep()
        keymap.bindings = []
        showStatus("All keys cleared.")
    }

    @objc private func donePressed() { finish() }

    func finish() {
        cancelStep()
        onDone?(keymap)
    }

    private func cancelStep() {
        step = .pickKey
        dragStart = nil; dragNow = nil; moving = nil
        recorded = []; recordStart = nil; recordPath = []
    }

    private func commit(_ binding: KeyBinding, replacing: Int? = nil) {
        let removed = keymap.put(binding, replacing: replacing)
        lastPlaced = keymap.bindings.firstIndex(of: binding)
        let name = binding.keys.map(KeyNames.label).joined(separator: " ")
        var text = "\(name) \(Self.describe(binding))."
        if !removed.isEmpty {
            let before = removed.map { "\($0.keys.map(KeyNames.label).joined(separator: " ")) \(Self.describePast($0))" }
            text += " Replaced: " + before.joined(separator: ", ") + "."
        }
        step = .pickKey
        showStatus(text)
    }

    // ------------------------------------------------------------------ keys

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // Escape can come as a key equivalent (cancelOperation); ⌘ shortcuts are the window's and the menu's
        if window?.firstResponder === self, event.type == .keyDown, event.keyCode == KeyNames.escape {
            finish(); return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) { finish() }

    override func keyDown(with event: NSEvent) {
        let code = event.keyCode
        if code == KeyNames.escape { finish(); return }
        if event.isARepeat { return }
        let f = event.modifierFlags
        if f.contains(.command) { super.keyDown(with: event); return }
        if f.contains(.control) || f.contains(.option) {
            say("Keys with ⌃ or ⌥ are not mapped; press the key on its own.")
            return
        }
        guard KeyNames.isMappable(code) else {
            say("That key cannot be mapped: use letters, digits, Space, the arrows or F1–F12.")
            return
        }
        switch step {
        case .pickKey, .place:
            if mode == .joystick {
                say("Drag from the joystick's centre outwards first, then press its four keys.")
                return
            }
            step = .place(code)
            showStatus()
        case let .stickKeys(centre, radius, keys, replacing):
            if keys.contains(code) {
                say("\(KeyNames.label(code)) is already one of this joystick's keys; press another.")
                return
            }
            let all = keys + [code]
            if all.count == 4 {
                commit(.joystick(keys: all, centre: centre, radius: radius), replacing: replacing)
            } else {
                step = .stickKeys(centre: centre, radius: radius, keys: all, replacing: replacing)
                showStatus()
            }
        case .recording:
            say("Recording: tap and swipe on the picture, then Stop.")
        case .changeKey(let i):
            guard i < keymap.bindings.count else { cancelStep(); showStatus(); return }
            var b = keymap.bindings[i]
            b.keys = [code]
            commit(b, replacing: i)
        }
    }

    // ------------------------------------------------------------------ mouse

    private func location(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }

    private func hit(_ p: CGPoint) -> (Int, Part)? {
        let r = Self.markerRadius + 2
        func near(_ a: CGPoint) -> Bool { hypot(a.x - p.x, a.y - p.y) <= r }
        for (i, b) in keymap.bindings.enumerated().reversed() {
            if b.kind == .swipe, let to = b.to, near(point(to)) { return (i, .swipeEnd) }
            if near(point(b.at)) { return (i, .body) }
            if b.kind == .joystick {
                for q in stickLabelPoints(b) where near(q) { return (i, .body) }
            }
        }
        return nil
    }

    private func recordStep(_ phase: TouchPhase, _ e: NSEvent) {
        let p = location(e)
        let t: Int
        if let s = recordStart { t = Int(((e.timestamp - s) * 1000).rounded()) } else { recordStart = e.timestamp; t = 0 }
        if phase == .move, let last = recorded.last, t - last.t < Self.recordMoveEveryMs { return }
        if phase == .down, let last = recorded.last, last.phase != .up { return }
        if phase != .down, recorded.last == nil || recorded.last?.phase == .up { return }
        guard recorded.count < KeyBinding.maxMacroSteps else { return }
        let f = fraction(p)
        recorded.append(MacroStep(t: t, phase: phase, x: f.x, y: f.y))
        recordPath.append(p)
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let p = location(event)
        if strip.frame.contains(p) { return }
        if event.modifierFlags.contains(.control) { rightMouseDown(with: event); return }
        switch step {
        case .recording:
            recordStep(.down, event)
            return
        case .place:
            if mode == .tap || mode == .hold || mode == .swipe { dragStart = p; dragNow = p; return }
        case .pickKey:
            if mode == .tap, event.clickCount == 2, let i = lastPlaced, i < keymap.bindings.count,
               keymap.bindings[i].kind == .tap, hypot(point(keymap.bindings[i].at).x - p.x,
                                                      point(keymap.bindings[i].at).y - p.y) <= Self.markerRadius * 2 {
                keymap.bindings[i].taps = 2
                showStatus("\(KeyNames.label(keymap.bindings[i].keys[0])) double-taps.")
                return
            }
            if let (i, part) = hit(p) { moving = (i, part, p); return }
            if mode == .joystick { dragStart = p; dragNow = p; return }
        case .stickKeys, .changeKey:
            break
        }
        if let (i, part) = hit(p) { moving = (i, part, p) }
    }

    override func mouseDragged(with event: NSEvent) {
        let p = location(event)
        if case .recording = step { recordStep(.move, event); return }
        if let m = moving {
            let r = pictureRect
            guard r.width > 0, r.height > 0 else { return }
            let dx = Double((p.x - m.last.x) / r.width), dy = Double((p.y - m.last.y) / r.height)
            move(m.index, m.part, dx, dy)
            moving = (m.index, m.part, p)
            needsDisplay = true
            return
        }
        if dragStart != nil { dragNow = p; needsDisplay = true }
    }

    override func mouseUp(with event: NSEvent) {
        let p = location(event)
        if case .recording = step { recordStep(.up, event); return }
        if moving != nil { moving = nil; needsDisplay = true; return }
        guard let start = dragStart else { return }
        dragStart = nil; dragNow = nil
        let distance = hypot(p.x - start.x, p.y - start.y)
        switch step {
        case .place(let k):
            switch mode {
            case .tap: commit(.tap(k, fraction(p)))
            case .hold: commit(.hold(k, fraction(p)))
            case .swipe:
                if distance < 10 { say("Drag a little further for a swipe."); needsDisplay = true; return }
                commit(.swipe(k, from: fraction(start), to: fraction(p)))
            default: break
            }
        case .pickKey where mode == .joystick:
            guard distance >= 12, shortSide > 0 else {
                say("Drag outwards from the joystick's centre to set its size.")
                needsDisplay = true
                return
            }
            step = .stickKeys(centre: fraction(start), radius: Double(distance / shortSide), keys: [], replacing: nil)
            showStatus()
        default:
            needsDisplay = true
        }
    }

    private func move(_ i: Int, _ part: Part, _ dx: Double, _ dy: Double) {
        guard i < keymap.bindings.count else { return }
        var b = keymap.bindings[i]
        func shift(_ k: KeyPoint) -> KeyPoint { KeyPoint(k.x + dx, k.y + dy).clamped }
        if part == .swipeEnd, let to = b.to {
            b.to = shift(to)
        } else {
            b.at = shift(b.at)
            b.to = b.to.map(shift)
            b.steps = b.steps?.map { s in
                let q = shift(KeyPoint(s.x, s.y))
                return MacroStep(t: s.t, phase: s.phase, x: q.x, y: q.y)
            }
        }
        keymap.bindings[i] = b
    }

    override func rightMouseDown(with event: NSEvent) {
        let p = location(event)
        guard let (i, _) = hit(p) else { return }
        let b = keymap.bindings[i]
        let menu = NSMenu()
        func item(_ title: String, _ sel: Selector, _ tag: Int = 0, on: Bool = false) {
            let it = NSMenuItem(title: title, action: sel, keyEquivalent: "")
            it.target = self
            it.representedObject = i
            it.tag = tag
            it.state = on ? .on : .off
            menu.addItem(it)
        }
        if b.kind == .tap { item("Double Tap", #selector(toggleDouble(_:)), on: b.tapCount == 2) }
        if b.kind == .swipe {
            item("Quick (120 ms)", #selector(swipeSpeed(_:)), 120, on: b.swipeMs == 120)
            item("Normal (180 ms)", #selector(swipeSpeed(_:)), 180, on: b.swipeMs == 180)
            item("Slow (400 ms)", #selector(swipeSpeed(_:)), 400, on: b.swipeMs == 400)
        }
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        item(b.kind == .joystick ? "Change Keys…" : "Change Key…", #selector(changeKey(_:)))
        item("Delete", #selector(deleteBinding(_:)))
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    override func menu(for event: NSEvent) -> NSMenu? { nil }

    @objc private func toggleDouble(_ sender: NSMenuItem) {
        guard let i = sender.representedObject as? Int, i < keymap.bindings.count else { return }
        keymap.bindings[i].taps = keymap.bindings[i].tapCount == 2 ? 1 : 2
        showStatus("\(KeyNames.label(keymap.bindings[i].keys[0])) \(Self.describe(keymap.bindings[i])).")
    }

    @objc private func swipeSpeed(_ sender: NSMenuItem) {
        guard let i = sender.representedObject as? Int, i < keymap.bindings.count else { return }
        keymap.bindings[i].durationMs = sender.tag
        showStatus("\(KeyNames.label(keymap.bindings[i].keys[0])) swipes in \(sender.tag) ms.")
    }

    @objc private func changeKey(_ sender: NSMenuItem) {
        guard let i = sender.representedObject as? Int, i < keymap.bindings.count else { return }
        cancelStep()
        let b = keymap.bindings[i]
        if b.kind == .joystick {
            step = .stickKeys(centre: b.at, radius: b.radius ?? 0.1, keys: [], replacing: i)
        } else {
            step = .changeKey(i)
        }
        window?.makeFirstResponder(self)
        showStatus()
    }

    @objc private func deleteBinding(_ sender: NSMenuItem) {
        guard let i = sender.representedObject as? Int, i < keymap.bindings.count else { return }
        cancelStep()
        let b = keymap.bindings.remove(at: i)
        lastPlaced = nil
        showStatus("\(b.keys.map(KeyNames.label).joined(separator: " ")) deleted.")
    }

    // ------------------------------------------------------------------ drawing

    private func stickLabelPoints(_ b: KeyBinding) -> [CGPoint] {
        let c = point(b.at)
        let r = CGFloat(b.radius ?? 0.1) * shortSide
        return [CGPoint(x: c.x, y: c.y - r), CGPoint(x: c.x - r, y: c.y), CGPoint(x: c.x, y: c.y + r),
                CGPoint(x: c.x + r, y: c.y)]
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.28).setFill()
        bounds.fill()
        let accent = NSColor.controlAccentColor
        // arrows first, markers on top (the video presets' ↑ and ↓ swipes share a line)
        for pass in [true, false] {
            for (i, b) in keymap.bindings.enumerated() {
                let moved = moving?.index == i
                drawBinding(b, colour: moved ? accent.highlight(withLevel: 0.3) ?? accent : accent, arrows: pass)
            }
        }
        // what is being made
        if let s = dragStart, let n = dragNow {
            let path = NSBezierPath()
            path.lineWidth = 2
            path.setLineDash([5, 4], count: 2, phase: 0)
            NSColor.white.setStroke()
            if mode == .joystick {
                let r = hypot(n.x - s.x, n.y - s.y)
                path.appendOval(in: CGRect(x: s.x - r, y: s.y - r, width: 2 * r, height: 2 * r))
            } else if mode == .swipe {
                path.move(to: s); path.line(to: n)
            }
            path.stroke()
        }
        if case let .stickKeys(centre, radius, keys, _) = step {
            let b = KeyBinding.joystick(keys: keys + Array(repeating: UInt16.max, count: 4 - keys.count), centre: centre,
                                        radius: radius)
            drawBinding(b, colour: NSColor.systemOrange, arrows: false)
        }
        if recordPath.count > 1 {
            let path = NSBezierPath()
            path.lineWidth = 2
            NSColor.systemRed.setStroke()
            path.move(to: recordPath[0])
            for (k, q) in recordPath.enumerated().dropFirst() {
                if recorded.indices.contains(k), recorded[k].phase == .down { path.move(to: q) } else { path.line(to: q) }
            }
            path.stroke()
        }
    }

    private func drawBinding(_ b: KeyBinding, colour: NSColor, arrows: Bool) {
        let c = point(b.at)
        if arrows {
            if b.kind == .swipe { arrow(from: c, to: point(b.to ?? b.at), colour: colour) }
            return
        }
        let label = b.keys.first.map { $0 == UInt16.max ? "" : KeyNames.label($0) } ?? ""
        switch b.kind {
        case .tap:
            marker(at: c, label: label, colour: colour)
            if b.tapCount == 2 { badge(at: CGPoint(x: c.x + 13, y: c.y + 12), text: "×2", colour: colour) }
        case .hold:
            let ring = NSBezierPath(ovalIn: CGRect(x: c.x - 20, y: c.y - 20, width: 40, height: 40))
            ring.lineWidth = 2
            colour.setStroke()
            ring.stroke()
            marker(at: c, label: label, colour: colour)
        case .swipe:
            marker(at: c, label: label, colour: colour)
        case .joystick:
            let r = CGFloat(b.radius ?? 0.1) * shortSide
            let circle = NSBezierPath(ovalIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
            circle.lineWidth = 2
            colour.withAlphaComponent(0.25).setFill()
            circle.fill()
            colour.setStroke()
            circle.stroke()
            let dot = NSBezierPath(ovalIn: CGRect(x: c.x - 4, y: c.y - 4, width: 8, height: 8))
            colour.setFill()
            dot.fill()
            for (k, q) in stickLabelPoints(b).enumerated() {
                let key = b.keys.indices.contains(k) ? b.keys[k] : UInt16.max
                marker(at: q, label: key == UInt16.max ? "" : KeyNames.label(key), colour: colour, radius: 12)
            }
        case .macro:
            marker(at: c, label: label, colour: colour)
            badge(at: CGPoint(x: c.x + 13, y: c.y - 12), text: "▶", colour: colour)
        }
    }

    private func marker(at c: CGPoint, label: String, colour: NSColor, radius: CGFloat = KeyEditorView.markerRadius) {
        var r = radius
        let font = NSFont.systemFont(ofSize: label.count > 2 ? 9 : 12, weight: .bold)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white]
        let size = (label as NSString).size(withAttributes: attrs)
        r = max(r, size.width / 2 + 4)
        let circle = NSBezierPath(ovalIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
        colour.withAlphaComponent(0.9).setFill()
        circle.fill()
        NSColor.white.withAlphaComponent(0.9).setStroke()
        circle.lineWidth = 1.5
        circle.stroke()
        (label as NSString).draw(at: CGPoint(x: c.x - size.width / 2, y: c.y - size.height / 2), withAttributes: attrs)
    }

    private func badge(at c: CGPoint, text: String, colour: NSColor) {
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 8, weight: .heavy),
                                                    .foregroundColor: colour]
        let size = (text as NSString).size(withAttributes: attrs)
        let r = max(7, size.width / 2 + 3)
        let circle = NSBezierPath(ovalIn: CGRect(x: c.x - r, y: c.y - 7, width: 2 * r, height: 14))
        NSColor.white.setFill()
        circle.fill()
        (text as NSString).draw(at: CGPoint(x: c.x - size.width / 2, y: c.y - size.height / 2), withAttributes: attrs)
    }

    /// A swipe's arrow, in a lane just to the right of its line (two swipes the opposite ways along one line keep
    /// apart, as traffic does); the end handle stays on the line's end.
    private func arrow(from start: CGPoint, to end: CGPoint, colour: NSColor) {
        let len = hypot(end.x - start.x, end.y - start.y)
        let lane: CGFloat = 7
        let ox = len > 0 ? -(end.y - start.y) / len * lane : 0, oy = len > 0 ? (end.x - start.x) / len * lane : 0
        // the head stops short of the end, clear of a marker that may sit there
        let short = len > 0 ? min(Self.markerRadius + 6, len / 2) / len : 0
        let a = CGPoint(x: start.x + ox, y: start.y + oy)
        let b = CGPoint(x: end.x + ox - (end.x - start.x) * short, y: end.y + oy - (end.y - start.y) * short)
        let handle = NSBezierPath(ovalIn: CGRect(x: end.x - 5, y: end.y - 5, width: 10, height: 10))
        colour.setFill()
        handle.fill()
        let path = NSBezierPath()
        path.lineWidth = 3
        path.lineCapStyle = .round
        path.move(to: a); path.line(to: b)
        let angle = atan2(b.y - a.y, b.x - a.x)
        let head: CGFloat = 12
        for side in [CGFloat.pi * 0.82, -CGFloat.pi * 0.82] {
            path.move(to: b)
            path.line(to: CGPoint(x: b.x + head * cos(angle + side), y: b.y + head * sin(angle + side)))
        }
        colour.setStroke()
        path.stroke()
    }
}

/// A short note over the picture ("Keys on", "Keys off"), gone after a moment; seen in full screen too, where the
/// title bar is hidden.
@MainActor
final class KeyNoteView: NSView {
    private let label = NSTextField(labelWithString: "")
    private var timer: Timer?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.7).cgColor
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        label.textColor = .white
        label.alignment = .center
        addSubview(label)
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Shows the note centred near the top of `area` for 1.2 s.
    func show(_ text: String, in area: CGRect) {
        label.stringValue = text
        let size = label.intrinsicContentSize
        let w = min(area.width - 24, size.width + 24), h = size.height + 12
        frame = CGRect(x: area.midX - w / 2, y: area.minY + 16, width: w, height: h)
        label.frame = CGRect(x: 8, y: (h - size.height) / 2, width: w - 16, height: size.height)
        alphaValue = 1
        isHidden = false
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.25
                    self?.animator().alphaValue = 0
                }, completionHandler: { MainActor.assumeIsolated { self?.isHidden = true } })
            }
        }
    }
}
