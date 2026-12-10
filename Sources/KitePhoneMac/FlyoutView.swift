// The menu-bar flyout, in the Mac's own look (Control Center modules: system materials and colours, SF
// Symbols), laid out as the Windows edition's Win/TrayFlyout.cs and KiteOS quick.py:
// - the phone card (while connected): name, link words, Wi-Fi / mobile / battery as in Android's status bar,
//   now playing with previous / play-pause / next, and the media volume (Windows 1.0.9). A click opens Phone.
// - the Phone tile: the phone link on and off; its subtitle the name, "Not connected" or "Phone".
// - the phones (PhonesPage): the one in use marked "In use · ...", the others "Paired"; a click takes one in use.
// - the open phone windows, each with Close.
// - "Apps on <phone>": the phone's apps (and its own screen) to open here; the Mac's counterpart of KiteOS's
//   Start section and the Windows edition's Start shortcuts.
// - the foot: Open Phone and "…" (open at login, restart the connection, remove from this Mac, quit).
import SwiftUI
import KitePhoneCore

struct FlyoutView: View {
    @ObservedObject var model: FlyoutModel
    static let width: CGFloat = 340

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                if model.cardShown { PhoneCardView(model: model) }
                if model.hasPhones { LinkTile(model: model) }
                PhonesList(model: model)
                if !model.state.sessions.isEmpty { WindowsList(model: model) }
                if model.connected { AppsGrid(model: model) }
            }
            .padding(12)
            Divider()
            Foot(model: model)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
        }
        .frame(width: Self.width)
    }
}

// ---- pieces

/// A module's background, as Control Center's.
struct Module: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.055)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5))
    }
}

/// A row or tile that lights up under the pointer (the Mac's menu and Control Center rows).
struct HoverStyle: ButtonStyle {
    var radius: CGFloat = 6
    func makeBody(configuration: Configuration) -> some View { HoverBody(configuration: configuration, radius: radius) }

    struct HoverBody: View {
        let configuration: ButtonStyle.Configuration
        let radius: CGFloat
        // (an object, not @State: SwiftUI's macros need Xcode, and this builds with the Command Line Tools)
        @StateObject private var hover = Flag()
        var body: some View {
            configuration.label
                .background(RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.14 : hover.on ? 0.08 : 0)))
                .contentShape(Rectangle())
                .onHover { hover.on = $0 }
        }
    }

    final class Flag: ObservableObject { @Published var on = false }
}

struct SectionTitle: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.leading, 4)
    }
}

struct AppIcon: View {
    let image: NSImage?
    var size: CGFloat
    var symbol = "app.fill"
    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.62))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
    }
}

// ---- the phone card

struct PhoneCardView: View {
    @ObservedObject var model: FlyoutModel

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Button(action: model.openPhone) {
                HStack(spacing: 10) {
                    Image(systemName: "iphone")
                        .font(.system(size: 20, weight: .regular))
                        .frame(width: 26)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(model.phoneName).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        Text(Self.unbroken(PhoneWords.linkWords(model.status?.link)))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 6)
                    if let st = model.status { StatusPill(status: st) }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 7)
            }
            .buttonStyle(HoverStyle())
            .help("Open Phone")
            if let m = model.media { NowPlaying(model: model, media: m) }
            if model.volumeShown { VolumeRow(model: model) }
        }
        .padding(4)
        .modifier(Module())
    }

    /// On two lines when need be (KiteOS: WORD_CHAR wrap), but never between a figure and its unit.
    static func unbroken(_ s: String) -> String {
        s.replacingOccurrences(of: " ms", with: "\u{00A0}ms")
            .replacingOccurrences(of: " fps", with: "\u{00A0}fps")
            .replacingOccurrences(of: " · ", with: "\u{00A0}· ")
    }
}

/// Wi-Fi, mobile network and battery, as in Android's status bar (KiteOS status.*_icon).
struct StatusPill: View {
    let status: PhoneStatus
    var body: some View {
        HStack(spacing: 6) {
            let wifi = PhoneWords.wifiSymbol(status)
            Group {
                if let v = wifi.value {
                    Image(systemName: wifi.name, variableValue: v)
                } else {
                    Image(systemName: wifi.name).opacity(0.5)
                }
            }
            .help(status.wifi.isEmpty ? "No Wi-Fi" : "Wi-Fi \(status.wifi)")
            if !status.mobile.isEmpty {
                Image(systemName: "cellularbars", variableValue: PhoneWords.mobileValue(status))
                    .help(status.mobile)
            }
            HStack(spacing: 3) {
                Image(systemName: PhoneWords.batterySymbol(status))
                if let b = status.battery { Text("\(b) %").monospacedDigit() }
            }
            .help(status.charging ? "Charging" : "Battery")
        }
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
        .fixedSize()
    }
}

struct NowPlaying: View {
    @ObservedObject var model: FlyoutModel
    let media: MediaInfo

    var body: some View {
        HStack(spacing: 10) {
            AppIcon(image: model.mediaIcon(media), size: 28, symbol: "music.note")
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(media.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                let artist = PhoneWords.artistLine(media)
                if !artist.isEmpty {
                    Text(artist).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            HStack(spacing: 0) {
                key("backward.fill", "Previous", "previous")
                key(media.playing ? "pause.fill" : "play.fill", media.playing ? "Pause" : "Play", "play-pause")
                key("forward.fill", "Next", "next")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
    }

    private func key(_ symbol: String, _ tip: String, _ key: String) -> some View {
        Button { model.mediaKey(key) } label: {
            Image(systemName: symbol)
                .font(.system(size: 13))
                .frame(width: 28, height: 28)
        }
        .buttonStyle(HoverStyle(radius: 14))
        .help(tip)
        .accessibilityLabel(tip)
    }
}

/// The phone's media volume (Windows 1.0.9): moved by hand only, sent once it rests.
struct VolumeRow: View {
    @ObservedObject var model: FlyoutModel

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: PhoneWords.volumeSymbol(level: model.volumeLevel, max: model.volumeMax))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 20)
            Slider(value: Binding(get: { model.volume }, set: { model.userVolume($0) }),
                   in: 0...Double(max(1, model.volumeMax)),
                   onEditingChanged: { model.volumeEditing($0) })
                .controlSize(.small)
                .accessibilityLabel("Phone media volume")
        }
        .help(PhoneWords.volumeTooltip(level: model.volumeLevel, max: model.volumeMax))
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
    }
}

// ---- the Phone tile

struct LinkTile: View {
    @ObservedObject var model: FlyoutModel

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle().fill(model.link ? Color.accentColor : Color.primary.opacity(0.1))
                Image(systemName: "iphone")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(model.link ? Color.white : Color.primary)
            }
            .frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text("Phone").font(.system(size: 13, weight: .medium))
                Text(PhoneWords.linkSubtitle(phone: model.phone, link: model.link))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            Toggle("Phone link", isOn: Binding(get: { model.link }, set: { model.setLink($0) }))
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .modifier(Module())
        .help("Phone link: " + (model.link ? "on" : "off"))
    }
}

// ---- the phones

struct PhonesList: View {
    @ObservedObject var model: FlyoutModel

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if model.hasPhones {
                SectionTitle(text: "Phones")
                ForEach(model.state.phones) { ph in
                    row(ph, inUse: ph.id == model.phone?.id)
                }
            } else {
                Text("No phone is paired. Open Phone to pair one.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(4)
            }
        }
    }

    private func row(_ ph: PhoneInfo, inUse: Bool) -> some View {
        Button { model.usePhone(ph) } label: {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Color.accentColor)
                    .frame(width: 3, height: 16)
                    .opacity(inUse ? 1 : 0)
                Image(systemName: "iphone")
                    .font(.system(size: 14))
                    .frame(width: 20)
                VStack(alignment: .leading, spacing: 0) {
                    Text(ph.name.isEmpty ? "Phone" : ph.name).font(.system(size: 13)).lineLimit(1)
                    Text(PhoneWords.phoneRowSubtitle(ph, inUse: inUse, link: model.link))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if inUse && ph.connected && model.link {
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                }
            }
            .padding(.leading, 2)
            .padding(.trailing, 8)
            .padding(.vertical, 5)
        }
        .buttonStyle(HoverStyle())
    }
}

// ---- the open phone windows

struct WindowsList: View {
    @ObservedObject var model: FlyoutModel

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            SectionTitle(text: "Open on this Mac")
            ForEach(Array(model.state.sessions.enumerated()), id: \.offset) { _, s in
                HStack(spacing: 0) {
                    Button { model.focus(s) } label: {
                        HStack(spacing: 8) {
                            AppIcon(image: model.sessionIcon(s), size: 20,
                                    symbol: s.package == "screen" ? "iphone" : "app.fill")
                            Text(s.label.isEmpty ? s.package : s.label).font(.system(size: 13)).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(HoverStyle())
                    Button { model.closeWindow(s) } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(HoverStyle(radius: 12))
                    .help("Close")
                    .accessibilityLabel("Close \(s.label)")
                }
            }
        }
    }
}

// ---- the phone's apps

struct AppsGrid: View {
    @ObservedObject var model: FlyoutModel
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 5)
    private static let top = "top"

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                SectionTitle(text: "Apps on \(model.phoneName)")
                Spacer()
            }
            if model.apps.count > 10 {
                // a full-size search field like Spotlight's: the small bordered one looked cramped (owner, 2026-12-11)
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                    TextField("Search apps", text: $model.search)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14))
                    if !model.search.isEmpty {
                        Button { model.search = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Clear")
                    }
                }
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.07)))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.10)))
            }
            // Opens at the top. Without the reader the grid came up part-way scrolled (it kept its distance from the
            // bottom while the list grew), so the first row showed only its names (owner, 2026-12-11).
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    VStack(spacing: 0) {
                        Color.clear.frame(height: 0).id(Self.top)
                        LazyVGrid(columns: columns, spacing: 2) {
                            if model.showScreenEntry {
                                tile("Phone screen", image: nil, symbol: "iphone.gen3") { model.mirror() }
                            }
                            ForEach(model.filteredApps, id: \.package) { app in
                                tile(app.label.isEmpty ? app.package : app.label, image: model.image(app.icon),
                                     symbol: "app.fill") { model.launch(app) }
                            }
                        }
                    }
                }
                .frame(height: gridHeight)
                .onAppear { proxy.scrollTo(Self.top, anchor: .top) }
                .onChange(of: model.search) { _, _ in proxy.scrollTo(Self.top, anchor: .top) }
                .onChange(of: model.filteredApps.count) { _, _ in proxy.scrollTo(Self.top, anchor: .top) }
            }
            if model.filteredApps.isEmpty && !model.showScreenEntry {
                Text("No app matches.").font(.system(size: 12)).foregroundStyle(.secondary).padding(4)
            }
        }
    }

    private var gridHeight: CGFloat {
        let n = model.filteredApps.count + (model.showScreenEntry ? 1 : 0)
        let rows = max(1, min(3, (n + 4) / 5))
        return CGFloat(rows) * 64 + CGFloat(rows - 1) * 2
    }

    private func tile(_ label: String, image: NSImage?, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                AppIcon(image: image, size: 32, symbol: symbol)
                Text(label)
                    .font(.system(size: 10))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 64)
        }
        .buttonStyle(HoverStyle(radius: 8))
        .help(label)
    }
}

// ---- the foot

struct Foot: View {
    @ObservedObject var model: FlyoutModel

    var body: some View {
        HStack {
            Button(action: model.openPhone) {
                Label("Open Phone", systemImage: "iphone")
                    .font(.system(size: 13))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
            }
            .buttonStyle(HoverStyle())
            Spacer()
            Menu {
                Toggle("Open at Login", isOn: Binding(get: { model.state.settings.startAtLogin },
                                                      set: { model.setStartAtLogin($0) }))
                Button("Remove from this Mac…") { model.confirmRemove() }
                Divider()
                Button("Restart the Connection") { model.restartConnection() }
                Button("Quit KiteOS Phone") { model.quit() }
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 14))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("More")
        }
    }
}
