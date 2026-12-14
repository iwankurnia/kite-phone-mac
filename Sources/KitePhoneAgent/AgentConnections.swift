// Phones coming and going (KiteOS agent.py: ensure_tracking, on_devices, identified, check_auto_connect,
// auto_connect_worker, the away look, the companion's link word, keep-awake, pairing, app lists, several phones, the
// phone link switch and the idle rule; Windows Agent/Connections.cs).
import Foundation
import KitePhoneCore

extension Agent {
    // ------------------------------------------------------------------ pairing (KiteOS m_StartPairing ...)
    public func startPairing() async throws -> String {
        touch()
        try needTools()
        wantLink()        // pairing or connecting by hand: the link is wanted
        if let p = pairing, ["waiting", "pairing", "connecting"].contains(p.status) { return p.payload }
        let name = Pairing.makeName(), pw = Pairing.makePassword()
        let run = PairingRun(name, Pairing.qrPayload(name, pw), "waiting")
        pairing = run
        ensureTracking()
        rt.background { [self] in pairWorker(name, pw, run) }
        changed()
        return run.payload
    }

    public func cancelPairing() {
        touch()
        guard let p = pairing else { return }
        p.cancel.cancel()
        pairing = nil
        changed()
    }

    public func pairWithCode(address: String, code: String) async throws {
        touch()
        try needTools()
        wantLink()
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let code = code.trimmingCharacters(in: .whitespacesAndNewlines)
        if !AdbText.validAddress(address) {
            throw PhoneError("BadAddress", "Type the address as the phone shows it, like 192.168.1.20:37123.")
        }
        if !(Text.isDigits(code) && code.count == 6) {
            throw PhoneError("BadCode", "The pairing code is the six digits the phone shows.")
        }
        let run = PairingRun("", "", "pairing")
        pairing = run
        ensureTracking()
        rt.background { [self] in codeWorker(address, code, run) }
        changed()
    }

    public func connectAddress(_ address: String) async throws {
        touch()
        try needTools()
        wantLink()
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if !AdbText.validAddress(address) {
            throw PhoneError("BadAddress", "Type the address as the phone shows it, like 192.168.1.20:37123.")
        }
        ensureTracking()
        let adb = self.adb
        let ok = Locked(false)
        await work { ok.value = adb.connect(address) }
        say(ok.value ? "info" : "error", ok.value ? "Connected." : "Could not reach the phone at \(address). Is Wireless debugging on?")
    }

    func pairFail(_ run: PairingRun, _ text: String) {
        guard pairing === run else { return }
        run.status = "failed"
        run.error = text
        changed()
        once(30) { [weak self] in self?.clearPairing() }
    }

    func pairStatus(_ run: PairingRun, _ status: String, _ guid: String? = nil) {
        guard pairing === run else { return }
        run.status = status
        if let guid { run.guid = guid }
        changed()
    }

    func clearPairing() {
        if let p = pairing, p.status == "done" || p.status == "failed" {
            pairing = nil
            changed()
        }
    }

    // KiteOS pair_worker
    nonisolated func pairWorker(_ name: String, _ pw: String, _ run: PairingRun) {
        let cancel = run.cancel
        let deadline = rt.now + Pairing.timeout
        var addr: String?
        while !cancel.isCancelled && rt.now < deadline {
            addr = Pairing.findService(adb.mdns(), name)
            if addr != nil { break }
            rt.wait(cancel, 1)
        }
        if cancel.isCancelled { return }
        guard let addr else {
            rt.post { [self] in
                pairFail(run, "The phone was not found. Both need to be on the same Wi-Fi network, " +
                              "and the network must let devices see each other.")
            }
            return
        }
        rt.post { [self] in pairStatus(run, "pairing") }
        guard let guid = adb.pair(addr, pw) else {
            rt.post { [self] in pairFail(run, "The phone refused to pair. Try again with a new code.") }
            return
        }
        rt.post { [self] in pairStatus(run, "connecting", guid != "paired" ? guid : "") }
        connectAfterPair(guid, Agent.host(addr), run)
    }

    // KiteOS code_worker
    nonisolated func codeWorker(_ address: String, _ code: String, _ run: PairingRun) {
        let guid = adb.pair(address, code)
        if run.cancel.isCancelled { return }
        guard let guid else {
            rt.post { [self] in pairFail(run, "The phone refused the code. Codes change each time: use the one showing now.") }
            return
        }
        rt.post { [self] in pairStatus(run, "connecting", guid != "paired" ? guid : "") }
        connectAfterPair(guid, Agent.host(address), run)
    }

    /// KiteOS connect_after_pair: after pairing the phone offers a connection under the same name (adb usually
    /// connects by itself; this makes sure).
    nonisolated func connectAfterPair(_ guid: String, _ host: String, _ run: PairingRun) {
        let cancel = run.cancel
        let deadline = rt.now + 30
        while !cancel.isCancelled && rt.now < deadline {
            let devices = devicesBox.value
            for (inst, addr) in Pairing.connectServices(adb.mdns()).sorted(by: { $0.key < $1.key }) {
                guard (guid != "paired" && inst.hasPrefix(guid)) || Agent.host(addr) == host else { continue }
                if devices.contains(where: { $0.state == "device" && ($0.serial == addr || $0.serial == inst || $0.serial.hasPrefix(inst)) }) {
                    return
                }
                if adb.connect(addr) { return }
            }
            rt.wait(cancel, 1)
        }
        if !cancel.isCancelled {
            rt.post { [self] in
                pairFail(run, "Paired, but the phone did not connect. On the phone: Wireless debugging " +
                              "> IP address & Port, then Connect by address here.")
            }
        }
    }

    // ------------------------------------------------------------------ Forget, Disconnect, Wi-Fi
    public func forget(phoneId: String) { reporting { try forgetChecked(phoneId) } }

    func forgetChecked(_ phoneId: String) throws {
        touch()
        try needPhone(phoneId)
        for s in sessions.values where s.phoneId == phoneId { endSession(s) }
        let serial = serialOf(phoneId)
        unlink(phoneId, serial)
        if let serial, AdbText.isWifi(serial) {
            rt.background { [self] in adb.disconnect(serial) }
        }
        let wasActive = phoneId == activePhone()
        var gone = Set(reg.get(phoneId)?.serials ?? [])
        if let serial { gone.insert(serial) }
        letGoQuietly(phoneId)
        reg.forget(phoneId)
        live[phoneId] = nil
        unknown = [:]
        if wasActive {
            updateSettings { $0.active = "" }    // the next one, if any
            // (not the forgotten phone again, still in adb's list a moment)
            onDevices(devices.filter { !gone.contains($0.serial) })
            awayLooked = false
            watchAway()
        }
        if reg.count == 0 { setLoginItem(false) }
        changed()
        say("info", "Forgotten. To take this Mac's access away on the phone too: Developer " +
                    "options > Wireless debugging > Paired devices, and Revoke USB debugging authorisations.")
    }

    /// Close the phone's windows and drop a Wi-Fi connection (a cable stays connected while it is plugged in).
    public func disconnect(phoneId: String) { reporting { try disconnectChecked(phoneId) } }

    func disconnectChecked(_ phoneId: String) throws {
        touch()
        try needPhone(phoneId)
        for s in sessions.values where s.phoneId == phoneId { endSession(s) }
        unlink(phoneId, serialOf(phoneId))
        if let l = live[phoneId], l.wifi {
            rt.background { [self] in adb.disconnect(l.serial) }
        }
    }

    /// KiteOS m_SwitchToWifi: connected by cable, carry on over Wi-Fi without pairing again.
    public func switchToWifi(phoneId: String) async throws {
        touch()
        try needPhone(phoneId)
        guard let l = live[phoneId], !l.wifi, l.state == "device" else {
            throw PhoneError("NotCable", "Switching to Wi-Fi works while the phone is connected by cable.")
        }
        let serial = l.serial
        await work { [self] in
            let r = adb.shell(serial, 10, "ip -f inet addr show wlan0")
            guard r.ok, let ip = Streaming.parseWlanIp(r.out) else {
                rt.post { [self] in say("error", "The phone is not on Wi-Fi. Connect it to the same Wi-Fi as this Mac first.") }
                return
            }
            _ = adb.run(["tcpip", String(Agent.wifiPort)], serial: serial, timeout: 15)
            let address = "\(ip):\(Agent.wifiPort)"
            for _ in 0..<5 {
                rt.sleep(1.5)             // adb on the phone restarts to listen on Wi-Fi
                if adb.connect(address) {
                    rt.post { [self] in switchedToWifi(phoneId, address) }
                    return
                }
            }
            rt.post { [self] in
                say("error", "The phone did not answer on Wi-Fi at \(address). Check that it is on the same Wi-Fi as this Mac.")
            }
        }
    }

    func switchedToWifi(_ phoneId: String, _ address: String) {
        reg.setAddress(phoneId, address)
        updateSettings { $0.preferCable = false }
        say("info", "Now connected by Wi-Fi: you can unplug the cable.")
        changed()
    }

    // ------------------------------------------------------------------ keeping it awake
    /// KiteOS wake: the phone may be asleep (Android switches every display off then).
    func wake(_ serial: String) {
        rt.background { [self] in adb.shell(serial, 10, "input", "keyevent", "KEYCODE_WAKEUP") }
    }

    /// KiteOS check_unlocked: after a restart Android runs no ordinary app until unlocked once.
    func checkUnlocked(_ phoneId: String, _ serial: String) {
        let name = nameOf(phoneId, "the phone")
        rt.background { [self] in
            let r = adb.shell(serial, 10, Streaming.userStateCommand)
            if r.ok && r.out.trimmingCharacters(in: .whitespacesAndNewlines) == "RUNNING_LOCKED" {
                rt.post { [self] in
                    say("error", "Unlock \(name) once: after a restart its apps cannot open until it has been unlocked.",
                        notify: true)
                }
            }
        }
    }

    nonisolated static func wasOnWifi(_ rec: PhoneRecord) -> Bool {
        rec.serials.contains { $0.contains("." + Pairing.connectType) || $0.contains(":") }
    }

    /// KiteOS away_phones: the phone in use, when it was connected over Wi-Fi and is not now.
    func awayPhones() -> [String] {
        let active = activePhone()
        return reg.all.filter { $0.id == active && serialOf($0.id) == nil && Agent.wasOnWifi($0.rec) }.map(\.id)
    }

    func watchAway() {
        if !awayPhones().isEmpty && installed && linkOn {
            if awayId == 0 {
                var secs = powerMode == "saving" ? Agent.awayCheckSaving : Agent.awayCheck
                if !awayLooked { secs = Agent.awayFirst }   // just gone (or the agent just started): look soon
                awayLooked = true
                awayId = later(secs) { [weak self] in
                    guard let self else { return false }
                    self.awayId = 0
                    self.rt.background { [self] in self.awayWorker() }
                    return false
                }
            }
        } else {
            awayLooked = false
            cancelTimer(&awayId)
        }
    }

    /// KiteOS away_worker: reach a paired phone that is away, by its announced name, else its last address.
    nonisolated func awayWorker(_ only: String? = nil) {
        let live = liveBox.value
        let phones = reg.all
        let connected = Set(phones.map(\.id).filter { live[$0]?.state == "device" })
        var found = Set<String>()
        for (pid, name) in Pairing.awayTargets(adb.mdns(), phones, connected) where only == nil || only == pid {
            found.insert(pid)
            serverUsed.value = true
            adb.connect(name)
        }
        let settings = settingsBox.value
        let active = !settings.active.isEmpty && reg.contains(settings.active) ? settings.active : reg.allIds.first
        for (pid, rec) in phones {
            if pid != active || connected.contains(pid) || !Agent.wasOnWifi(rec) { continue }
            if (only == nil || only == pid) && !found.contains(pid) && !rec.address.isEmpty {
                adb.connect(rec.address)
            }
        }
        rt.post { [self] in watchAway() }
    }

    /// The menu's Restart the connection: adb's server stops and starts again and the phone is looked for anew.
    public func restartConnection() {
        touch()
        stopTracking()
        if remoteServer {
            ensureTracking()          // not ours to stop: look again only
            return
        }
        say("info", "Restarting the connection to the phone…")
        rt.background { [self] in
            adb.killServer()
            rt.post { [self] in
                live = [:]
                changed()
                ensureTracking()      // starts adb's server again
            }
        }
    }

    public func reconnect(phoneId: String) { reporting { try reconnectChecked(phoneId) } }

    func reconnectChecked(_ phoneId: String) throws {
        touch()
        try needPhone(phoneId)
        if serialOf(phoneId) != nil { return }
        ensureTracking()
        rt.background { [self] in
            awayWorker(phoneId)
            rt.sleep(2)               // adb lists a new connection a moment later
            rt.post { [self] in
                if serialOf(phoneId) == nil {
                    say("error", "\(nameOf(phoneId, "The phone")) could not be reached. Check that Wireless debugging is " +
                                 "on and that it is on the same Wi-Fi, or plug it in.")
                }
            }
        }
    }

    /// KiteOS check_auto_connect: once per connection; a phone that went away is let go.
    func checkAutoConnect() {
        for pid in Array(autoChecked.keys) where serialOf(pid) == nil {
            autoChecked[pid] = nil
            awakeConnected.remove(pid)
            cancelTimer(in: &linked, pid)
            if !sessions.keys.contains(where: { $0.phone == pid }) { cancelTimer(in: &keepers, pid) }
            soundOff(pid)              // the phone went: its sound with it
            unwatchDrops(pid)
            extrasOff(pid)             // its notifications' stream, its clipboard
        }
        for pid in Array(live.keys) {
            guard let serial = serialOf(pid), autoChecked[pid] != serial else { continue }
            autoChecked[pid] = serial
            // the connection moved (Wi-Fi to the cable or back): sound, notifications and clipboard move with it
            if let snd = sound[pid], snd.serial != serial { soundOff(pid) }
            extrasMoved(pid, serial)
            if reg.apps(pid).isEmpty && refreshing.insert(pid).inserted {
                rt.background { [self] in appsWorker(pid, serial) }   // a phone taken into use for the first time
            }
            rt.background { [self] in autoConnectWorker(pid, serial) }
            soundOn(pid, serial)       // the phone's sound here for the whole connection
        }
    }

    // KiteOS auto_connect_worker
    nonisolated func autoConnectWorker(_ phoneId: String, _ serial: String) {
        guard let rec = reg.get(phoneId) else { return }
        // its address for later (see awayWorker): from the serial when it is one, else as announced now
        if let address = AdbText.validAddress(serial) ? serial : Pairing.addressOf(adb.mdns(), phoneId, rec) {
            rt.post { [self] in reg.setAddress(phoneId, address) }
        }
        // the companion as new as this KiteOS Phone needs: one read of its version; installed only when older
        if ensureCompanion(serial) {
            adb.shell(serial, 15, Companion.listenerArgs(settingsBox.value.notifications))
            rt.post { [self] in extrasOn(phoneId, serial) }
        }
        // the companion's state: auto-connect, its lock, who switches USB debugging
        let state = Companion.readState(adb.read(serial, Companion.stateUri, 15))
        // USB debugging on, so plugging in moves the connection to the cable
        if AdbText.isWifi(serial) && !state.usbOnDemand {
            let r = adb.shell(serial, 10, "settings get global adb_enabled")
            if r.ok && r.out.trimmingCharacters(in: .whitespacesAndNewlines) == "0" {
                adb.shell(serial, 10, "settings put global adb_enabled 1")
            }
        }
        // the wallpaper, once per connection, for the phone's picture in the Phone window (companion 1.0.26+)
        let jpeg = adb.read(serial, Companion.wallpaperUri, 20)
        if let jpeg, Companion.goodJpeg(jpeg) {
            do {
                try Files.replace(places.wallpaperFile(phoneId), jpeg)
                rt.post { [self] in changed() }
            } catch {
                log.write("wallpaper: \(error.localizedDescription)")
            }
        }
        // the phone's own screen, once per phone (its windows take its shape)
        if rec.screen == nil {
            let r = adb.shell(serial, 10, "wm size; wm density")
            if r.ok, let screen = Streaming.parsePhoneScreen(r.out) {
                rt.post { [self] in reg.setScreen(phoneId, screen) }
            }
        }
        // the best codec, once per phone (its hardware encoders)
        if rec.codec.isEmpty {
            let codec = Streaming.bestCodec(Streaming.parseEncoders(runScrcpyEncoders(serial)))
            rt.post { [self] in reg.setCodec(phoneId, codec) }
        }
        // the link's delay, jitter and loss for the first window (six pings)
        if AdbText.isWifi(serial) { measureLink(phoneId) }
        // the phone's Wi-Fi sending speed for the first app's bit rate (one read)
        rt.post { [self] in
            if reading.insert(phoneId).inserted {
                rt.background { [self] in statusWorker(phoneId, serial, false) }
            }
            if state.lock {
                link(phoneId)          // the companion keeps it awake itself
                return
            }
            if state.autoConnect { keepConnectedAwake(phoneId) }
            // not linked yet (setup on the phone not finished): ask again in a while
            recheckLater(phoneId)
        }
    }

    func recheckLater(_ phoneId: String) {
        if !rechecks.insert(phoneId).inserted { return }
        once(Agent.linkRenew) { [weak self] in
            guard let self else { return }
            self.rechecks.remove(phoneId)
            if self.serialOf(phoneId) != nil && self.linked[phoneId] == nil {
                self.autoChecked[phoneId] = nil
                self.checkAutoConnect()
            }
        }
    }

    /// Tell the companion this Mac is connected, and keep saying so.
    func link(_ phoneId: String) {
        if linked[phoneId] != nil || serialOf(phoneId) == nil { return }
        linked[phoneId] = later(Agent.linkRenew) { [weak self] in self?.renewLink(phoneId) ?? false }
        _ = renewLink(phoneId)
        // managed sleep needs the companion's service (it holds the screen while the phone is dark)
        if companionOk.contains(phoneId), let serial = serialOf(phoneId) { screenOn(phoneId, serial) }
    }

    /// Tell the companion this Mac is going (a dark phone goes to sleep for real).
    func unlink(_ phoneId: String, _ serial: String?) {
        guard let id = linked.removeValue(forKey: phoneId) else { return }
        rt.cancel(id)
        screenOff(phoneId)
        if let serial {
            rt.background { [self] in adb.shell(serial, 5, Companion.disconnectedArgs()) }
        }
    }

    @discardableResult
    func renewLink(_ phoneId: String) -> Bool {
        if linked[phoneId] == nil { return false }
        if let serial = serialOf(phoneId) {
            let streaming = sessions.keys.contains { $0.phone == phoneId }
            let args = Companion.connectedArgs(Agent.linkFor, hostName, streaming: streaming, vibrate: settings.vibrate,
                                               wifiLink: AdbText.isWifi(serial), dark: darkPhones.contains(phoneId))
            rt.background { [self] in adb.shell(serial, 15, args) }
        }
        return true
    }

    func keepConnectedAwake(_ phoneId: String) {
        if serialOf(phoneId) == nil { return }
        awakeConnected.insert(phoneId)
        keepAwake(phoneId)
    }

    /// KiteOS keep_awake: while a window of the phone is open, the companion's keep-awake screen keeps the phone
    /// from sleeping; renewed every AWAKE_RENEW s, it closes itself AWAKE_FOR s after the last renewal.
    func keepAwake(_ phoneId: String) {
        guard let serial = serialOf(phoneId), keepers[phoneId] == nil, linked[phoneId] == nil else { return }
        if !sessions.keys.contains(where: { $0.phone == phoneId }) && !awakeConnected.contains(phoneId) { return }
        keepers[phoneId] = later(Agent.awakeRenew) { [weak self] in
            guard let self, self.keepers[phoneId] != nil else { return false }
            if let now = self.serialOf(phoneId) { self.awakeCommand(now, "renew") }   // away for now: it may come back
            return true
        }
        awakeCommand(serial, "start")
    }

    /// No window of the phone is open: the keep-awake screen closes, unless kept awake while connected.
    func releaseAwake(_ phoneId: String) {
        if sessions.keys.contains(where: { $0.phone == phoneId }) || awakeConnected.contains(phoneId) { return }
        guard let id = keepers.removeValue(forKey: phoneId) else { return }
        rt.cancel(id)
        if let serial = serialOf(phoneId) { awakeCommand(serial, "stop") }
    }

    func awakeCommand(_ serial: String, _ what: String) {
        rt.background { [self] in runAwake(serial, what) }
    }

    nonisolated func runAwake(_ serial: String, _ what: String, _ timeout: Double = 15) {
        if what == "start" { _ = ensureCompanion(serial) }   // without it the phone may sleep; nothing else breaks
        if let args = Companion.awakeArgs(what, Agent.awakeFor) { adb.shell(serial, timeout, args) }
    }

    // ------------------------------------------------------------------ tracking (KiteOS ensure_tracking ...)
    func ensureTracking() {
        armIdle()
        if stopped || tracker != nil || !installed || !linkOn { return }
        dormant = false
        serverUsed.value = true
        let parser = TrackParser()
        trackParser = parser
        var me: ChildProcess?
        do {
            // `adb track-devices` starts adb's server itself when it is not running
            me = try rt.spawn(ChildSpec(adb.path, ["track-devices", "-l"], adb.env, raw: true),
                onLine: { [weak self] chunk in
                    guard let self, let me, self.tracker === me else { return }
                    if let devices = parser.feed(chunk) { self.onDevices(devices) }
                },
                onExit: { [weak self] _ in self?.onTrackerEnd(me) })
        } catch {
            say("error", "adb would not start: \(error.localizedDescription)")
            return
        }
        tracker = me
    }

    func onTrackerEnd(_ proc: ChildProcess?) {
        guard let proc, tracker === proc else { return }
        tracker = nil
        trackParser = TrackParser()
        // adb's server went away (killed, crashed): start again in a while if anything still needs it
        if busy() { once(Agent.trackRestart) { [weak self] in self?.ensureTracking() } }
    }

    func stopTracking() {
        let t = tracker
        tracker = nil
        t?.stop()
    }

    /// KiteOS on_devices: adb's newest list, ranked (USB beats Wi-Fi unless Wi-Fi is preferred; a working
    /// connection beats an offline one). Only the phone in use counts (one at a time).
    func onDevices(_ list: [Device]) {
        devices = list
        var newLive: [String: Live] = [:]
        var present = Set<String>()
        var ask: [Device] = []
        let active = activePhone()
        let cableFirst = settings.preferCable
        func rank(_ device: Bool, _ wifi: Bool) -> Int { (device ? 2 : 0) + ((cableFirst ? !wifi : wifi) ? 1 : 0) }
        for d in list {
            present.insert(d.serial)
            let pid = reg.findBySerial(d.serial)
            if let pid, pid != active { continue }   // another paired phone: not in use now (one at a time)
            guard let pid else {
                switch d.state {
                case "device":
                    // allowed on the phone since: ask who it is (a known second phone is not asked again)
                    if unknown[d.serial] != "second-phone" {
                        unknown[d.serial] = nil
                        if identifying.insert(d.serial).inserted { ask.append(d) }
                    }
                case "unauthorized", "no-permissions":
                    unknown[d.serial] = d.state
                default:
                    break
                }
                continue
            }
            if let best = newLive[pid], rank(d.state == "device", d.wifi) <= rank(best.state == "device", best.wifi) { continue }
            newLive[pid] = Live(d.serial, d.state, d.wifi)
        }
        for s in Array(unknown.keys) where !present.contains(s) { unknown[s] = nil }
        live = newLive
        checkAutoConnect()
        watchAway()
        changed()
        if !waiting.isEmpty { startWaiting() }
        for d in ask { rt.background { [self] in identifyWorker(d) } }
    }

    nonisolated func identifyWorker(_ dev: Device) {
        let r = adb.shell(dev.serial, 15, "getprop ro.serialno; getprop ro.product.model; " +
                                          "getprop ro.build.version.release; settings get global device_name")
        var lines = r.ok ? r.out.replacingOccurrences(of: "\r", with: "").components(separatedBy: "\n") : []
        while lines.count < 4 { lines.append("") }
        let props = lines.prefix(4).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        rt.post { [self] in identified(dev, props) }
    }

    // KiteOS identified
    func identified(_ dev: Device, _ props: [String]) {
        let serial = dev.serial
        identifying.remove(serial)
        let (serialno, model, android, devname) = (props[0], props[1], props[2], props[3])
        if serialno.isEmpty && model.isEmpty { return }   // it went away while we asked; the next list tries again
        let pid = Names.phoneIdFor(serialno, serial)
        let name = !devname.isEmpty && devname != "null" ? devname : model
        let guid = pairing?.guid ?? ""
        let isNew = !reg.contains(pid)
        let pairingNow = pairing.map { ["waiting", "connecting", "pairing"].contains($0.status) } ?? false
        reg.add(pid, name, serial, android, guid)
        if isNew && settings.startAtLogin { setLoginItem(true) }
        if isNew && (pairingNow || reg.count == 1) {
            // paired just now (or the first phone): the one in use
            justPaired.with { _ = $0.insert(pid) }    // open the companion's setup there
            if pid != activePhone() { usePhone(pid) }
        } else if isNew {
            // a phone that allowed this Mac over its cable while another is in use: paired, not taken into use
            say("info", "\(name.isEmpty ? "A phone" : name) is paired too. Choose it in the menu bar or the " +
                        "Phone window to use it.", notify: true)
            changed()
            return
        }
        if let p = pairing, p.status == "connecting" || p.status == "pairing" {
            p.status = "done"
            say("paired", name.isEmpty ? "Phone" : name)
            once(3) { [weak self] in self?.clearPairing() }
        }
        onDevices(devices)
        // a new phone's app list straight away (installs the companion)
        if reg.apps(pid).isEmpty && refreshing.insert(pid).inserted {
            rt.background { [self] in appsWorker(pid, serial) }
        }
    }

    // ------------------------------------------------------------------ app lists
    nonisolated func appsWorker(_ phoneId: String, _ serial: String) {
        var apps: [AppRecord]?
        var source = ""
        var icons: [(name: String, data: Data)] = []
        if let got = catalogFromCompanion(phoneId, serial) {
            apps = got.apps
            icons = got.icons
            source = "companion"
        }
        if apps == nil {
            let r = runScrcpyList(serial)
            apps = r.code == 0 ? Streaming.parseListApps(Text.utf8(r.out) + "\n" + r.err) : []
            source = "scrcpy"
        }
        let result = apps ?? []
        let got = icons
        let from = source
        rt.post { [self] in appsDone(phoneId, result, from, got) }
    }

    /// KiteOS ensure_companion: the companion is on the phone and new enough, installing it if not.
    nonisolated func ensureCompanion(_ serial: String) -> Bool {
        let r = adb.shell(serial, 15, "pm", "list", "packages", "--show-versioncode", Companion.package)
        let version = r.ok ? Companion.parseVersion(r.out) : 0
        let ok = version >= Companion.minVersion ||
            (!noCompanionInstall && Files.exists(tools.companionApk) && adb.install(serial, tools.companionApk))
        if !ok {
            // e.g. INSTALL_FAILED_UPDATE_INCOMPATIBLE: a companion signed by another build is on the phone
            log.write("companion \(version) on \(serial) is older than \(Companion.minVersion) and could not be updated")
        } else {
            // auto-connect (the KiteOS tile); harmless when already granted
            adb.shell(serial, 15, Companion.grantArgs())
            // the wallpaper, for the phone's picture in the Phone window
            adb.shell(serial, 15, Companion.wallpaperGrantArgs())
        }
        return ok
    }

    nonisolated func catalogFromCompanion(_ phoneId: String, _ serial: String) -> (apps: [AppRecord], icons: [(name: String, data: Data)])? {
        guard ensureCompanion(serial) else { return nil }
        let setup = justPaired.with { $0.remove(phoneId) != nil }
        if setup {
            // first pairing: the companion is installed and allowed; its setup opens now, not after the icons
            adb.shell(serial, 15, Companion.setupArgs())
        }
        guard let catalog = Companion.parseCatalog(adb.read(serial, Companion.catalogUri, 30)) else { return nil }
        var old: [String: String] = [:]
        for a in reg.apps(phoneId) { old[a.package] = a.iconHash }
        let need = catalog.filter { a in
            Names.validPackage(a.package) &&
                !(old[a.package] == a.iconHash && !a.iconHash.isEmpty && Files.exists(places.iconFile(phoneId, a.package)))
        }.map(\.package)
        var icons: [(name: String, data: Data)] = []
        var bundles = true
        for start in stride(from: 0, to: need.count, by: Companion.iconsAtOnce) {
            let part = Array(need[start..<min(start + Companion.iconsAtOnce, need.count)])
            if bundles {
                // many icons in one read (one round trip, one start of the reader on the phone)
                let got = Companion.parseIconBundle(adb.read(serial, Companion.iconsUri(part), 60))
                icons += got.filter { part.contains($0.name) }
                if !got.isEmpty { continue }
                bundles = false         // an older companion: one icon a read
            }
            for pkg in part {
                if let png = adb.read(serial, Companion.iconUri(pkg), 10), Companion.goodPng(png) { icons.append((pkg, png)) }
            }
        }
        return (catalog.map { AppRecord($0.package, $0.label, system: $0.system, iconHash: $0.iconHash) }, icons)
    }

    nonisolated func scrcpyEnv() -> [String: String] {
        var env = adb.env
        env["ADB"] = adb.path
        env["SCRCPY_SERVER_PATH"] = tools.scrcpyServer
        return env
    }

    nonisolated func runScrcpyEncoders(_ serial: String) -> String {
        let r = rt.runTool(tools.scrcpy, ["--serial=" + serial, "--list-encoders"], scrcpyEnv(), 60)
        return r.code == 124 || r.code == 127 ? "" : Text.utf8(r.out) + r.err
    }

    nonisolated func runScrcpyList(_ serial: String) -> RunResult {
        rt.runTool(tools.scrcpy, ["--serial=" + serial, "--list-apps"], scrcpyEnv(), 60)
    }

    func appsDone(_ phoneId: String, _ apps: [AppRecord], _ source: String, _ icons: [(name: String, data: Data)]) {
        refreshing.remove(phoneId)
        if !reg.contains(phoneId) { return }   // forgotten meanwhile
        if !apps.isEmpty {
            do {
                for (pkg, png) in icons where Names.validPackage(pkg) {
                    try Files.replace(places.iconFile(phoneId, pkg), png)
                }
                try reg.saveApps(phoneId, apps, source)
            } catch {
                log.write("apps: \(error.localizedDescription)")
            }
        } else {
            say("error", "The phone's apps could not be read. Unlock the phone and try again.")
        }
        changed()
    }

    // ------------------------------------------------------------------ several phones
    func usePhone(_ phoneId: String) {
        if let old = activePhone(), old != phoneId { letGo(old) }
        updateSettings { $0.active = phoneId }
        onDevices(devices)           // already connected (a cable): in use at once
        if serialOf(phoneId) == nil {
            awayLooked = false
            watchAway()
            rt.background { [self] in awayWorker(phoneId) }
        }
    }

    /// KiteOS let_go: a phone no longer in use: all it had here ends.
    func letGo(_ phoneId: String) {
        for s in sessions.values where s.phoneId == phoneId { endSession(s) }
        for key in Array(waiting.keys) where key.phone == phoneId { waiting[key] = nil }
        unlink(phoneId, serialOf(phoneId))
        letGoQuietly(phoneId)
        if let l = live.removeValue(forKey: phoneId), l.wifi {
            rt.background { [self] in adb.disconnect(l.serial) }
        }
    }

    func letGoQuietly(_ phoneId: String) {
        soundOff(phoneId)
        unwatchDrops(phoneId)
        extrasOff(phoneId)
        autoChecked[phoneId] = nil
        awakeConnected.remove(phoneId)
        cancelTimer(in: &keepers, phoneId)
    }

    // ------------------------------------------------------------------ the phone link
    var linkOn: Bool { settings.link }

    func wantLink() {
        if linkOn { return }
        updateSettings { $0.link = true }
        changed()
    }

    /// KiteOS link_switched: off, the phone's windows close, a Wi-Fi connection is dropped, adb stops and nothing
    /// looks for the phone; on, it looks for the phone at once.
    func linkSwitched(_ on: Bool) {
        if on {
            ensureTracking()
            awayLooked = false
            watchAway()
            rt.background { [self] in awayWorker() }
            return
        }
        for s in Array(sessions.values) { endSession(s) }
        waiting = [:]
        for pid in Array(live.keys) {
            unlink(pid, serialOf(pid))
            letGoQuietly(pid)
        }
        cancelTimer(&awayId)
        stopTracking()
        live = [:]
        // Wi-Fi connections end with the server; the phone keeps its Wireless debugging
        killServerLater()
        touch()
    }

    func killServerLater() {
        if installed && !remoteServer && !keepAdb && serverUsed.value {
            serverUsed.value = false
            rt.background { [self] in adb.killServer() }
        }
    }

    // ------------------------------------------------------------------ idle
    /// KiteOS busy.
    func busy() -> Bool {
        if reg.count > 0 && installed && linkOn { return true }   // watching for the paired phone
        let pairingActive = pairing.map { $0.status != "failed" } ?? false
        return !sessions.isEmpty || !waiting.isEmpty || pairingActive || !refreshing.isEmpty || !identifying.isEmpty
    }

    func armIdle() {
        if idleTimer == 0 && !stopped {
            idleTimer = later(Agent.idleCheck) { [weak self] in self?.checkIdle() ?? false }
        }
    }

    /// KiteOS check_idle. The Mac instance stays in the menu bar, so instead of ending it goes dormant (as Windows):
    /// adb's server and the watchers stop until something needs them again.
    @discardableResult
    func checkIdle() -> Bool {
        let limit = powerMode == "saving" ? Agent.idleSaving : Agent.idleSeconds
        if !dormant && !busy() && rt.now - lastCall > limit {
            dormant = true
            stopTracking()
            cancelTimer(&awayId)
            killServerLater()
        }
        return true
    }

    /// KiteOS stop: windows close, the keep-awake screens close, the extras stop, DISCONNECTED, the tracker ends,
    /// adb's server is killed (unless KITE_PHONE_KEEP_ADB=1 or a remote server). The app is quitting: what the phone
    /// is told is told before this returns.
    func shutDown(exit: Bool) {
        for s in Array(sessions.values) {
            s.closing = true
            closeFrame(s)
            removeSession(s.key)
        }
        waiting = [:]
        for (pid, id) in keepers {
            rt.cancel(id)
            if let serial = serialOf(pid) { runAwake(serial, "stop", 5) }
        }
        keepers = [:]
        for pid in reg.allIds {
            extrasOff(pid)
            soundOff(pid)
            unwatchDrops(pid)
        }
        cancelTimer(&awayId)
        for (pid, id) in linked {
            rt.cancel(id)
            if let serial = serialOf(pid) { adb.shell(serial, 5, Companion.disconnectedArgs()) }
        }
        linked = [:]
        for (_, id) in soundRetryTimers { rt.cancel(id) }
        soundRetryTimers = [:]
        pairing?.cancel.cancel()
        pairing = nil
        stopTracking()
        if installed && !remoteServer && !keepAdb && serverUsed.value {
            serverUsed.value = false
            adb.killServer()
        }
        if exit {
            cancelTimer(&idleTimer)
            stopped = true
        }
        changed()
    }
}
