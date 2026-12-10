// What the menu-bar flyout shows, read from the agent (KiteOS quick.py PhoneCard.on_state / on_status, the
// Phone tile, PhonesPage.refresh; Windows Win/TrayFlyout.cs Fill). The flyout asks for the phone's status
// every EVERY s only while it is open (StatusMenu runs that timer); the agent answers from what it last read
// and reads again at most every 10 s, then says Changed.
import AppKit
import KitePhoneCore

@MainActor
final class FlyoutModel: ObservableObject {
    static let every: TimeInterval = 15           // quick.PhoneCard.EVERY
    static let afterKey: TimeInterval = 1.2       // quick.PhoneCard.after_key
    static let volumeRest: TimeInterval = 0.150   // Windows PhoneWindow.Side OnVolume: sent once it rests

    let agent: PhoneAgent
    /// Closes the flyout (and the menu), then opens the Phone window.
    var openPhone: () -> Void = {}
    var close: () -> Void = {}
    var quit: () -> Void = {}
    var confirmRemove: () -> Void = {}
    var isShown: () -> Bool = { true }

    @Published private(set) var state = AgentState()
    @Published private(set) var status: PhoneStatus?
    @Published private(set) var apps: [AppEntry] = []
    @Published var search = ""
    /// The media volume slider (moved by hand or set from the status).
    @Published var volume: Double = 0
    @Published private(set) var volumeMax = 15
    @Published private(set) var volumeShown = false
    private var volumeEditing = false
    private var volumeSend: Timer?
    private var images: [String: NSImage] = [:]

    init(agent: PhoneAgent) { self.agent = agent }

    // ---- derived

    var phone: PhoneInfo? { state.activePhone }
    var link: Bool { state.settings.link }
    var connected: Bool { (phone?.connected ?? false) && link }
    var hasPhones: Bool { !state.phones.isEmpty }
    var phoneName: String {
        if let n = status?.name, !n.isEmpty { return n }
        if let n = phone?.name, !n.isEmpty { return n }
        return "Phone"
    }
    /// PhoneCard: only while the phone is connected and its battery is known.
    var cardShown: Bool {
        guard let st = status else { return false }
        return st.link.connected && st.battery != nil
    }
    var media: MediaInfo? {
        guard cardShown, let m = status?.media, !m.title.isEmpty else { return nil }
        return m
    }
    var filteredApps: [AppEntry] {
        let q = search.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return apps }
        return apps.filter { $0.label.localizedCaseInsensitiveContains(q) || $0.package.localizedCaseInsensitiveContains(q) }
    }
    var showScreenEntry: Bool {
        let q = search.trimmingCharacters(in: .whitespaces)
        return q.isEmpty || "Phone screen".localizedCaseInsensitiveContains(q)
    }

    // ---- reading

    func refresh() {
        state = agent.state
        guard let ph = phone, connected else {
            status = nil
            apps = []
            volumeShown = false
            return
        }
        status = agent.phoneStatus(phoneId: ph.id)
        apps = agent.listApps(phoneId: ph.id)
        showVolume(status?.volume, status?.volumeMax)
    }

    /// Windows ShowVolume: the phone's volume as it said it; not while the slider is moved or about to send.
    private func showVolume(_ level: Int?, _ max: Int?) {
        guard cardShown, let l = level, let m = max, m > 0 else {
            volumeShown = false
            return
        }
        volumeShown = true
        if volumeEditing || volumeSend != nil { return }
        volumeMax = m
        volume = Double(Swift.min(Swift.max(l, 0), m))
    }

    var volumeLevel: Int { Int(volume.rounded()) }

    /// The slider moved by hand: sent to the phone once it rests for 150 ms (a drag sends one level).
    func userVolume(_ value: Double) {
        volume = Swift.min(Swift.max(value, 0), Double(volumeMax))
        volumeSend?.invalidate()
        let t = Timer(timeInterval: Self.volumeRest, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.sendVolume() }
        }
        RunLoop.main.add(t, forMode: .common)
        volumeSend = t
    }

    func volumeEditing(_ on: Bool) { volumeEditing = on }

    private func sendVolume() {
        volumeSend = nil
        guard let id = phone?.id else { return }
        agent.setVolume(phoneId: id, level: volumeLevel)
    }

    // ---- images

    func image(_ path: String) -> NSImage? {
        guard !path.isEmpty else { return nil }
        if let i = images[path] { return i }
        guard let i = NSImage(contentsOfFile: path) else { return nil }
        if images.count > 300 { images.removeAll() }
        images[path] = i
        return i
    }

    /// The icon of the app that plays (validated package name: it goes into a path).
    func mediaIcon(_ m: MediaInfo) -> NSImage? {
        guard let id = phone?.id, PhoneWords.isPackage(m.package) else { return nil }
        return image(Paths.iconFile(id, m.package))
    }

    func sessionIcon(_ s: SessionInfo) -> NSImage? {
        guard PhoneWords.isPackage(s.package) else { return nil }
        if let e = agent.listApps(phoneId: s.phone).first(where: { $0.package == s.package }), !e.icon.isEmpty {
            return image(e.icon)
        }
        return image(Paths.iconFile(s.phone, s.package))
    }

    // ---- actions

    func setLink(_ on: Bool) { trySetting("link", on) }
    func setStartAtLogin(_ on: Bool) { trySetting("start_at_login", on) }

    private func trySetting(_ name: String, _ on: Bool) {
        do { try agent.setSetting(name, on) } catch { Log.write("mac", "\(name): \(error.localizedDescription)") }
        refresh()
    }

    func usePhone(_ ph: PhoneInfo) {
        guard ph.id != phone?.id else { return }
        agent.setActivePhone(ph.id)
        refresh()
    }

    func mediaKey(_ key: String) {
        guard let id = phone?.id else { return }
        agent.mediaKey(phoneId: id, key: key)
        // the agent reads the phone again a moment after the key
        let t = Timer(timeInterval: Self.afterKey, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isShown() else { return }
                self.refresh()
            }
        }
        RunLoop.main.add(t, forMode: .common)
    }

    func launch(_ app: AppEntry) {
        guard let id = phone?.id else { return }
        close()
        let agent = self.agent
        Task { @MainActor in
            do { try await agent.launchApp(phoneId: id, package: app.package) } catch {
                Log.write("mac", "launch \(app.package): \(error.localizedDescription)")
            }
        }
    }

    func mirror() {
        guard let id = phone?.id else { return }
        close()
        let agent = self.agent
        Task { @MainActor in
            do { try await agent.mirrorScreen(phoneId: id) } catch {
                Log.write("mac", "phone screen: \(error.localizedDescription)")
            }
        }
    }

    /// A click on an open window: to the front (a launch of an open app brings its window forward).
    func focus(_ s: SessionInfo) {
        close()
        let agent = self.agent
        Task { @MainActor in
            do {
                if s.package == "screen" { try await agent.mirrorScreen(phoneId: s.phone) }
                else { try await agent.launchApp(phoneId: s.phone, package: s.package) }
            } catch {
                Log.write("mac", "window \(s.package): \(error.localizedDescription)")
            }
        }
    }

    func closeWindow(_ s: SessionInfo) {
        agent.closeApp(phoneId: s.phone, package: s.package)
    }

    func restartConnection() {
        close()
        agent.restartConnection()
    }
}
