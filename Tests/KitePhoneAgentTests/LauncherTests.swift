// The phone's apps as Mac apps (Launchers: Apps on <phone> and the store, here in a temporary folder) and the
// window apps' line (FrameWire, RemoteFrames over a real socket in a temporary home, with a stand-in for the
// helper). Nothing is started and nothing outside the temporary folders is touched: RemoteFrames' startHelper
// records the bundle instead of opening it, and FakeShell stands in for LaunchServices, the Dock and folder icons.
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

/// LaunchServices, the Dock and Finder's icons, recorded.
final class FakeShell: LauncherShell, @unchecked Sendable {
    private let lock = NSLock()
    private var _registered: [String] = []
    private var _unregistered: [String] = []
    private var _dock: [String] = []
    private var _restarts = 0
    private var _icons: [String] = []
    private var _running = Set<String>()

    private func locked<T>(_ body: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return body() }
    var registered: [String] { locked { _registered } }
    var unregistered: [String] { locked { _unregistered } }
    var dock: [String] { get { locked { _dock } } set { locked { _dock = newValue } } }
    var restarts: Int { locked { _restarts } }
    var icons: [String] { locked { _icons } }
    var running: Set<String> { get { locked { _running } } set { locked { _running = newValue } } }

    func register(_ bundles: [String]) { locked { _registered += bundles } }
    func unregister(_ bundles: [String]) { locked { _unregistered += bundles } }
    func isRunning(_ bundleId: String) -> Bool { locked { _running.contains(bundleId) } }
    func dockFolders() -> [String] { dock }
    func addDockFolder(_ folder: String, label: String) -> Bool {
        locked {
            if _dock.contains(folder) { return false }
            _dock.append(folder)
            return true
        }
    }
    func removeDockFolder(_ folder: String) -> Bool {
        locked {
            let n = _dock.count
            _dock.removeAll { $0 == folder }
            return _dock.count != n
        }
    }
    func replaceDockFolder(_ old: String, with new: String, label: String) -> Bool {
        locked {
            guard let i = _dock.firstIndex(of: old) else { return false }
            _dock[i] = new
            return true
        }
    }
    func restartDock() { locked { _restarts += 1 } }
    func setFolderIcon(_ folder: String) {
        locked { _icons.append(folder) }
        FileManager.default.createFile(atPath: Paths.join(folder, "Icon\r"), contents: Data())
    }
}

enum LauncherFixture {
    /// A stand-in for the helper program (never run).
    static func helper(_ dir: String) -> String {
        let p = Paths.join(dir, "KitePhoneWindow")
        FileManager.default.createFile(atPath: p, contents: Data("#!/bin/sh\nexit 0\n".utf8), attributes: [.posixPermissions: 0o755])
        return p
    }

    static func launchers(_ dir: String, version: String = "1.2.3", shell: LauncherShell = FakeShell(),
                          helper given: String? = nil) -> Launchers {
        Launchers(root: Paths.join(dir, "KitePhone"), helperBinary: given ?? helper(dir), version: version, fallbackIcon: nil,
                  shell: shell, legacyRoot: Paths.join(dir, "Applications"))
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

    static func ls(_ dir: String) -> Set<String> { Set((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []) }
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
        #expect(Launchers.isSection("Apps on Pixel") && !Launchers.isSection("Phone apps.noindex/p1"))
    }

    @Test func planSectionsWhenConnectedTheStoreWhenAway() {
        let phones = [
            LauncherPhone(id: "p1", name: "Pixel", connected: true, apps: [
                LauncherApp(package: "com.a", label: "Chat", iconPng: "/i/a.png", iconStamp: "h1"),
                LauncherApp(package: "com.b", label: "chat", iconPng: "", iconStamp: ""),
                LauncherApp(package: "com.a", label: "Again", iconPng: "", iconStamp: ""),     // listed twice: once
                LauncherApp(package: "com.c", label: "", iconPng: "", iconStamp: ""),
            ]),
            LauncherPhone(id: "p2", name: "Pixel", connected: false, apps: []),
        ]
        let plan = Launchers.plan(phones)
        #expect(plan.map(\.file) == ["Phone screen.app", "Chat.app", "chat (com.b).app", "com.c.app", "Phone screen.app"])
        #expect(plan.map(\.folder) == ["Apps on Pixel", "Apps on Pixel", "Apps on Pixel", "Apps on Pixel", "Phone apps.noindex/p2"])
        #expect(plan.map(\.visible) == [true, true, true, true, false])
        #expect(Launchers.sections(phones) == ["p1": "Apps on Pixel", "p2": "Apps on Pixel (p2)"])
        #expect(plan[0].package == Streaming.screen && plan[0].label == "Phone screen" && plan[0].appId == Paths.screenAppId("p1"))
        #expect(plan[1].appId == "phone.p1.com.a" && plan[1].iconStamp == "h1." + Icns.style)
        #expect(plan[3].label == "com.c")
    }

    @Test func infoPlistCarriesTheWindowsIdentity() {
        let spec = Launchers.plan([LauncherPhone(id: "p1", name: "Pixel", connected: true, apps: [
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
        #expect(p["KitePhoneVersion"] as? String == "1.0.4" && p["KitePhoneIconStamp"] as? String == "h9." + Icns.style)
        #expect((try? PropertyListSerialization.data(fromPropertyList: p, format: .xml, options: 0)) != nil)
    }

    @Test func whatToWriteMoveAndRemove() {
        func phones(_ connected: Bool, _ name: String = "Pixel") -> [LauncherPhone] {
            [LauncherPhone(id: "p1", name: name, connected: connected, apps: [
                LauncherApp(package: "com.a", label: "A", iconPng: "", iconStamp: "1"),
                LauncherApp(package: "com.b", label: "B", iconPng: "", iconStamp: "2"),
            ])]
        }
        let want = Launchers.plan(phones(true))
        func have(_ s: LauncherSpec, label: String? = nil, version: String = "1", stamp: String? = nil, folder: String? = nil) -> InstalledLauncher {
            InstalledLauncher(folder: folder ?? s.folder, file: s.file, phoneId: s.phoneId, package: s.package,
                              label: label ?? s.label, version: version, iconStamp: stamp ?? s.iconStamp)
        }
        // nothing there: all written
        var c = Launchers.changes(desired: want, installed: [], version: "1")
        #expect(c.write == want && c.move.isEmpty && c.remove.isEmpty)
        // all there as wanted: nothing
        c = Launchers.changes(desired: want, installed: want.map { have($0) }, version: "1")
        #expect(c.isEmpty)
        // a label, an icon, a new version: those written (in place)
        c = Launchers.changes(desired: want, installed: [have(want[0]), have(want[1], label: "Old"), have(want[2], stamp: "x")], version: "1")
        #expect(c.write.map(\.package) == ["com.a", "com.b"] && c.move.isEmpty && c.remove.isEmpty)
        c = Launchers.changes(desired: want, installed: want.map { have($0, version: "0.9") }, version: "1")
        #expect(c.write.count == 3)
        // the phone went away: every bundle moves to the store, nothing is rewritten
        let away = Launchers.plan(phones(false))
        c = Launchers.changes(desired: away, installed: want.map { have($0) }, version: "1")
        #expect(c.write.isEmpty && c.remove.isEmpty && c.move.count == 3)
        #expect(c.move.allSatisfy { $0.from.visible && !$0.to.visible && $0.to.folder == "Phone apps.noindex/p1" })
        // ... and back when it comes
        c = Launchers.changes(desired: want, installed: away.map { have($0) }, version: "1")
        #expect(c.move.count == 3 && c.move.allSatisfy { $0.to.folder == "Apps on Pixel" } && c.write.isEmpty)
        // came back with a changed icon: that one written in the section, its stored copy removed
        c = Launchers.changes(desired: want, installed: away.map { have($0, stamp: $0.package == "com.a" ? "old" : nil) }, version: "1")
        #expect(c.write.map(\.package) == ["com.a"] && c.move.count == 2 && c.remove.map(\.package) == ["com.a"])
        // the phone renamed: moved to the new section
        c = Launchers.changes(desired: Launchers.plan(phones(true, "My Pixel")), installed: want.map { have($0) }, version: "1")
        #expect(c.move.count == 3 && c.move.allSatisfy { $0.to.folder == "Apps on My Pixel" })
        // an app gone from the phone, a forgotten phone: removed
        let gone = InstalledLauncher(folder: "Apps on Pixel", file: "Z.app", phoneId: "p1", package: "com.z", label: "Z",
                                     version: "1", iconStamp: "")
        let other = InstalledLauncher(folder: "Apps on X", file: "Y.app", phoneId: "p9", package: "com.y", label: "Y",
                                      version: "1", iconStamp: "")
        c = Launchers.changes(desired: want, installed: want.map { have($0) } + [gone, other], version: "1")
        #expect(c.write.isEmpty && c.move.isEmpty && c.remove == [gone, other])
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

    @Test func dockTilesAsTheDockWritesThem() {
        let t = MacLauncherShell.tile("/Users/x/Library/Application Support/KitePhone/Apps on Pixel", label: "Apps on Pixel")
        let data = t["tile-data"] as? NSDictionary
        #expect(t["tile-type"] as? String == "directory-tile")
        #expect((data?["file-data"] as? NSDictionary)?["_CFURLString"] as? String
                == "file:///Users/x/Library/Application%20Support/KitePhone/Apps%20on%20Pixel/")
        #expect((data?["file-data"] as? NSDictionary)?["_CFURLStringType"] as? Int == 15)
        #expect(data?["file-label"] as? String == "Apps on Pixel")
        #expect(data?["arrangement"] as? Int == 1 && data?["displayas"] as? Int == 1 && data?["showas"] as? Int == 2)
        #expect(data?["file-type"] as? Int == 2)
        #expect(MacLauncherShell.tilePath(t) == "/Users/x/Library/Application Support/KitePhone/Apps on Pixel")
        // the Dock's own Downloads item is read too, and other kinds of tile are not folders
        let downloads: NSDictionary = ["tile-type": "directory-tile", "tile-data": ["file-data": [
            "_CFURLString": "file:///Users/x/Downloads/", "_CFURLStringType": 15]]]
        #expect(MacLauncherShell.tilePath(downloads) == "/Users/x/Downloads")
        #expect(MacLauncherShell.tilePath(["tile-type": "url-tile"] as NSDictionary) == nil)
        #expect(Launchers.samePath("/a/b/", "/a/b"))
    }
}

@Suite struct LauncherDiskTests {
    @Test func sectionWhileConnectedStoreWhileAway() throws {
        let dir = Temp.dir()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let shell = FakeShell()
        let l = LauncherFixture.launchers(dir, shell: shell)
        let icon = Paths.join(dir, "a.png")
        try LauncherFixture.png(128).write(to: URL(fileURLWithPath: icon))
        func phones(_ connected: Bool, name: String = "Pixel", maps: Bool = true) -> [LauncherPhone] {
            [LauncherPhone(id: "p1", name: name, connected: connected, apps: [
                LauncherApp(package: "com.a", label: "Chat", iconPng: icon, iconStamp: "h1"),
            ] + (maps ? [LauncherApp(package: "com.b", label: "Maps", iconPng: "", iconStamp: "")] : []))]
        }
        let section = Paths.join(l.root, "Apps on Pixel")
        let store = Paths.join(l.root, "Phone apps.noindex", "p1")

        // paired but away: an empty section (with the app's icon), the bundles in the store, nothing in the Dock
        l.apply(phones(false))
        #expect(LauncherFixture.ls(section) == [".kite-phone", "Icon\r"])
        #expect(LauncherFixture.ls(store) == ["Phone screen.app", "Chat.app", "Maps.app"])
        #expect(shell.dock.isEmpty && shell.restarts == 0 && shell.icons == [section])
        #expect(shell.registered.isEmpty)
        let chatStored = Paths.join(store, "Chat.app")
        let info = try #require(l.readBundle(store, "", "Chat.app"))
        #expect(info.phoneId == "p1" && info.package == "com.a" && info.label == "Chat" && info.version == "1.2.3" && info.iconStamp == "h1." + Icns.style)
        let exe = Paths.join(chatStored, "Contents", "MacOS", "KitePhoneWindow")
        var a = stat(), b = stat()
        #expect(stat(exe, &a) == 0 && stat(l.helperBinary, &b) == 0 && a.st_ino != b.st_ino)    // a file of its own (a clone)
        #expect(Launchers.sameProgram(exe, l.helperBinary))
        #expect(FileManager.default.contents(atPath: Paths.join(chatStored, "Contents", "Resources", "AppIcon.icns"))?.prefix(4) == Data("icns".utf8))
        let plist = Paths.join(chatStored, "Contents", "Info.plist")
        let written = try FileManager.default.attributesOfItem(atPath: plist)[.modificationDate] as? Date
        var ino = stat()
        _ = stat(chatStored, &ino)

        // connected: moved (not rewritten) into the section and registered
        Thread.sleep(forTimeInterval: 1.1)
        l.apply(phones(true))
        let chat = Paths.join(section, "Chat.app")
        #expect(LauncherFixture.ls(section) == [".kite-phone", "Icon\r", "Phone screen.app", "Chat.app", "Maps.app"])
        #expect(LauncherFixture.ls(store).isEmpty)
        #expect(try FileManager.default.attributesOfItem(atPath: Paths.join(chat, "Contents", "Info.plist"))[.modificationDate] as? Date == written)
        var moved = stat()
        #expect(stat(chat, &moved) == 0 && moved.st_ino == ino.st_ino)
        #expect(Set(shell.registered) == Set(["Phone screen.app", "Chat.app", "Maps.app"].map { Paths.join(section, $0) }))
        #expect(shell.dock.isEmpty && shell.restarts == 0)             // no Dock folder (owner, 2026-12-11)

        // a fresh start (the app restarted) with nothing changed: nothing touched
        let again = LauncherFixture.launchers(dir, shell: shell, helper: l.helperBinary)
        let before = shell.registered.count
        again.apply(phones(true))
        #expect(shell.registered.count == before && shell.unregistered.isEmpty)

        // a new helper program (the app was rebuilt): linked again, the bundle kept
        let newer = Paths.join(dir, "newer")
        try FileManager.default.createDirectory(atPath: newer, withIntermediateDirectories: true)
        let rebuilt = LauncherFixture.launchers(dir, shell: shell, helper: LauncherFixture.helper(newer))
        rebuilt.apply(phones(true))
        #expect(Launchers.sameProgram(Paths.join(chat, "Contents", "MacOS", "KitePhoneWindow"), rebuilt.helperBinary))

        // away again: unregistered and back in the store; the section stays, empty
        shell.running = ["org.kiteos.Phone.app.p1.com.a"]
        rebuilt.apply(phones(false))
        #expect(LauncherFixture.ls(section) == [".kite-phone", "Icon\r"])
        #expect(LauncherFixture.ls(store) == ["Phone screen.app", "Chat.app", "Maps.app"])
        #expect(Set(shell.unregistered) == Set(["Phone screen.app", "Chat.app", "Maps.app"].map { Paths.join(section, $0) }))

        // an earlier build's Dock folder (its record in the store) is taken out once; Maps left the phone
        try Data((section + "\n").utf8).write(to: URL(fileURLWithPath: Paths.join(store, ".dock-folder")))
        shell.dock = [section]
        rebuilt.apply(phones(true, maps: false))
        #expect(shell.dock.isEmpty && shell.restarts == 1 && !Files.exists(Paths.join(store, ".dock-folder")))
        #expect(LauncherFixture.ls(section).contains("Chat.app") && !LauncherFixture.ls(section).contains("Maps.app"))
        #expect(!LauncherFixture.ls(store).contains("Maps.app"))

        // a folder the person put in the Dock themselves is left there
        shell.dock = [section]
        rebuilt.apply(phones(true, maps: false))
        #expect(shell.dock == [section] && shell.restarts == 1)

        // renamed: the bundles move to the new section, the old one goes
        shell.dock = []
        rebuilt.apply(phones(true, name: "My Pixel", maps: false))
        let renamed = Paths.join(l.root, "Apps on My Pixel")
        #expect(!Files.exists(section))
        #expect(LauncherFixture.ls(renamed) == [".kite-phone", "Icon\r", "Phone screen.app", "Chat.app"])
        #expect(shell.dock.isEmpty)

        // something of the person's own in the root is never touched; forgotten: all of ours goes, and a Dock
        // folder pointing at the section with it
        let mine = Paths.join(l.root, "Apps on Mine")
        try FileManager.default.createDirectory(atPath: mine, withIntermediateDirectories: true)
        shell.dock = [renamed]
        let restarts = shell.restarts
        rebuilt.apply([])
        #expect(!Files.exists(renamed) && !Files.exists(store))
        #expect(Files.isDir(mine))
        #expect(shell.dock.isEmpty && shell.restarts == restarts + 1)
        #expect(shell.unregistered.contains(Paths.join(renamed, "Chat.app")))
    }

    @Test func theFirstVersionsFoldersAreTakenAway() throws {
        let dir = Temp.dir()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let shell = FakeShell()
        let l = LauncherFixture.launchers(dir, shell: shell)
        // what 69fb5c2 left in ~/Applications (marked), and a folder of the person's own of the same kind of name
        let legacy = Paths.join(dir, "Applications")
        let old = Launchers(root: legacy, helperBinary: l.helperBinary, version: "1.0.0", fallbackIcon: nil, shell: FakeShell(),
                            legacyRoot: nil)
        let phones = [LauncherPhone(id: "p1", name: "Pixel", connected: true, apps: [])]
        _ = old.prepare(phones[0], "Apps on Pixel")
        old.execute(Launchers.changes(desired: Launchers.plan(phones), installed: [], version: "1.0.0"))
        let mine = Paths.join(legacy, "Apps on Mine")
        try FileManager.default.createDirectory(atPath: mine, withIntermediateDirectories: true)
        #expect(Files.exists(Paths.join(legacy, "Apps on Pixel", "Phone screen.app")))
        l.apply(phones)
        #expect(!Files.exists(Paths.join(legacy, "Apps on Pixel")))
        #expect(Files.isDir(mine))
        #expect(shell.unregistered == [Paths.join(legacy, "Apps on Pixel", "Phone screen.app")])
        #expect(Files.exists(Paths.join(l.root, "Apps on Pixel", "Phone screen.app")))
    }

    @Test func ensureMakesOneAndRemoveAllTakesAll() async throws {
        let dir = Temp.dir()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let shell = FakeShell()
        let l = LauncherFixture.launchers(dir, shell: shell)
        let phones = [LauncherPhone(id: "p1", name: "Pixel", connected: true,
                                    apps: [LauncherApp(package: "com.a", label: "Chat", iconPng: "", iconStamp: "")])]
        let fallback = LauncherApp(package: "com.new", label: "New", iconPng: "", iconStamp: "")
        let section = Paths.join(l.root, "Apps on Pixel")
        #expect(l.ensureNow(phones, phoneId: "p1", package: "com.a", fallback: fallback) == Paths.join(section, "Chat.app"))
        #expect(shell.registered == [Paths.join(section, "Chat.app")] && shell.dock.isEmpty)
        // an app the list does not have yet
        #expect(l.ensureNow(phones, phoneId: "p1", package: "com.new", fallback: fallback) == Paths.join(section, "New.app"))
        #expect(l.ensureNow(phones, phoneId: "p9", package: "com.a", fallback: fallback) == nil)
        #expect(l.scan().count == 2)
        await l.removeAll()
        #expect(l.scan().isEmpty && !Files.exists(section) && !Files.exists(Paths.join(l.root, "Phone apps.noindex")))
        #expect(shell.dock.isEmpty && shell.restarts == 0)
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
        for c: FrameWire.Command in [.open(r), .restart(r), .activate, .close, .setFit(true), .setFit(false), .qualityMenu, .quit,
                                       .badge("3"), .badge("9+"), .badge("")] {
            let line = FrameWire.encode(c)
            #expect(!line.contains("\n"))
            #expect(FrameWire.decodeCommand(line) == c)
        }
        #expect(FrameWire.encode(.activate) == #"{"frame":"activate"}"#)
        #expect(FrameWire.encode(.setFit(true)) == #"{"fit":true,"frame":"setFit"}"#)
        #expect(FrameWire.encode(.qualityMenu) == #"{"frame":"qualityMenu"}"#)
        #expect(FrameWire.encode(.badge("3")) == #"{"frame":"badge","text":"3"}"#)
        #expect(FrameWire.decodeCommand(#"{"frame":"badge"}"#) == .badge(""))
        var sixty = r
        sixty.quality = 60
        #expect(FrameWire.decodeCommand(FrameWire.encode(.open(sixty))) == .open(sixty))   // the window's quality travels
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
        let events: [FrameWire.Event] = [.started, .fps(57), .fitPressed, .quality(60), .displayId(4), .ended(.closedByUser),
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
        #expect(FrameWire.encode(.quality(60)) == #"{"frame":"quality","n":60}"#)
        #expect(FrameWire.decodeEvent(#"{"frame":"quality"}"#) == nil)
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
        var first = 0
        remote.startHelper = { _, _ in first += 1 }
        try await r.agent.launchApp(phoneId: "aq1serial", package: "com.x")
        await until { first == 1 }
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
