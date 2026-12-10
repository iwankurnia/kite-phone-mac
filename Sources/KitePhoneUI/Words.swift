// KiteOS kite-phone's words (STATE_WORDS, PAIR_WORDS, OTHER_WORDS) and the small text helpers the pages share
// (KiteOS library.human_size, app_size, removable, adb.valid_address). Windows UI/Ui.cs Words.
import Foundation
import KitePhoneCore

enum Words {
    // KiteOS kite-phone STATE_WORDS
    static let states: [String: String] = [
        "device": "Connected", "away": "Not connected", "offline": "Connecting",
        "unauthorized": "Waiting for the phone to allow this computer", "connecting": "Connecting",
        "authorizing": "Connecting",
    ]

    // KiteOS kite-phone PAIR_WORDS
    static let pairing: [String: String] = [
        "waiting": "Waiting for the phone to scan the code...",
        "pairing": "Pairing...",
        "connecting": "Paired. Connecting...",
        "done": "Paired.",
    ]

    // KiteOS kite-phone OTHER_WORDS
    static let other: [String: String] = [
        "unauthorized": "A phone is plugged in. Allow USB debugging on its screen.",
        "no-permissions": "A phone is plugged in, but this computer may not use it. Unplug it and plug it in again.",
        "second-phone": "Another phone is connected. KiteOS works with one phone at a time: forget the paired "
            + "phone first to use this one.",
    ]

    static func state(_ s: String) -> String { states[s] ?? s }

    /// KiteOS library.human_size: 1000-based, "12.3 MB", "512 bytes".
    static func size(_ bytes: Int64?) -> String {
        guard let b = bytes else { return "" }
        var n = Double(b)
        for unit in ["bytes", "KB", "MB", "GB"] {
            if n < 1000 || unit == "GB" {
                if unit == "bytes" { return "\(Int64(n)) \(unit)" }
                return (oneDecimal.string(from: NSNumber(value: n)) ?? String(format: "%.1f", n)) + " " + unit
            }
            n /= 1000
        }
        return ""
    }

    private static let oneDecimal: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.minimumFractionDigits = 0
        f.maximumFractionDigits = 1
        f.usesGroupingSeparator = false
        return f
    }()

    /// KiteOS library.app_size: its own size and data (usage access), else 0.
    static func appSize(_ a: PackageInfo) -> Int64 { a.appBytes > 0 || a.dataBytes > 0 ? a.appBytes + a.dataBytes : 0 }

    /// KiteOS library.removable: apps a person installed, and updates of the phone's own.
    static func removable(_ a: PackageInfo) -> Bool { !a.system || a.updatedSystem }

    /// KiteOS adb.valid_address: ip:port typed by a person.
    static func validAddress(_ address: String) -> Bool {
        let parts = address.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return false }
        let ip = parts[0].split(separator: ".", omittingEmptySubsequences: false)
        guard ip.count == 4 else { return false }
        for p in ip {
            guard (1...3).contains(p.count), p.allSatisfy({ $0.isASCII && $0.isNumber }), let v = Int(p), v <= 255 else {
                return false
            }
        }
        let port = parts[1]
        guard (1...5).contains(port.count), port.allSatisfy({ $0.isASCII && $0.isNumber }), let pv = Int(port) else {
            return false
        }
        return pv > 0 && pv <= 65535
    }

    /// Six digits, as the phone shows them (KiteOS agent.m_PairWithCode).
    static func validCode(_ code: String) -> Bool { code.count == 6 && code.allSatisfy { $0.isASCII && $0.isNumber } }

    static let badAddress = "Type the address as the phone shows it, like 192.168.1.20:37123."
    static let badCode = "The pairing code is the six digits the phone shows."

    /// Windows Ui.When: "d MMM yyyy, HH:mm" (short) or "d MMMM yyyy, HH:mm".
    static func when(_ unixSeconds: Int64, shortMonth: Bool) -> String {
        guard unixSeconds > 0 else { return "" }
        let f = shortMonth ? shortFormat : longFormat
        return f.string(from: Date(timeIntervalSince1970: TimeInterval(unixSeconds)))
    }

    private static let shortFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "d MMM yyyy, HH:mm"
        return f
    }()

    private static let longFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "d MMMM yyyy, HH:mm"
        return f
    }()

    /// A video's length as the badge shows it: m:ss.
    static func duration(_ ms: Int64) -> String {
        let secs = max(0, ms / 1000)
        return String(format: "%d:%02d", secs / 60, secs % 60)
    }

    /// The message of an agent error (PhoneError's own words).
    static func message(_ error: Error) -> String {
        if let e = error as? PhoneError { return e.message }
        return error.localizedDescription
    }

    /// Windows LibraryPage.Why: the reason without its full stop, or "the phone refused".
    static func why(_ error: Error) -> String {
        if let e = error as? PhoneError {
            var m = e.message
            while m.hasSuffix(".") { m.removeLast() }
            return m.isEmpty ? "the phone refused" : m
        }
        return "the phone refused"
    }
}
