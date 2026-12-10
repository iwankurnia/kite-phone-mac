// Mapped keys at play time: KeyPlanner turns a key event into timed touches (pure, tested), TouchPlayer sends them
// on their time as scrcpy INJECT_TOUCH_EVENTs, with the points mapped to the frame's pixel size at send time.
//
// Every binding touches with a finger of its own (pointer id 0x1000 + its place in the keymap), apart from the
// mouse's (SC_POINTER_ID_MOUSE) and from each other, so a joystick, a hold and a tap can be down together.
// Timing: a tap is down, up 40 ms later; a double tap two of them with 80 ms between; a swipe moves every ~16 ms
// along its line over its duration (180 ms by default), then up; a macro plays its recorded touches.
import CoreGraphics
import Foundation
import KitePhoneCore

/// One touch to send `atMs` after the plan starts.
public struct TouchStep: Equatable, Sendable {
    public var atMs: Int
    public var phase: TouchPhase
    public var pointer: UInt64
    public var x: Double
    public var y: Double
    public init(atMs: Int, phase: TouchPhase, pointer: UInt64, x: Double, y: Double) {
        self.atMs = atMs; self.phase = phase; self.pointer = pointer; self.x = x; self.y = y
    }
}

/// What a key event did: not mapped (the key goes on to PhoneKeymap), or consumed with touches to play.
public struct KeyOutcome: Equatable, Sendable {
    public var consumed: Bool
    public var steps: [TouchStep]
    /// The macro (its binding's index) these steps play: the planner must hear when it ends.
    public var macro: Int?
    public static let fallThrough = KeyOutcome(consumed: false, steps: [], macro: nil)
    public static func consumed(_ steps: [TouchStep], macro: Int? = nil) -> KeyOutcome {
        KeyOutcome(consumed: true, steps: steps, macro: macro)
    }
}

public struct KeyPlanner {
    public static let pointerBase: UInt64 = 0x1000
    public static let tapMs = 40
    public static let doubleTapGapMs = 80
    public static let moveEveryMs = 16

    public private(set) var keymap: Keymap
    /// Mapped keys pressed and consumed (their key-ups are ours too).
    public private(set) var down: Set<UInt16> = []
    /// Macros playing (a new press of one is ignored).
    public private(set) var playing: Set<Int> = []
    private var stickHeld: [Int: Set<Int>] = [:]     // joystick index → directions held (0 up, 1 left, 2 down, 3 right)
    private var stickTouching: Set<Int> = []

    public init(keymap: Keymap = Keymap()) { self.keymap = keymap }

    /// Mapping applies: switched on and something mapped.
    public var active: Bool { keymap.enabled && !keymap.bindings.isEmpty }

    public static func pointer(_ index: Int) -> UInt64 { pointerBase + UInt64(index) }

    /// A new keymap (opened, edited, switched): whatever was held is forgotten (the player lets go of it).
    public mutating func setKeymap(_ map: Keymap) {
        keymap = map
        releaseAll()
    }

    public mutating func releaseAll() {
        down.removeAll(); playing.removeAll(); stickHeld.removeAll(); stickTouching.removeAll()
    }

    public mutating func macroFinished(_ index: Int) { playing.remove(index) }

    /// A key pressed. `aspect` is the picture's width / height (a joystick keeps its circle round). ⌘, ⌃ and ⌥
    /// combinations are never mapped (⌥↑ stays the arrow, ⌘ keys the Mac's or the phone's shortcuts); Shift is ignored.
    public mutating func keyDown(_ code: UInt16, command: Bool = false, control: Bool = false, option: Bool = false,
                                 isRepeat: Bool = false, aspect: Double = 1) -> KeyOutcome {
        if down.contains(code) { return .consumed([]) }                 // the key's own repeats
        guard active, !command, !control, !option, let i = keymap.index(of: code) else { return .fallThrough }
        if isRepeat { return .consumed([]) }                            // held from before mapping came on
        down.insert(code)
        let b = keymap.bindings[i]
        let p = Self.pointer(i)
        switch b.kind {
        case .tap:
            var steps = Self.tap(p, b.at, from: 0)
            if b.tapCount == 2 { steps += Self.tap(p, b.at, from: Self.tapMs + Self.doubleTapGapMs) }
            return .consumed(steps)
        case .swipe:
            return .consumed(Self.swipe(p, from: b.at, to: b.to ?? b.at, ms: b.swipeMs))
        case .hold:
            return .consumed([TouchStep(atMs: 0, phase: .down, pointer: p, x: b.at.x, y: b.at.y)])
        case .joystick:
            guard let dir = b.keys.firstIndex(of: code) else { return .consumed([]) }
            stickHeld[i, default: []].insert(dir)
            return .consumed(stick(i, b, aspect: aspect))
        case .macro:
            guard !playing.contains(i), let steps = b.steps, !steps.isEmpty else { return .consumed([]) }
            playing.insert(i)
            return .consumed(steps.map { TouchStep(atMs: $0.t, phase: $0.phase, pointer: p, x: $0.x, y: $0.y) }, macro: i)
        }
    }

    public mutating func keyUp(_ code: UInt16, aspect: Double = 1) -> KeyOutcome {
        guard down.remove(code) != nil else { return .fallThrough }
        guard let i = keymap.index(of: code) else { return .consumed([]) }
        let b = keymap.bindings[i]
        switch b.kind {
        case .hold:
            return .consumed([TouchStep(atMs: 0, phase: .up, pointer: Self.pointer(i), x: b.at.x, y: b.at.y)])
        case .joystick:
            if let dir = b.keys.firstIndex(of: code) { stickHeld[i]?.remove(dir) }
            return .consumed(stick(i, b, aspect: aspect))
        case .tap, .swipe, .macro:
            return .consumed([])
        }
    }

    // ------------------------------------------------------------------ the shapes

    static func tap(_ p: UInt64, _ at: KeyPoint, from t: Int) -> [TouchStep] {
        [TouchStep(atMs: t, phase: .down, pointer: p, x: at.x, y: at.y),
         TouchStep(atMs: t + tapMs, phase: .up, pointer: p, x: at.x, y: at.y)]
    }

    static func swipe(_ p: UInt64, from a: KeyPoint, to b: KeyPoint, ms: Int) -> [TouchStep] {
        var steps = [TouchStep(atMs: 0, phase: .down, pointer: p, x: a.x, y: a.y)]
        let n = max(1, ms / moveEveryMs)
        for k in 1...n {
            let f = Double(k) / Double(n)
            steps.append(TouchStep(atMs: ms * k / n, phase: .move, pointer: p, x: a.x + (b.x - a.x) * f,
                                   y: a.y + (b.y - a.y) * f))
        }
        steps.append(TouchStep(atMs: ms, phase: .up, pointer: p, x: b.x, y: b.y))
        return steps
    }

    /// Where a joystick's finger is for the directions held: on its circle (diagonals too), or the centre when
    /// opposite keys cancel out.
    public static func stickPoint(centre c: KeyPoint, radius r: Double, held: Set<Int>, aspect: Double) -> KeyPoint {
        var vx = 0.0, vy = 0.0
        if held.contains(0) { vy -= 1 }
        if held.contains(2) { vy += 1 }
        if held.contains(1) { vx -= 1 }
        if held.contains(3) { vx += 1 }
        let len = (vx * vx + vy * vy).squareRoot()
        guard len > 0 else { return c }
        vx /= len; vy /= len
        // the radius is a fraction of the shorter side: as fractions of each side
        let a = aspect.isFinite && aspect > 0 ? aspect : 1
        let rx = a < 1 ? r : r / a
        let ry = a < 1 ? r * a : r
        return KeyPoint(c.x + vx * rx, c.y + vy * ry).clamped
    }

    private mutating func stick(_ i: Int, _ b: KeyBinding, aspect: Double) -> [TouchStep] {
        let p = Self.pointer(i)
        let held = stickHeld[i] ?? []
        let c = b.at
        if held.isEmpty {
            guard stickTouching.remove(i) != nil else { return [] }
            return [TouchStep(atMs: 0, phase: .move, pointer: p, x: c.x, y: c.y),
                    TouchStep(atMs: Self.moveEveryMs, phase: .up, pointer: p, x: c.x, y: c.y)]
        }
        let t = Self.stickPoint(centre: c, radius: b.radius ?? 0.1, held: held, aspect: aspect)
        if stickTouching.insert(i).inserted {
            return [TouchStep(atMs: 0, phase: .down, pointer: p, x: c.x, y: c.y),
                    TouchStep(atMs: Self.moveEveryMs, phase: .move, pointer: p, x: t.x, y: t.y)]
        }
        return [TouchStep(atMs: 0, phase: .move, pointer: p, x: t.x, y: t.y)]
    }
}

extension Geometry {
    /// A fraction of the frame as the position message (pixels of the frame's current size), or nil before the
    /// frame size is known.
    public static func position(fraction p: KeyPoint, frameWidth: Int, frameHeight: Int) -> ControlPosition? {
        guard frameWidth > 0, frameHeight > 0, frameWidth <= 0xFFFF, frameHeight <= 0xFFFF else { return nil }
        let c = p.clamped
        let x = min(Int((c.x * Double(frameWidth)).rounded(.down)), frameWidth - 1)
        let y = min(Int((c.y * Double(frameHeight)).rounded(.down)), frameHeight - 1)
        return ControlPosition(x: Int32(x), y: Int32(y), width: UInt16(frameWidth), height: UInt16(frameHeight))
    }

    /// A view point as a fraction of the picture shown in it (letterbox taken off), clamped to 0…1.
    public static func fraction(_ p: CGPoint, viewSize: CGSize, frameSize: CGSize) -> KeyPoint {
        let r = fitRect(frame: frameSize, in: viewSize)
        guard r.width > 0, r.height > 0 else { return KeyPoint(0.5, 0.5) }
        return KeyPoint(Double((p.x - r.minX) / r.width), Double((p.y - r.minY) / r.height)).clamped
    }

    /// A fraction of the picture as a point in the view.
    public static func viewPoint(_ f: KeyPoint, viewSize: CGSize, frameSize: CGSize) -> CGPoint {
        let r = fitRect(frame: frameSize, in: viewSize)
        return CGPoint(x: r.minX + CGFloat(f.x) * r.width, y: r.minY + CGFloat(f.y) * r.height)
    }
}

/// Plays planned touches on their time. A plan starting with a down on a finger that is still down lets it go
/// first (a tap pressed again during its double tap); a newer plan for a finger cancels the older one's rest.
@MainActor
public final class TouchPlayer {
    public typealias Scheduler = (_ ms: Int, _ work: @escaping @MainActor () -> Void) -> Void

    private let send: (ControlMessage) -> Void
    private let frameSize: () -> (width: Int, height: Int)
    private let schedule: Scheduler
    public var onMacroFinished: ((Int) -> Void)?

    private var generation: [UInt64: Int] = [:]
    /// Fingers down and where they are.
    public private(set) var fingers: [UInt64: KeyPoint] = [:]

    public init(send: @escaping (ControlMessage) -> Void, frameSize: @escaping () -> (width: Int, height: Int),
                schedule: Scheduler? = nil) {
        self.send = send
        self.frameSize = frameSize
        self.schedule = schedule ?? { ms, work in
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(ms)) { MainActor.assumeIsolated { work() } }
        }
    }

    public func run(_ steps: [TouchStep], macro: Int? = nil) {
        guard !steps.isEmpty else { return }
        var gens: [UInt64: Int] = [:]
        for p in Set(steps.map(\.pointer)) {
            let g = (generation[p] ?? 0) + 1
            generation[p] = g
            gens[p] = g
            if steps.first(where: { $0.pointer == p })?.phase == .down, let at = fingers[p] { touch(.up, p, at) }
        }
        // steps of the same time go together, in their order
        var groups: [(Int, [TouchStep])] = []
        for s in steps.sorted(by: { $0.atMs < $1.atMs }) {
            if let last = groups.last, last.0 == s.atMs { groups[groups.count - 1].1.append(s) } else { groups.append((s.atMs, [s])) }
        }
        let lastTime = groups.last?.0 ?? 0
        for (time, group) in groups {
            let work: @MainActor () -> Void = { [weak self] in
                guard let self else { return }
                var live = false
                for s in group where self.generation[s.pointer] == gens[s.pointer] {
                    live = true
                    self.touch(s.phase, s.pointer, KeyPoint(s.x, s.y))
                }
                if time == lastTime, let m = macro, live { self.onMacroFinished?(m) }
            }
            if time <= 0 { work() } else { schedule(time, work) }
        }
    }

    /// Lets go of every finger and drops what is still to come (focus lost, mapping off, stream restarted).
    public func releaseAll() {
        for p in Array(generation.keys) { generation[p, default: 0] += 1 }
        for (p, at) in fingers { touch(.up, p, at) }
        fingers.removeAll()
    }

    private func touch(_ phase: TouchPhase, _ p: UInt64, _ at: KeyPoint) {
        switch phase {
        case .down, .move: fingers[p] = at
        case .up: fingers[p] = nil
        }
        let size = frameSize()
        guard let pos = Geometry.position(fraction: at, frameWidth: size.width, frameHeight: size.height) else { return }
        let action: MotionAction = phase == .down ? .down : phase == .up ? .up : .move
        send(.injectTouch(action: action, pointerId: p, position: pos, pressure: phase == .up ? 0 : 1, actionButton: 0,
                          buttons: 0))
    }
}
