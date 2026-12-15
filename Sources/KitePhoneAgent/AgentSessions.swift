// Windows of phone apps (KiteOS agent.py: m_LaunchApp, start_session, spawn, on_session_end, protected videos, the
// phone's sound, m_MirrorScreen; Windows Agent/Sessions.cs).
//
// The Mac: the window is our own AppFrame (KitePhoneStream), a scrcpy client of its own. Where KiteOS and Windows
// started scrcpy with a command line, the agent hands the frame a StreamRequest built from the same decisions
// (display size, frame rate, bit rate, codec, buffer); the retries (QUICK_FAIL: without codec options, then with the
// app force-stopped, H.265 -> H.264) restart the stream in the same window. The phone's own screen is the session
// with package "screen" (closeApp(phone, "screen") closes it, as on Windows).
import Foundation
import KitePhoneCore

extension Agent {
    func addSession(_ s: Session) {
        if sessions[s.key] == nil { sessionOrder.append(s.key) }
        sessions[s.key] = s
    }

    func removeSession(_ key: SessionKey) {
        sessions[key] = nil
        sessionOrder.removeAll { $0 == key }
    }

    func hasWindows(_ phoneId: String) -> Bool { sessions.keys.contains { $0.phone == phoneId } }

    public func launchApp(phoneId: String, package: String) async throws {
        try launchAppChecked(phoneId, package)
    }

    func launchAppChecked(_ phoneId: String, _ package: String) throws {
        touch()
        try needPhone(phoneId)
        try needTools()
        if !Names.validPackage(package) { throw PhoneError("BadPackage", "That is not an app name.") }
        let key = SessionKey(phoneId, package)
        if sessions[key] != nil {
            focus(key)
            return
        }
        let serial = serialOf(phoneId)
        if serial == nil && !linkOn {
            throw PhoneError("LinkOff", "The phone link is off. Switch Phone on in the menu bar first.")
        }
        guard let serial else {
            if waiting[key] == nil {
                waiting[key] = rt.now + Agent.launchWait
                ensureTracking()
                once(Agent.launchWait) { [weak self] in self?.giveUpWaiting(key) }
            }
            return
        }
        startSession(phoneId, package, serial)
    }

    func giveUpWaiting(_ key: SessionKey) {
        if waiting.removeValue(forKey: key) != nil && sessions[key] == nil {
            say("error", awayText(key.phone), notify: true)
        }
    }

    /// A phone came: open the apps that were waiting for it.
    func startWaiting() {
        for key in Array(waiting.keys) {
            guard let serial = serialOf(key.phone), reg.contains(key.phone) else { continue }
            waiting[key] = nil
            if sessions[key] == nil { startSession(key.phone, key.package, serial) }
        }
    }

    // KiteOS start_session
    /// QUALITY: the window's picture quality when it reopens (nil: the screen's default).
    func startSession(_ phoneId: String, _ package: String, _ serial: String, quality: Int? = nil) {
        let label = reg.apps(phoneId).first { $0.package == package }?.label ?? package
        // the sound comes from a session of its own (soundOn), never a window
        let s = Session(phoneId, package, label, serial)
        s.pictureQuality = quality
        addSession(s)
        soundOn(phoneId, serial)
        // every launch wakes the phone (it may have been put to sleep since)
        wake(serial)
        checkUnlocked(phoneId, serial)
        keepAwake(phoneId)
        if linked[phoneId] != nil { renewLink(phoneId) }   // streaming now: low-latency Wi-Fi on the phone
        spawnMeasured(s)
        watchDrops(phoneId, serial)
        changed()
    }

    public func closeApp(phoneId: String, package: String) {
        touch()
        if let s = sessions[SessionKey(phoneId, package)] { endSession(s) }
    }

    /// Ends a window: its stream and its frame, and the session with them.
    func endSession(_ s: Session) {
        s.closing = true
        finish(s, ok: true)
    }

    /// KiteOS close_on_phone: a window closed here; its app is paused if it is what the phone plays, then taken off
    /// the phone's recent apps. HANDED_OVER: closed there too (the phone is made dark again by finish).
    nonisolated func closeOnPhone(_ serial: String, _ package: String, _ handedOver: Bool) {
        let r = adb.shell(serial, 15, StatusText.command)
        let media = r.ok ? StatusText.parse(r.out).media : nil
        if let media, media.playing, media.package == package {
            adb.shell(serial, 10, "cmd", "media_session", "dispatch", "pause")
        }
        adb.shell(serial, 15, Streaming.closeTaskCommand(package, evenInUse: handedOver))
        if handedOver { adb.shell(serial, 10, Companion.mirrorArgs(false)) }
    }

    /// KiteOS m_MirrorScreen: the phone's own screen in a window; the companion closes its lock meanwhile.
    public func mirrorScreen(phoneId: String) async throws {
        touch()
        try needPhone(phoneId)
        try needTools()
        let key = SessionKey(phoneId, Streaming.screen)
        if sessions[key] != nil {
            focus(key)
            return
        }
        guard let serial = serialOf(phoneId) else { throw PhoneError("Away", awayText(phoneId)) }
        let s = Session(phoneId, Streaming.screen, nameOf(phoneId), serial)
        addSession(s)
        wake(serial)
        rt.background { [self] in adb.shell(serial, 10, Companion.mirrorArgs(true)) }
        keepAwake(phoneId)
        soundOn(phoneId, serial)
        if linked[phoneId] != nil { renewLink(phoneId) }
        spawnMeasured(s)
        changed()
    }

    /// KiteOS focus (Wayfire focus-view): the window comes to the front.
    func focus(_ key: SessionKey) {
        sessions[key]?.frame?.activate()
    }

    func closeFrame(_ s: Session) {
        let f = s.frame
        s.frame = nil
        guard let f, !s.frameGone else { return }
        f.onEnded = nil
        f.onStarted = nil
        f.onFps = nil
        f.onFitPressed = nil
        f.onDisplayId = nil
        f.close()
    }

    // ------------------------------------------------------------------ the stream
    /// KiteOS spawn_measured: over Wi-Fi the link is measured just before the stream starts; a cable at once.
    func spawnMeasured(_ s: Session) {
        guard live[s.phoneId]?.wifi == true else {
            spawn(s)
            return
        }
        let key = s.key
        rt.background { [self] in
            rt.sleep(Agent.measureAfter)       // the companion's low-latency Wi-Fi takes a moment
            measureLink(key.phone)
            rt.post { [self] in
                if let now = sessions[key], now === s { spawn(s) }
            }
        }
    }

    /// The window's size for the screen it opens on (KiteOS new_display, window_points; the Mac's plan).
    func planFor(_ s: Session) -> Streaming.WindowPlan {
        let isScreen = s.package == Streaming.screen
        s.follow = !isScreen && !SettingsStore.keptPhoneSize(places.fitFile).contains(s.package)
        let screen = frames.screen()
        // Settings' "Picture quality" (Automatic: the screen's default); the window's own button changes it after
        let quality = s.pictureQuality ?? PhoneResolution.quality(for: screen.scale, chosen: settings.quality)
        s.pictureQuality = quality
        return Streaming.plan(phoneScreen: reg.get(s.phoneId)?.screen, screen: screen, follow: s.follow,
                              isScreen: isScreen, quality: quality)
    }

    /// The StreamRequest: KiteOS sessions.scrcpy_args / mirror_args, as fields.
    func request(_ s: Session, _ plan: Streaming.WindowPlan) -> StreamRequest {
        let isScreen = s.package == Streaming.screen
        let st = streamSettings(s.phoneId)
        let mode = powerMode
        let profileFps = Streaming.profiles[mode]?.fps ?? 30
        let fps = mode == "saving" ? min(st.fps, profileFps) : st.fps
        let icon = isScreen ? "" : places.iconFile(s.phoneId, s.package)
        let title = Text.cleanText(s.label)
        let codec = s.codec == "h265" ? "h265" : "h264"
        return StreamRequest(
            appId: isScreen ? Paths.screenAppId(s.phoneId) : Paths.appIdFor(s.phoneId, s.package),
            title: title.isEmpty ? (isScreen ? "Phone" : s.package) : title,
            iconPng: !icon.isEmpty && Files.exists(icon) ? icon : "",
            phoneId: s.phoneId, package: isScreen ? nil : s.package, serial: s.serial,
            adbPath: adb.path, serverPath: tools.scrcpyServer, serverVersion: Paths.scrcpyVersion,
            adbEnvironment: adb.env,
            displayWidth: plan.displayWidth, displayHeight: plan.displayHeight, displayDpi: plan.displayDpi,
            flex: plan.flex, maxSize: plan.maxSize,
            startApp: isScreen ? nil : (s.restarted ? "+" : "") + s.package,
            maxFps: fps, videoCodec: codec, videoBitRate: Streaming.bitsPerSecond(st.rate),
            videoBufferMs: max(0, st.bufferMs), codecOptions: s.encoderOptions ? Streaming.encoderOptions : "",
            // managed sleep runs the phone's panel; a window's own "screen off" would put it back on when it closes
            screenOff: settings.screenOff && !managed(s.phoneId), windowWidth: plan.windowWidth,
            windowHeight: plan.windowHeight,
            showFit: !isScreen, fitIsPhone: !s.follow,
            quality: s.pictureQuality ?? PhoneResolution.defaultQuality)
    }

    // KiteOS spawn
    func spawn(_ s: Session) {
        if s.closing {
            finish(s, ok: true)        // closed before it started
            return
        }
        if s.codec == nil {
            let c = reg.get(s.phoneId)?.codec ?? ""
            s.codec = c.isEmpty ? "h264" : c
        }
        let plan = s.plan ?? planFor(s)
        s.plan = plan
        let req = request(s, plan)
        s.started = rt.now
        s.fps = nil
        if let frame = s.frame {
            frame.restart(req)
            return
        }
        let frame = frames.open(req)
        s.frame = frame
        showBadge(s)
        let key = s.key
        frame.onEnded = { [weak self, weak s] end in
            guard let self, let s, self.sessions[key] === s else { return }
            self.onStreamEnd(s, end)
        }
        frame.onFps = { [weak self, weak s] fps in
            guard let self, let s else { return }
            s.fps = fps
            s.fpsAt = self.rt.now
        }
        frame.onDisplayId = { [weak s] id in s?.displayId = id }
        frame.onQualityChosen = { [weak self, weak s] q in
            guard let self, let s else { return }
            self.chooseQuality(s, q)
        }
        frame.onFitPressed = { [weak self] in
            guard let self else { return }
            do {
                _ = try self.toggleFitChecked(key.phone, key.package)
            } catch {
                self.say("error", (error as? PhoneError)?.message ?? error.localizedDescription)
            }
        }
    }

    /// KiteOS stream_settings: frame rate, bit rate and buffers for the connection as last measured.
    func streamSettings(_ phoneId: String) -> Streaming.StreamSettings {
        let how = live[phoneId]?.wifi == true ? "wifi" : "cable"
        let linkMbps = status[phoneId]?.phone?.wifiLink
        let q = quality[phoneId]
        if how == "wifi" && (q == nil || rt.now - (q?.time ?? 0) > Agent.qualityFresh) {
            rt.background { [self] in measureLink(phoneId) }
        }
        let mode = powerMode
        let p = Streaming.streamProfile(mode, how, linkMbps, q)
        let a = Streaming.audioSettings(how, linkMbps, q, p.bufferMs, mode: mode)
        return Streaming.StreamSettings(fps: p.fps, rate: p.rate, bufferMs: p.bufferMs, audioRate: a.rate, audioBufferMs: a.bufferMs)
    }

    /// KiteOS measure_link: six pings to the phone over Wi-Fi (about a second).
    nonisolated func measureLink(_ phoneId: String) {
        let host = Agent.host(reg.get(phoneId)?.address ?? "")
        if host.isEmpty { return }
        if var q = rt.measureLink(host) {
            q.time = rt.now
            let measured = q
            rt.post { [self] in quality[phoneId] = measured }
        }
    }

    // KiteOS on_session_end
    func onStreamEnd(_ s: Session, _ end: StreamEnd) {
        switch end {
        case .closedByUser:
            // the person closed it (the close button, ⌘W, the Dock): the session with it, no message
            s.frameGone = true
            s.frame = nil
            endSession(s)
        case .ended(let log, let pictureShown):
            // KiteOS QUICK_FAIL counts from scrcpy's start; our frame also copies the server and opens the tunnel
            // first, which took 7 s over a weak Wi-Fi link before adb dropped it (2026-12-11), so a stream that
            // never showed a picture counts as quick too (still two retries at most).
            let quick = rt.now - s.started < Streaming.quickFail || !pictureShown
            let serial = serialOf(s.phoneId)
            if !s.closing && quick && s.encoderOptions, let serial {
                // the phone's encoder may refuse the codec options: once without them, before anything else
                s.encoderOptions = false
                s.serial = serial
                spawn(s)
                return
            }
            if !s.closing && quick && !s.restarted, let serial {
                s.restarted = true
                s.serial = serial
                if s.codec == "h265" {
                    // the phone's H.265 did not work: H.264 now, and from now on
                    s.codec = "h264"
                    reg.setCodec(s.phoneId, "h264")
                }
                spawn(s)
                return
            }
            finish(s, ok: false, log: log)
        }
    }

    /// KiteOS session_line QUALITY: a step chosen in the window's quality menu; it reopens at it, as the fit
    /// switch does.
    func chooseQuality(_ s: Session, _ quality: Int) {
        guard PhoneResolution.isStep(quality), quality != s.pictureQuality, !s.closing,
              let now = sessions[s.key], now === s else { return }
        Log.write("agent", "\(s.package): picture quality \(quality) %")
        s.pictureQuality = quality
        s.reopen = true
        endSession(s)
    }

    /// The session is over (the stream ended, or it was closed).
    func finish(_ s: Session, ok: Bool, log: String = "") {
        let key = s.key
        closeFrame(s)
        if let now = sessions[key], now === s {
            removeSession(key)
            releaseAwake(s.phoneId)
            // closed here: closed on the phone too, not left in its recent apps
            if let serial = serialOf(s.phoneId) {
                if s.package == Streaming.screen {
                    rt.background { [self] in adb.shell(serial, 15, Companion.mirrorArgs(false)) }
                    screenSay(s.phoneId, Companion.screenDark)          // locked and dark again
                } else if !s.reopen && s.started > 0 {
                    let handedOver = s.onPhone != nil
                    let package = s.package
                    rt.background { [self] in closeOnPhone(serial, package, handedOver) }
                    if handedOver { screenSay(s.phoneId, Companion.screenDark) }   // it was lit for the protected video
                }
            }
            if !sessions.keys.contains(where: { $0.phone == s.phoneId && $0.package != Streaming.screen }) {
                unwatchDrops(s.phoneId)
            }
            if s.onPhone != nil { say("info", "\(s.label) is closed.") }
            if !hasWindows(s.phoneId) && linked[s.phoneId] != nil { renewLink(s.phoneId) }   // Wi-Fi may save power
        }
        if !ok && !s.closing { say("error", "\(s.label): \(Streaming.failureReason(log))", notify: true) }
        if s.reopen && sessions[key] == nil, let again = serialOf(s.phoneId) {
            startSession(s.phoneId, s.package, again, quality: s.pictureQuality)
        }
        touch()
        changed()
    }

    /// KiteOS stream_fps: the frame rate shown by the phone's busiest window now, or nil.
    func streamFps(_ phoneId: String) -> Int? {
        let now = rt.now
        return sessions.values.filter { $0.phoneId == phoneId && $0.fps != nil && now - $0.fpsAt < Agent.fpsFresh }
            .compactMap(\.fps).max()
    }

    // ------------------------------------------------------------------ protected videos (DRM)
    /// KiteOS watch_drops: while any app window of the phone is open, the phone's log (InputDispatcher's warnings
    /// only) says when Android drops our input to a protected window. An idle logcat; no polling.
    func watchDrops(_ phoneId: String, _ serial: String) {
        if dropWatch[phoneId] != nil { return }
        var entry: Kept?
        do {
            let proc = try rt.spawn(
                ChildSpec(adb.path, ["-s", serial, "logcat", "-T", "1", "-v", "brief", "InputDispatcher:W", "*:S"], adb.env,
                          mergeErrors: false),
                onLine: { [weak self] line in
                    guard let self, let e = entry, self.dropWatch[phoneId] === e else { return }
                    e.lines += 1
                    // (-T 1 starts with the newest line already in the log: an old one)
                    if e.lines > 1, let pkg = Streaming.droppedPackage(line) { self.toPhone(phoneId, pkg) }
                },
                onExit: { [weak self] _ in
                    guard let self, let e = entry, self.dropWatch[phoneId] === e else { return }
                    self.dropWatch[phoneId] = nil
                })
            let kept = Kept(proc, serial, rt.now)
            entry = kept
            dropWatch[phoneId] = kept
        } catch {
            log.write("logcat: \(error.localizedDescription)")
        }
    }

    func unwatchDrops(_ phoneId: String) {
        dropWatch.removeValue(forKey: phoneId)?.stop()
    }

    /// KiteOS to_phone: the app shows a protected video and Android drops our input; it goes to the phone's own
    /// screen (lit, to be unlocked there), and back here when it is no longer protected.
    func toPhone(_ phoneId: String, _ package: String) {
        let key = SessionKey(phoneId, package)
        guard let serial = serialOf(phoneId), let s = sessions[key], s.onPhone == nil, !s.handing else { return }
        s.handing = true
        rt.background { [self] in
            let r = adb.shell(serial, 15, "dumpsys input")
            let wins = Streaming.appWindows(r.ok ? r.out : "", package).filter { $0.display != 0 }
            guard let w = wins.first else {
                rt.post { s.handing = false }
                return
            }
            adb.shell(serial, 10, Companion.mirrorArgs(true))
            adb.shell(serial, 15, "input keyevent KEYCODE_WAKEUP; am display move-stack \(w.task) 0")
            rt.post { [self] in
                screenSay(phoneId, Companion.screenLight)      // the owner must see it there
                onPhoneNow(s, w.task, w.display)
            }
        }
    }

    func onPhoneNow(_ s: Session, _ task: Int, _ display: Int) {
        s.handing = false
        s.onPhone = OnPhone(task: task, display: display, since: rt.now)
        say("info", "\(s.label) is showing a protected video, which cannot be shown here: unlock your phone " +
                    "and carry on there. It comes back here when the next video can be.", notify: true)
        _ = later(Agent.onPhoneCheck) { [weak self] in self?.checkOnPhone(s) ?? false }
    }

    /// KiteOS check_on_phone: back to its window here once it is no longer protected; after ON_PHONE_MAX s it is
    /// left on the phone.
    func checkOnPhone(_ s: Session) -> Bool {
        guard let on = s.onPhone, sessions[s.key] === s, let serial = serialOf(s.phoneId) else { return false }
        if rt.now - on.since > Agent.onPhoneMax {
            s.onPhone = nil
            return false
        }
        if s.handing { return true }
        s.handing = true
        let package = s.package
        rt.background { [self] in
            let r = adb.shell(serial, 15, "dumpsys input")
            let wins = Streaming.appWindows(r.ok ? r.out : "", package)
            if !r.ok || wins.contains(where: { $0.sensitive }) {
                rt.post { s.handing = false }
                return
            }
            adb.shell(serial, 15, "am display move-stack \(on.task) \(on.display)")
            adb.shell(serial, 10, Companion.mirrorArgs(false))
            rt.post { [self] in
                screenSay(s.phoneId, Companion.screenDark)     // back here: locked and dark again
                if s.onPhone == nil {
                    s.handing = false
                    return
                }
                backHere(s)
            }
        }
        return true
    }

    func backHere(_ s: Session) {
        s.handing = false
        s.onPhone = nil
        say("info", "\(s.label) is back here.")
        focus(s.key)
    }

    // ------------------------------------------------------------------ the phone's sound
    /// KiteOS sound_on: the phone's sound here for as long as the phone is connected (one sound-only scrcpy);
    /// nothing with the setting off or when it runs already.
    func soundOn(_ phoneId: String, _ serial: String) {
        cancelTimer(in: &soundRetryTimers, phoneId)
        if !settings.sound || sound[phoneId] != nil || stopped { return }
        let st = streamSettings(phoneId)
        var entry: Kept?
        do {
            let proc = try rt.spawn(
                ChildSpec(tools.scrcpy, Streaming.soundArgs(serial, st.audioRate, st.audioBufferMs), scrcpyEnv(),
                          readOutput: false),
                onLine: nil,
                onExit: { [weak self] _ in self?.onSoundEnd(phoneId, entry) })
            let kept = Kept(proc, serial, rt.now)
            entry = kept
            sound[phoneId] = kept
        } catch {
            say("error", "The phone's sound could not be played here: \(error.localizedDescription)")
        }
    }

    func soundOff(_ phoneId: String) {
        cancelTimer(in: &soundRetryTimers, phoneId)
        sound.removeValue(forKey: phoneId)?.stop()
    }

    func onSoundEnd(_ phoneId: String, _ entry: Kept?) {
        guard let entry, sound[phoneId] === entry, !entry.stopping else { return }
        sound[phoneId] = nil
        // ended by itself while the phone is still connected: again at once; when it ended at once (Android lets
        // sound be captured only from an unlocked phone), again in SOUND_RETRY s
        guard let serial = serialOf(phoneId) else { return }
        if rt.now - entry.started >= Streaming.quickFail {
            soundOn(phoneId, serial)
        } else if soundRetryTimers[phoneId] == nil {
            soundRetryTimers[phoneId] = later(Agent.soundRetry) { [weak self] in
                guard let self else { return false }
                self.soundRetryTimers[phoneId] = nil
                if let now = self.serialOf(phoneId) { self.soundOn(phoneId, now) }
                return false
            }
        }
    }
}
