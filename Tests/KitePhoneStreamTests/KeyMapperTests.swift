// Mapped keys: the keymap model and its file, the presets, the planner (key → timed touches), the player and
// fractions → frame pixels.
import CoreGraphics
import Foundation
import Testing
import KitePhoneCore
@testable import KitePhoneStream

@Suite struct KeymapModelTests {
    init() { TestHome.setUp() }

    @Test func codableRoundTrip() throws {
        let map = Keymap(enabled: false, preset: nil, bindings: [
            .tap(0x00, KeyPoint(0.1, 0.2), taps: 2),
            .swipe(0x01, from: KeyPoint(0.5, 0.7), to: KeyPoint(0.5, 0.3), ms: 250),
            .hold(0x02, KeyPoint(0.9, 0.9)),
            .joystick(keys: [0x0D, 0x06, 0x07, 0x08], centre: KeyPoint(0.2, 0.8), radius: 0.12),
            .macro(0x03, steps: [MacroStep(t: 0, phase: .down, x: 0.3, y: 0.3), MacroStep(t: 50, phase: .up, x: 0.3, y: 0.3)]),
        ])
        let data = try JSONEncoder().encode(map)
        let back = try JSONDecoder().decode(Keymap.self, from: data)
        #expect(back == map)
        #expect(back.version == Keymap.currentVersion)
    }

    @Test func lenientDecoding() throws {
        let json = """
        {"version": 7, "enabled": true, "bindings": [
          {"kind": "tap", "keys": [0], "at": {"x": 1.5, "y": -2}},
          {"kind": "teleport", "keys": [1], "at": {"x": 0.5, "y": 0.5}},
          {"kind": "swipe", "keys": [2], "at": {"x": 0.5, "y": 0.5}},
          {"kind": "joystick", "keys": [1, 1, 2, 3], "at": {"x": 0.5, "y": 0.5}, "radius": 0.1}
        ]}
        """
        let map = try JSONDecoder().decode(Keymap.self, from: Data(json.utf8))
        // the unknown kind, the swipe without an end and the joystick with a repeated key are left out
        #expect(map.bindings.count == 1)
        #expect(map.bindings[0].at == KeyPoint(1, 0))
        #expect(map.bindings[0].tapCount == 1)
    }

    @Test func presets() {
        for pkg in ["com.ss.android.ugc.trill", "com.zhiliaoapp.musically", "com.instagram.android", "com.google.android.youtube"] {
            let p = KeymapPresets.preset(for: pkg)
            #expect(p != nil)
            #expect(p?.enabled == true)
            #expect(p?.bindings.count == 5)
        }
        #expect(KeymapPresets.preset(for: "com.example.game") == nil)
        let yt = KeymapPresets.preset(for: "com.google.android.youtube")!
        #expect(yt.preset == "YouTube")
        let down = yt.bindings[yt.index(of: KeyNames.down)!]
        #expect(down.kind == .swipe && down.at == KeyPoint(0.5, 0.7) && down.to == KeyPoint(0.5, 0.3))
        let up = yt.bindings[yt.index(of: KeyNames.up)!]
        #expect(up.at == KeyPoint(0.5, 0.3) && up.to == KeyPoint(0.5, 0.7))
        let space = yt.bindings[yt.index(of: KeyNames.space)!]
        #expect(space.kind == .tap && space.at == KeyPoint(0.5, 0.5) && space.tapCount == 1)
        let left = yt.bindings[yt.index(of: KeyNames.left)!]
        #expect(left.kind == .tap && left.tapCount == 2 && left.at == KeyPoint(0.25, 0.5))
        let right = yt.bindings[yt.index(of: KeyNames.right)!]
        #expect(right.tapCount == 2 && right.at == KeyPoint(0.75, 0.5))
    }

    @Test func storeCopiesPresetThenKeepsEdits() throws {
        let pkg = "com.instagram.android"
        let path = try #require(KeymapStore.file(pkg))
        try? FileManager.default.removeItem(atPath: path)
        var map = KeymapStore.load(pkg)
        #expect(map.preset == "Instagram")
        #expect(FileManager.default.fileExists(atPath: path))      // copied on first use
        map.bindings.removeAll()
        map.enabled = false
        try KeymapStore.save(map, pkg)
        let again = KeymapStore.load(pkg)
        #expect(again.bindings.isEmpty && !again.enabled)          // the edit, not the preset again
        // never the real data folder (all test targets share one process and its KITE_PHONE_HOME, so the
        // folder may be another target's temporary one; GitHub's runner showed that)
        #expect(!path.hasPrefix(NSHomeDirectory() + "/Library/Application Support/KitePhone"))
    }

    @Test func storeOtherAppsAndBadNames() throws {
        let fresh = KeymapStore.load("com.example.none\(getpid())")
        #expect(fresh.bindings.isEmpty && fresh.enabled && fresh.preset == nil)
        #expect(KeymapStore.file("../etc/passwd") == nil)
        #expect(KeymapStore.file("a/b") == nil)
        #expect(KeymapStore.file("") == nil)
        #expect(KeymapStore.file(KeymapStore.screenKey) != nil)
        #expect(throws: (any Error).self) { try KeymapStore.save(Keymap(), "no/slashes") }
    }

    @Test func putReplacesKeys() {
        var map = Keymap(bindings: [.tap(0x00, KeyPoint(0.1, 0.1)),
                                    .joystick(keys: [0x0D, 0x06, 0x07, 0x08], centre: KeyPoint(0.5, 0.5), radius: 0.1)])
        let removed = map.put(.swipe(0x00, from: KeyPoint(0, 0), to: KeyPoint(1, 1)))
        #expect(removed.count == 1 && removed[0].kind == .tap)
        #expect(map.bindings.count == 2 && map.bindings[1].kind == .swipe)
        // a joystick that loses a key goes as a whole
        let gone = map.put(.hold(0x06, KeyPoint(0.2, 0.2)))
        #expect(gone.first?.kind == .joystick)
        #expect(map.bindings.map(\.kind) == [.swipe, .hold])
        // changing a binding's own key keeps its place
        var b = map.bindings[0]
        b.keys = [0x09]
        map.put(b, replacing: 0)
        #expect(map.bindings[0].keys == [0x09] && map.bindings.count == 2)
    }

    @Test func keyNames() {
        #expect(KeyNames.label(KeyNames.space) == "Space")
        #expect(KeyNames.label(0x0D) == "W")
        #expect(KeyNames.label(KeyNames.down) == "↓")
        #expect(KeyNames.label(0x7A) == "F1")
        #expect(KeyNames.isMappable(0x12))                         // 1
        #expect(!KeyNames.isMappable(KeyNames.escape))
        #expect(!KeyNames.isMappable(0x24))                        // Return
        #expect(!KeyNames.isMappable(0x37))                        // ⌘
    }
}

@Suite struct KeyPlannerTests {
    init() { TestHome.setUp() }

    static let w: UInt16 = 0x0D, a: UInt16 = 0x00, s: UInt16 = 0x01, d: UInt16 = 0x02
    static let t: UInt16 = 0x11, h: UInt16 = 0x04, m: UInt16 = 0x2E

    static func map() -> Keymap {
        Keymap(bindings: [
            .tap(t, KeyPoint(0.5, 0.5)),                                                         // 0
            .swipe(KeyNames.down, from: KeyPoint(0.5, 0.7), to: KeyPoint(0.5, 0.3)),             // 1
            .hold(h, KeyPoint(0.8, 0.8)),                                                        // 2
            .joystick(keys: [w, a, s, d], centre: KeyPoint(0.25, 0.75), radius: 0.1),            // 3
            .macro(m, steps: [MacroStep(t: 0, phase: .down, x: 0.1, y: 0.1),
                              MacroStep(t: 300, phase: .up, x: 0.1, y: 0.1),
                              MacroStep(t: 900, phase: .down, x: 0.2, y: 0.2),
                              MacroStep(t: 950, phase: .up, x: 0.2, y: 0.2)]),                    // 4
            .tap(KeyNames.left, KeyPoint(0.25, 0.5), taps: 2),                                   // 5
        ])
    }

    @Test func tap() {
        var p = KeyPlanner(keymap: Self.map())
        let o = p.keyDown(Self.t)
        #expect(o.consumed)
        #expect(o.steps == [TouchStep(atMs: 0, phase: .down, pointer: 0x1000, x: 0.5, y: 0.5),
                            TouchStep(atMs: 40, phase: .up, pointer: 0x1000, x: 0.5, y: 0.5)])
        #expect(p.keyDown(Self.t, isRepeat: true) == .consumed([]))        // repeats do nothing
        #expect(p.keyUp(Self.t) == .consumed([]))
        #expect(p.keyUp(Self.t) == .fallThrough)                          // not ours any more
    }

    @Test func doubleTap() {
        var p = KeyPlanner(keymap: Self.map())
        let o = p.keyDown(KeyNames.left)
        #expect(o.steps.map(\.atMs) == [0, 40, 120, 160])
        #expect(o.steps.map(\.phase) == [.down, .up, .down, .up])
        #expect(Set(o.steps.map(\.pointer)) == [0x1005])
    }

    @Test func swipe() {
        var p = KeyPlanner(keymap: Self.map())
        let o = p.keyDown(KeyNames.down)
        let steps = o.steps
        #expect(steps.first == TouchStep(atMs: 0, phase: .down, pointer: 0x1001, x: 0.5, y: 0.7))
        #expect(steps.last == TouchStep(atMs: 180, phase: .up, pointer: 0x1001, x: 0.5, y: 0.3))
        let moves = steps.filter { $0.phase == .move }
        #expect(moves.count == 180 / 16)
        #expect(moves.last.map { abs($0.y - 0.3) < 1e-9 && $0.atMs == 180 } == true)
        // moves are about 16 ms apart and go one way
        for (x, y) in zip(moves, moves.dropFirst()) {
            #expect(y.atMs - x.atMs >= 15 && y.atMs - x.atMs <= 17)
            #expect(y.y < x.y)
        }
    }

    @Test func hold() {
        var p = KeyPlanner(keymap: Self.map())
        #expect(p.keyDown(Self.h).steps == [TouchStep(atMs: 0, phase: .down, pointer: 0x1002, x: 0.8, y: 0.8)])
        #expect(p.keyDown(Self.h, isRepeat: true).steps.isEmpty)
        #expect(p.keyUp(Self.h).steps == [TouchStep(atMs: 0, phase: .up, pointer: 0x1002, x: 0.8, y: 0.8)])
    }

    @Test func joystickAndDiagonals() {
        var p = KeyPlanner(keymap: Self.map())
        let ptr: UInt64 = 0x1003
        // W: down at the centre, then up by the radius (portrait 1:2 picture: y fraction is half the x one)
        let up = p.keyDown(Self.w, aspect: 0.5)
        #expect(up.steps.count == 2)
        #expect(up.steps[0] == TouchStep(atMs: 0, phase: .down, pointer: ptr, x: 0.25, y: 0.75))
        #expect(up.steps[1].phase == .move && up.steps[1].atMs == 16)
        #expect(abs(up.steps[1].x - 0.25) < 1e-9 && abs(up.steps[1].y - (0.75 - 0.05)) < 1e-9)
        // W+D: a diagonal on the circle, same finger, no new down
        let diag = p.keyDown(Self.d, aspect: 0.5)
        #expect(diag.steps.count == 1 && diag.steps[0].phase == .move && diag.steps[0].pointer == ptr)
        let k = 1 / 2.0.squareRoot()
        #expect(abs(diag.steps[0].x - (0.25 + 0.1 * k)) < 1e-9 && abs(diag.steps[0].y - (0.75 - 0.05 * k)) < 1e-9)
        // let go of W: straight right
        let right = p.keyUp(Self.w, aspect: 0.5)
        #expect(abs(right.steps[0].x - 0.35) < 1e-9 && abs(right.steps[0].y - 0.75) < 1e-9)
        // A as well: left and right cancel out, the finger back at the centre but still down
        let both = p.keyDown(Self.a, aspect: 0.5)
        #expect(both.steps == [TouchStep(atMs: 0, phase: .move, pointer: ptr, x: 0.25, y: 0.75)])
        _ = p.keyUp(Self.a, aspect: 0.5)
        // all let go: back to the centre and up
        let off = p.keyUp(Self.d, aspect: 0.5)
        #expect(off.steps == [TouchStep(atMs: 0, phase: .move, pointer: ptr, x: 0.25, y: 0.75),
                              TouchStep(atMs: 16, phase: .up, pointer: ptr, x: 0.25, y: 0.75)])
    }

    @Test func stickPointLandscape() {
        // landscape 2:1: the radius is a fraction of the height; x moves half as far as a fraction
        let q = KeyPlanner.stickPoint(centre: KeyPoint(0.5, 0.5), radius: 0.2, held: [3], aspect: 2)
        #expect(abs(q.x - 0.6) < 1e-9 && abs(q.y - 0.5) < 1e-9)
        let v = KeyPlanner.stickPoint(centre: KeyPoint(0.5, 0.5), radius: 0.2, held: [2], aspect: 2)
        #expect(abs(v.y - 0.7) < 1e-9)
    }

    @Test func macroTimingAndNoRestartWhilePlaying() {
        var p = KeyPlanner(keymap: Self.map())
        let o = p.keyDown(Self.m)
        #expect(o.macro == 4)
        #expect(o.steps.map(\.atMs) == [0, 300, 900, 950])
        #expect(o.steps.allSatisfy { $0.pointer == 0x1004 })
        _ = p.keyUp(Self.m)
        // pressed again while it plays: ignored, but still consumed
        #expect(p.keyDown(Self.m) == .consumed([]))
        _ = p.keyUp(Self.m)
        p.macroFinished(4)
        #expect(p.keyDown(Self.m).steps.count == 4)
    }

    @Test func fallThroughWhenOffUnmappedOrWithModifiers() {
        var off = Self.map()
        off.enabled = false
        var p = KeyPlanner(keymap: off)
        #expect(!p.active)
        #expect(p.keyDown(Self.t) == .fallThrough)
        #expect(p.keyUp(Self.t) == .fallThrough)

        var q = KeyPlanner(keymap: Self.map())
        #expect(q.keyDown(0x0E) == .fallThrough)                           // E: not mapped
        #expect(q.keyDown(Self.t, command: true) == .fallThrough)          // ⌘ never mapped
        #expect(q.keyDown(KeyNames.down, option: true) == .fallThrough)    // ⌥↓ stays the arrow
        #expect(q.keyDown(Self.t, control: true) == .fallThrough)
        var empty = KeyPlanner(keymap: Keymap())
        #expect(empty.keyDown(Self.t) == .fallThrough)                     // nothing mapped

        // a repeat of a key held from before mapping came on: consumed, nothing played, its up not ours
        #expect(q.keyDown(Self.h, isRepeat: true) == .consumed([]))
        #expect(q.keyUp(Self.h) == .fallThrough)
    }

    @Test func releaseAllForgetsHeldKeys() {
        var p = KeyPlanner(keymap: Self.map())
        _ = p.keyDown(Self.h)
        _ = p.keyDown(Self.w)
        _ = p.keyDown(Self.m)
        p.releaseAll()
        #expect(p.down.isEmpty && p.playing.isEmpty)
        #expect(p.keyUp(Self.h) == .fallThrough)
        // the joystick starts afresh with a down
        #expect(p.keyDown(Self.w).steps.first?.phase == .down)
    }
}

@MainActor
@Suite struct TouchPlayerTests {
    init() { TestHome.setUp() }

    @MainActor final class Rig {
        var sent: [ControlMessage] = []
        var pending: [(Int, @MainActor () -> Void)] = []
        var size = (width: 1000, height: 2000)
        var finished: [Int] = []
        lazy var player: TouchPlayer = {
            let p = TouchPlayer(send: { [unowned self] in self.sent.append($0) }, frameSize: { [unowned self] in self.size },
                                schedule: { [unowned self] ms, work in self.pending.append((ms, work)) })
            p.onMacroFinished = { [unowned self] in self.finished.append($0) }
            return p
        }()
        func runPending() {
            let work = pending.sorted { $0.0 < $1.0 }
            pending = []
            for (_, w) in work { w() }
        }
    }

    func touch(_ m: ControlMessage) -> (MotionAction, UInt64, Int32, Int32)? {
        if case let .injectTouch(action, pointer, pos, _, _, _) = m { return (action, pointer, pos.x, pos.y) }
        return nil
    }

    @Test func tapIsSentOnTime() {
        let r = Rig()
        var planner = KeyPlanner(keymap: KeyPlannerTests.map())
        r.player.run(planner.keyDown(KeyPlannerTests.t).steps)
        #expect(r.sent.count == 1)                                  // the down now
        #expect(r.pending.map(\.0) == [40])                         // the up in 40 ms
        r.runPending()
        let t = r.sent.compactMap(touch)
        #expect(t.map(\.0) == [.down, .up])
        #expect(t[0].1 == 0x1000 && t[0].2 == 500 && t[0].3 == 1000)
    }

    @Test func fractionsMapToTheCurrentFrameSize() {
        let r = Rig()
        r.player.run([TouchStep(atMs: 0, phase: .down, pointer: 0x1002, x: 0.5, y: 0.5)])
        r.size = (width: 2000, height: 1000)                        // turned round while held
        r.player.run([TouchStep(atMs: 0, phase: .up, pointer: 0x1002, x: 0.5, y: 0.5)])
        guard case let .injectTouch(_, _, pos, _, _, _) = r.sent[1] else { Issue.record("no touch"); return }
        #expect(pos == ControlPosition(x: 1000, y: 500, width: 2000, height: 1000))
        // the far edge stays inside the frame
        #expect(Geometry.position(fraction: KeyPoint(1, 1), frameWidth: 1080, frameHeight: 2400)
                == ControlPosition(x: 1079, y: 2399, width: 1080, height: 2400))
        #expect(Geometry.position(fraction: KeyPoint(0.5, 0.5), frameWidth: 0, frameHeight: 0) == nil)
    }

    @Test func releaseAllLetsGoAndCancelsTheRest() {
        let r = Rig()
        r.player.run([TouchStep(atMs: 0, phase: .down, pointer: 0x1002, x: 0.8, y: 0.8)])
        r.player.run(KeyPlanner.swipe(0x1001, from: KeyPoint(0.5, 0.7), to: KeyPoint(0.5, 0.3), ms: 180))
        #expect(Set(r.player.fingers.keys) == [0x1001, 0x1002])
        r.sent = []
        r.player.releaseAll()
        let ups = r.sent.compactMap(touch)
        #expect(ups.count == 2 && ups.allSatisfy { $0.0 == .up })
        #expect(r.player.fingers.isEmpty)
        r.sent = []
        r.runPending()                                              // the swipe's rest is dropped
        #expect(r.sent.isEmpty)
    }

    @Test func aNewDownOnAHeldFingerLetsGoFirst() {
        let r = Rig()
        r.player.run([TouchStep(atMs: 0, phase: .down, pointer: 0x1000, x: 0.1, y: 0.1)])
        r.player.run([TouchStep(atMs: 0, phase: .down, pointer: 0x1000, x: 0.2, y: 0.2)])
        #expect(r.sent.compactMap(touch).map(\.0) == [.down, .up, .down])
        // separate fingers do not disturb each other, nor the mouse
        r.player.run([TouchStep(atMs: 0, phase: .down, pointer: 0x1003, x: 0.3, y: 0.3)])
        #expect(r.sent.compactMap(touch).map(\.1) == [0x1000, 0x1000, 0x1000, 0x1003])
        #expect(!r.sent.compactMap(touch).contains { $0.1 == ControlMessage.pointerIdMouse })
    }

    @Test func macroReportsItsEnd() {
        let r = Rig()
        var planner = KeyPlanner(keymap: KeyPlannerTests.map())
        let o = planner.keyDown(KeyPlannerTests.m)
        r.player.run(o.steps, macro: o.macro)
        #expect(r.pending.map(\.0) == [300, 900, 950])
        #expect(r.finished.isEmpty)
        r.runPending()
        #expect(r.finished == [4])
        #expect(r.sent.compactMap(touch).map(\.0) == [.down, .up, .down, .up])
    }

    @Test func viewFractionsAllowForTheLetterbox() {
        // a 1080×2400 frame in a 500×800 view: the picture is 360 wide, 70 in from each side
        let view = CGSize(width: 500, height: 800), frame = CGSize(width: 1080, height: 2400)
        let f = Geometry.fraction(CGPoint(x: 250, y: 400), viewSize: view, frameSize: frame)
        #expect(abs(f.x - 0.5) < 1e-9 && abs(f.y - 0.5) < 1e-9)
        let edge = Geometry.fraction(CGPoint(x: 10, y: 0), viewSize: view, frameSize: frame)
        #expect(edge.x == 0 && edge.y == 0)
        let p = Geometry.viewPoint(KeyPoint(0.25, 0.5), viewSize: view, frameSize: frame)
        #expect(abs(p.x - 160) < 1e-9 && abs(p.y - 400) < 1e-9)
    }
}
