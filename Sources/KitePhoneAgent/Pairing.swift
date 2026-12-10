// QR pairing (KiteOS kitephone/pairing.py; Windows Agent/Pairing.cs; Android 11 and newer: Developer options >
// Wireless debugging > Pair device with QR code). The Mac makes up a service name and a password and shows them as a
// QR code; the phone reads it and announces a pairing service under that name (mDNS, _adb-tls-pairing._tcp); the Mac
// finds it and runs `adb pair ip:port password`. The password is used once and is never written down.
import Foundation

enum Pairing {
    static let pairingType = "_adb-tls-pairing._tcp"
    static let connectType = "_adb-tls-connect._tcp"
    static let namePrefix = "kiteos-"
    /// Seconds a QR code stays good.
    static let timeout = 120.0

    static let lower = "abcdefghijklmnopqrstuvwxyz"
    static let upper = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
    static let digits = "0123456789"

    /// Picks one character (secrets.choice: SystemRandomNumberGenerator is the system's CSPRNG); tests pass their own.
    static func choice(_ alphabet: String) -> Character {
        var rng = SystemRandomNumberGenerator()
        return alphabet.randomElement(using: &rng) ?? "a"
    }

    static func makeName(_ pick: (String) -> Character = choice) -> String {
        let alphabet = lower + digits
        return namePrefix + String((0..<8).map { _ in pick(alphabet) })
    }

    /// Digits and letters only: nothing the QR's escaping has to deal with.
    static func makePassword(_ pick: (String) -> Character = choice) -> String {
        let alphabet = lower + upper + digits
        return String((0..<12).map { _ in pick(alphabet) })
    }

    private static func escape(_ text: String) -> String {
        // the Wi-Fi QR format escapes \ ; , : and "
        var output = text
        for ch in ["\\", ";", ",", ":", "\""] { output = output.replacingOccurrences(of: ch, with: "\\" + ch) }
        return output
    }

    static func qrPayload(_ name: String, _ password: String) -> String {
        "WIFI:T:ADB;S:\(escape(name));P:\(escape(password));;"
    }

    private static func trimDots(_ s: String) -> String {
        var t = s
        while t.hasSuffix(".") { t.removeLast() }
        return t
    }

    /// The address of NAME's service, or nil. Some adb builds print the instance with the type behind it.
    static func findService(_ services: [MdnsService], _ name: String, _ kind: String = pairingType) -> String? {
        for s in services where trimDots(s.type) == kind {
            if s.instance == name || s.instance.hasPrefix(name + ".") { return s.address }
        }
        return nil
    }

    /// {instance: address} of every phone offering a Wi-Fi connection.
    static func connectServices(_ services: [MdnsService]) -> [String: String] {
        var output: [String: String] = [:]
        for s in services where trimDots(s.type) == connectType { output[s.instance] = s.address }
        return output
    }

    /// KiteOS pairing.away_targets: [(phone id, adb name to connect)] for paired phones not connected (LIVE) that
    /// announce Wireless debugging on the network. The announced name connects whatever the port.
    static func awayTargets(_ services: [MdnsService], _ phones: [(id: String, rec: PhoneRecord)],
                            _ live: Set<String>) -> [(id: String, name: String)] {
        var output: [(id: String, name: String)] = []
        let offered = connectServices(services)
        for (pid, rec) in phones where !live.contains(pid) {
            if let inst = announced(offered, pid, rec) { output.append((pid, "\(inst).\(connectType)")) }
        }
        return output
    }

    /// The instance name among OFFERED that is this phone (a name it had before, or its serial in the name).
    static func announced(_ offered: [String: String], _ pid: String, _ rec: PhoneRecord) -> String? {
        let marker = "." + connectType
        let seen = Set(rec.serials.filter { $0.contains(marker) }.map { $0.components(separatedBy: marker)[0] })
        for inst in offered.keys.sorted(by: Text.ordinalLess) {
            if seen.contains(inst) || inst.lowercased().hasPrefix("adb-\(pid)-") { return inst }
        }
        return nil
    }

    /// The phone's ip:port as announced now, or nil.
    static func addressOf(_ services: [MdnsService], _ pid: String, _ rec: PhoneRecord) -> String? {
        let offered = connectServices(services)
        guard let inst = announced(offered, pid, rec) else { return nil }
        return offered[inst]
    }
}
