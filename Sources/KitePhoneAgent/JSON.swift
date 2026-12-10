// JSON as KiteOS's Python reads and writes it (json.loads / json.dump(sort_keys=True, indent=2)), and as the
// Windows edition's JsonNode keeps it: objects keep their keys' order, numbers stay integers when they are, keys a
// version does not know are kept. Written here (no packages); JSONDecoder loses key order and int/float.
import Foundation

struct JSONObject: Equatable, Sendable {
    private(set) var keys: [String] = []
    private var values: [String: JSONValue] = [:]

    init() {}

    init(_ pairs: [(String, JSONValue)]) {
        for (k, v) in pairs { self[k] = v }
    }

    var count: Int { keys.count }
    var isEmpty: Bool { keys.isEmpty }

    subscript(key: String) -> JSONValue? {
        get { values[key] }
        set {
            if let newValue {
                if values.updateValue(newValue, forKey: key) == nil { keys.append(key) }
            } else if values.removeValue(forKey: key) != nil {
                keys.removeAll { $0 == key }
            }
        }
    }

    var pairs: [(String, JSONValue)] { keys.map { ($0, values[$0] ?? .null) } }

    static func == (a: JSONObject, b: JSONObject) -> Bool { a.keys == b.keys && a.values == b.values }
}

indirect enum JSONValue: Equatable, Sendable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object(JSONObject)

    // ---- reading ----
    var string: String? { if case .string(let s) = self { return s }; return nil }
    var bool: Bool? { if case .bool(let b) = self { return b }; return nil }
    var array: [JSONValue]? { if case .array(let a) = self { return a }; return nil }
    var object: JSONObject? { if case .object(let o) = self { return o }; return nil }
    var isTrue: Bool { self == .bool(true) }
    var isNumber: Bool {
        switch self { case .int, .double: return true; default: return false }
    }

    /// Any number, as a Double.
    var number: Double? {
        switch self {
        case .int(let i): return Double(i)
        case .double(let d): return d
        default: return nil
        }
    }

    /// An integral number (5 or 5.0), as Int64.
    var integer: Int64? {
        switch self {
        case .int(let i): return i
        case .double(let d) where d == d.rounded(.down) && abs(d) < 9.2e18: return Int64(d)
        default: return nil
        }
    }

    /// Any number truncated to Int64 (C#'s (long)double).
    var truncated: Int64? {
        switch self {
        case .int(let i): return i
        case .double(let d) where d.isFinite && abs(d) < 9.2e18: return Int64(d)
        default: return nil
        }
    }

    subscript(key: String) -> JSONValue? { object?[key] }

    // ---- text ----
    static func parse(_ data: Data?) -> JSONValue? {
        guard let data, let text = Text.strictUtf8(data) else { return nil }
        return parse(text)
    }

    static func parse(_ text: String) -> JSONValue? {
        var p = JSONParser(Array(text.utf8))
        return p.document()
    }

    /// Compact (the socket's lines) or as KiteOS writes its files (indent 2, keys sorted).
    func text(pretty: Bool = false, sortKeys: Bool = false) -> String {
        var out = ""
        JSONWriter(pretty: pretty, sortKeys: sortKeys).write(self, &out, 0)
        return out
    }

    // ---- Codable models (the Core seams' types) ----
    static func from<T: Encodable>(_ value: T) -> JSONValue {
        guard let data = try? JSONEncoder().encode(value), let v = parse(data) else { return .null }
        return v
    }

    func decode<T: Decodable>(_ type: T.Type) -> T? {
        try? JSONDecoder().decode(type, from: Data(text().utf8))
    }
}

private struct JSONParser {
    let b: [UInt8]
    var i = 0
    var depth = 0

    init(_ bytes: [UInt8]) { b = bytes }

    mutating func document() -> JSONValue? {
        skip()
        guard let v = value() else { return nil }
        skip()
        return i == b.count ? v : nil
    }

    mutating func skip() {
        while i < b.count, b[i] == 0x20 || b[i] == 0x09 || b[i] == 0x0a || b[i] == 0x0d { i += 1 }
    }

    mutating func literal(_ word: String, _ v: JSONValue) -> JSONValue? {
        let w = Array(word.utf8)
        guard i + w.count <= b.count, Array(b[i..<i + w.count]) == w else { return nil }
        i += w.count
        return v
    }

    mutating func value() -> JSONValue? {
        guard i < b.count else { return nil }
        switch b[i] {
        case UInt8(ascii: "{"): return object()
        case UInt8(ascii: "["): return array()
        case UInt8(ascii: "\""): return string().map { .string($0) }
        case UInt8(ascii: "t"): return literal("true", .bool(true))
        case UInt8(ascii: "f"): return literal("false", .bool(false))
        case UInt8(ascii: "n"): return literal("null", .null)
        default: return number()
        }
    }

    mutating func object() -> JSONValue? {
        depth += 1
        defer { depth -= 1 }
        guard depth < 512 else { return nil }
        i += 1
        var o = JSONObject()
        skip()
        if i < b.count, b[i] == UInt8(ascii: "}") { i += 1; return .object(o) }
        while true {
            skip()
            guard i < b.count, b[i] == UInt8(ascii: "\""), let key = string() else { return nil }
            skip()
            guard i < b.count, b[i] == UInt8(ascii: ":") else { return nil }
            i += 1
            skip()
            guard let v = value() else { return nil }
            o[key] = v
            skip()
            guard i < b.count else { return nil }
            if b[i] == UInt8(ascii: ",") { i += 1; continue }
            if b[i] == UInt8(ascii: "}") { i += 1; return .object(o) }
            return nil
        }
    }

    mutating func array() -> JSONValue? {
        depth += 1
        defer { depth -= 1 }
        guard depth < 512 else { return nil }
        i += 1
        var a: [JSONValue] = []
        skip()
        if i < b.count, b[i] == UInt8(ascii: "]") { i += 1; return .array(a) }
        while true {
            skip()
            guard let v = value() else { return nil }
            a.append(v)
            skip()
            guard i < b.count else { return nil }
            if b[i] == UInt8(ascii: ",") { i += 1; continue }
            if b[i] == UInt8(ascii: "]") { i += 1; return .array(a) }
            return nil
        }
    }

    mutating func hex4() -> UInt32? {
        guard i + 4 <= b.count else { return nil }
        var v: UInt32 = 0
        for _ in 0..<4 {
            let c = b[i]
            let d: UInt32
            switch c {
            case 0x30...0x39: d = UInt32(c - 0x30)
            case 0x41...0x46: d = UInt32(c - 0x41 + 10)
            case 0x61...0x66: d = UInt32(c - 0x61 + 10)
            default: return nil
            }
            v = v << 4 | d
            i += 1
        }
        return v
    }

    mutating func string() -> String? {
        i += 1
        var bytes: [UInt8] = []
        while i < b.count {
            let c = b[i]
            if c == UInt8(ascii: "\"") {
                i += 1
                return String(decoding: bytes, as: UTF8.self)
            }
            if c < 0x20 { return nil }
            if c != UInt8(ascii: "\\") {
                bytes.append(c)
                i += 1
                continue
            }
            i += 1
            guard i < b.count else { return nil }
            let e = b[i]
            i += 1
            switch e {
            case UInt8(ascii: "\""): bytes.append(0x22)
            case UInt8(ascii: "\\"): bytes.append(0x5c)
            case UInt8(ascii: "/"): bytes.append(0x2f)
            case UInt8(ascii: "b"): bytes.append(0x08)
            case UInt8(ascii: "f"): bytes.append(0x0c)
            case UInt8(ascii: "n"): bytes.append(0x0a)
            case UInt8(ascii: "r"): bytes.append(0x0d)
            case UInt8(ascii: "t"): bytes.append(0x09)
            case UInt8(ascii: "u"):
                guard var code = hex4() else { return nil }
                if code >= 0xD800 && code < 0xDC00 {
                    // a surrogate pair: 😀
                    if i + 6 <= b.count, b[i] == UInt8(ascii: "\\"), b[i + 1] == UInt8(ascii: "u") {
                        i += 2
                        guard let low = hex4(), low >= 0xDC00 && low < 0xE000 else { return nil }
                        code = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00)
                    } else {
                        code = 0xFFFD
                    }
                } else if code >= 0xDC00 && code < 0xE000 {
                    code = 0xFFFD
                }
                let scalar = Unicode.Scalar(code) ?? "\u{FFFD}"
                bytes.append(contentsOf: Array(String(Character(scalar)).utf8))
            default:
                return nil
            }
        }
        return nil
    }

    mutating func number() -> JSONValue? {
        let start = i
        if i < b.count, b[i] == UInt8(ascii: "-") { i += 1 }
        guard i < b.count, b[i] >= 0x30 && b[i] <= 0x39 else { return nil }
        if b[i] == 0x30 {
            i += 1
        } else {
            while i < b.count, b[i] >= 0x30 && b[i] <= 0x39 { i += 1 }
        }
        var integral = true
        if i < b.count, b[i] == UInt8(ascii: ".") {
            integral = false
            i += 1
            guard i < b.count, b[i] >= 0x30 && b[i] <= 0x39 else { return nil }
            while i < b.count, b[i] >= 0x30 && b[i] <= 0x39 { i += 1 }
        }
        if i < b.count, b[i] == UInt8(ascii: "e") || b[i] == UInt8(ascii: "E") {
            integral = false
            i += 1
            if i < b.count, b[i] == UInt8(ascii: "+") || b[i] == UInt8(ascii: "-") { i += 1 }
            guard i < b.count, b[i] >= 0x30 && b[i] <= 0x39 else { return nil }
            while i < b.count, b[i] >= 0x30 && b[i] <= 0x39 { i += 1 }
        }
        let text = String(decoding: b[start..<i], as: UTF8.self)
        if integral, let v = Int64(text) { return .int(v) }
        return Double(text).map { .double($0) }
    }
}

private struct JSONWriter {
    let pretty: Bool
    let sortKeys: Bool

    func write(_ v: JSONValue, _ out: inout String, _ level: Int) {
        switch v {
        case .null: out += "null"
        case .bool(let x): out += x ? "true" : "false"
        case .int(let x): out += String(x)
        case .double(let x): out += x.isFinite ? String(x) : "null"
        case .string(let s): JSONWriter.quote(s, &out)
        case .array(let a):
            if a.isEmpty { out += "[]"; return }
            out += "["
            for (n, item) in a.enumerated() {
                if n > 0 { out += "," }
                newline(&out, level + 1)
                write(item, &out, level + 1)
            }
            newline(&out, level)
            out += "]"
        case .object(let o):
            if o.isEmpty { out += "{}"; return }
            out += "{"
            let keys = sortKeys ? o.keys.sorted { Text.ordinalLess($0, $1) } : o.keys
            for (n, key) in keys.enumerated() {
                if n > 0 { out += "," }
                newline(&out, level + 1)
                JSONWriter.quote(key, &out)
                out += pretty ? ": " : ":"
                write(o[key] ?? .null, &out, level + 1)
            }
            newline(&out, level)
            out += "}"
        }
    }

    func newline(_ out: inout String, _ level: Int) {
        guard pretty else { return }
        out += "\n" + String(repeating: "  ", count: level)
    }

    static func quote(_ s: String, _ out: inout String) {
        out += "\""
        for u in s.unicodeScalars {
            switch u {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case "\u{08}": out += "\\b"
            case "\u{0C}": out += "\\f"
            default:
                if u.value < 0x20 || u.value == 0x7f {
                    out += String(format: "\\u%04x", u.value)
                } else {
                    out.unicodeScalars.append(u)
                }
            }
        }
        out += "\""
    }
}
