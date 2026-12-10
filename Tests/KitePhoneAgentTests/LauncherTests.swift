// The phone's apps as Mac apps (Launchers: ~/Applications/Apps on <phone>, here a temporary folder) and the window
// apps' line (FrameWire, RemoteFrames over a real socket in a temporary home, with a stand-in for the helper).
// Nothing is started: RemoteFrames' startHelper records the bundle instead of opening it, and LaunchServices is not
// told (register: false).
import CoreGraphics
import Foundation
import ImageIO
import KitePhoneCore
import Testing
@testable import KitePhoneAgent

@MainActor
func until(_ cond: () -> Bool) async {
    for _ in 0..<250 where !cond() { try? await Task.sleep(nanoseconds: 20_000_000) }
}

enum LauncherFixture {
    /// A stand-in for the helper program (never run).
    static func helper(_ dir: String) -> String {
        let p = Paths.join(dir, "KitePhoneWindow")
        FileManager.default.createFile(atPath: p, contents: Data("#!/bin/sh\nexit 0\n".utf8), attributes: [.posixPermissions: 0o755])
        return p
    }

    static func launchers(_ dir: String, version: String = "1.2.3") -> Launchers {
        Launchers(root: Paths.join(dir, "Applications"), helperBinary: helper(dir), version: version, fallbackIcon: nil,
                  register: false)
    }

    /// A SIDE px PNG of one colour.
    static func png(_ side: Int) -> Data {
        let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 0.1, green: 0.6, blue: 0.3, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
        let out = NSMutableData()
        let dest = CGImageDestinationCreateWithData(out as CFMutableData, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
        CGImageDestinationFinalize(dest)
        return out as Data
    }

    static func request(_ phoneId: String, _ package: String) -> StreamRequest {
        StreamRequest(appId: Paths.appIdFor(phoneId, package), title: "App\nname \"quoted\"", iconPng: "/x/y.png",
                      phoneId: phoneId, package: package, serial: "AQ1", adbPath: "/a/adb", serverPath: "/a/server",
                      serverVersion: "5.0.1", adbEnvironment: ["ANDROID_ADB_SERVER_PORT": "5039"], displayWidth: 1080,
                      displayHeight: 2340, displayDpi: 420, flex: true, maxSize: 1920, startApp: "+" + package, maxFps: 60,
                      videoCodec: "h265", videoBitRate: 16_000_000, videoBufferMs: 0, codecOptions: "a=1", screenOff: true,
                      windowWidth: 400, windowHeight: 800, showFit: true, fitIsPhone: false)
    }
}

@Suite struct LauncherNameTests {
    @Test func bundleIdsHoldOnlyLettersDigitsDotsAndDashes() {
        #expect(Launchers.bundleId(phoneId: "aq1serial", package: "com.whatsapp") == "org.kiteos.Phone.app.aq1serial.com.whatsapp")
        #expect(Launchers.bundleId(phoneId: "aq1serial", package: "com.my_app.x_1") == "org.kiteos.Phone.app.aq1serial.com.my-app.x-1")
        #expect(Launchers.bundleId(phoneId: "p1", package: "screen") == "org.kiteos.Phone.app.p1.screen")
        #expect(Launchers.sanitiseId("..a b/c..") == "a-b-c")
        #expect(Launchers.sanitiseId("__") == "x")
    }

    @Test func namesFinderCanShow() {
        #expect(Launchers.safeName("Files: by Google / beta", "x") == "Files- by Google - beta")
        #expect(Launchers.safeName("  .hidden\u{7}  ", "x") == "hidden")
        #expect(Launchers.safeName("   ", "com.x") == "com.x")
        #expect(Launchers.safeName(String(repeating: "a", count: 200), "x").count == 80)
        #expect(Launchers.folderName("Galaxy S24") == "Apps on Galaxy S24")
        #expect(Launchers.folderName("") == "Apps on Phone")
    }

    @Test func planScreenFirstAndNoClashes() {
        let phones = [
            LauncherPhone(id: "p1", name: "Pixel", apps: [
                LauncherApp(package: "com.a", label: "Chat", iconPng: "/i/a.png", iconStamp: "h1"),
                LauncherApp(package: "com.b", label: "chat", iconPng: "", iconStamp: ""),
                LauncherApp(package: "com.a", label: "Again", iconPng: "", iconStamp: ""),     // listed twice: once
                LauncherApp(package: "com.c", label: "", iconPng: "", iconStamp: ""),
            ]),
            LauncherPhone(id: "p2", name: "Pixel", apps: []),
        ]
        let plan = Launchers.plan(phones)
        #expect(plan.map(\.file) == ["Phone screen.app", "Chat.app", "chat (com.b).app", "com.c.app", "Phone screen.app"])
        #expect(plan.map(\.folder) == ["Apps on Pixel", "Apps on Pixel", "Apps on Pixel", "Apps on Pixel", "Apps on Pixel (p2)"])
        #expect(plan[0].package == Streaming.screen && plan[0].label == "Phone screen" && plan[0].appId == Paths.screenAppId("p1"))
        #expect(plan[1].appId == "phone.p1.com.a" && plan[1].iconStamp == "h1")
        #expect(plan[3].label == "com.c")
    }

    @Test func infoPlistCarriesTheWindowsIdentity() {
        let spec = Launchers.plan([LauncherPhone(id: "p1", name: "Pixel", apps: [
            LauncherApp(package: "com.my_app", label: "My App", iconPng: "", iconStamp: "h9"),
        ])])[1]
        let p = Launchers.infoPlist(spec, version: "1.0.4")
        #expect(p["CFBundleIdentifier"] as? String == "org.kiteos.Phone.app.p1.com.my-app")
        #expect(p["CFBundleName"] as? String == "My App" && p["CFBundleDisplayName"] as? String == "My App")
        #expect(p["CFBundleExecutable"] as? String == "KitePhoneWindow")
        #expect(p["CFBundleIconFile"] as? String == "AppIcon")
        #expect(p["CFBundlePackageType"] as? String == "APPL")
        #expect(p["LSMinimumSystemVersion"] as? String == "14.0")
        #expect(p["NSHighResolutionCapable"] as? Bool == true)
        #expect(p["KitePhoneAppId"] as? String == "phone.p1.com.my_app")
        #expect(p["KitePhonePhoneId"] as? String == "p1" && p["KitePhonePackage"] as? String == "com.my_app")
        #expect(p["KitePhoneVersion"] as? String == "1.0.4" && p["KitePhoneIconStamp"] as? String == "h9")
        // and it is a property list
        #expect((try? PropertyListSerialization.data(fromPropertyList: p, format: .xml, options: 0)) != nil)
    }

    @Test func whatToWriteAndWhatToRemove() {
        let phones = [LauncherPhone(id: "p1", name: "Pixel", apps: [
            LauncherApp(package: "com.a", label: "A", iconPng: "", iconStamp: "1"),
            LauncherApp(package: "com.b", label: "B", iconPng: "", iconStamp: "2"),
        ])]
        let want = Launchers.plan(phones)
        func have(_ s: LauncherSpec, label: String? = nil, version: String = "1", stamp: String? = nil, folder: String? = nil) -> InstalledLauncher {
            InstalledLauncher(path: "/r/\(folder ?? s.folder)/\(s.file)", folder: folder ?? s.folder, file: s.file, phoneId: s.phoneId,
                              package: s.package, label: label ?? s.label, version: version, iconStamp: stamp ?? s.iconStamp)
        }
        // nothing there: all written
        var c = Launchers.changes(desired: want, installed: [], version: "1")
        #expect(c.write == want && c.remove.isEmpty)
        // all there as wanted: nothing
        c = Launchers.changes(desired: want, installed: want.map { have($0) }, version: "1")
        #expect(c.write.isEmpty && c.remove.isEmpty)
        // a label, an icon, a new version: those written (in place)
        c = Launchers.changes(desired: want, installed: [have(want[0]), have(want[1], label: "Old"), have(want[2], stamp: "x")], version: "1")
        #expect(c.write.map(\.package) == ["com.a", "com.b"] && c.remove.isEmpty)
        c = Launchers.changes(desired: want, installed: want.map { have($0, version: "0.9") }, version: "1")
        #expect(c.write.count == 3)
        // the phone renamed: written in the new folder, the old ones removed
        c = Launchers.changes(desired: want, installed: want.map { have($0, folder: "Apps on Old") }, version: "1")
        #expect(c.write.count == 3 && c.remove.count == 3 && c.remove.allSatisfy { $0.folder == "Apps on Old" })
        // an app gone from the phone, a forgotten phone: removed
        let gone = InstalledLauncher(path: "/r/Apps on Pixel/Z.app", folder: "Apps on Pixel", file: "Z.app", phoneId: "p1",
                                     package: "com.z", label: "Z", version: "1", iconStamp: "")
        let other = InstalledLauncher(path: "/r/Apps on X/Y.app", folder: "Apps on X", file: "Y.app", phoneId: "p9",
                                      package: "com.y", label: "Y", version: "1", iconStamp: "")
        c = Launchers.changes(desired: want, installed: want.map { have($0) } + [gone, other], version: "1")
        #expect(c.write.isEmpty && c.remove == [gone, other])
    }

    @Test func icnsFromAPng() {
        #expect(Icns.sizes(for: 128).map(\.px) == [16, 32, 32, 64, 128])
        #expect(Icns.sizes(for: 512).map(\.px).max() == 512)
        #expect(Icns.sizes(for: 10).isEmpty)
        let icns = Icns.make(png: LauncherFixture.png(128))
        #expect(icns.map { $0.prefix(4) == Data("icns".utf8) } == true)
        #expect(Icns.make(png: LauncherFixture.png(8)) == nil)
        #expect(Icns.make(png: Data("not a png".utf8)) == nil)
    }
}

@Suite struct LauncherDiskTests {
    @Test func writesKeepsAndRemovesBundles() throws {
        let dir = Temp.dir()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let l = LauncherFixture.launchers(dir)
        let icon = Paths.join(dir, "a.png")
        try LauncherFixture.png(128).write(to: URL(fileURLWithPath: icon))
        var phones = [LauncherPhone(id: "p1", name: "Pixel", apps: [
            LauncherApp(package: "com.a", label: "Chat", iconPng: icon, iconStamp: "h1"),
            LauncherApp(package: "com.b", label: "Maps", iconPng: "", iconStamp: ""),
        ])]
        l.apply(phones)
        let folder = Paths.join(l.root, "Apps on Pixel")
        let chat = Paths.join(folder, "Chat.app")
        #expect(Files.isFile(Paths.join(folder, Launchers.mark)))
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: folder)) == [".kite-phone", "Phone screen.app", "Chat.app", "Maps.app"])
        let info = try #require(l.readBundle(chat))
        #expect(info.phoneId == "p1" && info.package == "com.a" && info.label == "Chat" && info.version == "1.2.3" && info.iconStamp == "h1")
        // the program is the helper itself (a hard link), the icon made from the PNG
        let exe = Paths.join(chat, "Contents", "MacOS", "KitePhoneWindow")
        var a = stat(), b = stat()
        #expect(stat(exe, &a) == 0 && stat(l.helperBinary, &b) == 0 && a.st_ino == b.st_ino)
        #expect(FileManager.default.contents(atPath: Paths.join(chat, "Contents", "Resources", "AppIcon.icns"))?.prefix(4) == Data("icns".utf8))
        #expect(String(data: FileManager.default.contents(atPath: Paths.join(chat, "Contents", "PkgInfo")) ?? Data(), encoding: .utf8) == "APPL????")

        // nothing changed: nothing rewritten (Launchpad is not disturbed)
        let before = try FileManager.default.attributesOfItem(atPath: Paths.join(chat, "Contents", "Info.plist"))[.modificationDate] as? Date
        Thread.sleep(forTimeInterval: 1.1)
        // a fresh start looks at the disk
        let again = Launchers(root: l.root, helperBinary: l.helperBinary, version: "1.2.3", fallbackIcon: nil, register: false)
        again.apply(phones)
        let after = try FileManager.default.attributesOfItem(atPath: Paths.join(chat, "Contents", "Info.plist"))[.modificationDate] as? Date
        #expect(before == after)

        // a new helper program (the app was rebuilt): linked again, the bundle kept
        let newer = Paths.join(dir, "newer")
        try FileManager.default.createDirectory(atPath: newer, withIntermediateDirectories: true)
        let rebuilt = Launchers(root: l.root, helperBinary: LauncherFixture.helper(newer), version: "1.2.3", fallbackIcon: nil, register: false)
        rebuilt.apply(phones)
        #expect(stat(exe, &a) == 0 && stat(rebuilt.helperBinary, &b) == 0 && a.st_ino == b.st_ino)
        #expect(Launchers.sameProgram(exe, rebuilt.helperBinary))

        // an app gone, the phone renamed: the old folder goes with its bundles
        phones = [LauncherPhone(id: "p1", name: "My Pixel", apps: [phones[0].apps[0]])]
        rebuilt.apply(phones)
        #expect(!Files.exists(folder))
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: Paths.join(l.root, "Apps on My Pixel")))
                == [".kite-phone", "Phone screen.app", "Chat.app"])

        // something of the person's own in the root is never touched
        let mine = Paths.join(l.root, "Apps on Mine")
        try FileManager.default.createDirectory(atPath: mine, withIntermediateDirectories: true)
        // forgotten: all of ours go
        rebuilt.apply([])
        #expect(!Files.exists(Paths.join(l.root, "Apps on My Pixel")))
        #expect(Files.isDir(mine))
    }

    @Test func ensureMakesOneAndRemoveAllTakesAll() async throws {
        let dir = Temp.dir()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let l = LauncherFixture.launchers(dir)
        let phones = [LauncherPhone(id: "p1", name: "Pixel", apps: [LauncherApp(package: "com.a", label: "Chat", iconPng: "", iconStamp: "")])]
        let fallback = LauncherApp(package: "com.new", label: "New", iconPng: "", iconStamp: "")
        #expect(l.ensureNow(phones, phoneId: "p1", package: "com.a", fallback: fallback) == Paths.join(l.root, "Apps on Pixel", "Chat.app"))
        // an app the list does not have yet
        #expect(l.ensureNow(phones, phoneId: "p1", package: "com.new", fallback: fallback) == Paths.join(l.root, "Apps on Pixel", "New.app"))
        #expect(l.ensureNow(phones, phoneId: "p9", package: "com.a", fallback: fallback) == nil)
        #expect(l.scan().count == 2)
        await l.removeAll()
        #expect(l.scan().isEmpty && !Files.exists(Paths.join(l.root, "Apps on Pixel")))
        // and nothing is made again
        let made = await withCheckedContinuation { (c: CheckedContinuation<String?, Never>) in
            l.ensure(phones: { phones }, phoneId: "p1", package: "com.a", fallback: fallback) { c.resume(returning: $0) }
        }
        #expect(made == nil)
    }
}

@Suite struct FrameWireTests {
    @Test func commandsRoundTrip() {
        let r = LauncherFixture.request("p1", "com.a")
        for c: FrameWire.Command in [.open(r), .restart(r), .activate, .close, .setFit(true), .setFit(false), .quit] {
            let line = FrameWire.encode(c)
            #expect(!line.contains("\n"))
            #expect(FrameWire.decodeCommand(line) == c)
        }
        #expect(FrameWire.encode(.activate) == #"{"frame":"activate"}"#)
        #expect(FrameWire.encode(.setFit(true)) == #"{"fit":true,"frame":"setFit"}"#)
        #expect(FrameWire.decodeCommand(#"{"frame":"open"}"#) == nil)          // no request
        #expect(FrameWire.decodeCommand("nonsense") == nil)
        #expect(FrameWire.decodeCommand(#"{"frame":"explode"}"#) == nil)
        // the phone's own screen: no package, no start-app
        var screen = r
        screen.package = nil
        screen.startApp = nil
        #expect(FrameWire.decodeCommand(FrameWire.encode(.open(screen))) == .open(screen))
    }

    @Test func eventsRoundTrip() {
        let events: [FrameWire.Event] = [.started, .fps(57), .fitPressed, .displayId(4), .ended(.closedByUser),
                                         .ended(.ended(log: "ERROR: x\nline 2", started: true)),
                                         .ended(.ended(log: "", started: false))]
        for e in events {
            let line = FrameWire.encode(e)
            #expect(!line.contains("\n"))
            #expect(FrameWire.decodeEvent(line) == e)
        }
        #expect(FrameWire.decodeEvent(#"{"frame":"ended","closedByUser":true}"#) == .ended(.closedByUser))
        #expect(FrameWire.decodeEvent(#"{"frame":"ended","log":"x","pictureShown":true}"#) == .ended(.ended(log: "x", started: true)))
        #expect(FrameWire.decodeEvent(#"{"frame":"fps"}"#) == nil)
    }

    @Test func helloIsTheSocketsFrameMethod() {
        let line = FrameWire.helloLine(appId: "phone.p1.com.a", phoneId: "p1", package: "com.a")
        let h = SocketServer.frameHello(line)
        #expect(h?.appId == "phone.p1.com.a" && h?.phoneId == "p1" && h?.package == "com.a")
        #expect(SocketServer.frameHello(#"{"method":"GetState"}"#) == nil)
        #expect(SocketServer.frameHello(#"{"method":"Notify","args":["FrameHello"]}"#) == nil)
    }
}

/// A stand-in for KitePhoneWindow on the socket: says hello and reads what it is told.
final class FakeHelper: @unchecked Sendable {
    let fd: Int32
    let reader: LineReader

    init?(_ path: String) {
        guard let fd = UnixSocket.connect(path) else { return nil }
        self.fd = fd
        reader = LineReader(fd)
    }

    func hello(_ appId: String, _ phoneId: String, _ package: String) -> String? {
        _ = UnixSocket.writeAll(fd, FrameWire.helloLine(appId: appId, phoneId: phoneId, package: package) + "\n")
        return reader.next(timeout: 10)
    }

    func next() -> FrameWire.Command? { reader.next(timeout: 10).flatMap(FrameWire.decodeCommand) }
    func send(_ e: FrameWire.Event) { _ = UnixSocket.writeAll(fd, FrameWire.encode(e) + "\n") }
    func close() { Darwin.close(fd) }
}

@MainActor @Suite struct RemoteFramesTests {
    /// A connected phone whose agent opens its windows in window apps; the socket served.
    func rig() -> (Rig, RemoteFrames, SocketServer, Launchers) {
        var remote: RemoteFrames!
        let dir = Temp.dir()
        let launchers = LauncherFixture.launchers(dir)
        let r = Rig(wrap: { fake in
            remote = RemoteFrames(launchers: launchers, local: fake)
            return remote
        })
        r.adb.props["AQ1"] = ["AQ1SERIAL", "SH-M30", "17", ""]
        r.agent.onDevices([Rig.dev("AQ1")])
        let server = SocketServer(agent: r.agent, path: r.places.socketPath)
        _ = server.start()
        return (r, remote, server, launchers)
    }

    @Test func aWindowOpensInItsOwnApp() async throws {
        let (r, remote, server, launchers) = rig()
        defer { server.stop() }
        var started: [(path: String, id: String)] = []
        remote.startHelper = { started.append(($0, $1)) }
        try r.agent.reg.saveApps("aq1serial", [AppRecord("com.whatsapp", "WhatsApp")], "scrcpy")
        try await r.agent.launchApp(phoneId: "aq1serial", package: "com.whatsapp")
        #expect(r.frames.opened.isEmpty)                    // not in this app
        await until { !started.isEmpty }
        #expect(started.first?.path.hasSuffix("/WhatsApp.app") == true)
        #expect(started.first?.path.hasPrefix(launchers.root + "/Apps on ") == true)
        #expect(started.first?.id == "org.kiteos.Phone.app.aq1serial.com.whatsapp")
        #expect(Files.isFile(Paths.join(started.first?.path ?? "/", "Contents", "Info.plist")))

        // the helper says hello and is told to open with the agent's request
        let path = r.places.socketPath
        let helper = try #require(FakeHelper(path))
        defer { helper.close() }
        let (ack, open) = await Task.detached { (helper.hello("phone.aq1serial.com.whatsapp", "aq1serial", "com.whatsapp"), helper.next()) }.value
        #expect(ack == FrameWire.helloAccepted)
        guard case .open(let req)? = open else {
            Issue.record("no open: \(String(describing: open))")
            return
        }
        #expect(req.appId == "phone.aq1serial.com.whatsapp" && req.title == "WhatsApp" && req.serial == "AQ1")

        // its callbacks reach the agent
        helper.send(.fps(42))
        let key = SessionKey("aq1serial", "com.whatsapp")
        await until { r.agent.sessions[key]?.fps == 42 }
        #expect(r.agent.sessions[key]?.fps == 42)
        // launching again brings it forward
        try await r.agent.launchApp(phoneId: "aq1serial", package: "com.whatsapp")
        #expect(await Task.detached { helper.next() }.value == .activate)
        // the person closes the window: the session ends, no message
        helper.send(.ended(.closedByUser))
        await until { r.agent.sessions[key] == nil }
        #expect(r.agent.sessions.isEmpty)
        #expect(started.count == 1)
    }

    @Test func startedFromTheMacAsksTheAgent() async throws {
        let (r, remote, server, _) = rig()
        defer { server.stop() }
        var started = 0
        remote.startHelper = { _, _ in started += 1 }
        let path = r.places.socketPath
        // a Dock pin: the helper is there first; the agent opens the app and the window goes to it
        let helper = try #require(FakeHelper(path))
        defer { helper.close() }
        let (ack, open) = await Task.detached { (helper.hello("phone.aq1serial.com.maps", "aq1serial", "com.maps"), helper.next()) }.value
        #expect(ack == FrameWire.helloAccepted)
        guard case .open(let req)? = open else {
            Issue.record("no open: \(String(describing: open))")
            return
        }
        #expect(req.package == "com.maps")
        #expect(started == 0)                                       // nothing else was started
        #expect(r.agent.state.sessions.map(\.package) == ["com.maps"])
        // the agent closes it (Disconnect, Fit): the helper is told to close
        r.agent.closeApp(phoneId: "aq1serial", package: "com.maps")
        #expect(await Task.detached { helper.next() }.value == .close)
    }

    @Test func aHelperForNothingIsToldToQuit() async throws {
        let (r, _, server, _) = rig()
        defer { server.stop() }
        let path = r.places.socketPath
        // a phone this Mac does not know (forgotten): the agent says why, the helper quits
        let h1 = try #require(FakeHelper(path))
        defer { h1.close() }
        let (ack, next) = await Task.detached { (h1.hello("phone.zz9.com.a", "zz9", "com.a"), h1.next()) }.value
        #expect(ack == FrameWire.helloAccepted && next == .quit)
        #expect(r.notifier.toasts.last == "No paired phone with that name.")
        // a hello that does not add up is turned away
        let h2 = try #require(FakeHelper(path))
        defer { h2.close() }
        let bad = await Task.detached { () -> (String?, FrameWire.Command?) in
            let a = h2.hello("phone.aq1serial.com.other", "aq1serial", "com.a")
            return (a, h2.next())
        }.value
        #expect(JSONValue.parse(bad.0 ?? "")?["ok"] == .bool(false) && bad.1 == .quit)
    }

    @Test func aHelperThatQuitsBeforeThePictureEndsTheStream() async throws {
        let (r, remote, server, _) = rig()
        defer { server.stop() }
        remote.startHelper = { _, _ in }
        try await r.agent.launchApp(phoneId: "aq1serial", package: "com.x")
        let helper = try #require(FakeHelper(r.places.socketPath))
        let open = await Task.detached { () -> FrameWire.Command? in
            _ = helper.hello("phone.aq1serial.com.x", "aq1serial", "com.x")
            return helper.next()
        }.value
        guard case .open? = open else {
            Issue.record("no open")
            return
        }
        // gone before a picture: the agent's quick retry restarts it (a new helper is started)
        var restarted = 0
        remote.startHelper = { _, _ in restarted += 1 }
        helper.close()
        await until { restarted > 0 }
        #expect(restarted == 1)
        #expect(r.agent.sessions[SessionKey("aq1serial", "com.x")] != nil)
    }
}
