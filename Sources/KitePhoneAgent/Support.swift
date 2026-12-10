// Small things the KiteOS Python took from its standard library (Windows Agent/Text.cs): shlex.quote, clean_text,
// str.rsplit, hashlib.sha1, plus the locks and boxes the agent's threads share. No packages: written here.
import Foundation
import KitePhoneCore

/// A value shared between the main actor and the agent's worker threads (KiteOS: the GIL did this).
final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value

    init(_ value: Value) { stored = value }

    var value: Value {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }

    @discardableResult
    func with<T>(_ body: (inout Value) -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        return body(&stored)
    }
}

/// Carries a value that is only ever used on one thread at a time across a @Sendable boundary (a closure handed
/// to a reader thread and called back on the main queue).
struct Carried<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}

/// KiteOS's threading.Event / Windows' CancellationToken: a worker looks at it, and waits on it a second at a time.
final class CancelFlag: @unchecked Sendable {
    private let condition = NSCondition()
    private var cancelled = false

    init() {}

    var isCancelled: Bool {
        condition.lock(); defer { condition.unlock() }
        return cancelled
    }

    func cancel() {
        condition.lock()
        cancelled = true
        condition.broadcast()
        condition.unlock()
    }

    /// Waits SECONDS or until cancelled.
    func wait(_ seconds: Double) {
        condition.lock()
        let until = Date(timeIntervalSinceNow: seconds)
        while !cancelled && Date() < until {
            _ = condition.wait(until: until)
        }
        condition.unlock()
    }
}

/// NSRegularExpression with the few calls the parsers need (ICU: the same syntax as .NET and Python's re here).
struct Rx: @unchecked Sendable {
    let re: NSRegularExpression

    /// Patterns are constants in this source, never data from the phone.
    init(_ pattern: String, _ options: NSRegularExpression.Options = []) {
        do {
            re = try NSRegularExpression(pattern: pattern, options: options)
        } catch {
            fatalError("bad pattern \(pattern): \(error)")
        }
    }

    private static func groups(_ m: NSTextCheckingResult, _ s: NSString) -> [String?] {
        (0..<m.numberOfRanges).map { i in
            let r = m.range(at: i)
            return r.location == NSNotFound ? nil : s.substring(with: r)
        }
    }

    /// The first match's groups (0 = the whole match), or nil.
    func first(_ text: String) -> [String?]? {
        let s = text as NSString
        guard let m = re.firstMatch(in: text, range: NSRange(location: 0, length: s.length)) else { return nil }
        return Rx.groups(m, s)
    }

    func all(_ text: String) -> [[String?]] {
        let s = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: s.length)).map { Rx.groups($0, s) }
    }

    func test(_ text: String) -> Bool { first(text) != nil }

    func replace(_ text: String, _ template: String) -> String {
        let s = text as NSString
        return re.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: s.length), withTemplate: template)
    }
}

enum Text {
    private static let unsafe = Rx("[^A-Za-z0-9_@%+=:,./-]")

    /// Python's shlex.quote: a value made safe as one word for the phone's shell (adb shell).
    static func shellQuote(_ s: String?) -> String {
        guard let s, !s.isEmpty else { return "''" }
        if !unsafe.test(s) { return s }
        return "'" + s.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
    }

    private static let control = Rx("[\\x00-\\x1f\\x7f]")
    private static let space = Rx("\\s+")

    /// KiteOS registry.clean_text: no control characters or newlines, no leading/trailing space, short.
    static func cleanText(_ text: String?, _ limit: Int = 80) -> String {
        var t = control.replace(text ?? "", " ")
        t = space.replace(t, " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return t.unicodeScalars.count > limit ? String(String.UnicodeScalarView(t.unicodeScalars.prefix(limit))) : t
    }

    /// Python's str.rsplit(sep, maxsplit).
    static func rsplit(_ s: String, _ sep: String, _ maxSplit: Int) -> [String] {
        var parts: [String] = []
        var rest = s
        var left = maxSplit
        while left > 0, let r = rest.range(of: sep, options: .backwards) {
            parts.insert(String(rest[r.upperBound...]), at: 0)
            rest = String(rest[..<r.lowerBound])
            left -= 1
        }
        parts.insert(rest, at: 0)
        return parts
    }

    /// ASCII digits only, at least one (Python's isdigit for what phones print).
    static func isDigits(_ s: String) -> Bool {
        !s.isEmpty && s.unicodeScalars.allSatisfy { $0.value >= 48 && $0.value <= 57 }
    }

    /// Lossy UTF-8 (what a child printed).
    static func utf8(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

    /// Strict UTF-8, or nil.
    static func strictUtf8(_ data: Data) -> String? { String(data: data, encoding: .utf8) }

    static func sha1Hex(_ text: String) -> String { SHA1.hex(Data(text.utf8)) }

    /// Python's str.lower() order for sorting by name (code point order, as .NET's Ordinal on lower case).
    static func ordinalLess(_ a: String, _ b: String) -> Bool {
        a.unicodeScalars.lexicographicallyPrecedes(b.unicodeScalars) { $0.value < $1.value }
    }
}

/// SHA-1 (FIPS 180-4), for names only: notification keys, cache folders (KiteOS hashlib.sha1).
enum SHA1 {
    static func hex(_ data: Data) -> String {
        digest(data).map { String(format: "%02x", $0) }.joined()
    }

    static func digest(_ data: Data) -> [UInt8] {
        var h: [UInt32] = [0x6745_2301, 0xEFCD_AB89, 0x98BA_DCFE, 0x1032_5476, 0xC3D2_E1F0]
        var message = [UInt8](data)
        let bitLength = UInt64(message.count) * 8
        message.append(0x80)
        while message.count % 64 != 56 { message.append(0) }
        for i in (0..<8).reversed() { message.append(UInt8((bitLength >> (UInt64(i) * 8)) & 0xff)) }
        var w = [UInt32](repeating: 0, count: 80)
        for chunk in stride(from: 0, to: message.count, by: 64) {
            for i in 0..<16 {
                let j = chunk + i * 4
                w[i] = UInt32(message[j]) << 24 | UInt32(message[j + 1]) << 16 | UInt32(message[j + 2]) << 8 | UInt32(message[j + 3])
            }
            for i in 16..<80 {
                let x = w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16]
                w[i] = (x << 1) | (x >> 31)
            }
            var a = h[0], b = h[1], c = h[2], d = h[3], e = h[4]
            for i in 0..<80 {
                let f: UInt32, k: UInt32
                switch i {
                case 0..<20: f = (b & c) | (~b & d); k = 0x5A82_7999
                case 20..<40: f = b ^ c ^ d; k = 0x6ED9_EBA1
                case 40..<60: f = (b & c) | (b & d) | (c & d); k = 0x8F1B_BCDC
                default: f = b ^ c ^ d; k = 0xCA62_C1D6
                }
                let t = ((a << 5) | (a >> 27)) &+ f &+ e &+ k &+ w[i]
                e = d; d = c; c = (b << 30) | (b >> 2); b = a; a = t
            }
            h[0] = h[0] &+ a; h[1] = h[1] &+ b; h[2] = h[2] &+ c; h[3] = h[3] &+ d; h[4] = h[4] &+ e
        }
        return h.flatMap { v in [UInt8(v >> 24), UInt8((v >> 16) & 0xff), UInt8((v >> 8) & 0xff), UInt8(v & 0xff)] }
    }
}

/// Files written atomically (KiteOS registry.save_json: a temporary file beside it, then moved over it).
enum Files {
    static func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }

    static func isDir(_ path: String) -> Bool {
        var dir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &dir) && dir.boolValue
    }

    static func isFile(_ path: String) -> Bool {
        var dir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &dir) && !dir.boolValue
    }

    static func size(_ path: String) -> Int64 {
        ((try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber)?.int64Value ?? -1
    }

    static func makeDir(_ path: String) throws {
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
    }

    static func parent(_ path: String) -> String { (path as NSString).deletingLastPathComponent }

    /// Writes DATA to PATH through a temporary file beside it.
    static func writeAtomic(_ path: String, _ data: Data) throws {
        let folder = parent(path)
        try makeDir(folder)
        let tmp = Paths.join(folder, ".kite-" + String(UUID().uuidString.prefix(8)))
        do {
            try data.write(to: URL(fileURLWithPath: tmp))
            try move(tmp, path)
        } catch {
            try? FileManager.default.removeItem(atPath: tmp)
            throw error
        }
    }

    /// rename(2): atomic, over what is there (File.Move(..., overwrite: true)).
    static func move(_ from: String, _ to: String) throws {
        if Darwin.rename(from, to) != 0 {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno),
                          userInfo: [NSLocalizedDescriptionKey: String(cString: strerror(errno))])
        }
    }

    /// Writes DATA beside PATH and moves it over PATH (the agent's ".tmp" files).
    static func replace(_ path: String, _ data: Data) throws {
        try makeDir(parent(path))
        let tmp = path + ".tmp"
        try data.write(to: URL(fileURLWithPath: tmp))
        try move(tmp, path)
    }

    static func remove(_ path: String) { try? FileManager.default.removeItem(atPath: path) }

    /// Every file under FOLDER (for what Forget removed).
    static func filesUnder(_ folder: String) -> [String] {
        guard let e = FileManager.default.enumerator(atPath: folder) else { return [] }
        var out: [String] = []
        while let rel = e.nextObject() as? String {
            let p = Paths.join(folder, rel)
            if isFile(p) { out.append(p) }
        }
        return out
    }
}
