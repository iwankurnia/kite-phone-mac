// Ports of KiteOS test_phone_agent.py (and the agent parts of test_phone_extras.py; Windows tests/AgentTests.cs)
// with a fake adb and a runtime that runs everything at once: which phone is which, USB before Wi-Fi, one phone at a
// time, what launchApp refuses, pairing, forgetting and going dormant when idle, the window flow (our own frames
// here: a StreamRequest where Windows had scrcpy's command line), notifications, clipboard, volume.
import Foundation
import KitePhoneCore
import Testing
@testable import KitePhoneAgent

@MainActor @Suite struct AgentTests {
    @Test func managedSleepBridge() throws {
        // owner, 2026-12-14: connected, the phone never really sleeps; ScreenBridge darkens it on connect, the
        // companion holds the screen only while it is dark, and a dark phone sleeps for real when let go
        let r = Rig()
        r.adb.props["AQ1"] = ["AQ1SERIAL", "SH-M30", "17", ""]
        r.adb.answers["shell pm list packages --show-versioncode"] =
            AdbResult(0, "package:\(Companion.package) versionCode:\(Companion.minVersion)\n")
        r.agent.onDevices([Rig.dev("AQ1")])
        #expect(r.rt.running("ScreenBridge").isEmpty, "not before the companion's service is on")
        r.adb.reads[Companion.stateUri] = Data(#"{"lock":true,"auto_connect":true}"#.utf8)
        r.rt.fire(Agent.linkRenew)                                         // asked again: linked now
        #expect(r.rt.running("ScreenBridge").count == 1)
        let bridge = try #require(r.rt.running("ScreenBridge").first)
        #expect(bridge.args.hasPrefix("-s AQ1 shell -T ") && bridge.args.contains("app_process"))
        #expect(bridge.spec.stdin)
        #expect(r.adb.called("--ez managed_sleep true --ez dark false"))
        bridge.line("READY")
        #expect(bridge.written == [Companion.screenDark])                  // dark at once on connect
        #expect(r.agent.managed("aq1serial"))
        bridge.line("DARK")
        #expect(r.adb.called("--ez dark true"), "the companion holds the screen while dark")
        let lit = r.adb.calls.filter { $0.contains("--ez dark false") }.count
        bridge.line("LIGHT")                                               // the power button on the dark phone
        #expect(r.adb.calls.filter { $0.contains("--ez dark false") }.count == lit + 1, "lit: the phone is Android's")
        bridge.line("ERROR panel nope")                                    // logged, nothing else
        bridge.line("DEBUG display on=true")
        #expect(bridge.written == [Companion.screenDark])
        r.agent.onDevices([])                                              // the phone went
        #expect(bridge.written.last == Companion.screenEnd)
        #expect(!r.agent.managed("aq1serial") && !bridge.stopped)
        r.rt.fire(Agent.screenEndGrace)                                    // time to sleep for real, then it goes
        #expect(bridge.stopped)
    }

    @Test func managedSleepMovesWithTheConnectionAndComesBack() throws {
        let r = Rig.linked("192.168.1.5:4000")
        r.adb.props["AQ1"] = ["AQ1SERIAL", "SH-M30", "17", ""]
        let first = try #require(r.rt.running("ScreenBridge").first)
        #expect(first.args.hasPrefix("-s 192.168.1.5:4000 "))
        first.line("READY")
        first.line("DARK")
        r.agent.onDevices([Rig.dev("192.168.1.5:4000"), Rig.dev("AQ1")])   // plugged in: the connection moves
        #expect(first.stopped && !first.written.contains(Companion.screenEnd), "moved, not let go: no END")
        let second = try #require(r.rt.running("ScreenBridge").first)
        #expect(second !== first && second.args.hasPrefix("-s AQ1 "))
        #expect(r.agent.darkPhones.contains("aq1serial"))
        // it ended by itself with the phone still there: not dark any more, and again after a while
        second.end(1)
        #expect(!r.agent.managed("aq1serial") && !r.agent.darkPhones.contains("aq1serial"))
        #expect(r.rt.running("ScreenBridge").filter { $0 !== first && $0 !== second }.isEmpty)
        r.rt.fire(Agent.streamRestart)
        #expect(r.rt.running("ScreenBridge").filter { $0 !== first && $0 !== second }.count == 1)
        r.agent.shutdown()
    }

    @Test func managedSleepAroundTheWindows() async throws {
        let r = Rig.linked()
        let bridge = try #require(r.rt.running("ScreenBridge").first)
        try r.agent.setSetting("screen_off", true)
        try await r.agent.mirrorScreen(phoneId: "aq1serial")
        bridge.line("READY")                                  // its own screen is shown here: not dark at once
        #expect(bridge.written.isEmpty)
        #expect(r.frames.opened.last?.screenOff == false)     // the panel is ScreenBridge's, not the window's
        r.agent.closeApp(phoneId: "aq1serial", package: "screen")
        #expect(bridge.written == [Companion.screenDark])     // locked and dark again
        // a protected video goes to the phone's own screen (lit) and comes back (dark)
        try await r.agent.launchApp(phoneId: "aq1serial", package: "com.ss.android.ugc.trill")
        #expect(r.frames.opened.last?.screenOff == false)
        let logcat = try #require(r.rt.running("logcat").first)
        r.adb.answers["shell dumpsys input"] = AdbResult(0, Fixture.text("dumpsys-input-protected.txt"))
        let drop = "W/InputDispatcher( 2666): Dropping MOTION event targeting f9af83d com.ss.android.ugc.trill/com.ss.android.ugc.aweme.splash.SplashActivity as requested by the input configuration {DROP_INPUT | SENSITIVE_FOR_PRIVACY}"
        logcat.line(drop)                     // the first line is an old one (-T 1)
        logcat.line(drop)
        #expect(bridge.written.last == Companion.screenLight)
        r.adb.answers["shell dumpsys input"] = AdbResult(0, Fixture.text("dumpsys-input-protected.txt")
            .replacingOccurrences(of: "DROP_INPUT | SENSITIVE_FOR_PRIVACY", with: "0x0"))
        r.rt.fire(Agent.onPhoneCheck)
        #expect(bridge.written == [Companion.screenDark, Companion.screenLight, Companion.screenDark])
        r.agent.shutdown()
        #expect(bridge.written.last == Companion.screenEnd)
    }

    @Test func secondPhoneIsPairedButNotTakenIntoUse() {
        // owner, 2026-12-08: several phones, one connected at a time
        let r = Rig()
        r.adb.props["AQ1"] = ["AQ1SERIAL", "SH-M30", "17", "Iwan's AQUOS"]
        r.adb.props["INF"] = ["INFSERIAL9", "X6731", "16", "null"]
        let a = r.agent
        a.onDevices([Rig.dev("AQ1")])
        #expect(a.reg.allIds == ["aq1serial"])
        #expect(a.activePhone() == "aq1serial")
        #expect(a.reg.nameOf("aq1serial") == "Iwan's AQUOS")
        #expect(a.live["aq1serial"] == Live("AQ1", "device", false))
        a.onDevices([Rig.dev("AQ1"), Rig.dev("INF")])
        #expect(a.reg.allIds.sorted() == ["aq1serial", "infserial9"])       // remembered
        #expect(Array(a.live.keys) == ["aq1serial"])                         // not in use
        #expect(r.lastMessage.contains("paired too"))
        #expect(r.notifier.toasts.last?.contains("paired too") == true)
        let st = a.state.phones
        #expect(st.map(\.id) == ["aq1serial", "infserial9"])
        #expect(st[0].active && !st[1].active)
        #expect(r.loginItem.isOn)                                            // a phone is paired: open at login
    }

    @Test func usbBeatsWifiAndOffline() {
        let r = Rig()
        r.adb.props["AQ1"] = ["AQ1SERIAL", "SH-M30", "17", ""]
        r.adb.props["192.168.1.5:4000"] = ["AQ1SERIAL", "SH-M30", "17", ""]
        let a = r.agent
        a.onDevices([Rig.dev("192.168.1.5:4000")])
        #expect(a.live["aq1serial"]?.wifi == true)
        a.onDevices([Rig.dev("192.168.1.5:4000"), Rig.dev("AQ1")])
        #expect(a.live["aq1serial"]?.serial == "AQ1")
        a.onDevices([Rig.dev("192.168.1.5:4000"), Rig.dev("AQ1", "offline")])
        #expect(a.live["aq1serial"]?.serial == "192.168.1.5:4000")
        #expect(a.reg.nameOf("aq1serial") == "SH-M30")       // no device name: the model
        // Wi-Fi preferred: it wins over a working cable
        try? a.setSetting("prefer_cable", false)
        a.onDevices([Rig.dev("192.168.1.5:4000"), Rig.dev("AQ1")])
        #expect(a.live["aq1serial"]?.serial == "192.168.1.5:4000")
        a.onDevices([])
        #expect(a.serialOf("aq1serial") == nil)
        #expect(a.state.phones[0].state == "away")
    }

    @Test func unauthorizedAndPermissionsNotes() {
        let r = Rig()
        let a = r.agent
        a.onDevices([Rig.dev("NEW", "unauthorized"), Rig.dev("USB2", "no-permissions")])
        #expect(a.unknown == ["NEW": "unauthorized", "USB2": "no-permissions"])
        #expect(a.state.other.map(\.why) == ["unauthorized", "no-permissions"])
        #expect(a.reg.count == 0)
        r.adb.props["NEW"] = ["NEWSERIAL1", "X6731", "16", ""]   // allowed on the phone: now it is asked who it is
        a.onDevices([Rig.dev("NEW")])
        #expect(a.reg.allIds == ["newserial1"])
        #expect(a.unknown.isEmpty)
    }

    @Test func phoneThatWentAwayWhileAsked() {
        let r = Rig()
        r.agent.onDevices([Rig.dev("GONE")])     // getprop fails: not registered, asked again next time
        #expect(r.agent.reg.count == 0)
        r.adb.props["GONE"] = ["GONESERIAL", "M", "16", ""]
        r.agent.onDevices([Rig.dev("GONE")])
        #expect(r.agent.reg.allIds == ["goneserial"])
    }

    @Test func launchRules() async throws {
        let r = Rig()
        let a = r.agent
        #expect(await phoneError { try await a.launchApp(phoneId: "nobody", package: "com.x") } == "NoPhone")
        #expect(await phoneError { try await a.launchApp(phoneId: "../x", package: "com.x") } == "NoPhone")
        r.adb.props["AQ1"] = ["AQ1SERIAL", "SH-M30", "17", ""]
        a.onDevices([Rig.dev("AQ1")])
        #expect(await phoneError { try await a.launchApp(phoneId: "aq1serial", package: "../../bin/sh") } == "BadPackage")
        try a.reg.saveApps("aq1serial", [AppRecord("com.whatsapp", "WhatsApp")], "scrcpy")
        try await a.launchApp(phoneId: "aq1serial", package: "com.whatsapp")
        // the window opens at once with its stream request; the sound has its own headless scrcpy
        #expect(r.frames.opened.count == 1)
        let req = r.frames.opened[0]
        #expect(req.title == "WhatsApp")
        #expect(req.appId == "phone.aq1serial.com.whatsapp")
        #expect(req.package == "com.whatsapp" && req.startApp == "com.whatsapp")
        #expect(req.serial == "AQ1" && req.adbPath == "/fake/adb" && req.serverPath == "/fake/scrcpy-server")
        #expect(req.serverVersion == Paths.scrcpyVersion)
        #expect(req.adbEnvironment["ANDROID_ADB_SERVER_PORT"] == "5039")
        #expect(req.flex && req.maxSize == Streaming.flexMaxSize && req.showFit && !req.fitIsPhone)
        #expect(req.maxFps == 60 && req.videoBitRate == 16_000_000 && req.videoBufferMs == 0)   // a cable
        #expect(req.codecOptions == Streaming.encoderOptions)
        #expect(r.rt.running("--no-video").count == 1)
        #expect(r.adb.called("input keyevent KEYCODE_WAKEUP"))
        try await a.launchApp(phoneId: "aq1serial", package: "com.whatsapp")
        #expect(r.frames.opened.count == 1)                       // no second window
        #expect(r.frames.frames[0].activated == 1)
        try await a.launchApp(phoneId: "aq1serial", package: "com.android.settings")
        #expect(r.frames.opened.count == 2)
        #expect(r.rt.running("--no-video").count == 1)              // sound once
        #expect(r.rt.running("logcat").count == 1)                  // protected videos watched while apps are open
        #expect(a.state.sessions.map(\.package) == ["com.whatsapp", "com.android.settings"])
        // not connected: the launch waits for the phone instead of failing
        a.onDevices([])
        try await a.launchApp(phoneId: "aq1serial", package: "com.other")
        #expect(a.waiting[SessionKey("aq1serial", "com.other")] != nil && a.busy())
        a.onDevices([Rig.dev("AQ1")])
        #expect(a.waiting.isEmpty)
        #expect(r.frames.opened.last?.startApp == "com.other")
        // ... and gives up with a message (a notification too) when it does not come
        a.onDevices([])
        try await a.launchApp(phoneId: "aq1serial", package: "com.late")
        a.giveUpWaiting(SessionKey("aq1serial", "com.late"))
        #expect(a.waiting.isEmpty)
        #expect(r.lastMessage.contains("not connected"))
        #expect(r.notifier.toasts.last?.contains("not connected") == true)
        // the link off: refused
        try a.setSetting("link", false)
        #expect(await phoneError { try await a.launchApp(phoneId: "aq1serial", package: "com.x") } == "LinkOff")
    }

    @Test func quickFailureIsRetriedOnce() async throws {
        let r = Rig.connected()
        let a = r.agent
        r.adb.props["AQ1"] = ["AQ1SERIAL", "SH-M30", "17", ""]
        try await a.launchApp(phoneId: "aq1serial", package: "com.x")
        let frame = try #require(r.frames.frames.last)
        frame.ends("ERROR: encoder refused")
        // first again without the encoder settings (a phone may refuse them), in the same window
        #expect(frame.restarts.count == 1 && frame.restarts[0].codecOptions == "" && frame.restarts[0].startApp == "com.x")
        #expect(a.sessions[SessionKey("aq1serial", "com.x")] != nil)
        frame.ends()
        #expect(frame.restarts.count == 2 && frame.restarts[1].startApp == "+com.x")
        frame.ends("ERROR: Could not find any ADB device")     // the second quick failure is shown
        #expect(a.sessions[SessionKey("aq1serial", "com.x")] == nil)
        #expect(r.messages.last?.kind == "error" && r.lastMessage.contains("not connected"))
        #expect(frame.closed, "the frame closes with its stream")
        #expect(r.frames.opened.count == 1)
        // closed by the person: no message, closed on the phone too
        try await a.launchApp(phoneId: "aq1serial", package: "com.y")
        let n = r.messages.count
        r.frames.frames.last?.userCloses()
        #expect(r.messages.count == n)
        #expect(a.sessions[SessionKey("aq1serial", "com.y")] == nil)
        #expect(r.adb.called("am stack remove"))
        #expect(r.rt.running("logcat").isEmpty)                  // no app window left
    }

    @Test func h265FallsBackToH264AndIsSaved() async throws {
        let r = Rig.connected()
        r.agent.reg.setCodec("aq1serial", "h265")
        try await r.agent.launchApp(phoneId: "aq1serial", package: "com.x")
        let f = try #require(r.frames.frames.last)
        #expect(f.request.videoCodec == "h265")
        f.ends()
        f.ends()
        #expect(f.restarts.last?.videoCodec == "h264")
        #expect(r.agent.reg.get("aq1serial")?.codec == "h264")
    }

    @Test func lateEndIsNotRetried() async throws {
        let r = Rig.connected()
        try await r.agent.launchApp(phoneId: "aq1serial", package: "com.x")
        let f = try #require(r.frames.frames.last)
        f.onFps?(42)
        #expect(r.agent.phoneStatus(phoneId: "aq1serial") == nil || r.agent.streamFps("aq1serial") == 42)
        r.rt.clockValue += 60                    // after QUICK_FAIL: shown at once
        f.ends("ERROR: Server died", started: true)
        #expect(f.restarts.isEmpty)
        #expect(r.lastMessage == "com.x: Server died")
    }

    @Test func pairing() async throws {
        let r = Rig()
        let a = r.agent
        let run = PairingRun("kiteos-abc", "x", "waiting")
        a.pairing = run
        r.adb.mdnsList = [MdnsService("kiteos-abc", "_adb-tls-pairing._tcp", "192.168.1.5:37000"),
                          MdnsService("adb-AQ1-xyz", "_adb-tls-connect._tcp", "192.168.1.5:41000")]
        r.adb.pairAnswer = "adb-AQ1-xyz"
        r.adb.answers["shell pm list packages --show-versioncode"] = AdbResult(0, "package:org.kiteos.phone.companion versionCode:\(Companion.minVersion)\n")
        a.pairWorker("kiteos-abc", "secret12", run)
        #expect(r.adb.called("pair 192.168.1.5:37000 secret12"))
        #expect(r.adb.connected == ["192.168.1.5:41000"])
        #expect(run.status == "connecting" && run.guid == "adb-AQ1-xyz")
        r.adb.props["adb-AQ1-xyz._adb-tls-connect._tcp"] = ["AQ1SERIAL", "SH-M30", "17", ""]
        a.onDevices([Rig.dev("adb-AQ1-xyz._adb-tls-connect._tcp")])
        #expect(run.status == "done")
        #expect(r.messages.contains { $0.kind == "paired" && $0.text == "SH-M30" })
        #expect(a.reg.get("aq1serial")?.guid == "adb-AQ1-xyz")
        // the first pairing opens the companion's setup on the phone
        #expect(r.adb.called(".SetupActivity"))
        // another phone may be paired now (several phones, one in use)
        let payload = try await a.startPairing()
        #expect(payload.hasPrefix("WIFI:T:ADB;S:kiteos-"))
        #expect(a.state.pairing?.payload == payload)
        a.cancelPairing()
        #expect(a.pairing == nil)
    }

    @Test func pairingRefusedAndTypedCodes() async {
        let r = Rig()
        let a = r.agent
        let run = PairingRun("kiteos-q", "x", "waiting")
        a.pairing = run
        r.adb.mdnsList = [MdnsService("kiteos-q", "_adb-tls-pairing._tcp", "10.0.0.2:1")]
        a.pairWorker("kiteos-q", "pw", run)
        #expect(run.status == "failed" && run.error.contains("refused"))
        #expect(await phoneError { try await a.pairWithCode(address: "10.0.0.2", code: "123456") } == "BadAddress")
        #expect(await phoneError { try await a.pairWithCode(address: "10.0.0.2:5", code: "12345") } == "BadCode")
        #expect(await phoneError { try await a.pairWithCode(address: "10.0.0.2:5", code: "12a456") } == "BadCode")
        #expect(await phoneError { try await a.connectAddress("host:5555") } == "BadAddress")
    }

    @Test func pairingNotFoundAfterTwoMinutes() {
        let r = Rig()
        let run = PairingRun("kiteos-n", "x", "waiting")
        r.agent.pairing = run
        r.agent.pairWorker("kiteos-n", "pw", run)        // the fake clock moves a second a look
        #expect(run.status == "failed" && run.error.contains("not found"))
        #expect(r.adb.calls.filter { $0 == "mdns services" }.count == 120)
    }

    @Test func pairingCancelledStopsLooking() {
        let r = Rig()
        let run = PairingRun("kiteos-z", "x", "waiting")
        run.cancel.cancel()
        r.agent.pairWorker("kiteos-z", "pw", run)
        #expect(!r.adb.called("pair "))
    }

    @Test func connectByAddressSaysSo() async throws {
        let r = Rig()
        try await r.agent.connectAddress("192.168.1.20:41234")
        #expect(r.adb.connected == ["192.168.1.20:41234"])
        #expect(r.lastMessage == "Connected.")
    }

    @Test func forgetAndDormantWhenIdle() {
        let r = Rig()
        r.adb.props["192.168.1.5:4000"] = ["AQ1SERIAL", "SH-M30", "17", ""]
        let a = r.agent
        a.onDevices([Rig.dev("192.168.1.5:4000")])
        a.forget(phoneId: "aq1serial")
        #expect(a.reg.count == 0)
        #expect(r.adb.called("disconnect 192.168.1.5:4000"))
        #expect(r.lastMessage.contains("Revoke"))
        #expect(!r.loginItem.isOn)                       // nothing paired: nothing to open at login for
        // idle: nothing open and no call for longer than the limit -> dormant (the menu-bar instance stays)
        a.lastCall = r.rt.now - Agent.idleSeconds - 1
        #expect(a.checkIdle())
        #expect(a.dormant)
    }

    @Test func idleWaitsForWindowsAndSavingIsQuicker() async throws {
        let r = Rig.connected()
        let a = r.agent
        try await a.launchApp(phoneId: "aq1serial", package: "com.x")
        try a.setSetting("link", false)       // the link off: nothing watched; only a window would keep it busy
        #expect(a.sessions.isEmpty, "the link off closes the windows")
        #expect(a.waiting.isEmpty)
        #expect(a.pairing == nil)
        #expect(!a.busy())
        let r2 = Rig()
        r2.power.change("saving")
        r2.agent.lastCall = r2.rt.now - Agent.idleSaving - 1
        r2.agent.checkIdle()
        #expect(r2.agent.dormant)
        let r3 = Rig()
        r3.agent.lastCall = r3.rt.now - Agent.idleSaving - 1
        r3.agent.checkIdle()
        #expect(!r3.agent.dormant)                  // not saving: five minutes
    }

    @Test func agentStaysWhileAPhoneIsPaired() {
        let r = Rig.connected()
        r.agent.lastCall = r.rt.now - 10 * Agent.idleSeconds
        r.agent.checkIdle()
        #expect(!r.agent.dormant)
    }

    @Test func listAppsFromTheRegistry() throws {
        let r = Rig.connected()
        try r.agent.reg.saveApps("aq1serial", [AppRecord("com.b", "Beta"), AppRecord("com.a", "alpha")], "scrcpy")
        let apps = r.agent.listApps(phoneId: "aq1serial")
        #expect(apps.map(\.package) == ["com.a", "com.b"])
        #expect(apps[0].icon == "")
        #expect(r.agent.listApps(phoneId: "nobody").isEmpty)
    }

    @Test func appsReadFromTheCompanionWithIcons() throws {
        let r = Rig()
        r.adb.props["AQ1"] = ["AQ1SERIAL", "SH-M30", "17", ""]
        r.adb.answers["shell pm list packages --show-versioncode"] = AdbResult(0, "package:org.kiteos.phone.companion versionCode:\(Companion.minVersion)\n")
        r.adb.reads[Companion.catalogUri] = Data(#"{"version":1,"apps":[{"package":"com.whatsapp","label":"WhatsApp","icon_hash":"h1"}]}"#.utf8)
        let png = Data(Companion.pngMagic + [UInt8](repeating: 1, count: 20))
        var bundle = Data([0, 0, 0, 12]) + Data("com.whatsapp".utf8)
        bundle += Data([0, 0, 0, UInt8(png.count)]) + png
        r.adb.reads[Companion.iconsUri(["com.whatsapp"])] = bundle
        r.agent.onDevices([Rig.dev("AQ1")])
        let apps = r.agent.listApps(phoneId: "aq1serial")
        #expect(apps.map(\.label) == ["WhatsApp"])
        #expect(apps[0].iconHash == "h1" && apps[0].icon.hasSuffix("com.whatsapp.png"))
        #expect(r.adb.called("pm grant org.kiteos.phone.companion android.permission.WRITE_SECURE_SETTINGS"))
        // the companion is new enough: its events stream runs (notifications, ringer)
        #expect(r.rt.running(Companion.eventsUri).count == 1)
        #expect(r.rt.running(Companion.clipCommand).count == 1)
        #expect(r.clipboard.watching)
    }

    @Test func oldCompanionIsInstalled() {
        let r = Rig()
        r.adb.answers["shell pm list packages --show-versioncode"] = AdbResult(0, "package:org.kiteos.phone.companion versionCode:28\n")
        let apk = Paths.join(r.places.home, "companion.apk")
        FileManager.default.createFile(atPath: apk, contents: Data("apk".utf8))
        let tools = AgentTools(adb: "/fake/adb", scrcpy: "/fake/scrcpy", scrcpyServer: "/fake/scrcpy-server",
                               companionApk: apk, installed: { true })
        let a = Agent(frames: r.frames, notifier: r.notifier, clipboard: r.clipboard, power: r.power,
                      loginItem: r.loginItem, adb: r.adb, runtime: r.rt, places: r.places, tools: tools)
        r.adb.answers["install -r"] = AdbResult(0, "Success\n")
        #expect(a.ensureCompanion("AQ1"))
        #expect(r.adb.called("AQ1|install -r \(apk)"))
    }

    @Test func settingsAreKept() throws {
        let r = Rig.connected()
        try r.agent.setSetting("screen_off", true)
        #expect(SettingsStore.load(r.places.settingsFile).screenOff)
        #expect(r.agent.state.settings.screenOff)
        try r.agent.setSetting("start_at_login", false)
        #expect(!r.loginItem.isOn)
        try r.agent.setSetting("start_at_login", true)
        #expect(r.loginItem.isOn)
        #expect(throws: PhoneError("BadSetting", "No setting called evil.")) { try r.agent.setSetting("evil", true) }
        // sound off: the sound-only scrcpy stops; on again: it starts
        #expect(r.rt.running("--no-video").count == 1)
        try r.agent.setSetting("sound", false)
        #expect(r.rt.running("--no-video").isEmpty)
        try r.agent.setSetting("sound", true)
        #expect(r.rt.running("--no-video").count == 1)
    }

    @Test func loginItemFollowsThePairedPhone() {
        // a paired phone, the setting on: the login item is put on at start
        let paired = Rig()
        paired.agent.reg.add("p1", "Phone", "S1", "16")
        paired.agent.start()
        #expect(paired.loginItem.isOn)
        paired.agent.shutdown()

        // switched off by the user: left off
        let off = Rig()
        off.agent.reg.add("p1", "Phone", "S1", "16")
        try? off.agent.setSetting("start_at_login", false)
        off.agent.start()
        #expect(!off.loginItem.isOn)
        off.agent.shutdown()

        // no phone paired: nothing to start for
        let none = Rig()
        none.agent.start()
        #expect(!none.loginItem.isOn)
        #expect(none.rt.children.isEmpty)               // nothing tracked either
        none.agent.shutdown()
    }

    @Test func startTracksAPairedPhone() {
        let r = Rig()
        r.agent.reg.add("aq1serial", "Phone", "AQ1", "16")
        r.agent.start()
        let tracker = r.rt.running("track-devices")
        #expect(tracker.count == 1 && tracker[0].spec.raw)
        r.adb.props["AQ1"] = ["AQ1SERIAL", "SH-M30", "17", ""]
        let block = "AQ1\tdevice usb:1-2\n"
        tracker[0].line(String(format: "%04x", block.utf8.count) + block)
        #expect(r.agent.serialOf("aq1serial") == "AQ1")
        r.agent.shutdown()
        #expect(tracker[0].stopped)
        #expect(r.adb.called("kill-server"))
    }

    @Test func fitSwitchReopensTheAppTheOtherWay() async throws {
        let r = Rig.connected()
        r.agent.reg.setScreen("aq1serial", [1080, 2400, 420])
        let a = r.agent
        try await a.launchApp(phoneId: "aq1serial", package: "com.zhiliaoapp.musically")
        let first = try #require(r.frames.frames.last)
        #expect(first.request.flex)
        first.pressFit()                                   // the title bar's Fit button
        #expect(SettingsStore.keptPhoneSize(r.places.fitFile).contains("com.zhiliaoapp.musically"))
        #expect(first.closed && first.fit == true)
        let second = try #require(r.frames.frames.last)
        #expect(second !== first)
        #expect(!second.request.flex && second.request.fitIsPhone)
        #expect(second.request.displayWidth == 1080 && second.request.displayHeight == 2400 && second.request.displayDpi == 420)
        #expect(second.request.maxSize > 0)
        #expect(!r.adb.called("am stack remove"))          // reopened: not taken off the phone's recents
        #expect(a.toggleFit(phoneId: "aq1serial", package: "com.zhiliaoapp.musically") == "window")
        #expect(SettingsStore.keptPhoneSize(r.places.fitFile).isEmpty)
        #expect(r.frames.frames.last?.request.flex == true)
    }

    @Test func qualityStepReopensTheWindowAtIt() async throws {
        let r = Rig.connected()
        r.agent.reg.setScreen("aq1serial", [1080, 2400, 420])
        let a = r.agent
        try await a.launchApp(phoneId: "aq1serial", package: "com.zhiliaoapp.musically")
        let first = try #require(r.frames.frames.last)
        #expect(first.request.quality == 80)                // every window opens at 80 % (a Retina screen)
        #expect(first.request.displayDpi == 256)            // 160 × 2 × 80 %
        try a.qualityMenuChecked("aq1serial", "com.zhiliaoapp.musically")
        #expect(first.qualityMenus == 1)
        // the same step, or one that is not a step: nothing happens
        first.chooseQuality(80)
        first.chooseQuality(65)
        #expect(!first.closed && r.frames.frames.count == 1)
        // 60 %: the window opens again at it
        first.chooseQuality(60)
        #expect(first.closed)
        let second = try #require(r.frames.frames.last)
        #expect(second !== first)
        #expect(second.request.quality == 60 && second.request.displayDpi == 192)
        #expect(!r.adb.called("am stack remove"))          // reopened: not taken off the phone's recents
        // closed and opened again: 80 % again (that window only, not remembered for the app)
        second.userCloses()
        try await a.launchApp(phoneId: "aq1serial", package: "com.zhiliaoapp.musically")
        #expect(r.frames.frames.last?.request.quality == 80)
        #expect(throws: PhoneError.self) { try a.qualityMenuChecked("aq1serial", "com.other.app") }
    }

    @Test func phoneOwnScreen() async throws {
        let r = Rig.connected()
        try await r.agent.mirrorScreen(phoneId: "aq1serial")
        let req = try #require(r.frames.opened.last)
        #expect(req.package == nil && req.startApp == nil && req.appId == "phone.aq1serial.screen")
        #expect(req.displayWidth == 0 && req.displayHeight == 0 && !req.flex && !req.showFit && req.maxSize > 0)
        #expect(r.adb.called("org.kiteos.phone.companion.MIRROR -p org.kiteos.phone.companion --ez on true"))
        #expect(r.agent.state.sessions.map(\.package) == ["screen"])
        // the menu bar closes it as Windows does: closeApp(phone, "screen")
        r.agent.closeApp(phoneId: "aq1serial", package: "screen")
        #expect(r.agent.sessions.isEmpty && r.frames.frames.last?.closed == true)
        #expect(r.adb.called("--ez on false"))
    }

    @Test func phoneStatusReadAndCached() {
        let r = Rig()
        r.adb.answers["shell " + String(StatusText.command.prefix(10))] = AdbResult(0, "  AC powered: false\n  level: 50\n@@RINGER\n2\n")
        r.adb.props["AQ1"] = ["AQ1SERIAL", "SH-M30", "17", ""]
        r.agent.onDevices([Rig.dev("AQ1")])
        r.rt.clockValue += 60               // older than STATUS_FRESH: read again
        let first = r.agent.phoneStatus(phoneId: "aq1serial")
        let st = r.agent.phoneStatus(phoneId: "aq1serial")
        #expect(st?.battery == 50)
        #expect(st?.ringer == "normal")
        #expect(st?.link.connected == true && st?.link.how == "cable")
        #expect(st?.name == "SH-M30")
        #expect(first == nil || first?.battery == 50)
        let away = Rig()
        away.agent.reg.add("p1", "Phone", "S1", "16")
        #expect(away.agent.phoneStatus(phoneId: "p1")?.link.connected == false)
        #expect(away.agent.phoneStatus(phoneId: "nobody") == nil)
    }

    @Test func ringerFollowsThePhoneAtOnce() {
        // owner, 2026-12-08: what the phone has was not always what the toggle showed
        let r = Rig.connected()
        let a = r.agent
        a.status["aq1serial"] = StatusEntry(phone: PhoneRead(battery: 50, ringer: "normal"), ms: 5, time: 0)
        a.onEvent("aq1serial", #"{"type":"ringer","mode":"silent"}"#)
        #expect(a.status["aq1serial"]?.phone?.ringer == "silent")
        a.setRinger(phoneId: "aq1serial", mode: "loud")
        #expect(r.lastMessage == "Ring, vibrate or silent.")
        a.setRinger(phoneId: "aq1serial", mode: "vibrate")
        #expect(r.adb.called("cmd audio set-ringer-mode VIBRATE"))
    }

    @Test func mediaVolumeFromTheCompanion() {
        let r = Rig.connected()
        let a = r.agent
        a.setVolume(phoneId: "aq1serial", level: 5)
        #expect(r.lastMessage == "The phone has not said its volume yet.")
        a.onEvent("aq1serial", #"{"type":"hello","ringer":"normal","media":7,"mediaMax":15}"#)
        #expect(a.phoneStatus(phoneId: "aq1serial") == nil || a.volumeKnown["aq1serial"]! == (7, 15))
        r.adb.answers["shell am broadcast -n"] = AdbResult(0, "Broadcast completed: result=1\n")
        a.setVolume(phoneId: "aq1serial", level: 99)
        #expect(a.volumeKnown["aq1serial"]! == (15, 15))
        #expect(r.adb.called(".MEDIA --ei level 15"))
        a.onEvent("aq1serial", #"{"type":"media","level":3,"max":15}"#)
        #expect(a.volumeKnown["aq1serial"]! == (3, 15))
    }

    @Test func mediaKeysAreSentAndReadBack() {
        let r = Rig.connected()
        r.agent.mediaKey(phoneId: "aq1serial", key: "next")
        #expect(r.adb.called("cmd media_session dispatch next"))
        r.agent.mediaKey(phoneId: "aq1serial", key: "rm -rf")
        #expect(r.lastMessage == "No media key called rm -rf.")
    }

    @Test func phoneNotificationShownPressedAndClosed() {
        let r = Rig.connected()
        let a = r.agent
        a.start()
        a.onEvent("aq1serial", #"{"type":"posted","key":"k1","package":"com.x","app":"X","title":"Ann","text":"Hi","actions":[{"index":0,"title":"Reply"}]}"#)
        let key = Agent.noteKey("aq1serial", "k1")
        #expect(r.notifier.notes[key]?.title == "Ann" && r.notifier.notes[key]?.buttons == 1)
        r.notifier.onButton?(key, 0)
        #expect(r.adb.called(".PRESS --es key k1 --ei index 0"))
        a.onEvent("aq1serial", #"{"type":"removed","key":"k1"}"#)
        #expect(r.notifier.notes[key] == nil)
        // dismissed here: gone from the phone too
        a.onEvent("aq1serial", #"{"type":"posted","key":"0|com.x|2|null|1","package":"com.x","title":"B"}"#)
        let key2 = Agent.noteKey("aq1serial", "0|com.x|2|null|1")
        r.notifier.onDismissed?(key2)
        #expect(r.adb.called(".DISMISS --es key '0|com.x|2|null|1'"))
        #expect(a.noteInfo[key2] == nil)
        // notifications off: none shown, the listener disallowed
        try? a.setSetting("notifications", false)
        a.onEvent("aq1serial", #"{"type":"posted","key":"k3","title":"C"}"#)
        #expect(r.notifier.notes.isEmpty)
        #expect(r.adb.called("disallow_listener"))
        a.shutdown()
    }

    @Test func notificationPictureAndClickOpensTheApp() throws {
        let r = Rig.connected()
        let a = r.agent
        a.start()
        try a.reg.saveApps("aq1serial", [AppRecord("com.x", "X")], "scrcpy")
        let png = Data(Companion.pngMagic + [UInt8](repeating: 2, count: 10)).base64EncodedString()
        a.onEvent("aq1serial", #"{"type":"posted","key":"k1","package":"com.x","title":"Ann","picture":"\#(png)"}"#)
        let key = Agent.noteKey("aq1serial", "k1")
        let picture = try #require(r.notifier.notes[key]?.picture)
        #expect(picture.hasPrefix(r.places.notesDir) && Files.exists(picture))
        r.notifier.onActivated?(key)
        #expect(r.frames.opened.last?.package == "com.x")
        a.onEvent("aq1serial", #"{"type":"removed","key":"k1"}"#)
        #expect(!Files.exists(picture))
        a.shutdown()
    }

    /// Companion 1.0.44 sends the notifications already in the phone's tray when the stream opens ("earlier"): they
    /// come quietly, and sent again after a reconnect they replace the ones shown (owner, 2026-12-15).
    @Test func earlierNotificationsComeQuietlyAndOnce() {
        let r = Rig.connected()
        let a = r.agent
        a.start()
        a.onEvent("aq1serial", #"{"type":"posted","key":"k1","package":"com.x","title":"Ann","earlier":true}"#)
        let k1 = Agent.noteKey("aq1serial", "k1"), k2 = Agent.noteKey("aq1serial", "k2")
        #expect(r.notifier.notes[k1]?.quiet == true)
        // a live one is shown as before
        a.onEvent("aq1serial", #"{"type":"posted","key":"k2","package":"com.x","title":"Bob"}"#)
        #expect(r.notifier.notes[k2]?.quiet == false)
        // the phone reconnects: the same ones again, under the same keys, replace the ones shown
        a.onEvent("aq1serial", #"{"type":"posted","key":"k1","package":"com.x","title":"Ann","earlier":true}"#)
        a.onEvent("aq1serial", #"{"type":"posted","key":"k2","package":"com.x","title":"Bob","earlier":true}"#)
        #expect(r.notifier.shown == [k1, k2, k1, k2])
        #expect(r.notifier.notes.count == 2 && a.noteInfo.count == 2)
        #expect(r.notifier.notes[k2]?.quiet == true)
        a.shutdown()
    }

    /// The Apps tab's badges and the window apps' Dock badges: the phone's notifications shown here, per app, told
    /// when they change (KiteOS note_counts; owner, 2026-12-15).
    @Test func badgesCountTheNotificationsShownHere() async throws {
        let r = Rig.connected()
        let a = r.agent
        a.start()
        try a.reg.saveApps("aq1serial", [AppRecord("com.x", "X"), AppRecord("com.y", "Y")], "scrcpy")
        var told = 0
        a.addNoteCountsHandler { told += 1 }
        try await a.launchApp(phoneId: "aq1serial", package: "com.x")
        let frame = try #require(r.frames.frames.last)
        #expect(frame.badges == [""])                       // set as it opens: none yet
        a.onEvent("aq1serial", #"{"type":"posted","key":"k1","package":"com.x","title":"Ann"}"#)
        #expect(told == 1 && frame.badges.last == "1")
        a.onEvent("aq1serial", #"{"type":"posted","key":"k2","package":"com.y","title":"Bob"}"#)
        #expect(a.noteCounts(phoneId: "aq1serial") == ["com.x": 1, "com.y": 1])
        #expect(frame.badges.last == "1")
        for i in 3...12 {
            a.onEvent("aq1serial", #"{"type":"posted","key":"k\#(i)","package":"com.x","title":"N"}"#)
        }
        #expect(a.noteCounts(phoneId: "aq1serial")["com.x"] == 11 && frame.badges.last == "9+")
        // dismissed here, removed on the phone: counted down
        r.notifier.onDismissed?(Agent.noteKey("aq1serial", "k1"))
        #expect(a.noteCounts(phoneId: "aq1serial")["com.x"] == 10)
        for i in 3...12 { a.onEvent("aq1serial", #"{"type":"removed","key":"k\#(i)"}"#) }
        #expect(a.noteCounts(phoneId: "aq1serial") == ["com.y": 1] && frame.badges.last == "")
        #expect(a.noteCounts(phoneId: "other").isEmpty)
        // notifications switched off: none left
        try a.setSetting("notifications", false)
        #expect(a.noteCounts(phoneId: "aq1serial").isEmpty)
        a.shutdown()
    }

    /// Settings' "Picture quality" (KiteOS SetSetting quality; owner, 2026-12-15): each window opens at it; a window's
    /// own button still changes that window only.
    @Test func defaultPictureQualityFromSettings() async throws {
        let r = Rig.connected()
        r.agent.reg.setScreen("aq1serial", [1080, 2400, 420])
        let a = r.agent
        try a.setQuality(60)
        #expect(a.state.settings.quality == 60 && SettingsStore.load(r.places.settingsFile).quality == 60)
        try await a.launchApp(phoneId: "aq1serial", package: "com.zhiliaoapp.musically")
        let first = try #require(r.frames.frames.last)
        #expect(first.request.quality == 60 && first.request.displayDpi == 192)
        first.chooseQuality(90)
        #expect(r.frames.frames.last?.request.quality == 90 && a.state.settings.quality == 60)
        #expect(throws: PhoneError("BadSetting", "Picture quality is 0 (automatic) or one of 100, 90, 80, 70, 60, 50.")) {
            try a.setQuality(65)
        }
        #expect(a.state.settings.quality == 60)
        try a.setQuality(0)
        r.frames.frames.last?.userCloses()
        try await a.launchApp(phoneId: "aq1serial", package: "com.zhiliaoapp.musically")
        #expect(r.frames.frames.last?.request.quality == 80)    // Automatic: 80 % on a Retina screen
    }

    @Test func clipboardBothWays() throws {
        let r = Rig()
        r.adb.props["AQ1"] = ["AQ1SERIAL", "SH-M30", "17", ""]
        r.adb.answers["shell pm list packages --show-versioncode"] = AdbResult(0, "package:org.kiteos.phone.companion versionCode:\(Companion.minVersion)\n")
        r.agent.start()
        r.agent.onDevices([Rig.dev("AQ1")])
        let bridge = try #require(r.rt.running(Companion.clipCommand).first)
        #expect(bridge.spec.stdin)
        bridge.line("READY")
        bridge.line("C " + Data("from phone".utf8).base64EncodedString())
        #expect(r.clipboard.set == ["from phone"])
        r.clipboard.copy("from phone")                 // the echo is not sent back
        #expect(r.rt.timers.filter { $0.seconds == Agent.clipSettle }.isEmpty)
        r.clipboard.copy("one")
        r.clipboard.copy("two")                        // only the last of a quick series goes
        r.rt.fire(Agent.clipSettle)
        #expect(bridge.written == ["S " + Data("two".utf8).base64EncodedString() + "\n"])
        try r.agent.setSetting("clipboard", false)
        #expect(bridge.stopped && !r.clipboard.watching)
        r.agent.shutdown()
    }

    @Test func soundRestartsAfterADropAndLater() throws {
        let r = Rig.connected()
        let snd = try #require(r.rt.running("--no-video").first)
        #expect(snd.args.contains("--audio-bit-rate=256K") && !snd.spec.readOutput)
        r.rt.clockValue += 60
        snd.end(1)                                      // ran a while: again at once
        let again = try #require(r.rt.running("--no-video").last)
        #expect(again !== snd)
        again.end(1)                                    // ended at once (a locked phone): again in 30 s
        #expect(r.rt.running("--no-video").filter { $0 !== snd && $0 !== again }.isEmpty)
        r.rt.fire(Agent.soundRetry)
        #expect(r.rt.running("--no-video").filter { $0 !== snd && $0 !== again }.count == 1)
    }

    @Test func protectedVideoGoesToThePhoneAndBack() async throws {
        let r = Rig.connected()
        try await r.agent.launchApp(phoneId: "aq1serial", package: "com.ss.android.ugc.trill")
        let logcat = try #require(r.rt.running("logcat").first)
        r.adb.answers["shell dumpsys input"] = AdbResult(0, Fixture.text("dumpsys-input-protected.txt"))
        let drop = "W/InputDispatcher( 2666): Dropping MOTION event targeting f9af83d com.ss.android.ugc.trill/com.ss.android.ugc.aweme.splash.SplashActivity as requested by the input configuration {DROP_INPUT | SENSITIVE_FOR_PRIVACY}"
        logcat.line(drop)                     // the first line is an old one (-T 1)
        #expect(!r.adb.called("move-stack"))
        logcat.line(drop)
        #expect(r.adb.called("am display move-stack 751 0"))
        #expect(r.lastMessage.contains("protected video"))
        // still protected: stays on the phone
        r.rt.fire(Agent.onPhoneCheck)
        #expect(!r.adb.called("move-stack 751 65"))
        r.adb.answers["shell dumpsys input"] = AdbResult(0, Fixture.text("dumpsys-input-protected.txt")
            .replacingOccurrences(of: "DROP_INPUT | SENSITIVE_FOR_PRIVACY", with: "0x0"))
        r.rt.fire(Agent.onPhoneCheck)
        #expect(r.adb.called("am display move-stack 751 65"))
        #expect(r.lastMessage.hasSuffix("is back here."))
        #expect(r.frames.frames.last?.activated == 1)
    }

    @Test func switchToWifiFromTheCable() async throws {
        let r = Rig.connected()
        r.adb.answers["shell ip -f inet addr show wlan0"] = AdbResult(0, "    inet 192.168.0.181/24 brd 192.168.0.255 scope global wlan0\n")
        try await r.agent.switchToWifi(phoneId: "aq1serial")
        #expect(r.adb.called("AQ1|tcpip 5555"))
        #expect(r.adb.connected == ["192.168.0.181:5555"])
        #expect(r.agent.reg.get("aq1serial")?.address == "192.168.0.181:5555")
        #expect(!r.agent.settings.preferCable)
        #expect(r.lastMessage.contains("unplug the cable"))
        r.agent.onDevices([Rig.dev("192.168.0.181:5555")])
        #expect(await phoneError { try await r.agent.switchToWifi(phoneId: "aq1serial") } == "NotCable")
    }

    @Test func awayPhoneIsLookedForOverWifi() {
        let r = Rig()
        r.adb.props["192.168.1.5:4000"] = ["AQ1SERIAL", "SH-M30", "17", ""]
        r.agent.onDevices([Rig.dev("192.168.1.5:4000")])
        r.agent.onDevices([])                                   // gone: looked for in 3 s, then every 15 s
        #expect(r.rt.timers.contains { $0.seconds == Agent.awayFirst })
        r.adb.mdnsList = [MdnsService("adb-AQ1SERIAL-x", "_adb-tls-connect._tcp", "192.168.1.5:4100")]
        r.rt.fire(Agent.awayFirst)
        #expect(r.adb.connected.contains("adb-AQ1SERIAL-x._adb-tls-connect._tcp"))
        #expect(r.rt.timers.contains { $0.seconds == Agent.awayCheck })
        r.reconnectWords()
    }

    @Test func linkOffEndsEverything() async throws {
        let r = Rig.connected()
        r.agent.start()                       // adb's server is ours now (track-devices)
        try await r.agent.launchApp(phoneId: "aq1serial", package: "com.x")
        try r.agent.setSetting("link", false)
        #expect(r.agent.sessions.isEmpty && r.frames.frames[0].closed)
        #expect(r.agent.live.isEmpty)
        #expect(r.rt.running("--no-video").isEmpty)
        #expect(r.adb.called("kill-server"))
        // pairing turns it back on
        _ = try await r.agent.startPairing()
        #expect(r.agent.settings.link)
        r.agent.shutdown()
    }

    @Test func removeFromThisMacUndoesEverything() async throws {
        let r = Rig.connected()
        r.agent.start()
        try r.agent.setSetting("screen_off", false)
        try await r.agent.launchApp(phoneId: "aq1serial", package: "com.x")
        try Data("x".utf8).write(to: URL(fileURLWithPath: Paths.join(r.places.home, "phone-fit.txt")))
        try Files.makeDir(r.places.cacheDir)
        await r.agent.removeFromThisMac(keepPairings: true)
        #expect(r.frames.frames[0].closed && !r.loginItem.isOn)
        #expect(Files.exists(r.places.phonesFile) && Files.exists(r.places.settingsFile))
        #expect(!Files.exists(r.places.fitFile) && !Files.exists(r.places.cacheDir))
        #expect(r.adb.called("kill-server"))
        let r2 = Rig.connected()
        await r2.agent.removeFromThisMac(keepPairings: false)
        #expect(!Files.exists(r2.places.home))
    }
}

extension Rig {
    /// A rig with one phone connected (USB by default) whose companion is new enough with its service on: linked,
    /// so managed sleep runs (one ScreenBridge).
    static func linked(_ serial: String = "AQ1") -> Rig {
        let r = Rig()
        r.adb.props[serial] = ["AQ1SERIAL", "SH-M30", "17", ""]
        r.adb.answers["shell pm list packages --show-versioncode"] =
            AdbResult(0, "package:\(Companion.package) versionCode:\(Companion.minVersion)\n")
        r.adb.reads[Companion.stateUri] = Data(#"{"lock":true,"auto_connect":true}"#.utf8)
        r.agent.onDevices([dev(serial)])
        return r
    }

    /// The Reconnect button's words when the phone stays away.
    func reconnectWords() {
        agent.reconnect(phoneId: "aq1serial")
        #expect(lastMessage.contains("could not be reached"))
    }
}
