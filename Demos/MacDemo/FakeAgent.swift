// A fake PhoneAgent for the menu-bar demo: a connected phone (Wi-Fi, 41 ms), a second paired phone, a song
// playing, three open phone windows and a dozen apps with drawn icons. Nothing reaches a phone or adb.
import AppKit
import KitePhoneCore

@MainActor
final class FakeAgent: PhoneAgent {
    private var changed: [@MainActor () -> Void] = []
    private var messages: [@MainActor (String, String) -> Void] = []
    var state = AgentState()
    var statuses: [String: PhoneStatus] = [:]
    var apps: [AppEntry] = []
    let library: PhoneLibrary = FakeLibrary()
    var log: [String] = []

    init(iconsFolder: String) {
        var a = PhoneInfo()
        a.id = "p1"; a.name = "Iwan's Pixel 8"; a.android = "15"; a.state = "device"; a.wifi = true
        a.address = "192.168.1.20:5555"; a.serial = "192.168.1.20:5555"; a.active = true
        var b = PhoneInfo()
        b.id = "p2"; b.name = "Galaxy A54"; b.android = "14"; b.state = "away"
        state.installed = true
        state.phones = [a, b]
        state.power = "ac"
        state.sessions = [SessionInfo(phone: "p1", package: "com.whatsapp", label: "WhatsApp"),
                          SessionInfo(phone: "p1", package: "com.spotify.music", label: "Spotify"),
                          SessionInfo(phone: "p1", package: "screen", label: "Phone screen")]
        var st = PhoneStatus()
        st.name = "Iwan's Pixel 8"; st.battery = 82; st.charging = false; st.wifi = "Residence4"; st.wifiBars = 3
        st.mobile = "Telkomsel"; st.mobileBars = 2; st.wifiLink = 72; st.ringer = "normal"
        st.volume = 9; st.volumeMax = 15
        var m = MediaInfo()
        m.package = "com.spotify.music"; m.title = "Rose Petals"; m.artist = "S. Carey"; m.album = "Hundred Acres"
        m.playing = true
        st.media = m
        st.link.connected = true; st.link.how = "wifi"; st.link.ms = 41; st.link.fps = 30
        statuses["p1"] = st

        let list: [(String, String, NSColor)] = [
            ("com.whatsapp", "WhatsApp", .systemGreen), ("com.spotify.music", "Spotify", .systemGreen),
            ("com.google.android.gm", "Gmail", .systemRed), ("com.google.android.apps.maps", "Maps", .systemBlue),
            ("com.instagram.android", "Instagram", .systemPink), ("org.telegram.messenger", "Telegram", .systemCyan),
            ("com.google.android.youtube", "YouTube", .systemRed), ("com.gojek.app", "Gojek", .systemGreen),
            ("com.grabtaxi.passenger", "Grab", .systemTeal), ("com.tokopedia.tkpd", "Tokopedia", .systemGreen),
            ("com.google.android.calendar", "Calendar", .systemBlue), ("com.android.chrome", "Chrome", .systemYellow),
            ("com.bca", "BCA mobile", .systemIndigo),
        ]
        for (pkg, label, colour) in list {
            let path = Paths.iconFile("p1", pkg)
            FakeAgent.drawIcon(label: label, colour: colour, to: path)
            apps.append(AppEntry(package: pkg, label: label, system: false, iconHash: "", icon: path))
        }
        _ = iconsFolder
    }

    /// A round-cornered square with the label's first letter, as a 128 px PNG.
    static func drawIcon(label: String, colour: NSColor, to path: String) {
        let size = 128
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        colour.setFill()
        NSBezierPath(roundedRect: NSRect(x: 4, y: 4, width: 120, height: 120), xRadius: 30, yRadius: 30).fill()
        let letter = String(label.prefix(1)) as NSString
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 64, weight: .bold),
                                                    .foregroundColor: NSColor.white]
        let s = letter.size(withAttributes: attrs)
        letter.draw(at: NSPoint(x: (128 - s.width) / 2, y: (128 - s.height) / 2), withAttributes: attrs)
        NSGraphicsContext.restoreGraphicsState()
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                                 withIntermediateDirectories: true)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    private func raise() {
        // as the real agent: Changed comes a moment later, from the main loop
        DispatchQueue.main.async { MainActor.assumeIsolated { for h in self.changed { h() } } }
    }

    func addChangedHandler(_ handler: @escaping @MainActor () -> Void) { changed.append(handler) }
    func addMessageHandler(_ handler: @escaping @MainActor (String, String) -> Void) { messages.append(handler) }
    func ping() {}
    func startPairing() async throws -> String { "WIFI:T:ADB;S:demo;P:123456;;" }
    func cancelPairing() {}
    func pairWithCode(address: String, code: String) async throws {}
    func connectAddress(_ address: String) async throws {}
    func listApps(phoneId: String) -> [AppEntry] { phoneId == "p1" ? apps : [] }
    func refreshApps(phoneId: String) {}
    func launchApp(phoneId: String, package: String) async throws {
        log.append("launch \(package)")
        if !state.sessions.contains(where: { $0.package == package }),
           let a = apps.first(where: { $0.package == package }) {
            state.sessions.append(SessionInfo(phone: phoneId, package: package, label: a.label))
            raise()
        }
    }
    func closeApp(phoneId: String, package: String) {
        log.append("close \(package)")
        state.sessions.removeAll { $0.phone == phoneId && $0.package == package }
        raise()
    }
    func forget(phoneId: String) {}
    func disconnect(phoneId: String) {}
    func setSetting(_ name: String, _ value: Bool) throws {
        log.append("set \(name) \(value)")
        guard state.settings.set(name, value) else { throw PhoneError("BadSetting", "No such setting: \(name)") }
        raise()
    }
    func phoneStatus(phoneId: String) -> PhoneStatus? {
        guard let ph = state.phones.first(where: { $0.id == phoneId }), ph.connected else { return nil }
        return statuses[phoneId]
    }
    func reconnect(phoneId: String) {}
    func restartConnection() { log.append("restart") }
    func switchToWifi(phoneId: String) async throws {}
    func mirrorScreen(phoneId: String) async throws { log.append("screen") }
    func mediaKey(phoneId: String, key: String) {
        log.append("media \(key)")
        if key == "play-pause" { statuses[phoneId]?.media?.playing.toggle() }
        raise()
    }
    @discardableResult func toggleFit(phoneId: String, package: String) -> String { "window" }
    func setRinger(phoneId: String, mode: String) {}
    func setVolume(phoneId: String, level: Int) {
        log.append("volume \(level)")
        statuses[phoneId]?.volume = level
        raise()
    }
    func setActivePhone(_ phoneId: String) {
        log.append("use \(phoneId)")
        for i in state.phones.indices { state.phones[i].active = state.phones[i].id == phoneId }
        raise()
    }
    func removeFromThisMac(keepPairings: Bool) async { log.append("remove keep=\(keepPairings)") }

    /// The figure beside the icon changes as a window opens and closes (fps comes and goes).
    func setStreaming(_ on: Bool) {
        statuses["p1"]?.link.fps = on ? 30 : nil
        raise()
    }

    func setConnected(_ on: Bool) {
        state.phones[0].state = on ? "device" : "away"
        raise()
    }
}

@MainActor
final class FakeLibrary: PhoneLibrary {
    private func no() -> PhoneError { PhoneError("Failed", "Not in the demo") }
    func media(phoneId: String, offset: Int, count: Int) async throws -> MediaPage { throw no() }
    func thumbs(phoneId: String, items: [MediaItem]) async throws -> [String: String] { [:] }
    func list(phoneId: String, folder: String, hidden: Bool) async throws -> [PhoneFile] { [] }
    func packages(phoneId: String) async throws -> [PackageInfo] { [] }
    func pull(phoneId: String, phonePaths: [String], localFolder: String,
              progress: (@MainActor (Double) -> Void)?) async throws -> [String] { throw no() }
    func push(phoneId: String, localPaths: [String], phoneFolder: String,
              progress: (@MainActor (Double) -> Void)?) async throws { throw no() }
    func delete(phoneId: String, phonePaths: [String]) async throws { throw no() }
    func rename(phoneId: String, phonePath: String, newName: String) async throws { throw no() }
    func newFolder(phoneId: String, parent: String, name: String) async throws { throw no() }
    func saveApk(phoneId: String, app: PackageInfo, localFolder: String) async throws -> String { throw no() }
    func install(phoneId: String, apkPaths: [String], progress: (@MainActor (Double) -> Void)?) async throws { throw no() }
    func uninstall(phoneId: String, package: String) async throws { throw no() }
    func stop(phoneId: String, package: String) async throws { throw no() }
    func open(phoneId: String, phonePath: String) async throws { throw no() }
    func pullForDrag(phoneId: String, phonePaths: [String]) async throws -> [String] { throw no() }
}
