// The flyout's model against a small fake agent: what shows when (quick.py PhoneCard: only while connected
// with the battery known; the Phone tile only with a phone paired), the media volume sent once it rests and
// never by a status read (Windows 2026-12-10: the slider once muted the phone by itself), the phones list.
import Testing
import KitePhoneCore
@testable import KitePhoneMac

@MainActor
final class SmallAgent: PhoneAgent {
    var state = AgentState()
    var status: PhoneStatus?
    var calls: [String] = []
    var library: PhoneLibrary { fatalError("not used") }

    init() {
        var ph = PhoneInfo(); ph.id = "p1"; ph.name = "Pixel 8"; ph.state = "device"; ph.wifi = true; ph.active = true
        var other = PhoneInfo(); other.id = "p2"; other.name = "Galaxy"
        state.phones = [ph, other]
        var st = PhoneStatus(); st.battery = 60; st.link.connected = true; st.link.how = "wifi"; st.link.ms = 20
        st.volume = 5; st.volumeMax = 15
        var m = MediaInfo(); m.title = "Song"; m.package = "com.x.music"; m.playing = true
        st.media = m
        status = st
    }

    func addChangedHandler(_ handler: @escaping @MainActor () -> Void) {}
    func addMessageHandler(_ handler: @escaping @MainActor (String, String) -> Void) {}
    func ping() {}
    func startPairing() async throws -> String { "" }
    func cancelPairing() {}
    func pairWithCode(address: String, code: String) async throws {}
    func connectAddress(_ address: String) async throws {}
    func listApps(phoneId: String) -> [AppEntry] { [AppEntry(package: "com.a.b", label: "Alpha"), AppEntry(package: "com.c.d", label: "Beta")] }
    func refreshApps(phoneId: String) {}
    func launchApp(phoneId: String, package: String) async throws { calls.append("launch \(package)") }
    func closeApp(phoneId: String, package: String) { calls.append("close \(package)") }
    func forget(phoneId: String) {}
    func disconnect(phoneId: String) {}
    func setSetting(_ name: String, _ value: Bool) throws { calls.append("set \(name) \(value)"); state.settings.set(name, value) }
    func phoneStatus(phoneId: String) -> PhoneStatus? { calls.append("status"); return status }
    func reconnect(phoneId: String) {}
    func restartConnection() { calls.append("restart") }
    func switchToWifi(phoneId: String) async throws {}
    func mirrorScreen(phoneId: String) async throws { calls.append("screen") }
    func mediaKey(phoneId: String, key: String) { calls.append("media \(key)") }
    func toggleFit(phoneId: String, package: String) -> String { "window" }
    func setRinger(phoneId: String, mode: String) {}
    func setVolume(phoneId: String, level: Int) { calls.append("volume \(level)") }
    func setActivePhone(_ phoneId: String) { calls.append("use \(phoneId)") }
    func removeFromThisMac(keepPairings: Bool) async {}
}

@MainActor @Test func cardOnlyWhileConnectedWithBattery() {
    let a = SmallAgent()
    let m = FlyoutModel(agent: a)
    m.refresh()
    #expect(m.cardShown && m.connected && m.hasPhones)
    #expect(m.media?.title == "Song")
    #expect(m.volumeShown && m.volume == 5)
    #expect(m.apps.count == 2)
    a.status?.battery = nil
    m.refresh()
    #expect(!m.cardShown && m.media == nil && !m.volumeShown)
    // the link off: nothing asked of the phone
    a.status?.battery = 60
    a.state.settings.link = false
    a.calls = []
    m.refresh()
    #expect(!m.connected && !m.cardShown && m.apps.isEmpty)
    #expect(!a.calls.contains("status"))
    // none paired
    a.state.phones = []
    m.refresh()
    #expect(!m.hasPhones && m.phone == nil)
}

@MainActor @Test func volumeSentOnceItRests() async throws {
    let a = SmallAgent()
    let m = FlyoutModel(agent: a)
    m.refresh()
    #expect(!a.calls.contains { $0.hasPrefix("volume") })   // a read never sends
    m.volumeEditing(true)
    m.userVolume(7.4)
    m.userVolume(8.2)
    a.status?.volume = 2                          // a read while the slider moves does not move it
    m.refresh()
    #expect(m.volumeLevel == 8)
    try await Task.sleep(nanoseconds: 400_000_000)
    m.volumeEditing(false)
    #expect(a.calls.filter { $0.hasPrefix("volume") } == ["volume 8"])
    a.status?.volume = 8
    m.refresh()
    #expect(m.volumeLevel == 8)
    m.userVolume(40)                              // kept in range
    #expect(m.volume == 15)
}

@MainActor @Test func phonesAppsAndWindows() {
    let a = SmallAgent()
    let m = FlyoutModel(agent: a)
    m.refresh()
    m.usePhone(a.state.phones[0])                 // already in use: nothing
    m.usePhone(a.state.phones[1])
    #expect(a.calls.contains("use p2") && !a.calls.contains("use p1"))
    m.search = "bet"
    #expect(m.filteredApps.map(\.label) == ["Beta"] && !m.showScreenEntry)
    m.search = "screen"
    #expect(m.filteredApps.isEmpty && m.showScreenEntry)
    m.closeWindow(SessionInfo(phone: "p1", package: "com.a.b", label: "Alpha"))
    #expect(a.calls.contains("close com.a.b"))
    m.setLink(false)
    #expect(a.calls.contains("set link false"))
    m.setStartAtLogin(false)
    #expect(a.calls.contains("set start_at_login false"))
    m.mediaKey("next")
    #expect(a.calls.contains("media next"))
    // the playing app's icon path is built only from a valid package name
    var bad = MediaInfo(); bad.package = "../../x"
    #expect(m.mediaIcon(bad) == nil)
}

@MainActor @Test func rightClickMenu() {
    TestHome.ensure()
    let a = SmallAgent()
    let s = StatusMenu(agent: a)                  // not shown: no status item is made
    let m = s.makeMenu()
    #expect(m.items.filter { !$0.isSeparatorItem }.map(\.title) ==
            ["Open Phone", "Phone Link", "Open at Login", "Remove from this Mac…", "Restart the Connection", "Quit KiteOS Phone"])
    #expect(m.items.first { $0.title == "Phone Link" }?.state == .on)
    a.state.settings.startAtLogin = false
    #expect(s.makeMenu().items.first { $0.title == "Open at Login" }?.state == .off)
    // no phone paired: no link item
    a.state.phones = []
    #expect(!s.makeMenu().items.contains { $0.title == "Phone Link" })
    #expect(StatusMenu.removeText.contains(Paths.home))
}
