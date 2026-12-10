// What adb prints, parsed (KiteOS kitephone/adb.py; Windows Agent/AdbText.cs). Plain functions, so the tests feed
// them what a real adb printed.
import Foundation

/// One line of `adb devices -l` (KiteOS: {serial, state, product, model, device, transport_id, usb, wifi}).
struct Device: Equatable, Sendable {
    var serial: String
    var state: String
    var wifi: Bool
    var product = ""
    var model = ""
    var deviceName = ""
    var transportId = ""
    var usb = ""

    init(_ serial: String, _ state: String, _ wifi: Bool) { self.serial = serial; self.state = state; self.wifi = wifi }
}

/// One line of `adb mdns services`: (instance, service type, "ip:port").
struct MdnsService: Equatable, Sendable {
    var instance: String
    var type: String
    var address: String

    init(_ instance: String, _ type: String, _ address: String) {
        self.instance = instance; self.type = type; self.address = address
    }
}

enum AdbText {
    // KiteOS adb.parse_devices
    static func parseDevices(_ text: String?) -> [Device] {
        var output: [Device] = []
        for raw in (text ?? "").components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("List of devices") || line.hasPrefix("*") { continue }
            let words = line.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\r" }).map(String.init)
            if words.count < 2 { continue }
            let serial = words[0]
            var rest = Array(words.dropFirst())
            let state: String
            if rest[0] == "no" && rest.count > 1 && rest[1].hasPrefix("permissions") {
                state = "no-permissions"
                rest = []
            } else {
                state = rest.removeFirst()
            }
            var dev = Device(serial, state, isWifi(serial))
            for word in rest {
                guard let i = word.firstIndex(of: ":") else { continue }
                let key = String(word[..<i]), value = String(word[word.index(after: i)...])
                switch key {
                case "product": dev.product = value
                case "model": dev.model = value
                case "device": dev.deviceName = value
                case "transport_id": dev.transportId = value
                case "usb": dev.usb = value
                default: break
                }
            }
            output.append(dev)
        }
        return output
    }

    private static let ip4Serial = Rx("^[\\d.]+:\\d+\\z")
    private static let ip6Serial = Rx("^\\[[0-9a-fA-F:]+\\]:\\d+\\z")

    /// KiteOS adb.is_wifi: Wi-Fi serials are ip:port or an mDNS name (adb-...._adb-tls-connect._tcp).
    static func isWifi(_ serial: String) -> Bool {
        ip4Serial.test(serial) || ip6Serial.test(serial) || serial.contains("._adb-tls-connect.")
    }

    // KiteOS adb.parse_mdns
    static func parseMdns(_ text: String?) -> [MdnsService] {
        var output: [MdnsService] = []
        for line in (text ?? "").components(separatedBy: "\n") {
            let parts = line.components(separatedBy: "\t").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if parts.count >= 3 && parts[1].hasPrefix("_adb") {
                var type = parts[1]
                while type.hasSuffix(".") { type.removeLast() }
                output.append(MdnsService(parts[0], type, parts[2]))
            }
        }
        return output
    }

    private static let paired = Rx("Successfully paired to \\S+(?: \\[guid=([^\\]]+)\\])?")

    /// KiteOS adb.pair_ok: adb pair may exit 0 when it failed, so the words decide. -> guid, "paired" or nil.
    static func pairOk(_ text: String?) -> String? {
        guard let m = paired.first(text ?? "") else { return nil }
        if let guid = m[1], !guid.isEmpty { return guid }
        return "paired"
    }

    /// KiteOS adb.connect_ok: adb connect exits 0 on failure too.
    static func connectOk(_ text: String?) -> Bool {
        let low = (text ?? "").lowercased()
        return low.contains("connected to") && !(low.contains("failed") || low.contains("cannot") || low.contains("unable"))
    }

    private static let address = Rx("^(\\d{1,3})\\.(\\d{1,3})\\.(\\d{1,3})\\.(\\d{1,3}):(\\d{1,5})\\z")

    /// KiteOS adb.valid_address: ip:port typed by a person.
    static func validAddress(_ addr: String?) -> Bool {
        guard let addr, addr.unicodeScalars.allSatisfy({ $0.isASCII }), let m = address.first(addr) else { return false }
        for i in 1...4 where (Int(m[i] ?? "") ?? 999) > 255 { return false }
        let port = Int(m[5] ?? "") ?? 0
        return port > 0 && port <= 65535
    }
}

/// KiteOS adb.TrackParser: `adb track-devices` prints each new device list as a block: four hex digits giving its
/// length, then the list. Feed it what was read; it returns the newest complete list (or nil while a block is
/// unfinished). An adb that prints plain text lists (no length) is handled too.
final class TrackParser {
    private var buf: [Character] = []

    init() {}

    private static func isHex(_ c: Character) -> Bool { c.isASCII && c.isHexDigit }

    func feed(_ text: String) -> [Device]? {
        // a "\r" is never in a serial or state; Windows' adb counted only the "\n" in each block's length
        buf += Array(text.unicodeScalars.filter { $0 != "\r" }.map(Character.init))
        var newest: [Device]?
        while true {
            if buf.count < 4 { break }
            let head = buf[0..<4]
            guard head.allSatisfy(TrackParser.isHex), let size = Int(String(head), radix: 16) else {
                if buf.last == "\n" {
                    newest = AdbText.parseDevices(String(buf))
                    buf = []
                }
                break
            }
            if buf.count < 4 + size { break }
            newest = AdbText.parseDevices(String(buf[4..<(4 + size)]))
            buf.removeFirst(4 + size)
        }
        return newest
    }
}
