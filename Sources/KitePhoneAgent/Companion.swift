// The KiteOS companion app on the phone (KiteOS kitephone/companion.py; Windows Agent/Companion.cs; repo
// iwankurnia/kite-phone-companion). It has no internet permission; only adb's shell may use it (it asks for
// android.permission.DUMP). Its content provider is read with `adb exec-out content read --uri ...`; the Mac talks to
// it with explicit broadcasts.
import Foundation
import KitePhoneCore

struct CompanionState: Equatable, Sendable {
    var autoConnect: Bool
    var lock: Bool
    var usbOnDemand: Bool
}

struct CatalogApp: Equatable, Sendable {
    var package: String
    var label: String
    var system: Bool
    var iconHash: String
}

struct NoteAction: Equatable, Sendable {
    var index: Int
    var title: String
    init(_ index: Int, _ title: String) { self.index = index; self.title = title }
}

/// One line of the events stream: hello / ringer (ringer), hello / media (volume) or posted / removed (key ...).
struct PhoneEvent: Equatable, Sendable {
    var type: String
    var ringer: String?
    /// The phone's media volume as it is (0...volumeMax): full while windows stream (companion 1.0.39).
    var volume: Int?
    var volumeMax: Int?
    var key = ""
    var package = ""
    var app = ""
    var title = ""
    var text = ""
    var when: Int64 = 0
    var actions: [NoteAction] = []
    var picture: String?
    /// Already in the phone's tray when the events stream opened (companion 1.0.44: sent then, newest 24, oldest
    /// first): shown quietly. Only a JSON true counts.
    var earlier = false

    init(_ type: String) { self.type = type }
}

struct CompanionMedia: Equatable, Sendable {
    var total: Int
    var offset: Int
    var items: [MediaItem]
}

/// An app of the packages read; the sizes are nil without usage access.
struct CompanionPackage: Equatable, Sendable {
    var package: String
    var label: String
    var version: String
    var code: Int64
    var system: Bool
    var updatedSystem: Bool
    var enabled: Bool
    var launchable: Bool
    var installed: Int64
    var updated: Int64
    var apk: Int64
    var parts: Int64
    var iconHash: String
    var appBytes: Int64?
    var dataBytes: Int64?
    var cacheBytes: Int64?
}

enum Companion {
    static let package = "org.kiteos.phone.companion"
    static let authority = package
    static let catalogUri = "content://\(authority)/catalog"
    static let stateUri = "content://\(authority)/state"
    static let wallpaperUri = "content://\(authority)/wallpaper"
    static let eventsUri = "content://\(authority)/events"
    static let packagesUri = "content://\(authority)/packages"
    /// 44 (1.0.44): the notifications already in the phone's tray sent when the events stream opens ("earlier");
    /// 43 (1.0.43): double tap to wake while dark (ScreenBridge.Taps); 42 (1.0.42): app displays kept from timing out (ScreenBridge); 41 (1.0.41): managed sleep (ScreenBridge, managed_sleep, dark); 40 (1.0.40): low-latency Wi-Fi only over
    /// Wi-Fi (wifi_link), one lock; 39: the real media volume, full while streaming; 37: MEDIA, the media volume in
    /// hello and media events; 34: DUMP; 28: a computer's fast-charging USB-C cable is a computer's; 27:
    /// notifications, clipboard, ringer, photos, packages; 26: the wallpaper, MIRROR; 25: the KiteOS lock, icon
    /// bundles (Windows Companion.MinVersion, the pinned APK 1.0.44).
    static let minVersion = 44
    static let grant = "android.permission.WRITE_SECURE_SETTINGS"
    static let setupActivity = package + "/.SetupActivity"
    static let awakeActivity = package + "/.AwakeActivity"
    static let commands = package + "/.CommandReceiver"
    static let listener = package + "/" + package + ".PhoneNotifications"
    static let maxWallpaper = 2 * 1024 * 1024
    static let maxIcon = 512 * 1024
    static let maxThumb = 512 * 1024
    static let iconsAtOnce = 40
    static let thumbsAtOnce = 40
    static let maxClip = 256 * 1024
    static let ringerModes = ["normal", "vibrate", "silent"]
    static let pngMagic: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    static let jpegMagic: [UInt8] = [0xFF, 0xD8, 0xFF]

    /// The clipboard bridge, run as adb's shell from the companion's own APK.
    static let clipCommand = "CLASSPATH=$(pm path \(package) | sed -n 's/^package://p' | head -n 1) " +
        "exec app_process / \(package).ClipBridge"

    /// Managed sleep (companion 1.0.41+; Windows Companion.ScreenCommand): ScreenBridge, run as adb's shell from the
    /// companion's APK for as long as the phone is linked. It turns every sleep Android would take into a locked,
    /// awake phone with its panel off, so the windows here keep working.
    static let screenCommand = "CLASSPATH=$(pm path \(package) | sed -n 's/^package://p' | head -n 1) " +
        "exec app_process / \(package).ScreenBridge"
    /// To ScreenBridge: lock the phone and switch its panel off now.
    static let screenDark = "DARK\n"
    /// To ScreenBridge: the panel on again (the owner must see the phone's own screen).
    static let screenLight = "LIGHT\n"
    /// To ScreenBridge: the Mac lets go: a dark phone sleeps for real, and it ends.
    static let screenEnd = "END\n"

    /// KiteOS companion.read_state: all false for anything unexpected.
    static func readState(_ data: Data?) -> CompanionState {
        let o = JSONValue.parse(data)
        return CompanionState(autoConnect: o?["auto_connect"]?.isTrue ?? false, lock: o?["lock"]?.isTrue ?? false,
                              usbOnDemand: o?["usb_on_demand"]?.isTrue ?? false)
    }

    // ---- shell words ----
    /// KiteOS companion.connected_args: this Mac (NAME) is connected for SECONDS; STREAMING: it shows the phone's
    /// apps now (media volume full meanwhile); WIFI_LINK: over Wi-Fi, not a cable (companion 1.0.40+: Wi-Fi power
    /// saving off only while streaming over Wi-Fi); managed_sleep: no KiteOS lock, ScreenBridge runs the phone's
    /// sleep instead (companion 1.0.41+); DARK: ScreenBridge has the phone dark now, so the companion holds the
    /// screen on (Android's timeout would really sleep it).
    static func connectedArgs(_ seconds: Int, _ name: String?, streaming: Bool = false, vibrate: Bool = false,
                              wifiLink: Bool = false, dark: Bool = false) -> [String] {
        ["am", "broadcast", "-a", package + ".CONNECTED", "-p", package,
         "--ei", "for", String(seconds),
         "--es", "name", Text.shellQuote((name ?? "").isEmpty ? "KiteOS" : name),
         "--ez", "streaming", streaming ? "true" : "false",
         "--ez", "wifi_link", wifiLink ? "true" : "false",
         "--ez", "vibrate", vibrate ? "true" : "false",
         "--ez", "managed_sleep", "true",
         "--ez", "dark", dark ? "true" : "false"]
    }

    static func disconnectedArgs() -> [String] { ["am", "broadcast", "-a", package + ".DISCONNECTED", "-p", package] }
    static func setupArgs() -> [String] { ["am", "start", "-n", setupActivity] }
    static func grantArgs() -> [String] { ["pm", "grant", package, grant] }
    static func wallpaperGrantArgs() -> [String] { ["appops", "set", package, "MANAGE_EXTERNAL_STORAGE", "allow"] }
    static func usageGrantArgs() -> [String] { ["appops", "set", package, "GET_USAGE_STATS", "allow"] }
    static func mirrorArgs(_ on: Bool) -> [String] {
        ["am", "broadcast", "-a", package + ".MIRROR", "-p", package, "--ez", "on", on ? "true" : "false"]
    }

    /// KiteOS companion.awake_args: start opens the keep-awake screen; renew and stop are broadcasts.
    static func awakeArgs(_ what: String, _ seconds: Int = 300) -> [String]? {
        switch what {
        case "start": return ["am", "start", "--display", "0", "-n", awakeActivity, "--ei", "for", String(seconds)]
        case "renew", "stop":
            return ["am", "broadcast", "-a", "\(package).\(what.uppercased())", "-p", package, "--ei", "for", String(seconds)]
        default: return nil
        }
    }

    /// KiteOS companion.command_args: values quoted for the phone's shell (a notification's key has | in it).
    static func commandArgs(_ action: String, strings: [(String, String)] = [], ints: [(String, Int)] = []) -> [String] {
        var args = ["am", "broadcast", "-n", commands, "-a", "\(package).\(action)"]
        for (name, value) in strings { args += ["--es", name, Text.shellQuote(value)] }
        for (name, value) in ints { args += ["--ei", name, String(value)] }
        return args
    }

    static func dismissArgs(_ key: String) -> [String] { commandArgs("DISMISS", strings: [("key", key)]) }
    static func pressArgs(_ key: String, _ index: Int) -> [String] {
        commandArgs("PRESS", strings: [("key", key)], ints: [("index", index)])
    }
    /// The media volume from the slider (the companion keeps it for later while windows hold it at full).
    static func volumeArgs(_ level: Int) -> [String] { commandArgs("MEDIA", ints: [("level", max(0, level))]) }

    /// KiteOS companion.ringer_args: the shell's ringer (silent is a plain mute, not Do Not Disturb); nil for a mode
    /// that is not one.
    static func ringerArgs(_ mode: String) -> [String]? {
        ringerModes.contains(mode) ? ["cmd", "audio", "set-ringer-mode", mode.uppercased()] : nil
    }

    static func listenerArgs(_ allow: Bool) -> [String] {
        ["cmd", "notification", allow ? "allow_listener" : "disallow_listener", listener]
    }

    static func iconUri(_ package: String) -> String { "content://\(authority)/icon/\(package)" }
    static func iconsUri(_ packages: [String]) -> String { "content://\(authority)/icons/" + packages.joined(separator: "+") }
    static func mediaUri(_ offset: Int, _ count: Int) -> String { "content://\(authority)/media/\(offset)/\(count)" }
    static func thumbsUri(_ names: [String]) -> String { "content://\(authority)/thumbs/" + names.joined(separator: "+") }
    /// A photo or video -> its name in a thumbs read.
    static func thumbName(_ kind: String, _ id: Int64) -> String { (kind == "video" ? "v" : "i") + String(id) }

    static func startsWith(_ data: Data, _ magic: [UInt8]) -> Bool {
        data.count >= magic.count && Array(data.prefix(magic.count)) == magic
    }

    static func goodPng(_ data: Data?) -> Bool {
        guard let data else { return false }
        return startsWith(data, pngMagic) && data.count <= maxIcon
    }

    static func goodJpeg(_ data: Data?) -> Bool {
        guard let data else { return false }
        return startsWith(data, jpegMagic) && data.count <= maxWallpaper
    }

    private static let versionLine = Rx("^package:(\\S+)\\s+versionCode:(\\d+)")

    /// `pm list packages --show-versioncode PACKAGE` -> versionCode or 0.
    static func parseVersion(_ text: String?) -> Int {
        for line in (text ?? "").components(separatedBy: "\n") {
            if let m = versionLine.first(line.trimmingCharacters(in: .whitespacesAndNewlines)), m[1] == package,
               let v = Int(m[2] ?? "") {
                return v
            }
        }
        return 0
    }

    /// The catalog's bytes -> apps, or nil when it is not the companion's JSON.
    static func parseCatalog(_ data: Data?) -> [CatalogApp]? {
        guard let apps = JSONValue.parse(data)?.object?["apps"]?.array else { return nil }
        return apps.compactMap { a in
            guard a.object != nil, let p = a["package"]?.string else { return nil }
            return CatalogApp(package: p, label: loose(a["label"]), system: truthy(a["system"]), iconHash: loose(a["icon_hash"]))
        }
    }

    /// Python's str(x or ""): a value as text.
    static func loose(_ v: JSONValue?) -> String {
        guard let v else { return "" }
        switch v {
        case .null, .bool(false): return ""
        case .string(let s): return s
        default: return v.text()
        }
    }

    static func truthy(_ v: JSONValue?) -> Bool {
        guard let v else { return false }
        switch v {
        case .bool(let b): return b
        case .int(let i): return i != 0
        case .double(let d): return d != 0
        case .string(let s): return !s.isEmpty
        case .array(let a): return !a.isEmpty
        case .object(let o): return !o.isEmpty
        case .null: return false
        }
    }

    /// A number, or a number written as text (KiteOS int(x)).
    private static func long(_ v: JSONValue?) -> Int64 {
        if let n = v?.truncated { return n }
        if let s = v?.string, let n = Int64(s) { return n }
        return 0
    }

    private static func intOf(_ v: JSONValue?) -> Int? {
        guard let d = v?.number, d.isFinite, abs(d) < 2e9 else { return nil }
        return Int(d)
    }

    /// KiteOS companion.parse_event: one line of the events stream, or nil for anything else.
    static func parseEvent(_ line: String?) -> PhoneEvent? {
        guard let line, let doc = JSONValue.parse(line), doc.object != nil else { return nil }
        let type = JsonFiles.str(doc["type"])
        guard ["hello", "posted", "removed", "ringer", "media"].contains(type) else { return nil }
        if type == "media" {
            var e = PhoneEvent(type)
            e.volume = intOf(doc["level"])
            e.volumeMax = intOf(doc["max"])
            return e
        }
        if type == "hello" || type == "ringer" {
            let mode = JsonFiles.str(doc[type == "hello" ? "ringer" : "mode"])
            var e = PhoneEvent(type)
            e.ringer = ringerModes.contains(mode) ? mode : nil
            e.volume = type == "hello" ? intOf(doc["media"]) : nil
            e.volumeMax = type == "hello" ? intOf(doc["mediaMax"]) : nil
            return e
        }
        let key = JsonFiles.str(doc["key"])
        if key.isEmpty { return nil }
        if type == "removed" {
            var e = PhoneEvent("removed")
            e.key = key
            return e
        }
        var actions: [NoteAction] = []
        for a in doc["actions"]?.array ?? [] where a.object != nil {
            let title = loose(a["title"]).trimmingCharacters(in: .whitespacesAndNewlines)
            if let index = a["index"]?.integer, !title.isEmpty, abs(index) < 1_000_000 {
                actions.append(NoteAction(Int(index), String(title.prefix(40))))
            }
        }
        let pkg = loose(doc["package"]), app = loose(doc["app"])
        var e = PhoneEvent("posted")
        e.key = key
        e.package = pkg
        e.app = !app.isEmpty ? app : (!pkg.isEmpty ? pkg : "Phone")
        e.title = loose(doc["title"])
        e.text = loose(doc["text"])
        e.when = doc["when"]?.integer ?? 0
        e.actions = Array(actions.prefix(3))
        e.picture = doc["picture"]?.string
        e.earlier = doc["earlier"]?.isTrue ?? false
        return e
    }

    /// Text for the phone's clipboard -> the bridge's input line, or nil when empty or too long.
    static func clipLine(_ text: String?) -> String? {
        guard let text, !text.isEmpty, text.utf16.count <= maxClip else { return nil }
        return "S " + Data(text.utf8).base64EncodedString() + "\n"
    }

    /// A line from the bridge -> ("clip", text), ("ready", nil), ("error", what) or nil.
    static func parseClipLine(_ line: String?) -> (kind: String, value: String?)? {
        let l = (line ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if l == "READY" { return ("ready", nil) }
        if l.hasPrefix("ERROR") { return ("error", String(l.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines)) }
        if l.hasPrefix("C ") {
            guard let data = Data(base64Encoded: String(l.dropFirst(2))), let text = Text.strictUtf8(data), !text.isEmpty
            else { return nil }
            return ("clip", text.utf16.count > maxClip ? String(text.prefix(maxClip)) : text)
        }
        return nil
    }

    /// A ScreenBridge line -> ("ready", nil), ("dark", nil), ("light", nil), ("error", what) or nil for anything
    /// else ("DEBUG ...").
    static func parseScreenLine(_ line: String?) -> (kind: String, value: String?)? {
        let l = (line ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        switch l {
        case "READY": return ("ready", nil)
        case "DARK": return ("dark", nil)
        case "LIGHT": return ("light", nil)
        default:
            if l.hasPrefix("ERROR") { return ("error", String(l.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines)) }
            return nil
        }
    }

    private static func be32(_ data: [UInt8], _ i: Int) -> Int {
        Int(data[i]) << 24 | Int(data[i + 1]) << 16 | Int(data[i + 2]) << 8 | Int(data[i + 3])
    }

    /// KiteOS companion.parse_frames: for each item its name's length (4 bytes, big-endian), the name, the data's
    /// length, the data -> {name: data}, keeping only what GOOD accepts. Whatever is not that ends it.
    static func parseFrames(_ data: Data?, _ good: (Data) -> Bool, _ maxSize: Int) -> [(name: String, data: Data)] {
        guard let data else { return [] }
        let b = [UInt8](data)
        var output: [(name: String, data: Data)] = []
        var i = 0
        while i + 4 <= b.count {
            let n = be32(b, i)
            if n <= 0 || n > 255 || i + 4 + n + 4 > b.count { break }
            let nameBytes = b[(i + 4)..<(i + 4 + n)]
            if nameBytes.contains(where: { $0 > 127 }) { break }
            let name = String(decoding: nameBytes, as: UTF8.self)
            i += 4 + n
            let size = be32(b, i)
            if size > maxSize || i + 4 + size > b.count { break }
            let blob = Data(b[(i + 4)..<(i + 4 + size)])
            i += 4 + size
            if good(blob) {
                output.removeAll { $0.name == name }
                output.append((name, blob))
            }
        }
        return output
    }

    static func parseIconBundle(_ data: Data?) -> [(name: String, data: Data)] { parseFrames(data, { goodPng($0) }, maxIcon) }
    static func parseThumbs(_ data: Data?) -> [(name: String, data: Data)] {
        parseFrames(data, { startsWith($0, jpegMagic) }, maxThumb)
    }

    /// KiteOS companion.parse_media: {total, offset, items}, or nil. Paths must be absolute, no /../.
    static func parseMedia(_ data: Data?) -> CompanionMedia? {
        guard let doc = JSONValue.parse(data), doc.object != nil, let items = doc["items"]?.array else { return nil }
        var output: [MediaItem] = []
        for it in items where it.object != nil {
            guard let id = it["id"]?.integer, let path = it["path"]?.string else { continue }
            if !path.hasPrefix("/") || path.contains("/../") { continue }
            let kind = JsonFiles.str(it["kind"]) == "video" ? "video" : "photo"
            let nm = loose(it["name"])
            let source = nm.isEmpty ? path : nm
            let name = source.components(separatedBy: "/").last ?? ""
            output.append(MediaItem(key: thumbName(kind, id), id: id, kind: kind, name: name.isEmpty ? "file" : name,
                                    mime: loose(it["mime"]), size: long(it["size"]), taken: long(it["taken"]),
                                    width: Int(clamping: long(it["width"])), height: Int(clamping: long(it["height"])),
                                    duration: long(it["duration"]), path: path, album: loose(it["album"])))
        }
        return CompanionMedia(total: Int(clamping: long(doc["total"])), offset: Int(clamping: long(doc["offset"])), items: output)
    }

    /// KiteOS companion.parse_packages, or nil.
    static func parsePackages(_ data: Data?) -> [CompanionPackage]? {
        guard let apps = JSONValue.parse(data)?.object?["apps"]?.array else { return nil }
        var output: [CompanionPackage] = []
        for a in apps where a.object != nil {
            guard let pkg = a["package"]?.string, Names.validPackage(pkg) else { continue }
            func num(_ k: String) -> Int64? { a[k]?.truncated }
            let label = loose(a["label"])
            let parts = num("parts") ?? 0
            output.append(CompanionPackage(
                package: pkg, label: label.isEmpty ? pkg : label, version: loose(a["version"]), code: num("code") ?? 0,
                system: truthy(a["system"]), updatedSystem: truthy(a["updated_system"]),
                enabled: a["enabled"] != .bool(false), launchable: truthy(a["launchable"]),
                installed: num("installed") ?? 0, updated: num("updated") ?? 0, apk: num("apk") ?? 0,
                parts: parts != 0 ? parts : 1, iconHash: loose(a["icon_hash"]),
                appBytes: num("app_bytes"), dataBytes: num("data_bytes"), cacheBytes: num("cache_bytes")))
        }
        return output
    }
}
