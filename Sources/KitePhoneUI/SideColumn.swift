// The phone's column at the left of the phone page (KiteOS build_apps' side, show_phone, on_status, show_now,
// on_ring, on_reconnect, on_switch_phone; Windows UI/PhoneWindow.Side.cs).
import AppKit
import SwiftUI
import KitePhoneCore

struct SideColumn: View {
    @ObservedObject var model: PhoneModel
    private let pointer = State(initialValue: false)

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                if let ph = model.phone {
                    VStack(spacing: 0) {
                        art(ph)
                        if let media = model.status?.media, !media.title.isEmpty {
                            NowPlaying(media: media, icon: model.iconOf(media.package), model: model)
                                .padding(.top, 12)
                        }
                        Text(ph.name)
                            .font(.system(size: 20, weight: .semibold))
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .truncationMode(.tail)
                            .padding(.top, 14)
                        if !ph.android.isEmpty {
                            Text("Android \(ph.android)")
                                .foregroundStyle(.secondary)
                                .padding(.top, 2)
                        }
                        switchPhone.padding(.top, 4)
                        pills.padding(.top, 10)
                        if model.showVolume, model.status != nil {
                            VolumePill(model: model).padding(.top, 8)
                        }
                        Text(model.stateLine + model.linkWords)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 10)
                        if !ph.connected {
                            Button(model.reconnectLabel) { model.reconnect() }
                                .controlSize(.large)
                                .frame(minWidth: 120)
                                .disabled(model.reconnecting)
                                .padding(.top, 12)
                        }
                        sessions
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
                    .frame(maxWidth: .infinity)
                }
            }
            // Restart the phone link, on the front page above Phone settings (owner, 2026-12-15, as KiteOS 2.3.6;
            // it was in Phone settings > Connection)
            Button { model.restartLink() } label: {
                Label(model.restartLabel, systemImage: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .disabled(model.restarting)
            .help("When sound, apps or notifications get stuck. The phone's open apps here close, and it connects "
                  + "again by itself.")
            .padding(.top, 6)
            Button { model.openSettings(true) } label: {
                Label("Phone settings", systemImage: "gearshape")
            }
            .buttonStyle(.borderless)
            .padding(.top, 8)
            .padding(.bottom, 14)
        }
        .frame(width: 300)
    }

    /// The phone, drawn; a click shows its own screen here.
    private func art(_ ph: PhoneInfo) -> some View {
        PhoneArt(connected: ph.connected, wallpaper: ph.wallpaper)
            .contentShape(Rectangle())
            .onTapGesture { model.mirror() }
            .help(ph.connected ? "Show the phone's screen here" : "")
            .onHover { inside in
                if inside && ph.connected && !pointer.wrappedValue {
                    NSCursor.pointingHand.push()
                    pointer.wrappedValue = true
                } else if !inside && pointer.wrappedValue {
                    NSCursor.pop()
                    pointer.wrappedValue = false
                }
            }
            .accessibilityElement()
            .accessibilityLabel(ph.connected ? "Show the phone's screen here" : ph.name)
            .accessibilityAddTraits(ph.connected ? .isButton : [])
    }

    /// Switch phone (the paired phones, the one in use ticked, and Add a phone), or Add a phone when there is
    /// one (KiteOS on_switch_phone).
    @ViewBuilder private var switchPhone: some View {
        if model.phones.count < 2 {
            Button { model.addPhone() } label: {
                HStack(spacing: 4) {
                    Text("Add a phone")
                    Image(systemName: "plus").font(.system(size: 9, weight: .semibold))
                }
            }
            .buttonStyle(.borderless)
        } else {
            Menu {
                ForEach(model.phones) { ph in
                    Toggle(ph.name, isOn: Binding(get: { ph.active }, set: { on in
                        if on && !ph.active { model.useActive(ph.id) }
                    }))
                }
                Divider()
                Button { model.addPhone() } label: { Label("Add a phone...", systemImage: "plus") }
            } label: {
                Text("Switch phone")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
    }

    /// The phone's own state as in Android's status bar (Wi-Fi, mobile, battery) and the ringer beside it.
    @ViewBuilder private var pills: some View {
        if let st = model.status {
            HStack(spacing: 8) {
                StatusPill(status: st)
                if !st.ringer.isEmpty {
                    RingerPill(model: model)
                }
            }
        }
    }

    /// "Open on this computer", each with Close.
    @ViewBuilder private var sessions: some View {
        if !model.state.sessions.isEmpty {
            VStack(spacing: 0) {
                SectionLabel(text: "Open on this computer")
                Card {
                    ForEach(Array(model.state.sessions.enumerated()), id: \.offset) { i, s in
                        if i > 0 { RowDivider() }
                        HStack(spacing: 10) {
                            AppIcon(path: model.iconOf(s.package), size: 24)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(s.label).lineLimit(1)
                                Text("Open in a window").font(.caption).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            Button("Close") { model.closeApp(s) }.controlSize(.small)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                    }
                }
            }
            .padding(.top, 6)
        }
    }
}

/// A soft rounded pill (Windows KiteSoftPill).
struct SoftPill<Content: View>: View {
    var horizontal: CGFloat = 12
    var vertical: CGFloat = 5
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(.horizontal, horizontal)
            .padding(.vertical, vertical)
            .background(Capsule().fill(Color.primary.opacity(0.07)))
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
    }
}

/// Wi-Fi, mobile (only when registered) and battery, with tooltips (KiteOS status.wifi_icon / mobile_icon /
/// battery_icon).
struct StatusPill: View {
    let status: PhoneStatus

    static func wifiValue(_ st: PhoneStatus) -> Double {
        Double(min(max(st.wifiBars ?? 0, 1), 4)) / 4
    }

    static func batterySymbol(_ st: PhoneStatus) -> String {
        let level = st.battery ?? 0
        if st.charging { return "battery.100percent.bolt" }
        switch level {
        case 88...: return "battery.100percent"
        case 63..<88: return "battery.75percent"
        case 38..<63: return "battery.50percent"
        case 13..<38: return "battery.25percent"
        default: return "battery.0percent"
        }
    }

    var body: some View {
        let st = status
        SoftPill {
            HStack(spacing: 10) {
                Group {
                    if st.wifi.isEmpty {
                        Image(systemName: "wifi.slash")
                    } else {
                        Image(systemName: "wifi", variableValue: Self.wifiValue(st))
                    }
                }
                .help(st.wifi.isEmpty ? "No Wi-Fi" : "Wi-Fi \(st.wifi)")
                if !st.mobile.isEmpty {
                    Image(systemName: "cellularbars", variableValue: Double(min(max(st.mobileBars ?? 0, 0), 4)) / 4)
                        .help(st.mobile)
                }
                HStack(spacing: 5) {
                    Image(systemName: Self.batterySymbol(st))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle((st.battery ?? 100) <= 15 && !st.charging ? Color(nsColor: .systemRed) : .primary)
                    Text("\(st.battery ?? 0) %").font(.callout).monospacedDigit()
                }
                .help("Battery \(st.battery ?? 0) %" + (st.charging ? ", charging" : ""))
            }
            .font(.system(size: 13))
        }
        .accessibilityElement(children: .combine)
    }
}

/// Ring, vibrate or silent, as the phone is now (KiteOS on_ring).
struct RingerPill: View {
    @ObservedObject var model: PhoneModel

    var body: some View {
        SoftPill(horizontal: 4, vertical: 2) {
            HStack(spacing: 2) {
                button("normal", "bell", "Ring")
                button("vibrate", "iphone.radiowaves.left.and.right", "Vibrate")
                button("silent", "bell.slash", "Mute")
            }
        }
    }

    private func button(_ mode: String, _ symbol: String, _ tip: String) -> some View {
        let on = model.ringer == mode
        return Button { model.setRinger(mode) } label: {
            Image(systemName: symbol)
                .font(.system(size: 12))
                .frame(width: 26, height: 22)
                .foregroundStyle(on ? Color.white : Color.primary)
                .background(Capsule().fill(on ? Color.accentColor : Color.clear))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(tip)
        .accessibilityLabel(tip)
        .accessibilityAddTraits(on ? [.isSelected] : [])
    }
}

/// The phone's media volume (Windows 1.0.9): follows the phone, sent once the slider rests.
struct VolumePill: View {
    @ObservedObject var model: PhoneModel

    private var symbol: String {
        let l = model.volume, m = model.volumeMax
        return l <= 0 ? "speaker.slash.fill" : l < m / 3 ? "speaker.wave.1.fill" : l < m * 2 / 3 ? "speaker.wave.2.fill"
            : "speaker.wave.3.fill"
    }

    private var tip: String {
        model.volume <= 0 ? "Phone media volume: off" : "Phone media volume: \(Int(model.volume)) of \(Int(model.volumeMax))"
    }

    var body: some View {
        SoftPill(horizontal: 14, vertical: 3) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 12))
                    .frame(width: 18)
                Slider(value: Binding(get: { model.volume }, set: { model.moveVolume($0) }),
                       in: 0...max(1, model.volumeMax),
                       onEditingChanged: { model.holdVolume($0) })
                    .controlSize(.small)
                    .frame(width: 180)
                    .accessibilityLabel("Phone media volume")
            }
        }
        .help(tip)
    }
}

/// What the phone plays, under its picture (KiteOS show_now): icon, title, artist · album, previous /
/// play-pause / next.
struct NowPlaying: View {
    let media: MediaInfo
    let icon: String
    @ObservedObject var model: PhoneModel

    var body: some View {
        let artist = [media.artist, media.album].filter { !$0.isEmpty }.joined(separator: " · ")
        Card {
            HStack(spacing: 10) {
                if Images.icon(icon) != nil {
                    AppIcon(path: icon, size: 32)
                } else {
                    Image(systemName: "music.note")
                        .font(.system(size: 16))
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 32)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(media.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    if !artist.isEmpty { Text(artist).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(artist.isEmpty ? media.title : "\(media.title)\n\(artist)")
                HStack(spacing: 0) {
                    key("backward.fill", "Previous", "previous")
                    key(media.playing ? "pause.fill" : "play.fill", media.playing ? "Pause" : "Play", "play-pause")
                    key("forward.fill", "Next", "next")
                }
            }
            .padding(.leading, 10)
            .padding(.trailing, 6)
            .padding(.vertical, 8)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("What is playing")
    }

    private func key(_ symbol: String, _ tip: String, _ name: String) -> some View {
        Button { model.mediaKey(name) } label: {
            Image(systemName: symbol)
                .font(.system(size: 12))
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(tip)
        .accessibilityLabel(tip)
    }
}
