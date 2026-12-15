// The agent: the one part of KiteOS Phone that talks to phones (KiteOS kitephone/agent.py, kite-phoned on
// org.kiteos.Phone1; Windows Agent/PhoneAgent.cs). The Phone window, the menu-bar flyout and the CLI are its clients.
// It waits on events: `adb track-devices` prints a new list only when a phone comes, goes or changes state. The only
// timed loops are KiteOS's: the pairing window (an mDNS look a second for two minutes), the away look (15 s, 60 s in
// Low Power Mode), the companion's link word (30 s), the keep-awake renewal (120 s), the protected-video check (2 s)
// and the idle check (30 s).
//
// Split by subject: Agent.swift (state, calls), AgentConnections.swift (adb's device list, phones, pairing, idle),
// AgentSessions.swift (windows, sound, protected videos), AgentExtras.swift (notifications, clipboard, managed
// sleep, ringer, volume), AgentStatus.swift.
// Threading: everything here runs on the main actor; adb work runs on rt.background in nonisolated workers that read
// only what is shared (the registry, the boxes below) and come back with rt.post, as KiteOS's threads and idle_add.
import Foundation
import KitePhoneCore

@MainActor
public final class Agent: PhoneAgent {
    // ---- KiteOS agent.py's constants ----
    nonisolated static let idleSeconds: Double = {
        Double(ProcessInfo.processInfo.environment["KITE_PHONE_IDLE"] ?? "") ?? 300
    }()
    nonisolated static let idleSaving = 60.0
    nonisolated static let idleCheck = 30.0
    /// A launch for a phone not connected yet waits this long for it.
    nonisolated static let launchWait = 15.0
    nonisolated static let awakeFor = 300
    nonisolated static let awakeRenew = 120.0
    nonisolated static let measureAfter = 0.5
    nonisolated static let onPhoneCheck = 2.0
    nonisolated static let onPhoneMax = 15.0 * 60
    nonisolated static let fpsFresh = 5.0
    nonisolated static let soundRetry = 30.0
    nonisolated static let qualityFresh = 60.0
    nonisolated static let statusFresh = 10.0
    nonisolated static let linkFor = 75
    nonisolated static let linkRenew = 30.0
    nonisolated static let wifiPort = 5555
    nonisolated static let awayFirst = 3.0
    nonisolated static let awayCheck = 15.0
    nonisolated static let awayCheckSaving = 60.0
    nonisolated static let trackRestart = 5.0
    nonisolated static let streamRestart = 30.0
    nonisolated static let notesKept = 200
    nonisolated static let clipSettle = 0.15
    /// Managed sleep: after END the bridge has this long to put a dark phone to sleep before it is stopped.
    nonisolated static let screenEndGrace = 1.5

    // ---- the world ----
    let frames: AppFrames
    let notifier: Notifier
    let clipboard: ClipboardHost
    let power: PowerInfo
    let loginItem: LoginItem
    let adb: any AdbRunner
    let rt: AgentRuntime
    let places: Places
    let reg: Registry
    let tools: AgentTools
    let log: AgentLog
    let remoteServer: Bool
    /// KITE_PHONE_KEEP_ADB=1: never `adb kill-server` (a shared adb server, the demo and tests).
    let keepAdb: Bool
    /// KITE_PHONE_NO_COMPANION_INSTALL=1: an older companion on the phone is left as it is (a shared test phone).
    let noCompanionInstall: Bool
    let hostName: String

    // ---- shared with the workers ----
    let liveBox = Locked<[String: Live]>([:])
    let devicesBox = Locked<[Device]>([])
    let settingsBox: Locked<PhoneSettings>
    let justPaired = Locked(Set<String>())
    /// adb's server may be running because of us (killed when idle or at exit).
    let serverUsed = Locked(false)

    var live: [String: Live] {
        get { liveBox.value }
        set { liveBox.value = newValue }
    }
    var devices: [Device] {
        get { devicesBox.value }
        set { devicesBox.value = newValue }
    }
    var settings: PhoneSettings { settingsBox.value }

    // ---- KiteOS Agent.__init__ ----
    var identifying = Set<String>()
    var unknown: [String: String] = [:]
    var sessions: [SessionKey: Session] = [:]
    var sessionOrder: [SessionKey] = []
    var sound: [String: Kept] = [:]
    var soundRetryTimers: [String: Int] = [:]
    var dropWatch: [String: Kept] = [:]
    var pairing: PairingRun?
    var refreshing = Set<String>()
    var tracker: ChildProcess?
    var trackParser = TrackParser()
    var lastCall: Double
    var waiting: [SessionKey: Double] = [:]
    var keepers: [String: Int] = [:]
    var awakeConnected = Set<String>()
    var awayId = 0
    var awayLooked = false
    var linked: [String: Int] = [:]
    var rechecks = Set<String>()
    var status: [String: StatusEntry] = [:]
    var quality: [String: LinkQuality] = [:]
    var reading = Set<String>()
    var autoChecked: [String: String] = [:]
    var idleTimer = 0
    var started = false
    var stopped = false
    var dormant = false

    // ---- extras (AgentExtras.swift) ----
    var companionOk = Set<String>()
    var events: [String: Kept] = [:]
    /// (phone, phone's key) -> the notification's key here.
    var notes: [SessionKey: String] = [:]
    var noteOrder: [String] = []
    var noteInfo: [String: NoteInfo] = [:]
    /// The Apps tab's badges (noteCounts) are told when the notes shown change.
    var noteCountsHandlers: [@MainActor () -> Void] = []
    var noteCountsPosted = false
    var clips: [String: Kept] = [:]
    var clipWatching = false
    var clipLast: String?
    var clipPendingText: String?
    var clipPending = 0
    /// Managed sleep: the ScreenBridge per linked phone, and the phones it has dark now.
    var screenBridges: [String: Kept] = [:]
    var darkPhones = Set<String>()
    var ringerKnown: [String: String] = [:]
    var volumeKnown: [String: (level: Int, max: Int)] = [:]

    // ---- clients ----
    var changedHandlers: [@MainActor () -> Void] = []
    var messageHandlers: [@MainActor (String, String) -> Void] = []
    var stateCache = AgentState()
    var dirty = true
    var changedPosted = false

    private var libraryImpl: Library?

    public convenience init(frames: AppFrames, notifier: Notifier, clipboard: ClipboardHost, power: PowerInfo,
                            loginItem: LoginItem) {
        self.init(frames: frames, notifier: notifier, clipboard: clipboard, power: power, loginItem: loginItem,
                  adb: Adb(), runtime: AgentRuntime(), places: .standard, tools: .fromPaths())
    }

    init(frames: AppFrames, notifier: Notifier, clipboard: ClipboardHost, power: PowerInfo, loginItem: LoginItem,
         adb: any AdbRunner, runtime: AgentRuntime, places: Places, tools: AgentTools) {
        self.frames = frames
        self.notifier = notifier
        self.clipboard = clipboard
        self.power = power
        self.loginItem = loginItem
        self.adb = adb
        rt = runtime
        self.places = places
        self.tools = tools
        log = AgentLog(places)
        reg = Registry(places)
        settingsBox = Locked(SettingsStore.load(places.settingsFile))
        let env = ProcessInfo.processInfo.environment
        remoteServer = Adb.remoteServer
        keepAdb = env["KITE_PHONE_KEEP_ADB"] == "1"
        noCompanionInstall = env["KITE_PHONE_NO_COMPANION_INSTALL"] == "1"
        hostName = Agent.machineName()
        lastCall = runtime.now
        (frames as? RemoteFrames)?.agent = self
    }

    // ------------------------------------------------------------------ the phone's apps on the Mac
    /// The window apps in Apps on <phone> (Launchers): they follow the paired phones, their connections and their
    /// app lists from now on. Set once by the composition root; nil (tests, no helper program) = none.
    public var launchers: Launchers? {
        didSet {
            guard launchers != nil, oldValue == nil else { return }
            addChangedHandler { [weak self] in self?.syncLaunchers() }
            syncLaunchers()
        }
    }

    func syncLaunchers() {
        guard let launchers, !stopped else { return }
        launchers.sync(launcherSnapshot())
    }

    /// Reads the paired phones and their app lists (off the main thread: the registry is shared).
    nonisolated func launcherSnapshot() -> @Sendable () -> [LauncherPhone] {
        let reg = self.reg, places = self.places, live = self.liveBox
        return { Agent.launcherPhones(reg, places, live.value) }
    }

    /// KiteOS: a phone's launchers exist only while it is connected (state "device").
    nonisolated static func launcherPhones(_ reg: Registry, _ places: Places, _ live: [String: Live]) -> [LauncherPhone] {
        reg.all.map { phone in
            let apps = reg.apps(phone.id).map { a -> LauncherApp in
                let icon = places.iconFile(phone.id, a.package)
                var stamp = ""
                var st = stat()
                let has = stat(icon, &st) == 0
                if has { stamp = a.iconHash.isEmpty ? "\(st.st_size)-\(st.st_mtimespec.tv_sec)" : a.iconHash }
                return LauncherApp(package: a.package, label: a.label, iconPng: has ? icon : "", iconStamp: stamp)
            }
            return LauncherPhone(id: phone.id, name: phone.rec.name, connected: live[phone.id]?.state == "device", apps: apps)
        }
    }

    public var library: PhoneLibrary {
        if let libraryImpl { return libraryImpl }
        let made = Library(self)
        libraryImpl = made
        return made
    }

    var powerMode: String { Streaming.powerMode(power.mode) }
    nonisolated var installed: Bool { tools.installed() }

    /// KiteOS main(): watch for the paired phone, and the idle check. Call once, on the main thread.
    public func start() {
        if started { return }
        started = true
        stopped = false
        notifier.onActivated = { [weak self] key in self?.onNoteActivated(key) }
        notifier.onButton = { [weak self] key, index in self?.onNoteButton(key, index) }
        notifier.onDismissed = { [weak self] key in self?.onNoteDismissed(key) }
        clipboard.onCopied = { [weak self] text in self?.onLocalClip(text) }
        power.onChanged = { [weak self] in self?.changed() }
        // a phone paired, and opening at login wanted: the login item follows the setting
        if reg.count > 0 && settings.startAtLogin { setLoginItem(true) }
        if reg.count > 0 && installed { ensureTracking() }
        armIdle()
        changed()
    }

    /// KiteOS agent.stop (the agent's exit): windows close, DISCONNECTED, the extras stop, adb's server is killed
    /// (not with KITE_PHONE_KEEP_ADB=1 or a remote server).
    public func shutdown() {
        shutDown(exit: true)
        if started {
            notifier.onActivated = nil
            notifier.onButton = nil
            notifier.onDismissed = nil
            clipboard.onCopied = nil
            power.onChanged = nil
            started = false
        }
    }

    // ------------------------------------------------------------------ helpers
    func touch() { lastCall = rt.now }

    /// KiteOS changed(): clients re-read state (coalesced into one Changed per turn of the main thread).
    func changed() {
        dirty = true
        if changedPosted { return }
        changedPosted = true
        rt.post { [weak self] in
            guard let self else { return }
            self.changedPosted = false
            for h in self.changedHandlers { h() }
        }
    }

    /// KiteOS message(): to the Phone window; with NOTIFY also a notification (an app opened from the menu bar or
    /// a phone notification has nobody else to tell).
    func say(_ kind: String, _ text: String, notify: Bool = false) {
        for h in messageHandlers { h(kind, text) }
        if notify { notifier.notify(text) }
    }

    /// A call whose failure the caller cannot be told of (the seam's non-throwing methods): it becomes a message.
    func reporting(_ body: () throws -> Void) {
        do {
            try body()
        } catch let e as PhoneError {
            say("error", e.message)
        } catch {
            say("error", error.localizedDescription)
        }
    }

    func needTools() throws {
        if !installed { throw PhoneError("NotInstalled", "The phone tools are not installed yet.") }
    }

    func needPhone(_ phoneId: String) throws {
        if !Names.validId(phoneId) || !reg.contains(phoneId) {
            throw PhoneError("NoPhone", "No paired phone with that name.")
        }
    }

    /// For the Library: the phone's serial, or NotConnected.
    func librarySerial(_ phoneId: String) throws -> String {
        touch()
        try needPhone(phoneId)
        guard let serial = serialOf(phoneId) else { throw PhoneError("NotConnected", "The phone is not connected.") }
        return serial
    }

    func serialOf(_ phoneId: String) -> String? {
        guard let l = live[phoneId], l.state == "device" else { return nil }
        return l.serial
    }

    func nameOf(_ phoneId: String, _ fallback: String = "Phone") -> String { reg.nameOf(phoneId, fallback) }

    func saveSettings(_ s: PhoneSettings) {
        settingsBox.value = s
        do {
            try SettingsStore.save(places.settingsFile, s)
        } catch {
            log.write("settings: \(error.localizedDescription)")
        }
    }

    func updateSettings(_ change: (inout PhoneSettings) -> Void) {
        var s = settings
        change(&s)
        saveSettings(s)
    }

    /// Work off the main thread whose end the caller awaits.
    func work(_ body: @escaping @Sendable () -> Void) async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            rt.background {
                body()
                c.resume()
            }
        }
    }

    /// Work off the main thread with a result.
    func offMain<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<T, Error>) in
            rt.background {
                do {
                    c.resume(returning: try body())
                } catch {
                    c.resume(throwing: error)
                }
            }
        }
    }

    /// A timer that does nothing once the agent has stopped.
    func later(_ seconds: Double, _ tick: @escaping @MainActor () -> Bool) -> Int {
        rt.after(seconds) { [weak self] in
            guard let self, !self.stopped else { return false }
            return tick()
        }
    }

    func once(_ seconds: Double, _ action: @escaping @MainActor () -> Void) {
        _ = later(seconds) {
            action()
            return false
        }
    }

    func cancelTimer(_ id: inout Int) {
        if id != 0 { rt.cancel(id) }
        id = 0
    }

    func cancelTimer(in timers: inout [String: Int], _ key: String) {
        if let id = timers.removeValue(forKey: key) { rt.cancel(id) }
    }

    /// KiteOS socket.gethostname() (Windows: Environment.MachineName): the name the phone's lock screen shows,
    /// without the ".local" Bonjour adds.
    nonisolated static func machineName() -> String {
        var buf = [CChar](repeating: 0, count: 256)
        guard gethostname(&buf, buf.count) == 0 else { return "Mac" }
        var name = String(cString: buf)
        if name.hasSuffix(".local") { name.removeLast(6) }
        return name.isEmpty ? "Mac" : name
    }

    nonisolated static func host(_ address: String) -> String {
        guard let i = address.lastIndex(of: ":") else { return address }
        return String(address[..<i])
    }

    func setLoginItem(_ on: Bool) {
        if loginItem.isOn != on { loginItem.set(on) }
    }

    // ------------------------------------------------------------------ state
    public func addChangedHandler(_ handler: @escaping @MainActor () -> Void) { changedHandlers.append(handler) }

    public func addMessageHandler(_ handler: @escaping @MainActor (String, String) -> Void) {
        messageHandlers.append(handler)
    }

    public var state: AgentState {
        if dirty {
            stateCache = buildState()
            dirty = false
        }
        return stateCache
    }

    func buildState() -> AgentState {
        let active = activePhone()
        var phones: [PhoneInfo] = []
        // the phone in use first: everything that shows one phone shows that one
        let all = reg.all
        for (pid, rec) in all.filter({ $0.id == active }) + all.filter({ $0.id != active }) {
            let l = live[pid]
            let wallpaper = places.wallpaperFile(pid)
            var p = PhoneInfo()
            p.id = pid
            p.name = rec.name
            p.android = rec.android
            p.state = l?.state ?? "away"
            p.wifi = l?.wifi ?? false
            p.address = l?.wifi == true ? l!.serial : ""
            p.serial = l?.state == "device" ? l!.serial : ""
            p.refreshing = refreshing.contains(pid)
            p.active = pid == active
            p.wallpaper = Files.exists(wallpaper) ? wallpaper : ""
            phones.append(p)
        }
        var s = AgentState()
        s.installed = installed
        s.phones = phones
        s.sessions = sessionOrder.compactMap { sessions[$0] }.map { SessionInfo(phone: $0.phoneId, package: $0.package, label: $0.label) }
        if let pairing {
            var p = PairingInfo()
            p.payload = pairing.payload
            p.status = pairing.status
            p.error = pairing.error
            s.pairing = p
        }
        s.other = unknown.keys.sorted().map { OtherDevice(serial: $0, why: unknown[$0] ?? "") }
        s.power = powerMode
        s.settings = settings
        return s
    }

    // ------------------------------------------------------------------ calls
    public func ping() { touch() }

    public func listApps(phoneId: String) -> [AppEntry] {
        touch()
        guard (try? needPhone(phoneId)) != nil else { return [] }
        return appEntries(phoneId)
    }

    func appEntries(_ phoneId: String) -> [AppEntry] {
        reg.apps(phoneId).map { a in
            let icon = places.iconFile(phoneId, a.package)
            return AppEntry(package: a.package, label: a.label, system: a.system, iconHash: a.iconHash,
                            icon: Files.exists(icon) ? icon : "")
        }
    }

    public func refreshApps(phoneId: String) { reporting { try refreshAppsChecked(phoneId) } }

    func refreshAppsChecked(_ phoneId: String) throws {
        touch()
        try needPhone(phoneId)
        try needTools()
        guard let serial = serialOf(phoneId) else {
            throw PhoneError("Away", "\(nameOf(phoneId, "The phone")) is not connected.")
        }
        if !refreshing.insert(phoneId).inserted { return }
        changed()
        rt.background { [self] in appsWorker(phoneId, serial) }
    }

    /// KiteOS m_SetSetting("quality"): Settings' "Picture quality", for the windows opened from now on (open ones keep
    /// theirs).
    public func setQuality(_ percent: Int) throws {
        touch()
        guard PhoneResolution.isChoice(percent) else {
            throw PhoneError("BadSetting", "Picture quality is 0 (automatic) or one of "
                             + PhoneResolution.qualitySteps.map(String.init).joined(separator: ", ") + ".")
        }
        guard percent != settings.quality else { return }
        var next = settings
        next.quality = percent
        saveSettings(next)
        changed()
    }

    public func setSetting(_ name: String, _ value: Bool) throws {
        touch()
        guard let next = SettingsStore.with(settings, name, value) else {
            throw PhoneError("BadSetting", "No setting called \(name).")
        }
        saveSettings(next)
        switch name {
        case "sound":
            // at once, for the phones connected now
            for pid in Array(live.keys) {
                if value, let serial = serialOf(pid) { soundOn(pid, serial) } else { soundOff(pid) }
            }
        case "prefer_cable":
            onDevices(devices)    // the other connection may carry it now
        case "notifications", "clipboard", "vibrate":
            extrasSetting(name, value)
        case "link":
            linkSwitched(value)
        case "start_at_login":
            setLoginItem(value && reg.count > 0)
        default:
            break
        }
        changed()
    }

    @discardableResult
    public func toggleFit(phoneId: String, package: String) -> String {
        do {
            return try toggleFitChecked(phoneId, package)
        } catch {
            say("error", (error as? PhoneError)?.message ?? error.localizedDescription)
            return "window"
        }
    }

    func toggleFitChecked(_ phoneId: String, _ package: String) throws -> String {
        touch()
        try needPhone(phoneId)
        if !Names.validPackage(package) { throw PhoneError("BadPackage", "That is not an app name.") }
        let keep = !SettingsStore.keptPhoneSize(places.fitFile).contains(package)
        do {
            try SettingsStore.keepPhoneSize(places.fitFile, package, keep)
        } catch {
            throw PhoneError("Failed", "The app's size could not be kept: \(error.localizedDescription)")
        }
        if let s = sessions[SessionKey(phoneId, package)] {
            s.frame?.setFit(keep)
            s.reopen = true
            endSession(s)
        }
        return keep ? "phone" : "window"
    }

    /// KiteOS QualityMenu: the window's picture quality menu (the title bar's quality button); a step chosen there
    /// reopens the window at it.
    func qualityMenuChecked(_ phoneId: String, _ package: String) throws {
        touch()
        try needPhone(phoneId)
        guard let s = sessions[SessionKey(phoneId, package)], let frame = s.frame else {
            throw PhoneError("NotOpen", "That app is not open.")
        }
        frame.showQualityMenu()
    }

    public func mediaKey(phoneId: String, key: String) { reporting { try mediaKeyChecked(phoneId, key) } }

    func mediaKeyChecked(_ phoneId: String, _ key: String) throws {
        touch()
        try needPhone(phoneId)
        guard let argv = StatusText.mediaKeyArgs(key) else { throw PhoneError("BadKey", "No media key called \(key).") }
        guard let serial = serialOf(phoneId) else { throw PhoneError("Away", awayText(phoneId)) }
        let wifi = live[phoneId]?.wifi ?? false
        reading.insert(phoneId)
        rt.background { [self] in
            adb.shell(serial, 10, argv)
            rt.sleep(0.6)              // the app takes a moment to change its state
            statusWorker(phoneId, serial, wifi)
        }
    }

    func awayText(_ phoneId: String) -> String {
        "\(nameOf(phoneId, "The phone")) is not connected. Unlock it and check that it is on the same Wi-Fi, or plug it in."
    }

    /// KiteOS active_phone: the one chosen, else the first; nil without a phone.
    func activePhone() -> String? {
        let want = settings.active
        if !want.isEmpty && reg.contains(want) { return want }
        return reg.allIds.first
    }

    public func setActivePhone(_ phoneId: String) { reporting { try setActivePhoneChecked(phoneId) } }

    func setActivePhoneChecked(_ phoneId: String) throws {
        touch()
        try needPhone(phoneId)
        if phoneId == activePhone() {
            if serialOf(phoneId) == nil { try reconnectChecked(phoneId) }
            return
        }
        usePhone(phoneId)
        wantLink()
        changed()
    }

    /// The menu's "Remove from this Mac": undo everything outside the app bundle (KiteOS: apt purge's postrm and
    /// prerm). Windows close, the login item goes, the phone notifications go, adb's server stops, the data folder
    /// (all but the pairings with KEEPPAIRINGS), the cache and the log are deleted.
    public func removeFromThisMac(keepPairings: Bool) async {
        touch()
        shutDown(exit: true)
        await launchers?.removeAll()
        notifier.removeAllPhoneNotifications()
        setLoginItem(false)
        log.stop()
        let places = self.places
        let killServer = installed && !remoteServer && !keepAdb
        let adb = self.adb
        let keep = keepPairings ? [places.stateDir, places.settingsFile] : []
        await work {
            if killServer { adb.killServer() }
            Agent.deleteHome(places.home, keep)
            Files.remove(places.cacheDir)
            if places.isStandard { Files.remove(places.logFile) }
        }
        changed()
    }

    nonisolated static func deleteHome(_ home: String, _ keep: [String]) {
        guard Files.isDir(home) else { return }
        let keepSet = Set(keep.map { URL(fileURLWithPath: $0).standardizedFileURL.path })
        for entry in (try? FileManager.default.contentsOfDirectory(atPath: home)) ?? [] {
            let path = Paths.join(home, entry)
            if keepSet.contains(URL(fileURLWithPath: path).standardizedFileURL.path) { continue }
            Files.remove(path)
        }
        if keep.isEmpty { Files.remove(home) }
    }
}
