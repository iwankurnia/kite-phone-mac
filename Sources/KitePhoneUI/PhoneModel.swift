// The Phone window's state: a client of the agent (KiteOS kite-phone, a client of kite-phoned; Windows
// UI/PhoneWindow.xaml.cs + PhoneWindow.Side.cs): it shows what the agent knows and asks it to do things; it
// keeps no state of its own beyond what is on screen.
//
// Battery (KiteOS): Ping every 120 s while the window is shown, so the agent does not idle out; the phone's
// status every 15 s only while the phone page is shown and the window is not minimised; State is read again
// on Changed. Nothing runs while the window is closed: a Changed then only marks the window stale.
import AppKit
import SwiftUI
import KitePhoneCore

/// The newest note at the top of the window (KiteOS show_banner).
struct BannerNote: Equatable {
    let id = UUID()
    let text: String
    let kind: String?
    /// "... is not connected": goes by itself once the phone is back (KiteOS kite_away).
    var away: Bool { text.contains("is not connected") }
}

@MainActor
final class PhoneModel: ObservableObject {
    static let statusEvery = 15.0           // KiteOS STATUS_EVERY: the phone status is asked again this often
    static let pingEvery = 120.0            // KiteOS: keep the agent from ending while this window is open
    static let reconnectRefresh = 8.0       // KiteOS on_reconnect: refresh after 8 s
    static let restartBack = 3.0            // KiteOS on_restart_link: the button comes back after 3 s
    static let mediaStatusAfter = 1.2       // KiteOS media_key: the status read again after the key
    static let volumeRest = 0.15            // KiteOS on_volume: sent once the slider rests 150 ms

    let agent: PhoneAgent
    weak var window: NSWindow?

    @Published private(set) var state = AgentState()
    /// The phone in use.
    @Published private(set) var phone: PhoneInfo?
    /// Every paired phone, the one in use first.
    @Published private(set) var phones: [PhoneInfo] = []
    /// tools | pair | main | settings
    @Published private(set) var page = ""
    /// apps | photos | files | manage
    @Published private(set) var tab = "apps"
    @Published var banner: BannerNote?
    @Published private(set) var apps: [AppEntry] = []
    /// The phone's status as last read while it is connected; nil hides the pills and the now-playing card.
    @Published private(set) var status: PhoneStatus?
    @Published private(set) var reconnecting = false
    /// Restart the phone link is busy (the front page's button, KiteOS on_restart_link).
    @Published private(set) var restarting = false
    @Published private(set) var stateLine = ""
    @Published private(set) var linkWords = ""
    /// The ringer as shown (follows the phone; a click shows the new one at once).
    @Published private(set) var ringer = ""
    /// The media volume slider (KiteOS volume_scale), 0...volumeMax.
    @Published private(set) var volume: Double = 0
    @Published private(set) var volumeMax: Double = 15
    @Published private(set) var showVolume = false
    /// The Apps tab's search.
    @Published var appSearch = ""
    /// The phone's notifications shown on this Mac now, per app (package -> count): the Apps tab's badges (KiteOS
    /// note_counts; owner, 2026-12-15). Read when the agent says they changed, never on a timer.
    @Published private(set) var noteCounts: [String: Int] = [:]

    let photos: PhotosModel
    let files: FilesModel
    let manage: ManageModel

    private var wantSettings = false        // the settings page was opened
    private var adding = false              // pairing another phone (Add a phone)
    private var visible = false             // the window is shown and not minimised
    private var stale = true                // a Changed came while the window was not shown
    private let pingTimer = Repeater()
    private let statusTimer = Repeater()
    private var volumeSend: Task<Void, Never>?
    private var volumeHeld = false

    init(agent: PhoneAgent) {
        self.agent = agent
        photos = PhotosModel()
        files = FilesModel()
        manage = ManageModel()
        for p in [photos, files, manage] as [LibraryModel] { p.host = self }
        agent.addChangedHandler { [weak self] in self?.changed() }
        agent.addMessageHandler { [weak self] kind, text in self?.onMessage(kind, text) }
        agent.addNoteCountsHandler { [weak self] in self?.noteCountsChanged() }
    }

    // ------------------------------------------------------------------------------------ the window

    /// The window was shown, hidden, minimised or brought back.
    func setVisible(_ on: Bool) {
        guard on != visible else { return }
        visible = on
        if on && stale { refresh() } else { watch() }
        showLibraryPages()
    }

    private func changed() {
        if visible { refresh() } else { stale = true }
    }

    /// The badges: read now while the window shows, else when it shows again (refresh, showPhone).
    private func noteCountsChanged() {
        if visible { readNoteCounts() } else { stale = true }
    }

    private func readNoteCounts() {
        let counts = phone.map { agent.noteCounts(phoneId: $0.id) } ?? [:]
        if counts != noteCounts { noteCounts = counts }
    }

    /// Keep-alive and status polling only while they are needed (KiteOS ping, on_status_timer).
    private func watch() {
        if visible {
            if !pingTimer.isRunning {
                pingTimer.start(every: Self.pingEvery) { [weak self] in self?.agent.ping() }
                agent.ping()
            }
        } else {
            pingTimer.stop()
        }
        let wantStatus = visible && page == "main" && phone != nil
        if wantStatus && !statusTimer.isRunning {
            statusTimer.start(every: Self.statusEvery) { [weak self] in self?.onStatusTimer() }
            askStatus()
        } else if !wantStatus {
            statusTimer.stop()
        }
    }

    private func onStatusTimer() {
        if visible && phone != nil && page == "main" { askStatus() } else { statusTimer.stop() }
    }

    // ------------------------------------------------------------------------------------ agent

    /// Runs an agent call; its error shows as the banner (never ends the window).
    func call(_ act: () throws -> Void) {
        do { try act() } catch { note(Words.message(error), "error") }
    }

    func callAsync(_ act: @escaping @MainActor () async throws -> Void, done: (@MainActor () -> Void)? = nil) {
        Task { @MainActor in
            do {
                try await act()
                done?()
            } catch is CancellationError {
            } catch {
                self.note(Words.message(error), "error")
            }
        }
    }

    func note(_ text: String, _ kind: String? = nil) {
        banner = BannerNote(text: text, kind: kind)
    }

    private func onMessage(_ kind: String, _ text: String) {
        if kind == "paired" {
            adding = false
            note("\(text) is paired.")
            refresh()
        } else {
            note(text, kind == "error" ? "error" : nil)
        }
    }

    func refresh() {
        stale = false
        state = agent.state
        onState()
    }

    private func onState() {
        let active = state.activePhone
        if let active {
            phones = [active] + state.phones.filter { $0.id != active.id }
        } else {
            phones = state.phones
        }
        phone = active
        if !state.installed {
            setPage("tools")
        } else if phone == nil || adding {
            setPage("pair")
        } else {
            setPage(wantSettings ? "settings" : "main")
            showPhone()
        }
        watch()
    }

    private func setPage(_ name: String) {
        guard name != page else { return }
        page = name
        showLibraryPages()
    }

    func selectTab(_ name: String) {
        guard ["apps", "photos", "files", "manage"].contains(name), name != tab else { return }
        tab = name
        showLibraryPages()
    }

    /// The library pages read only while they are shown.
    private func showLibraryPages() {
        let main = visible && page == "main"
        photos.showNow(main && tab == "photos")
        files.showNow(main && tab == "files")
        manage.showNow(main && tab == "manage")
    }

    var linkOn: Bool { state.settings.link }

    /// KiteOS show_phone.
    private func showPhone() {
        guard let ph = phone else { return }
        if ph.connected, banner?.away == true { banner = nil }
        reconnecting = false
        var words = linkOn ? Words.state(ph.state) : "Phone link is off"
        photos.setPhone(ph)
        files.setPhone(ph)
        manage.setPhone(ph)
        if ph.connected { words += ph.wifi ? " by Wi-Fi" : " by cable" }
        if ph.refreshing { words += ". Reading its apps..." }
        stateLine = words
        if !ph.connected {
            linkWords = ""
            status = nil
            showVolume = false
        }
        let list = agent.listApps(phoneId: ph.id)
        if list != apps { apps = list }
        readNoteCounts()
        if visible && page == "main" { askStatus() }
    }

    /// The icon of a package of the phone in use, for What is playing.
    func iconOf(_ package: String) -> String { apps.first { $0.package == package }?.icon ?? "" }

    // ------------------------------------------------------------------------------------ the phone's status

    /// KiteOS ask_status: battery, Wi-Fi, mobile and the link (the agent reads the phone only when asked; a read
    /// it starts says Changed when done).
    func askStatus() {
        guard let ph = phone else { return }
        onStatus(agent.phoneStatus(phoneId: ph.id))
    }

    /// KiteOS on_status.
    private func onStatus(_ st: PhoneStatus?) {
        guard let st, st.link.connected, st.battery != nil, phone?.connected == true else {
            if status != nil { status = nil }
            showVolume = false
            return
        }
        if st != status { status = st }
        if !st.ringer.isEmpty && st.ringer != ringer { ringer = st.ringer }
        showVolumeLevel(st.volume, st.volumeMax)
        // the link's answer time joins the line under the status
        if let ms = st.link.ms {
            let words = " · \(ms) ms" + (st.link.fps.map { " · \($0) fps" } ?? "")
            if words != linkWords { linkWords = words }
        }
    }

    /// The phone's media volume as it said it; not while the slider is held or about to send.
    private func showVolumeLevel(_ level: Int?, _ top: Int?) {
        guard let level, let top, top > 0 else {
            showVolume = false
            return
        }
        if volumeHeld || volumeSend != nil { return }
        volumeMax = Double(top)
        volume = Double(min(max(level, 0), top))
        showVolume = true
    }

    /// The slider moved by hand: sent to the phone once it rests for 150 ms (a drag sends one level, not
    /// each). Only a move by hand reaches here (Windows: the slider once sent 0 by itself, 2026-12-10).
    func moveVolume(_ value: Double) {
        volume = value.rounded()
        volumeSend?.cancel()
        volumeSend = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.volumeRest * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            self.volumeSend = nil
            if let ph = self.phone { self.agent.setVolume(phoneId: ph.id, level: Int(self.volume)) }
        }
    }

    func holdVolume(_ on: Bool) { volumeHeld = on }

    func mediaKey(_ key: String) {
        guard let ph = phone else { return }
        agent.mediaKey(phoneId: ph.id, key: key)
        // the agent reads the phone again a moment after the key
        after(Self.mediaStatusAfter) { [weak self] in self?.askStatus() }
    }

    /// KiteOS on_ring: a click on the chosen one keeps it.
    func setRinger(_ mode: String) {
        guard mode != ringer else { return }
        ringer = mode
        if let ph = phone { agent.setRinger(phoneId: ph.id, mode: mode) }
    }

    /// KiteOS on_art_click: the phone's own screen in a window.
    func mirror() {
        guard let ph = phone, ph.connected else { return }
        let agent = agent
        callAsync { try await agent.mirrorScreen(phoneId: ph.id) }
    }

    /// KiteOS on_reconnect.
    func reconnect() {
        guard let ph = phone else { return }
        if !linkOn {
            // Phone link is switched off (the menu bar): on again
            call { try agent.setSetting("link", true) }
            return
        }
        reconnecting = true
        agent.reconnect(phoneId: ph.id)
        // the agent says Changed when it connects, or a Message when it cannot
        after(Self.reconnectRefresh) { [weak self] in self?.refresh() }
    }

    /// KiteOS on_restart_link (owner, 2026-12-15, as KiteOS 2.3.6): adb's server stops and starts, and the
    /// phone is looked for again; the agent says Changed when it is back.
    func restartLink() {
        restarting = true
        agent.restartConnection()
        after(Self.restartBack) { [weak self] in
            self?.restarting = false
            self?.refresh()
        }
    }

    var restartLabel: String { restarting ? "Restarting the phone link..." : "Restart the phone link" }

    var reconnectLabel: String { reconnecting ? "Reconnecting..." : (linkOn ? "Reconnect" : "Turn on") }

    func launch(_ package: String) {
        guard let ph = phone else { return }
        let agent = agent
        callAsync { try await agent.launchApp(phoneId: ph.id, package: package) }
    }

    func closeApp(_ s: SessionInfo) { agent.closeApp(phoneId: s.phone, package: s.package) }

    func refreshApps() {
        guard let ph = phone else { return }
        agent.refreshApps(phoneId: ph.id)
    }

    func useActive(_ id: String) { agent.setActivePhone(id) }

    // ------------------------------------------------------------------------------------ pages

    /// KiteOS start_pairing.
    func startPairing() {
        let agent = agent
        callAsync({ _ = try await agent.startPairing() }, done: { [weak self] in self?.refresh() })
    }

    func cancelPairing() { agent.cancelPairing() }

    /// KiteOS add_phone: pair another phone: the pairing page, with Back.
    func addPhone() {
        adding = true
        wantSettings = false
        setPage("pair")
        watch()
    }

    /// The Back button (settings, Add a phone).
    func goBack() {
        if adding {
            adding = false
            if state.pairing != nil { agent.cancelPairing() }
            refresh()
        } else {
            openSettings(false)
        }
    }

    var showsBack: Bool { page == "settings" || (page == "pair" && phone != nil) }

    func openSettings(_ on: Bool) {
        wantSettings = on
        if phone != nil && state.installed {
            setPage(on ? "settings" : "main")
            watch()
        }
    }

    /// KiteOS forget: confirm, then forget it.
    func forget(_ which: PhoneInfo?) {
        guard let p = which ?? phone else { return }
        Task { @MainActor in
            let yes = await Dialogs.confirm(window, title: "Forget \(p.name)?",
                text: "Its windows close and its app list, icons and launchers are removed from this computer. "
                    + "To pair it again you scan a new code.", ok: "Forget", destructive: true)
            if yes { agent.forget(phoneId: p.id) }
        }
    }

    func setSetting(_ name: String, _ on: Bool) {
        call { try agent.setSetting(name, on) }
    }

    /// Settings' "Picture quality" (0: Automatic).
    func setQuality(_ percent: Int) {
        call { try agent.setQuality(percent) }
    }

    func pairWithCode(address: String, code: String) {
        let a = address.trimmingCharacters(in: .whitespaces), c = code.trimmingCharacters(in: .whitespaces)
        // KiteOS agent.m_PairWithCode's checks, before the call (the agent checks again)
        guard Words.validAddress(a) else { return note(Words.badAddress, "error") }
        guard Words.validCode(c) else { return note(Words.badCode, "error") }
        let agent = agent
        callAsync({ try await agent.pairWithCode(address: a, code: c) }, done: { [weak self] in self?.refresh() })
    }

    func connectAddress(_ address: String) {
        let a = address.trimmingCharacters(in: .whitespaces)
        guard Words.validAddress(a) else { return note(Words.badAddress, "error") }
        let agent = agent
        callAsync { try await agent.connectAddress(a) }
    }

    func switchToWifi() {
        guard let ph = phone else { return }
        let agent = agent
        callAsync { try await agent.switchToWifi(phoneId: ph.id) }
    }
}
