// A pretend agent and library for the Phone window demo: two paired phones (one connected by Wi-Fi with a
// wallpaper), 30 apps, 300 photos and videos, a folder tree, 40 packages, a song playing and a phone plugged in
// that has not allowed this computer. Nothing reaches a phone; nothing is written outside /tmp/kitephone-ui.
import AppKit
import KitePhoneCore

@MainActor
final class FakeAgent: PhoneAgent {
    private var changed: [@MainActor () -> Void] = []
    private var messages: [@MainActor (String, String) -> Void] = []
    var state = AgentState()
    var status = PhoneStatus()
    var apps: [AppEntry] = []
    let fakeLibrary: FakeLibrary
    var library: PhoneLibrary { fakeLibrary }

    static let appNames = ["WhatsApp", "Spotify", "YouTube", "Gmail", "Maps", "Chrome", "Camera", "Photos", "Telegram",
                           "Instagram", "TikTok", "Netflix", "Calendar", "Clock", "Calculator", "Settings", "Play Store",
                           "Drive", "Keep Notes", "Messages", "Phone", "Contacts", "Files", "Gojek", "Grab",
                           "Tokopedia", "Shopee", "BCA mobile", "KRL Access", "Weather 2"]

    init() {
        fakeLibrary = FakeLibrary()
        state.installed = true
        var p1 = PhoneInfo()
        p1.id = "a1b2c3d4"; p1.name = "Pixel 8 Pro"; p1.android = "16"; p1.state = "device"; p1.wifi = true
        p1.address = "192.168.1.20:37123"; p1.serial = "adb-38021FDH-x"; p1.active = true
        p1.wallpaper = Assets.wallpaper()
        var p2 = PhoneInfo()
        p2.id = "e5f6a7b8"; p2.name = "Galaxy A54"; p2.android = "15"; p2.state = "away"
        state.phones = [p1, p2]
        state.sessions = [SessionInfo(phone: p1.id, package: Self.package("WhatsApp"), label: "WhatsApp"),
                          SessionInfo(phone: p1.id, package: Self.package("Spotify"), label: "Spotify")]
        state.other = [OtherDevice(serial: "R58M123ABC", why: "unauthorized")]
        state.settings.active = p1.id
        apps = Self.appNames.enumerated().map { i, n in
            let pkg = Self.package(n)
            return AppEntry(package: pkg, label: n, system: i % 6 == 5, iconHash: "\(i)",
                            icon: Assets.icon(n, hue: CGFloat(i) / CGFloat(Self.appNames.count)))
        }
        status.battery = 76
        status.wifi = "Kurnia Home"
        status.wifiBars = 3
        status.mobile = "Telkomsel"
        status.mobileBars = 2
        status.ringer = "normal"
        status.volume = 9
        status.volumeMax = 15
        var m = MediaInfo()
        m.package = Self.package("Spotify"); m.title = "Sunday Morning"; m.artist = "Maroon 5"; m.album = "Songs About Jane"
        m.playing = true
        status.media = m
        status.link.connected = true; status.link.how = "wifi"; status.link.ms = 12; status.link.fps = 60
        fakeLibrary.apps = apps
    }

    static func package(_ name: String) -> String {
        "com.example." + name.lowercased().replacingOccurrences(of: " ", with: "")
    }

    func fire() { for h in changed { h() } }
    func say(_ kind: String, _ text: String) { for h in messages { h(kind, text) } }

    /// The phone in use goes away (or comes back).
    func setAway(_ away: Bool) {
        state.phones[0].state = away ? "away" : "device"
        if away { state.sessions = [] }
        fire()
    }

    func addChangedHandler(_ handler: @escaping @MainActor () -> Void) { changed.append(handler) }
    func addMessageHandler(_ handler: @escaping @MainActor (String, String) -> Void) { messages.append(handler) }
    func ping() {}

    func startPairing() async throws -> String {
        var p = PairingInfo()
        p.payload = "WIFI:T:ADB;S:kiteos-ab12cd34;P:Xy7pQ2mN8kLw;;"
        p.status = "waiting"
        state.pairing = p
        fire()
        return p.payload
    }

    func cancelPairing() { state.pairing = nil; fire() }
    func pairWithCode(address: String, code: String) async throws { say("info", "Pairing with \(address)...") }
    func connectAddress(_ address: String) async throws { say("info", "Connecting to \(address)...") }
    func listApps(phoneId: String) -> [AppEntry] { phoneId == state.phones.first?.id ? apps : [] }

    func refreshApps(phoneId: String) {
        state.phones[0].refreshing = true
        fire()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            self.state.phones[0].refreshing = false
            self.fire()
        }
    }

    func launchApp(phoneId: String, package: String) async throws {
        let label = apps.first { $0.package == package }?.label ?? package
        if !state.sessions.contains(where: { $0.package == package }) {
            state.sessions.append(SessionInfo(phone: phoneId, package: package, label: label))
            fire()
        }
    }

    func closeApp(phoneId: String, package: String) {
        state.sessions.removeAll { $0.package == package }
        fire()
    }

    func forget(phoneId: String) {
        state.phones.removeAll { $0.id == phoneId }
        if !state.phones.contains(where: \.active), !state.phones.isEmpty { state.phones[0].active = true }
        say("info", "Forgotten. To take this computer's access away on the phone too: Developer options > Wireless "
            + "debugging > Paired devices, and Revoke USB debugging authorisations.")
        fire()
    }

    func disconnect(phoneId: String) { setAway(true) }

    func setSetting(_ name: String, _ value: Bool) throws {
        guard state.settings.set(name, value) else { throw PhoneError("BadSetting", "There is no setting \(name).") }
        fire()
    }

    func phoneStatus(phoneId: String) -> PhoneStatus? {
        state.phones.first { $0.id == phoneId }?.connected == true ? status : nil
    }

    func reconnect(phoneId: String) {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            self.setAway(false)
        }
    }

    func restartConnection() { say("info", "The phone link is restarting.") }
    func switchToWifi(phoneId: String) async throws { say("info", "Now connected by Wi-Fi: you can unplug the cable.") }
    func mirrorScreen(phoneId: String) async throws { say("info", "The phone's screen would open in a window here.") }

    func mediaKey(phoneId: String, key: String) {
        if key == "play-pause" { status.media?.playing.toggle() }
        fire()
    }

    func toggleFit(phoneId: String, package: String) -> String { "window" }
    func setRinger(phoneId: String, mode: String) { status.ringer = mode; fire() }
    func setVolume(phoneId: String, level: Int) { status.volume = level; fire() }

    func setActivePhone(_ phoneId: String) {
        for i in state.phones.indices { state.phones[i].active = state.phones[i].id == phoneId }
        state.settings.active = phoneId
        fire()
    }

    func removeFromThisMac(keepPairings: Bool) async {}
}

@MainActor
final class FakeLibrary: PhoneLibrary {
    var apps: [AppEntry] = []
    let items: [MediaItem]
    private var thumbPaths: [String: String] = [:]

    init() {
        let now: Int64 = 1_796_000_000_000
        items = (0..<300).map { i in
            let video = i % 7 == 3
            let taken = now - Int64(i) * 5_400_000
            let name = video ? String(format: "VID_202612%02d_%06d.mp4", 10 - i / 30, 120000 + i)
                : String(format: "IMG_202612%02d_%06d.jpg", 10 - i / 30, 120000 + i)
            return MediaItem(key: (video ? "v" : "i") + "\(1000 + i)", id: Int64(1000 + i), kind: video ? "video" : "image",
                             name: name, mime: video ? "video/mp4" : "image/jpeg", size: Int64(1_200_000 + i * 7919),
                             taken: taken, width: i % 5 == 0 ? 3000 : 4000, height: i % 5 == 0 ? 4000 : 3000,
                             duration: video ? Int64(8_000 + i * 1_300) : 0, path: "/sdcard/DCIM/Camera/" + name,
                             album: "Camera")
        }
    }

    private func pause(_ ms: UInt64) async { try? await Task.sleep(nanoseconds: ms * 1_000_000) }

    func media(phoneId: String, offset: Int, count: Int) async throws -> MediaPage {
        await pause(150)
        let lo = min(offset, items.count), hi = min(offset + count, items.count)
        return MediaPage(total: items.count, offset: offset, items: Array(items[lo..<hi]))
    }

    func thumbs(phoneId: String, items: [MediaItem]) async throws -> [String: String] {
        await pause(100)
        var out: [String: String] = [:]
        for it in items {
            if thumbPaths[it.key] == nil { thumbPaths[it.key] = Assets.thumb(Int(it.id) - 1000) }
            out[it.key] = thumbPaths[it.key]
        }
        return out
    }

    /// A microSD card in the demo phone (the Files tab's place button).
    func volumes(phoneId: String) async -> [PhoneVolume] {
        [PhoneVolume(path: "/storage/6AB8-DE0D", name: "SD card", isCard: true)]
    }

    static let tree: [String: [(String, Bool, Int64)]] = [
        "/sdcard": [("Alarms", true, 0), ("Android", true, 0), ("DCIM", true, 0), ("Documents", true, 0),
                    ("Download", true, 0), ("Movies", true, 0), ("Music", true, 0), ("Pictures", true, 0),
                    ("Podcasts", true, 0), ("Ringtones", true, 0), (".thumbnails", true, 0), ("notes.txt", false, 2_480),
                    (".nomedia", false, 0)],
        "/sdcard/DCIM": [("Camera", true, 0), ("Screenshots", true, 0)],
        "/sdcard/Download": [("Boarding pass CGK-DPS.pdf", false, 284_311), ("Invoice 2026-11.pdf", false, 98_102),
                             ("kite-phone-companion-1.0.40.apk", false, 2_418_550), ("Holiday.zip", false, 48_220_118),
                             ("Song demo.m4a", false, 5_100_004), ("Screen recording.mp4", false, 31_884_120)],
        "/sdcard/Documents": [("Recipes", true, 0), ("CV 2026.docx", false, 41_220)],
        "/sdcard/Music": [("Maroon 5 - Sunday Morning.mp3", false, 9_118_200)],
        "/storage": [("emulated", true, 0), ("self", true, 0), ("1A2B-3C4D", true, 0)],
    ]

    func list(phoneId: String, folder: String, hidden: Bool) async throws -> [PhoneFile] {
        await pause(120)
        let modified: Int64 = 1_795_900_000
        return (Self.tree[folder] ?? []).enumerated().map { i, e in
            PhoneFile(path: folder + "/" + e.0, name: e.0, isFolder: e.1, size: e.2, modified: modified - Int64(i) * 86_400)
        }
    }

    func packages(phoneId: String) async throws -> [PackageInfo] {
        await pause(300)
        var out: [PackageInfo] = apps.enumerated().map { i, a in
            PackageInfo(package: a.package, label: a.label, version: "\(1 + i % 9).\(i % 4).\(i * 3 % 17)", code: Int64(100 + i),
                        system: a.system, updatedSystem: a.system && i % 2 == 0, enabled: i != 13,
                        launchable: true, installed: 0, updated: 0, apk: "/data/app/\(a.package)/base.apk",
                        parts: i % 4 == 0 ? ["base.apk", "split_config.arm64_v8a.apk"] : ["base.apk"],
                        iconHash: a.iconHash, appBytes: Int64(18_000_000 + i * 3_100_000), dataBytes: Int64(i * 1_700_000),
                        cacheBytes: 0, icon: a.icon)
        }
        for i in 0..<10 {
            let pkg = "com.android.service\(i)"
            out.append(PackageInfo(package: pkg, label: "System service \(i + 1)", version: "16", code: 1, system: true,
                                   updatedSystem: false, enabled: true, launchable: false, installed: 0, updated: 0,
                                   apk: "", parts: [], iconHash: "", appBytes: 0, dataBytes: 0, cacheBytes: 0, icon: ""))
        }
        return out
    }

    /// Pretends to copy: reports progress and hands back pictures the demo drew (nothing is written).
    func pull(phoneId: String, phonePaths: [String], localFolder: String,
              progress: (@MainActor (Double) -> Void)?) async throws -> [String] {
        for step in 1...5 {
            await pause(120)
            progress?(Double(step) / 5)
        }
        return phonePaths.indices.map { Assets.thumb($0) }
    }

    func push(phoneId: String, localPaths: [String], phoneFolder: String,
              progress: (@MainActor (Double) -> Void)?) async throws {
        for step in 1...5 {
            await pause(120)
            progress?(Double(step) / 5)
        }
    }

    func delete(phoneId: String, phonePaths: [String]) async throws { await pause(100) }
    func rename(phoneId: String, phonePath: String, newName: String) async throws { await pause(100) }
    func newFolder(phoneId: String, parent: String, name: String) async throws { await pause(100) }

    func saveApk(phoneId: String, app: PackageInfo, localFolder: String) async throws -> String {
        await pause(600)
        return Assets.icon(app.label, hue: 0.3)
    }

    func install(phoneId: String, apkPaths: [String], progress: (@MainActor (Double) -> Void)?) async throws {
        for step in 1...10 {
            await pause(150)
            progress?(Double(step) / 10)
        }
    }

    func uninstall(phoneId: String, package: String) async throws { await pause(200) }
    func stop(phoneId: String, package: String) async throws { await pause(100) }
    func open(phoneId: String, phonePath: String) async throws {
        throw PhoneError("Failed", "the demo has no phone to copy it from")
    }

    func pullForDrag(phoneId: String, phonePaths: [String]) async throws -> [String] {
        try await pull(phoneId: phoneId, phonePaths: phonePaths, localFolder: "", progress: nil)
    }
}
