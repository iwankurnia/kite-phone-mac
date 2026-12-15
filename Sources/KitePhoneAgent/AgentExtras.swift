// What the phone shares beyond its apps' windows (KiteOS kitephone/extras.py, PhoneExtras; Windows Agent/Extras.cs):
// its notifications through the Notifier seam, the clipboard both ways through the ClipboardHost seam,
// managed sleep (ScreenBridge), ring/vibrate/silent and the media volume.
// Battery: all of it waits for events. While the phone is connected there is one idle `adb exec-out` for the
// companion's events, one idle `adb shell` with the clipboard bridge (with "clipboard" on) and one with ScreenBridge
// (managed sleep, while the companion's service is on); the Mac's clipboard is looked at by KitePhoneMac only
// between clipboard.start() and stop(). Nothing runs while no phone is connected.
import Foundation
import KitePhoneCore

extension Agent {
    /// The notification's key here for a phone notification (short and fixed-length, as Windows' toast tag).
    nonisolated static func noteKey(_ phoneId: String, _ key: String) -> String { Text.sha1Hex("\(phoneId)\0\(key)") }

    // ------------------------------------------------------------------ the connection
    /// KiteOS extras_on: the companion is new enough and the phone is connected: what the settings ask for.
    func extrasOn(_ phoneId: String, _ serial: String) {
        guard serialOf(phoneId) == serial else { return }
        companionOk.insert(phoneId)
        // the events stream runs while the phone is connected: the ringer comes on it; notifications only with the
        // listener allowed
        eventsOn(phoneId, serial)
        if settings.clipboard { clipOn(phoneId, serial) }
        if linked[phoneId] != nil { screenOn(phoneId, serial) }   // linked already (the connection moved); else link()
    }

    func extrasMoved(_ phoneId: String, _ serial: String) {
        if let e = events[phoneId], e.serial != serial { eventsOff(phoneId) }
        if let c = clips[phoneId], c.serial != serial { clipOff(phoneId) }
        // the new connection's bridge takes over (extrasOn)
        if let b = screenBridges[phoneId], b.serial != serial { screenOff(phoneId, letGo: false) }
    }

    func extrasOff(_ phoneId: String) {
        companionOk.remove(phoneId)
        ringerKnown[phoneId] = nil
        volumeKnown[phoneId] = nil
        eventsOff(phoneId)
        clipOff(phoneId)
        screenOff(phoneId)
    }

    /// KiteOS extras_setting: a setting changed: at once, for the phones connected now.
    func extrasSetting(_ name: String, _ on: Bool) {
        for pid in Array(live.keys) {
            guard let serial = serialOf(pid) else { continue }
            switch name {
            case "notifications":
                rt.background { [self] in adb.shell(serial, 15, Companion.listenerArgs(on)) }
                if !on { removePhoneNotes(pid) }
            case "clipboard" where companionOk.contains(pid):
                if on { clipOn(pid, serial) } else { clipOff(pid) }
            case "vibrate":
                renewLink(pid)        // the companion hears it with the next word
            default:
                break
            }
        }
        if name == "notifications" && !on {
            notifier.removeAllPhoneNotifications()
            forgetAllNotes()
        }
    }

    // ------------------------------------------------------------------ notifications
    func eventsOn(_ phoneId: String, _ serial: String) {
        if events[phoneId] != nil { return }
        var entry: Kept?
        do {
            let proc = try rt.spawn(
                ChildSpec(adb.path, ["-s", serial, "exec-out", "content", "read", "--uri", Companion.eventsUri], adb.env,
                          mergeErrors: false),
                onLine: { [weak self] line in
                    guard let self, let e = entry, self.events[phoneId] === e else { return }
                    self.onEvent(phoneId, line)
                },
                onExit: { [weak self] _ in self?.onEventsEnd(phoneId, entry) })
            let kept = Kept(proc, serial, rt.now)
            entry = kept
            events[phoneId] = kept
        } catch {
            log.write("events: \(error.localizedDescription)")
        }
    }

    func eventsOff(_ phoneId: String) {
        ringerKnown[phoneId] = nil
        volumeKnown[phoneId] = nil
        events.removeValue(forKey: phoneId)?.stop()
    }

    func onEventsEnd(_ phoneId: String, _ entry: Kept?) {
        guard let entry, events[phoneId] === entry, !entry.stopping else { return }
        events[phoneId] = nil
        // it ended by itself with the phone still there (the companion was updated, a hiccup): again in a while
        once(Agent.streamRestart) { [weak self] in
            guard let self, let serial = self.serialOf(phoneId), self.companionOk.contains(phoneId) else { return }
            self.eventsOn(phoneId, serial)
        }
    }

    func onEvent(_ phoneId: String, _ line: String) {
        guard let ev = Companion.parseEvent(line) else { return }
        switch ev.type {
        case "hello", "ringer", "media":
            ringerNow(phoneId, ev.ringer)
            volumeNow(phoneId, ev.volume, ev.volumeMax)
            return
        case "removed":
            if let key = notes.removeValue(forKey: SessionKey(phoneId, ev.key)) {
                notifier.removePhoneNotification(key: key)
                forgetNote(key)
            }
            return
        default:
            break
        }
        if settings.notifications { showNote(phoneId, ev) }
    }

    func showNote(_ phoneId: String, _ ev: PhoneEvent) {
        let key = Agent.noteKey(phoneId, ev.key)
        let icon = Names.validPackage(ev.package) ? places.iconFile(phoneId, ev.package) : ""
        let picture = notePicture(key, ev)
        // the notification's text is plain (no markup to escape, unlike the freedesktop body)
        let summary = ev.title.isEmpty ? ev.app : ev.title
        // one already in the phone's tray when the stream opened (companion 1.0.44) comes quietly; sent again after a
        // reconnect, the same key replaces the one shown
        notifier.showPhoneNotification(key: key, phoneId: phoneId, package: ev.package, app: ev.app, title: summary,
                                       text: ev.text, iconPng: !icon.isEmpty && Files.exists(icon) ? icon : "",
                                       picturePng: picture ?? "", buttons: ev.actions.map { (index: $0.index, title: $0.title) },
                                       quiet: ev.earlier)
        notes[SessionKey(phoneId, ev.key)] = key
        if let old = noteInfo[key]?.picture, old != picture { Files.remove(old) }
        noteOrder.removeAll { $0 == key }
        noteOrder.append(key)
        noteInfo[key] = NoteInfo(phone: phoneId, key: ev.key, package: ev.package, picture: picture)
        while noteOrder.count > Agent.notesKept { forgetNote(noteOrder[0]) }
        noteCountsChanged()
    }

    /// The sender's picture (a contact's photo) as a file the notification can show.
    func notePicture(_ key: String, _ ev: PhoneEvent) -> String? {
        guard let b64 = ev.picture, !b64.isEmpty, let png = Data(base64Encoded: b64), Companion.goodPng(png) else { return nil }
        let path = Paths.join(places.notesDir, key + ".png")
        do {
            try Files.replace(path, png)
        } catch {
            return nil
        }
        return path
    }

    @discardableResult
    func forgetNote(_ key: String) -> NoteInfo? {
        noteOrder.removeAll { $0 == key }
        guard let info = noteInfo.removeValue(forKey: key) else { return nil }
        let ref = SessionKey(info.phone, info.key)
        if notes[ref] == key { notes[ref] = nil }
        if let p = info.picture { Files.remove(p) }
        noteCountsChanged()
        return info
    }

    // ------------------------------------------------------------------ badges
    /// KiteOS sessions.note_counts: how many of the phone's notifications are shown here now, per app.
    public func noteCounts(phoneId: String) -> [String: Int] {
        var counts: [String: Int] = [:]
        for info in noteInfo.values where info.phone == phoneId && Names.validPackage(info.package) {
            counts[info.package, default: 0] += 1
        }
        return counts
    }

    public func addNoteCountsHandler(_ handler: @escaping @MainActor () -> Void) { noteCountsHandlers.append(handler) }

    /// The notes shown changed: the Apps tab and the open windows' Dock icons are told once, after the change (a burst
    /// of earlier notifications is one telling). Nothing is looked at in between.
    func noteCountsChanged() {
        if noteCountsPosted { return }
        noteCountsPosted = true
        rt.post { [weak self] in
            guard let self else { return }
            self.noteCountsPosted = false
            for s in self.sessions.values { self.showBadge(s) }
            for h in self.noteCountsHandlers { h() }
        }
    }

    /// The window app's Dock badge for S's app (not the phone's own screen).
    func showBadge(_ s: Session) {
        guard let frame = s.frame, s.package != Streaming.screen else { return }
        frame.setBadge(NoteBadge.text(noteCounts(phoneId: s.phoneId)[s.package] ?? 0))
    }

    func forgetAllNotes() {
        for key in noteOrder { forgetNote(key) }
        notes = [:]
    }

    func removePhoneNotes(_ phoneId: String) {
        for (ref, key) in notes where ref.phone == phoneId {
            notifier.removePhoneNotification(key: key)
            forgetNote(key)
        }
    }

    /// A click on the notification: the app opens here (KiteOS ActionInvoked "default").
    func onNoteActivated(_ key: String) {
        guard let info = noteInfo[key], !info.package.isEmpty,
              reg.apps(info.phone).contains(where: { $0.package == info.package }) else { return }
        do {
            try launchAppChecked(info.phone, info.package)
        } catch {
            log.write("open: \((error as? PhoneError)?.message ?? error.localizedDescription)")
        }
    }

    /// A notification's button: the phone's button is pressed (KiteOS "press-N").
    func onNoteButton(_ key: String, _ index: Int) {
        guard let info = noteInfo[key], let serial = serialOf(info.phone) else { return }
        let args = Companion.pressArgs(info.key, index)
        rt.background { [self] in adb.shell(serial, 15, args) }
    }

    /// Dismissed by the person: gone from the phone too (KiteOS NotificationClosed reason 2).
    func onNoteDismissed(_ key: String) {
        guard let info = noteInfo[key] else { return }
        if let serial = serialOf(info.phone) {
            let args = Companion.dismissArgs(info.key)
            rt.background { [self] in adb.shell(serial, 15, args) }
        }
        forgetNote(key)
    }

    // ------------------------------------------------------------------ clipboard
    func clipOn(_ phoneId: String, _ serial: String) {
        if clips[phoneId] != nil { return }
        var entry: Kept?
        do {
            let proc = try rt.spawn(
                ChildSpec(adb.path, ["-s", serial, "shell", "-T", Companion.clipCommand], adb.env, stdin: true,
                          mergeErrors: false),
                onLine: { [weak self] line in
                    guard let self, let e = entry, self.clips[phoneId] === e else { return }
                    self.onClipLine(e, line)
                },
                onExit: { [weak self] _ in self?.onClipEnd(phoneId, entry) })
            let kept = Kept(proc, serial, rt.now)
            entry = kept
            clips[phoneId] = kept
        } catch {
            log.write("clipboard: \(error.localizedDescription)")
            return
        }
        clipWatchOn()
    }

    func clipOff(_ phoneId: String) {
        clips.removeValue(forKey: phoneId)?.stop()
        if clips.isEmpty { clipWatchOff() }
    }

    func onClipEnd(_ phoneId: String, _ entry: Kept?) {
        guard let entry, clips[phoneId] === entry, !entry.stopping else { return }
        clips[phoneId] = nil
        if clips.isEmpty { clipWatchOff() }
        once(Agent.streamRestart) { [weak self] in
            guard let self, let serial = self.serialOf(phoneId), self.companionOk.contains(phoneId),
                  self.settings.clipboard else { return }
            self.clipOn(phoneId, serial)
        }
    }

    func onClipLine(_ entry: Kept, _ line: String) {
        guard let what = Companion.parseClipLine(line) else { return }
        if what.kind == "ready" {
            entry.ready = true
        } else if what.kind == "clip", let text = what.value, text != clipLast {
            // the phone copied: here too (setText is not raised back as onCopied)
            clipLast = text
            clipboard.setText(text)
        }
    }

    func clipWatchOn() {
        if clipWatching { return }
        clipboard.start()
        clipWatching = true
    }

    func clipWatchOff() {
        if clipWatching {
            clipWatching = false
            clipboard.stop()
        }
        cancelTimer(&clipPending)
        clipPendingText = nil
    }

    /// KiteOS on_local_clip: text copied here goes to the phone CLIP_SETTLE_MS later (several changes in a row send
    /// only the last). A password manager's copy is not raised at all (ClipboardHost).
    func onLocalClip(_ text: String) {
        if !clipWatching || text.isEmpty || text == clipLast { return }
        cancelTimer(&clipPending)
        clipPendingText = text
        clipPending = later(Agent.clipSettle) { [weak self] in
            guard let self else { return false }
            self.clipPending = 0
            let t = self.clipPendingText
            self.clipPendingText = nil
            guard let t, t != self.clipLast else { return false }
            self.clipLast = t
            guard let line = Companion.clipLine(t) else { return false }
            for c in self.clips.values {
                let proc = c.proc
                self.rt.background { _ = proc.write(line) }
            }
            return false
        }
    }

    // ------------------------------------------------------------------ managed sleep
    /// Managed sleep (owner, 2026-12-14; Windows Extras.cs ScreenOn): while the phone is connected it never really
    /// sleeps. ScreenBridge, one idle `adb shell` per phone, turns every sleep Android would take (its screen
    /// timeout, the power button) into a locked phone with its panel off that stays awake, so the windows here keep
    /// working. To the owner it is the phone's usual screen timeout. The phone goes dark as soon as the bridge is up.
    /// Only while the phone is linked (the companion's service is on: it holds the screen while the phone is dark).
    func screenOn(_ phoneId: String, _ serial: String) {
        if screenBridges[phoneId] != nil { return }
        var entry: Kept?
        do {
            let proc = try rt.spawn(
                ChildSpec(adb.path, ["-s", serial, "shell", "-T", Companion.screenCommand], adb.env, stdin: true,
                          mergeErrors: false),
                onLine: { [weak self] line in
                    guard let self, let e = entry, self.screenBridges[phoneId] === e else { return }
                    self.onScreenLine(phoneId, e, line)
                },
                onExit: { [weak self] _ in self?.onScreenEnd(phoneId, entry) })
            let kept = Kept(proc, serial, rt.now)
            entry = kept
            screenBridges[phoneId] = kept
        } catch {
            log.write("screen: \(error.localizedDescription)")
        }
    }

    /// The phone is let go: a dark phone sleeps for real (the bridge does it on END), then the bridge goes.
    /// LET_GO false: only the bridge goes (the connection moved; the next one's bridge carries on).
    func screenOff(_ phoneId: String, letGo: Bool = true) {
        if letGo { darkPhones.remove(phoneId) }
        guard let entry = screenBridges.removeValue(forKey: phoneId) else { return }
        entry.stopping = true
        if !letGo {
            entry.stop()
            return
        }
        // written at once (a pipe write): on the way out adb's server is stopped soon after
        _ = entry.proc.write(Companion.screenEnd)
        once(Agent.screenEndGrace) { entry.stop() }
    }

    /// Tell ScreenBridge DARK or LIGHT (a phone without one, or one not ready yet: nothing). A few bytes to a pipe
    /// the bridge always reads, written here so the words arrive in the order they were said.
    func screenSay(_ phoneId: String, _ word: String) {
        guard let entry = screenBridges[phoneId], entry.ready else { return }
        _ = entry.proc.write(word)
    }

    /// The phone's sleep is ScreenBridge's: a window's own "screen off" is not asked for.
    func managed(_ phoneId: String) -> Bool { screenBridges[phoneId] != nil }

    func onScreenLine(_ phoneId: String, _ entry: Kept, _ line: String) {
        guard let what = Companion.parseScreenLine(line) else { return }
        switch what.kind {
        case "ready":
            entry.ready = true
            // dark at once when the Mac connects (owner, 2026-12-14), unless its own screen is shown here
            if sessions[SessionKey(phoneId, Streaming.screen)] == nil { screenSay(phoneId, Companion.screenDark) }
        case "dark":
            if darkPhones.insert(phoneId).inserted { renewLink(phoneId) }   // the companion holds the screen while dark
        case "light":
            if darkPhones.remove(phoneId) != nil { renewLink(phoneId) }
        case "error":
            log.write("screen: \(what.value ?? "")")
        default:
            break
        }
    }

    func onScreenEnd(_ phoneId: String, _ entry: Kept?) {
        guard let entry, screenBridges[phoneId] === entry, !entry.stopping else { return }
        screenBridges[phoneId] = nil
        // it ended by itself with the phone still there: not dark any more, and again in a while
        if darkPhones.remove(phoneId) != nil { renewLink(phoneId) }
        once(Agent.streamRestart) { [weak self] in
            guard let self, let serial = self.serialOf(phoneId), self.companionOk.contains(phoneId),
                  self.linked[phoneId] != nil else { return }
            self.screenOn(phoneId, serial)
        }
    }

    // ------------------------------------------------------------------ ringer
    /// KiteOS ringer_now: the phone said its ringer: in the status the Phone window reads, at once.
    func ringerNow(_ phoneId: String, _ mode: String?) {
        guard let mode, !mode.isEmpty else { return }
        ringerKnown[phoneId] = mode
        if var known = status[phoneId], let phone = known.phone, phone.ringer != mode {
            known.phone?.ringer = mode
            status[phoneId] = known
            changed()
        }
    }

    // ------------------------------------------------------------------ media volume
    /// The phone said its media volume (Windows 1.0.9: the volume from KiteOS Phone).
    func volumeNow(_ phoneId: String, _ level: Int?, _ max: Int?) {
        guard let l = level, let m = max, m > 0 else { return }
        let now = (level: Swift.min(Swift.max(l, 0), m), max: m)
        if let was = volumeKnown[phoneId], was == now { return }
        volumeKnown[phoneId] = now
        changed()
    }

    /// The slider: the phone's media volume, now, while phone windows are open too (the level from before they
    /// opened still comes back when they close).
    public func setVolume(phoneId: String, level: Int) { reporting { try setVolumeChecked(phoneId, level) } }

    func setVolumeChecked(_ phoneId: String, _ level: Int) throws {
        touch()
        try needPhone(phoneId)
        guard let serial = serialOf(phoneId) else { throw PhoneError("NotConnected", "The phone is not connected.") }
        guard let known = volumeKnown[phoneId] else { throw PhoneError("NoVolume", "The phone has not said its volume yet.") }
        let level = min(max(level, 0), known.max)
        volumeKnown[phoneId] = (level, known.max)
        changed()
        rt.background { [self] in
            let r = adb.shell(serial, 15, Companion.volumeArgs(level))
            if !r.ok || !r.out.contains("result=1") {
                rt.post { [self] in say("error", "The phone did not change its volume.") }
            }
        }
    }

    public func setRinger(phoneId: String, mode: String) { reporting { try setRingerChecked(phoneId, mode) } }

    func setRingerChecked(_ phoneId: String, _ mode: String) throws {
        touch()
        try needPhone(phoneId)
        guard let serial = serialOf(phoneId) else { throw PhoneError("NotConnected", "The phone is not connected.") }
        guard let args = Companion.ringerArgs(mode) else { throw PhoneError("BadMode", "Ring, vibrate or silent.") }
        status[phoneId]?.time = -Double.infinity
        rt.background { [self] in
            let r = adb.shell(serial, 15, args)
            if !r.ok || (r.out + r.err).contains("rror") {
                rt.post { [self] in say("error", "The phone did not change its ringer.") }
            }
            // read the phone again, so the Phone window shows what it is now
            statusWorker(phoneId, serial, false)
        }
    }
}
