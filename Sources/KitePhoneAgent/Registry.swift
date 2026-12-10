// What this Mac remembers about phones (KiteOS kitephone/registry.py; Windows Agent/Registry.cs):
//   state/phones.json          paired phones (no secrets: adb keeps its own key in ~/.android)
//   state/<id>/apps.json       the phone's app list
//   icons/<id>/<package>.png
// Everything that comes from the phone (package names, labels, model names) is checked here before it reaches a file
// name or a command. Thread-safe: workers read it while the main thread changes it.
import Foundation

/// One phones.json entry: {name, android, serials (last 6), guid, added, seen, address, screen [w,h,dpi], codec}.
struct PhoneRecord: Equatable, Sendable {
    var name = "Phone"
    var android = ""
    var serials: [String] = []
    var guid = ""
    var added: Int64 = 0
    var seen: Int64 = 0
    var address = ""
    /// The phone's own screen [w px, h px, dpi], or nil until read.
    var screen: [Int]?
    /// h264 | h265, or "" until read.
    var codec = ""
    /// Keys this version does not know, kept as they were.
    var extra = JSONObject()

    init(name: String = "Phone", serials: [String] = []) { self.name = name; self.serials = serials }
}

/// One apps.json entry {package, label, system?, icon_hash?}.
struct AppRecord: Equatable, Sendable {
    var package: String
    var label: String
    var system = false
    var iconHash = ""

    init(_ package: String, _ label: String, system: Bool = false, iconHash: String = "") {
        self.package = package; self.label = label; self.system = system; self.iconHash = iconHash
    }
}

enum Names {
    private static let pkg = Rx("^[A-Za-z][A-Za-z0-9_]*(\\.[A-Za-z0-9_]+)+\\z")
    private static let id = Rx("^[a-z0-9]{1,16}\\z")
    private static let notIdChar = Rx("[^a-z0-9]")

    /// KiteOS registry.valid_package (PKG_RE).
    static func validPackage(_ p: String?) -> Bool {
        guard let p, !p.isEmpty, p.utf16.count <= 200 else { return false }
        return pkg.test(p)
    }

    /// KiteOS registry.valid_id (ID_RE).
    static func validId(_ i: String?) -> Bool {
        guard let i, !i.isEmpty else { return false }
        return id.test(i)
    }

    /// KiteOS registry.phone_id_for: a short id from ro.serialno; a phone that hides its serial gets a hash of what
    /// adb calls it instead.
    static func phoneIdFor(_ serialno: String?, _ fallback: String = "") -> String {
        let clean = notIdChar.replace((serialno ?? "").lowercased(), "")
        if clean.count >= 6 && clean != "unknown" && clean != "0123456789abcdef" {
            return String(clean.prefix(16))
        }
        let basis = !fallback.isEmpty ? fallback : ((serialno ?? "").isEmpty ? "phone" : serialno!)
        return String(Text.sha1Hex(basis).prefix(12))
    }
}

enum JsonFiles {
    static func load(_ path: String) -> JSONValue? {
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        return JSONValue.parse(data)
    }

    /// KiteOS registry.save_json: sorted keys, indent 2, written beside it and moved over it (atomic).
    static func save(_ path: String, _ data: JSONValue) throws {
        try Files.writeAtomic(path, Data((data.text(pretty: true, sortKeys: true) + "\n").utf8))
    }

    static func str(_ v: JSONValue?, _ fallback: String = "") -> String { v?.string ?? fallback }

    static func num(_ v: JSONValue?, _ fallback: Int64 = 0) -> Int64 { v?.truncated ?? fallback }
}

final class Registry: @unchecked Sendable {
    private let lock = NSLock()
    let places: Places
    private var ids: [String] = []
    private var phones: [String: PhoneRecord] = [:]

    init(_ places: Places) {
        self.places = places
        load()
    }

    private func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock(); defer { lock.unlock() }
        return try body()
    }

    func load() {
        var newIds: [String] = []
        var newPhones: [String: PhoneRecord] = [:]
        if let list = JsonFiles.load(places.phonesFile)?["phones"]?.object {
            for (id, value) in list.pairs where Names.validId(id) {
                if let rec = value.object {
                    newIds.append(id)
                    newPhones[id] = Registry.fromJson(rec)
                }
            }
        }
        locked { ids = newIds; phones = newPhones }
    }

    private static func fromJson(_ o: JSONObject) -> PhoneRecord {
        var rec = PhoneRecord()
        for (key, value) in o.pairs {
            switch key {
            case "name": rec.name = JsonFiles.str(value, "Phone")
            case "android": rec.android = JsonFiles.str(value)
            case "serials": rec.serials = (value.array ?? []).map { JsonFiles.str($0) }.filter { !$0.isEmpty }
            case "guid": rec.guid = JsonFiles.str(value)
            case "added": rec.added = JsonFiles.num(value)
            case "seen": rec.seen = JsonFiles.num(value)
            case "address": rec.address = JsonFiles.str(value)
            case "screen":
                if let s = value.array, s.count == 3, s.allSatisfy({ $0.isNumber }) {
                    rec.screen = s.map { Int(JsonFiles.num($0)) }
                }
            case "codec": rec.codec = JsonFiles.str(value)
            default: rec.extra[key] = value
            }
        }
        return rec
    }

    private static func toJson(_ rec: PhoneRecord) -> JSONValue {
        var o = rec.extra
        o["name"] = .string(rec.name)
        o["android"] = .string(rec.android)
        o["serials"] = .array(rec.serials.map { .string($0) })
        if !rec.guid.isEmpty { o["guid"] = .string(rec.guid) }
        o["added"] = .int(rec.added)
        o["seen"] = .int(rec.seen)
        if !rec.address.isEmpty { o["address"] = .string(rec.address) }
        if let s = rec.screen, s.count == 3 { o["screen"] = .array(s.map { .int(Int64($0)) }) }
        if !rec.codec.isEmpty { o["codec"] = .string(rec.codec) }
        return .object(o)
    }

    /// Called with the lock held.
    private func save() {
        var list = JSONObject()
        for id in ids { if let rec = phones[id] { list[id] = Registry.toJson(rec) } }
        do {
            try JsonFiles.save(places.phonesFile, .object(JSONObject([("version", .int(1)), ("phones", .object(list))])))
            // KiteOS: the state folder is the user's alone (mode 0700)
            chmod(places.stateDir, 0o700)
        } catch {
            // the next change writes it again
        }
    }

    /// A copy of the paired phones, in their order.
    var all: [(id: String, rec: PhoneRecord)] { locked { ids.compactMap { id in phones[id].map { (id, $0) } } } }
    var allIds: [String] { locked { ids } }
    var count: Int { locked { ids.count } }

    func contains(_ id: String?) -> Bool {
        guard let id else { return false }
        return locked { phones[id] != nil }
    }

    func get(_ id: String) -> PhoneRecord? { locked { phones[id] } }

    func nameOf(_ id: String, _ fallback: String = "Phone") -> String { locked { phones[id]?.name ?? fallback } }

    /// For the tests: put a record as it is.
    func put(_ id: String, _ rec: PhoneRecord) {
        locked {
            if phones[id] == nil { ids.append(id) }
            phones[id] = rec
        }
    }

    // KiteOS Registry.add
    @discardableResult
    func add(_ phoneId: String, _ name: String, _ serial: String, _ android: String = "", _ guid: String = "") -> PhoneRecord {
        locked {
            var rec = phones[phoneId] ?? {
                var r = PhoneRecord()
                r.added = Int64(Date().timeIntervalSince1970)
                return r
            }()
            let n = Text.cleanText(name)
            rec.name = n.isEmpty ? "Phone" : n
            rec.android = Text.cleanText(android, 10)
            if !serial.isEmpty && !rec.serials.contains(serial) { rec.serials.append(serial) }
            if rec.serials.count > 6 { rec.serials = Array(rec.serials.suffix(6)) }
            if !guid.isEmpty { rec.guid = Text.cleanText(guid, 120) }
            rec.seen = Int64(Date().timeIntervalSince1970)
            if phones[phoneId] == nil { ids.append(phoneId) }
            phones[phoneId] = rec
            save()
            return rec
        }
    }

    /// KiteOS Registry.set_address: the phone's last Wi-Fi address (ip:port).
    func setAddress(_ phoneId: String, _ address: String) {
        locked {
            guard var rec = phones[phoneId], !address.isEmpty, rec.address != address else { return }
            rec.address = address
            phones[phoneId] = rec
            save()
        }
    }

    /// KiteOS Registry.set_screen: [w px, h px, dpi].
    func setScreen(_ phoneId: String, _ screen: [Int]) {
        locked {
            guard var rec = phones[phoneId], screen.count == 3, rec.screen != screen else { return }
            rec.screen = screen
            rec.extra["screen_dp"] = nil
            phones[phoneId] = rec
            save()
        }
    }

    func setCodec(_ phoneId: String, _ codec: String) {
        locked {
            guard var rec = phones[phoneId], !codec.isEmpty, rec.codec != codec else { return }
            rec.codec = codec
            phones[phoneId] = rec
            save()
        }
    }

    func findBySerial(_ serial: String) -> String? {
        locked {
            for id in ids {
                guard let rec = phones[id] else { continue }
                if rec.serials.contains(serial) { return id }
                if !rec.guid.isEmpty && serial.hasPrefix(rec.guid) { return id }
            }
            return nil
        }
    }

    /// KiteOS Registry.forget: drop the phone and everything kept for it (app list, icons, wallpaper). Returns the
    /// files removed.
    @discardableResult
    func forget(_ phoneId: String) -> [String] {
        locked {
            phones[phoneId] = nil
            ids.removeAll { $0 == phoneId }
            save()
        }
        guard Names.validId(phoneId) else { return [] }
        var removed: [String] = []
        for folder in [places.phoneStateDir(phoneId), places.iconsDir(phoneId)] where Files.isDir(folder) {
            removed += Files.filesUnder(folder)
            Files.remove(folder)
        }
        let wallpaper = places.wallpaperFile(phoneId)
        if Files.exists(wallpaper) {
            Files.remove(wallpaper)
            removed.append(wallpaper)
        }
        return removed
    }

    // ---- app lists ----
    func apps(_ phoneId: String) -> [AppRecord] {
        guard Names.validId(phoneId), let list = JsonFiles.load(places.appsFile(phoneId))?["apps"]?.array else { return [] }
        var output: [AppRecord] = []
        for a in list {
            let pkg = JsonFiles.str(a["package"])
            guard a.object != nil, Names.validPackage(pkg) else { continue }
            output.append(AppRecord(pkg, JsonFiles.str(a["label"], pkg), system: a["system"]?.isTrue ?? false,
                                    iconHash: JsonFiles.str(a["icon_hash"])))
        }
        return output
    }

    // KiteOS Registry.save_apps
    @discardableResult
    func saveApps(_ phoneId: String, _ apps: [AppRecord], _ source: String) throws -> [AppRecord] {
        var keep: [AppRecord] = []
        var seen = Set<String>()
        for a in apps where Names.validPackage(a.package) && seen.insert(a.package).inserted {
            let label = Text.cleanText(a.label)
            keep.append(AppRecord(a.package, label.isEmpty ? a.package : label, system: a.system,
                                  iconHash: a.iconHash.isEmpty ? "" : Text.cleanText(a.iconHash, 64)))
        }
        keep = keep.enumerated().sorted { x, y in
            let a = x.element.label.lowercased(), b = y.element.label.lowercased()
            return a == b ? x.offset < y.offset : Text.ordinalLess(a, b)
        }.map(\.element)
        let list: [JSONValue] = keep.map { a in
            var o = JSONObject([("package", .string(a.package)), ("label", .string(a.label))])
            if a.system { o["system"] = .bool(true) }
            if !a.iconHash.isEmpty { o["icon_hash"] = .string(a.iconHash) }
            return .object(o)
        }
        try JsonFiles.save(places.appsFile(phoneId), .object(JSONObject([
            ("source", .string(source)), ("time", .int(Int64(Date().timeIntervalSince1970))), ("apps", .array(list)),
        ])))
        return keep
    }
}
