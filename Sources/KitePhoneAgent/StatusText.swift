// The phone's own state (KiteOS kitephone/status.py; Windows Agent/StatusText.cs): battery, Wi-Fi, mobile network,
// ringer and what is playing, read with one `adb shell` on request. Plain functions over what Android's dumpsys prints.
import Foundation
import KitePhoneCore

/// What status.parse found (KiteOS: battery, charging, wifi, wifi_bars, mobile, mobile_bars, wifi_link, media,
/// ringer). A part the phone did not answer is nil.
struct PhoneRead: Equatable, Sendable {
    var battery: Int?
    var charging = false
    var wifi: String?
    var wifiBars = 0
    var mobile: String?
    var mobileBars = 0
    var wifiLink: Int?
    var media: MediaInfo?
    var ringer: String?

    init(battery: Int? = nil, charging: Bool = false, wifi: String? = nil, wifiBars: Int = 0, mobile: String? = nil,
         mobileBars: Int = 0, wifiLink: Int? = nil, media: MediaInfo? = nil, ringer: String? = nil) {
        self.battery = battery; self.charging = charging; self.wifi = wifi; self.wifiBars = wifiBars
        self.mobile = mobile; self.mobileBars = mobileBars; self.wifiLink = wifiLink; self.media = media
        self.ringer = ringer
    }
}

enum StatusText {
    static let command =
        "dumpsys battery | grep -E \"level:|status:|AC powered|USB powered|Wireless powered\"; " +
        "echo @@WIFI; dumpsys wifi | grep -m1 \"mWifiInfo\"; " +
        "echo @@TEL; dumpsys telephony.registry | grep -m2 -E \"mSignalStrength=|mServiceState=\"; " +
        // ring, vibrate or silent (0 silent, 1 vibrate, 2 normal)
        "echo @@RINGER; settings get global mode_ringer; " +
        // what the phone plays, from the sessions stack
        "echo @@MEDIA; dumpsys media_session | sed -n \"/Sessions Stack/,\\$p\" | " +
        "grep -E \"package=|active=|state=PlaybackState|description=\"; " +
        // a part with nothing in it (no music: grep finds nothing) is not a failed read
        "true"

    /// Signal bars 0...4 from the RSSI in dBm (Android's own steps).
    static func wifiBars(_ rssi: Int?) -> Int {
        guard let rssi else { return 0 }
        for (bars, floor) in [(4, -55), (3, -66), (2, -77), (1, -88)] where rssi >= floor { return bars }
        return 0
    }

    private static let level = Rx("^level:\\s*(\\d+)")
    private static let powered = Rx("^(AC|USB|Wireless) powered:\\s*true")
    private static let batteryStatus = Rx("^status:\\s*(\\d+)")
    private static let ssid = Rx("SSID:\\s*\"?([^\",]*)\"?,")
    private static let rssi = Rx("RSSI:\\s*(-?\\d+)")
    private static let maxSpeed = Rx("Max Supported \\w+ Link speed:\\s*\\d+\\s*Mbps")
    private static let speed = Rx("Link speed:\\s*(\\d+)\\s*Mbps")
    private static let operatorName = Rx("mOperatorAlphaLong=([^,]+)")
    private static let signalLevel = Rx("(?:mLevel|level)=(\\d)")
    private static let playback = Rx("state=PlaybackState \\{state=(\\w+)")

    /// KiteOS status.parse.
    static func parse(_ text: String?) -> PhoneRead {
        var battery: Int?, rssiValue: Int?, linkMbps: Int?
        var wifi: String?, carrier: String?, ringer: String?
        var charging = false
        var mobileBars = 0
        var mobileOn = false
        var part = "battery"
        var mediaLines: [String] = []
        for raw in (text ?? "").components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            switch line {
            case "@@WIFI": part = "wifi"; continue
            case "@@TEL": part = "tel"; continue
            case "@@MEDIA": part = "media"; continue
            case "@@RINGER": part = "ringer"; continue
            default: break
            }
            if part == "ringer" {
                switch line {
                case "0": ringer = "silent"
                case "1": ringer = "vibrate"
                case "2": ringer = "normal"
                default: break
                }
                continue
            }
            if part == "media" {
                mediaLines.append(line)
                continue
            }
            if part == "battery" {
                if let m = level.first(line) { battery = Int(m[1] ?? "") }
                if powered.test(line) { charging = true }
                if let m = batteryStatus.first(line), m[1] == "2" { charging = true }   // BATTERY_STATUS_CHARGING
            } else if part == "wifi" {
                if let m = ssid.first(line), let s = m[1], !s.isEmpty, s != "<unknown ssid>" { wifi = s }
                if let m = rssi.first(line), wifi != nil { rssiValue = Int(m[1] ?? "") }
                // the link's speed: the highest of "Link", "Tx Link" and "Rx Link speed"
                let actual = maxSpeed.replace(line, "")
                let speeds = speed.all(actual).compactMap { Int($0[1] ?? "") }
                if let top = speeds.max(), wifi != nil { linkMbps = top }
            } else if part == "tel" {
                if line.contains("mServiceState=") {
                    mobileOn = line.contains("mDataRegState=0") || line.contains("mVoiceRegState=0")
                    if let m = operatorName.first(line), let op = m[1], op != "null", !op.isEmpty {
                        carrier = op.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                } else if line.contains("mSignalStrength=") {
                    mobileBars = signalLevel.all(line).compactMap { Int($0[1] ?? "") }.max() ?? 0
                }
            }
        }
        return PhoneRead(battery: battery, charging: charging, wifi: wifi, wifiBars: wifi != nil ? wifiBars(rssiValue) : 0,
                         mobile: mobileOn ? carrier : nil, mobileBars: mobileOn ? mobileBars : 0,
                         wifiLink: wifi != nil ? linkMbps : nil, media: parseMedia(mediaLines), ringer: ringer)
    }

    private struct Session {
        var package = ""
        var state: String?
        var description: String?
    }

    /// KiteOS status.parse_media: the first session playing (else paused) with a title, or nil.
    static func parseMedia(_ lines: [String]?) -> MediaInfo? {
        var sessions: [Session] = []
        for raw in lines ?? [] {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("package=") {
                sessions.append(Session(package: String(line.dropFirst(8)).trimmingCharacters(in: .whitespacesAndNewlines)))
            } else if sessions.isEmpty || line.hasPrefix("active=") {
                continue
            } else if line.contains("state=PlaybackState") {
                sessions[sessions.count - 1].state = playback.first(line)?[1] ?? nil
            } else if let r = line.range(of: "description=") {
                let d = String(line[r.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                sessions[sessions.count - 1].description = d.isEmpty || d == "null" ? nil : d
            }
        }
        for want in ["PLAYING", "PAUSED"] {
            for s in sessions where s.state == want {
                guard let description = s.description else { continue }
                var parts: [String?] = Text.rsplit(description, ", ", 2)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .map { $0.isEmpty || $0 == "null" ? nil : $0 }
                while parts.count < 3 { parts.append(nil) }
                var m = MediaInfo()
                m.package = s.package
                m.title = parts[0] ?? ""
                m.artist = parts[1] ?? ""
                m.album = parts[2] ?? ""
                m.playing = want == "PLAYING"
                return m
            }
        }
        return nil
    }

    static let mediaKeys = ["play-pause", "next", "previous", "rewind", "fast-forward"]

    /// `adb shell` words for a media key, or nil.
    static func mediaKeyArgs(_ key: String) -> [String]? {
        mediaKeys.contains(key) ? ["cmd", "media_session", "dispatch", key] : nil
    }

    /// KiteOS status.link_words: "Connected by Wi-Fi · 120 ms · 30 fps".
    static func linkWords(_ link: LinkInfo?) -> String {
        guard let link, link.connected else { return "Not connected" }
        var words = "Connected by " + (link.how == "wifi" ? "Wi-Fi" : "cable")
        if let ms = link.ms { words += " · \(ms) ms" }
        if let fps = link.fps { words += " · \(fps) fps" }
        return words
    }

    /// KiteOS status.phone_words: "Battery 76 %, charging · Wi-Fi Residence4 · No mobile network".
    static func phoneWords(_ st: PhoneRead?) -> String {
        guard let st else { return "" }
        var parts: [String] = []
        if let b = st.battery { parts.append("Battery \(b) %" + (st.charging ? ", charging" : "")) }
        parts.append((st.wifi ?? "").isEmpty ? "No Wi-Fi" : "Wi-Fi " + st.wifi!)
        parts.append((st.mobile ?? "").isEmpty ? "No mobile network" : st.mobile!)
        return parts.joined(separator: " · ")
    }
}
