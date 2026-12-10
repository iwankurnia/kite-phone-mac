// Mapped keys ("like a macro"): a key on the Mac plays touches on the phone. One keymap per Android app (by package;
// the same app on another phone shares it), stored as <Paths.home>/keys/<package>.json, with presets for the video
// apps. Points are fractions (0…1) of the picture, so they survive resizing, the fit switch and full screen.
//
//   tap       a touch down and up at a point (taps: 2 = a quick double tap)
//   swipe     down at `at`, moves along the line to `to` over durationMs, up
//   hold      down while the key is held, up when it is let go
//   joystick  four keys (up, left, down, right) drag one finger from the centre by `radius`; diagonals when two
//             are held; back to the centre and up when all are let go
//   macro     recorded touches played back with their timing
//
// KitePhoneStream plans the touches (KeyPlanner), plays them (TouchPlayer) and edits keymaps (KeyEditorView).
import Foundation

/// A point as fractions of the picture (0…1, top-left origin).
public struct KeyPoint: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }

    public var clamped: KeyPoint { KeyPoint(min(max(x.isFinite ? x : 0.5, 0), 1), min(max(y.isFinite ? y : 0.5, 0), 1)) }
}

public enum TouchPhase: String, Codable, Equatable, Sendable { case down, move, up }

/// One recorded touch of a macro: `t` ms after the macro starts.
public struct MacroStep: Codable, Equatable, Sendable {
    public var t: Int
    public var phase: TouchPhase
    public var x: Double
    public var y: Double
    public init(t: Int, phase: TouchPhase, x: Double, y: Double) { self.t = t; self.phase = phase; self.x = x; self.y = y }
}

public struct KeyBinding: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Equatable, Sendable, CaseIterable { case tap, swipe, hold, joystick, macro }

    public static let defaultSwipeMs = 180
    public static let maxMacroSteps = 4000
    public static let maxMacroMs = 120_000

    public var kind: Kind
    /// Mac key codes (kVK_*): one key; a joystick's four in the order up, left, down, right.
    public var keys: [UInt16]
    /// The tap or hold point, a swipe's start, a joystick's centre, a macro's marker (its first touch).
    public var at: KeyPoint
    /// A swipe's end.
    public var to: KeyPoint?
    /// A tap: 1, or 2 for a double tap.
    public var taps: Int?
    /// A swipe's length in time.
    public var durationMs: Int?
    /// A joystick's reach, as a fraction of the picture's shorter side.
    public var radius: Double?
    /// A macro's touches.
    public var steps: [MacroStep]?

    public init(kind: Kind, keys: [UInt16], at: KeyPoint, to: KeyPoint? = nil, taps: Int? = nil, durationMs: Int? = nil,
                radius: Double? = nil, steps: [MacroStep]? = nil) {
        self.kind = kind; self.keys = keys; self.at = at; self.to = to; self.taps = taps; self.durationMs = durationMs
        self.radius = radius; self.steps = steps
    }

    public static func tap(_ key: UInt16, _ p: KeyPoint, taps: Int = 1) -> KeyBinding {
        KeyBinding(kind: .tap, keys: [key], at: p, taps: taps)
    }
    public static func swipe(_ key: UInt16, from: KeyPoint, to: KeyPoint, ms: Int = defaultSwipeMs) -> KeyBinding {
        KeyBinding(kind: .swipe, keys: [key], at: from, to: to, durationMs: ms)
    }
    public static func hold(_ key: UInt16, _ p: KeyPoint) -> KeyBinding { KeyBinding(kind: .hold, keys: [key], at: p) }
    public static func joystick(keys: [UInt16], centre: KeyPoint, radius: Double) -> KeyBinding {
        KeyBinding(kind: .joystick, keys: keys, at: centre, radius: radius)
    }
    public static func macro(_ key: UInt16, steps: [MacroStep]) -> KeyBinding {
        let first = steps.first.map { KeyPoint($0.x, $0.y) } ?? KeyPoint(0.5, 0.5)
        return KeyBinding(kind: .macro, keys: [key], at: first, steps: steps)
    }

    public var swipeMs: Int { min(max(durationMs ?? Self.defaultSwipeMs, 20), 5000) }
    public var tapCount: Int { taps == 2 ? 2 : 1 }

    /// The binding made safe to play (fractions in 0…1, counts and times in range), or nil when it cannot be.
    public var sanitised: KeyBinding? {
        var b = self
        b.at = at.clamped
        b.to = to?.clamped
        switch kind {
        case .tap:
            guard keys.count == 1 else { return nil }
            b.taps = tapCount
        case .hold:
            guard keys.count == 1 else { return nil }
        case .swipe:
            guard keys.count == 1, b.to != nil else { return nil }
            b.durationMs = swipeMs
        case .joystick:
            guard keys.count == 4, Set(keys).count == 4, let r = radius, r.isFinite else { return nil }
            b.radius = min(max(r, 0.01), 1)
        case .macro:
            guard keys.count == 1, var s = steps, !s.isEmpty else { return nil }
            s = Array(s.prefix(Self.maxMacroSteps)).map {
                MacroStep(t: min(max($0.t, 0), Self.maxMacroMs), phase: $0.phase,
                          x: KeyPoint($0.x, $0.y).clamped.x, y: KeyPoint($0.x, $0.y).clamped.y)
            }
            s.sort { $0.t < $1.t }                 // stable: equal times keep their order
            if s.last?.phase != .up, let last = s.last {
                s.append(MacroStep(t: last.t, phase: .up, x: last.x, y: last.y))
            }
            b.steps = s
        }
        return b
    }
}

public struct Keymap: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public var version: Int
    /// Mapped keys on (the title bar's keyboard, ⌃⌘K). Remembered per app.
    public var enabled: Bool
    /// The preset it was copied from ("TikTok"), nil for none.
    public var preset: String?
    public var bindings: [KeyBinding]

    public init(enabled: Bool = true, preset: String? = nil, bindings: [KeyBinding] = []) {
        self.version = Self.currentVersion; self.enabled = enabled; self.preset = preset; self.bindings = bindings
    }

    private enum CodingKeys: String, CodingKey { case version, enabled, preset, bindings }

    /// Lenient: a binding that does not read (a kind from a newer version, a broken entry) is left out, not the file.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = (try? c.decode(Int.self, forKey: .version)) ?? Self.currentVersion
        enabled = (try? c.decode(Bool.self, forKey: .enabled)) ?? true
        preset = try? c.decode(String.self, forKey: .preset)
        let lossy = (try? c.decode([Lossy].self, forKey: .bindings)) ?? []
        bindings = lossy.compactMap { $0.value?.sanitised }
    }

    private struct Lossy: Decodable {
        let value: KeyBinding?
        init(from decoder: Decoder) throws { value = try? KeyBinding(from: decoder) }
    }

    /// The binding that uses this key, if any.
    public func index(of key: UInt16) -> Int? { bindings.firstIndex { $0.keys.contains(key) } }

    /// Puts a binding in, taking its keys away from the bindings that had them (a joystick that loses one of its
    /// keys goes as a whole). Returns the bindings it replaced.
    @discardableResult
    public mutating func put(_ binding: KeyBinding, replacing old: Int? = nil) -> [KeyBinding] {
        var removed: [KeyBinding] = []
        var kept: [KeyBinding] = []
        var insertAt: Int?
        for (i, b) in bindings.enumerated() {
            if i == old { insertAt = kept.count; continue }
            if b.keys.contains(where: binding.keys.contains) { removed.append(b); continue }
            kept.append(b)
        }
        if let i = insertAt { kept.insert(binding, at: i) } else { kept.append(binding) }
        bindings = kept
        return removed
    }
}

/// The keymaps an app starts with (copied into its own file the first time it is used, then editable).
public enum KeymapPresets {
    /// The video apps: ↓ next video (swipe up 40 % of the height through the centre), ↑ previous, Space play/pause
    /// (a tap in the centre), ← / → a quick double tap at a quarter / three quarters of the width (YouTube's 10 s
    /// seek; harmless elsewhere).
    public static func video(_ name: String) -> Keymap {
        Keymap(enabled: true, preset: name, bindings: [
            .swipe(KeyNames.down, from: KeyPoint(0.5, 0.7), to: KeyPoint(0.5, 0.3)),
            .swipe(KeyNames.up, from: KeyPoint(0.5, 0.3), to: KeyPoint(0.5, 0.7)),
            .tap(KeyNames.space, KeyPoint(0.5, 0.5)),
            .tap(KeyNames.left, KeyPoint(0.25, 0.5), taps: 2),
            .tap(KeyNames.right, KeyPoint(0.75, 0.5), taps: 2),
        ])
    }

    /// package → preset name
    public static let names: [String: String] = [
        "com.ss.android.ugc.trill": "TikTok",
        "com.zhiliaoapp.musically": "TikTok",
        "com.instagram.android": "Instagram",
        "com.google.android.youtube": "YouTube",
    ]

    public static func preset(for package: String) -> Keymap? { names[package].map(video) }
}

/// Where keymaps live and how they are read and written.
public enum KeymapStore {
    /// The key the phone's own screen is stored under (not a package: it has no dot).
    public static let screenKey = "screen"

    public static var dir: String { Paths.join(Paths.home, "keys") }

    /// An Android package name or `screenKey`; anything else (a path, a stray character) is refused.
    public static func isValidKey(_ key: String) -> Bool {
        guard !key.isEmpty, key.count <= 255, !key.hasPrefix(".") else { return false }
        return key.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) && $0.isASCII || $0 == "." || $0 == "_" }
    }

    public static func file(_ key: String) -> String? {
        isValidKey(key) ? Paths.join(dir, key + ".json") : nil
    }

    /// The app's keymap: its own file; else its preset, copied into its file now; else an empty one.
    public static func load(_ key: String) -> Keymap {
        if let path = file(key), let data = FileManager.default.contents(atPath: path),
           let map = try? JSONDecoder().decode(Keymap.self, from: data) {
            return map
        }
        if let preset = KeymapPresets.preset(for: key) {
            try? save(preset, key)
            return preset
        }
        return Keymap()
    }

    public static func save(_ map: Keymap, _ key: String) throws {
        guard let path = file(key) else { throw CocoaError(.fileWriteInvalidFileName) }
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        var m = map
        m.version = Keymap.currentVersion
        try enc.encode(m).write(to: URL(fileURLWithPath: path), options: .atomic)
    }
}

/// The Mac keys a keymap may use and their names on the markers.
public enum KeyNames {
    public static let up: UInt16 = 0x7E, down: UInt16 = 0x7D, left: UInt16 = 0x7B, right: UInt16 = 0x7C
    public static let space: UInt16 = 0x31
    public static let escape: UInt16 = 0x35

    private static let names: [UInt16: String] = {
        var t: [UInt16: String] = [:]
        let letters: [(UInt16, String)] = [
            (0x00, "A"), (0x0B, "B"), (0x08, "C"), (0x02, "D"), (0x0E, "E"), (0x03, "F"), (0x05, "G"), (0x04, "H"),
            (0x22, "I"), (0x26, "J"), (0x28, "K"), (0x25, "L"), (0x2E, "M"), (0x2D, "N"), (0x1F, "O"), (0x23, "P"),
            (0x0C, "Q"), (0x0F, "R"), (0x01, "S"), (0x11, "T"), (0x20, "U"), (0x09, "V"), (0x0D, "W"), (0x07, "X"),
            (0x10, "Y"), (0x06, "Z"),
        ]
        for (c, n) in letters { t[c] = n }
        let digits: [(UInt16, String)] = [(0x1D, "0"), (0x12, "1"), (0x13, "2"), (0x14, "3"), (0x15, "4"), (0x17, "5"),
                                          (0x16, "6"), (0x1A, "7"), (0x1C, "8"), (0x19, "9")]
        for (c, n) in digits { t[c] = n }
        let punctuation: [(UInt16, String)] = [(0x18, "="), (0x1B, "-"), (0x1E, "]"), (0x21, "["), (0x27, "'"), (0x29, ";"),
                                               (0x2A, "\\"), (0x2B, ","), (0x2C, "/"), (0x2F, "."), (0x32, "`"), (0x0A, "§")]
        for (c, n) in punctuation { t[c] = n }
        t[space] = "Space"
        t[up] = "↑"; t[down] = "↓"; t[left] = "←"; t[right] = "→"
        let fkeys: [UInt16] = [0x7A, 0x78, 0x63, 0x76, 0x60, 0x61, 0x62, 0x64, 0x65, 0x6D, 0x67, 0x6F]
        for (i, c) in fkeys.enumerated() { t[c] = "F\(i + 1)" }
        let pad: [(UInt16, String)] = [(0x52, "0"), (0x53, "1"), (0x54, "2"), (0x55, "3"), (0x56, "4"), (0x57, "5"),
                                       (0x58, "6"), (0x59, "7"), (0x5B, "8"), (0x5C, "9")]
        for (c, n) in pad { t[c] = "Pad " + n }
        return t
    }()

    /// Keys that may be mapped: letters, digits, punctuation, Space, the arrows, F1–F12 and the keypad's digits.
    /// Escape (leaves the editor), Return, Tab, Delete and the modifiers are never mapped.
    public static func isMappable(_ code: UInt16) -> Bool { names[code] != nil }

    public static func label(_ code: UInt16) -> String { names[code] ?? "#\(code)" }
}
