// The phone's state in words and symbols, as KiteOS says it: status.link_words, phonelink.response_text and
// tooltip_line (kite-shell kiteshell/phonelink.py), status.wifi_icon / mobile_icon / battery_icon, and the
// Windows edition's Win/Tray.cs PhoneWords and UI/PhoneWindow.Side.cs (the media volume). SF Symbols stand in
// for the Adwaita and Segoe Fluent icons.
import Foundation
import KitePhoneCore

/// phonelink.py's state for the pill: nil without a paired phone.
public struct PillState: Equatable, Sendable {
    public var name: String
    public var connected: Bool
    public var wifi: Bool
    public var battery: Int?
    public var charging: Bool
    /// The Wi-Fi link speed in Mbit/s (status wifi_link).
    public var speed: Int?
    public var ms: Int?
    public var fps: Int?

    public init(name: String, connected: Bool, wifi: Bool, battery: Int? = nil, charging: Bool = false,
                speed: Int? = nil, ms: Int? = nil, fps: Int? = nil) {
        self.name = name; self.connected = connected; self.wifi = wifi; self.battery = battery
        self.charging = charging; self.speed = speed; self.ms = ms; self.fps = fps
    }

    /// From the agent's state and the phone's last status (phonelink on_state + on_status).
    public static func from(phone: PhoneInfo?, link: Bool, status: PhoneStatus?) -> PillState? {
        guard let phone else { return nil }
        let connected = phone.connected && link
        var s = PillState(name: phone.name.isEmpty ? "Phone" : phone.name, connected: connected, wifi: phone.wifi)
        if connected, let st = status {
            s.battery = st.battery
            s.charging = st.charging
            s.speed = st.wifiLink
            s.ms = st.link.ms
            s.fps = st.link.fps
        }
        return s
    }
}

public enum PhoneWords {
    /// registry.PKG_RE: an Android package name (validated before it is used in a path).
    public static func isPackage(_ s: String) -> Bool {
        s.range(of: #"^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)+$"#, options: .regularExpression) != nil
    }

    /// phonelink.response_text: the figure beside the menu-bar icon. The Wi-Fi link's response time
    /// ("59 ms"), "USB" on a cable, plus " · N fps" while a window streams; "" when not connected or not known.
    public static func responseText(_ state: PillState?) -> String {
        guard let state, state.connected else { return "" }
        let fps = state.fps.map { " · \($0) fps" } ?? ""
        if !state.wifi { return "USB" + fps }
        guard let ms = state.ms else { return "" }
        return "\(ms) ms" + fps
    }

    /// phonelink.tooltip_line: "Name: connected by Wi-Fi [N Mbit/s] · N ms · N fps, battery N %, charging",
    /// "Name: not connected", "" without a phone.
    public static func tooltipLine(_ state: PillState?) -> String {
        guard let state else { return "" }
        let name = state.name.isEmpty ? "Phone" : state.name
        if !state.connected { return "\(name): not connected" }
        var line = "\(name): connected by \(state.wifi ? "Wi-Fi" : "cable")"
        if state.wifi, let speed = state.speed, speed > 0 { line += " \(speed) Mbit/s" }
        if let ms = state.ms { line += " · \(ms) ms" }
        if let fps = state.fps { line += " · \(fps) fps" }
        if let battery = state.battery { line += ", battery \(battery) %" + (state.charging ? ", charging" : "") }
        return line
    }

    /// The menu-bar icon's tooltip (Windows Tray.Update): no phone, link off, or the tooltip line.
    public static func menuTooltip(phone: PhoneInfo?, link: Bool, status: PhoneStatus?) -> String {
        guard let phone else { return "KiteOS Phone" }
        if !link { return "\(phone.name.isEmpty ? "Phone" : phone.name): phone link off" }
        return tooltipLine(PillState.from(phone: phone, link: link, status: status))
    }

    /// status.link_words: "Connected by Wi-Fi · 120 ms · 30 fps" / "Not connected".
    public static func linkWords(_ link: LinkInfo?) -> String {
        guard let link, link.connected else { return "Not connected" }
        var words = "Connected by " + (link.how == "wifi" ? "Wi-Fi" : "cable")
        if let ms = link.ms { words += " · \(ms) ms" }        // how long the phone takes to answer
        if let fps = link.fps { words += " · \(fps) fps" }    // what a window streams now
        return words
    }

    /// The Phone tile's subtitle (quick.py phone_tile): the name, "Not connected" or "Phone".
    public static func linkSubtitle(phone: PhoneInfo?, link: Bool) -> String {
        if let phone, phone.connected, link { return phone.name.isEmpty ? "Phone" : phone.name }
        return link ? "Not connected" : "Phone"
    }

    /// PhonesPage: "In use · Connected | Not connected | Phone link off", or "Paired".
    public static func phoneRowSubtitle(_ phone: PhoneInfo, inUse: Bool, link: Bool) -> String {
        guard inUse else { return "Paired" }
        return "In use · " + (phone.connected ? "Connected" : link ? "Not connected" : "Phone link off")
    }

    // ---- symbols, as in Android's status bar

    /// status.wifi_icon: (SF Symbol, variable value 0...1). No Wi-Fi: wifi.slash.
    public static func wifiSymbol(_ st: PhoneStatus) -> (name: String, value: Double?) {
        if st.wifi.isEmpty { return ("wifi.slash", nil) }
        let bars = max(0, min(4, st.wifiBars ?? 0))
        return ("wifi", Double(bars) / 4)
    }

    /// status.mobile_icon: cellularbars with 0...4 bars (shown only with a mobile network).
    public static func mobileValue(_ st: PhoneStatus) -> Double {
        let bars = st.mobile.isEmpty ? 0 : max(0, min(4, st.mobileBars ?? 0))
        return Double(bars) / 4
    }

    /// status.battery_icon: the level rounded to tens, as SF Symbols' battery steps.
    public static func batterySymbol(_ st: PhoneStatus) -> String {
        guard let level = st.battery else { return "battery.0percent" }
        let step = min(100, Int((Double(level) / 10).rounded(.toNearestOrEven)) * 10)
        if st.charging { return "battery.100percent.bolt" }
        switch step {
        case ..<13: return "battery.0percent"
        case ..<38: return "battery.25percent"
        case ..<63: return "battery.50percent"
        case ..<88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }

    /// Windows PhoneWindow.Side VolumeGlyph: muted, low, medium, high.
    public static func volumeSymbol(level: Int, max: Int) -> String {
        let l = Double(level), m = Double(Swift.max(1, max))
        if l <= 0 { return "speaker.slash.fill" }
        if l < m / 3 { return "speaker.wave.1.fill" }
        if l < m * 2 / 3 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    /// Windows ShowVolumeIcon's tooltip.
    public static func volumeTooltip(level: Int, max: Int) -> String {
        level == 0 ? "Phone media volume: off" : "Phone media volume: \(level) of \(max)"
    }

    /// The now-playing line under the title: artist · album.
    public static func artistLine(_ m: MediaInfo) -> String {
        [m.artist, m.album].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
