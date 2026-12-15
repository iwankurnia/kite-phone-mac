// The Mac's own parts: the socket protocol (a real round trip over a Unix socket in a temporary home, as the CLI
// talks to the resident app), the CLI's names, the Library's flows with the fake adb, and real child processes
// (/bin/echo, /bin/cat: no adb, no phone).
import Foundation
import KitePhoneCore
import Testing
@testable import KitePhoneAgent

@MainActor @Suite struct MacTests {
    @Test func socketAnswersInJsonLines() async {
        let r = Rig.connected()
        let server = SocketServer(agent: r.agent, path: r.places.socketPath)
        let state = JSONValue.parse(await server.handle(#"{"method":"GetState"}"#))
        #expect(state?["ok"]?.isTrue == true)
        #expect(state?["result"]?["phones"]?.array?.first?["id"]?.string == "aq1serial")
        let bad = JSONValue.parse(await server.handle(#"{"method":"LaunchApp","args":["aq1serial","../x"]}"#))
        #expect(bad?["ok"] == .bool(false))
        #expect(bad?["error"]?["name"]?.string == "BadPackage")
        #expect(JSONValue.parse(await server.handle("nonsense"))?["error"]?["name"]?.string == "BadRequest")
        #expect(JSONValue.parse(await server.handle(#"{"method":"Nope"}"#))?["error"]?["name"]?.string == "BadRequest")
        let notified = JSONValue.parse(await server.handle(#"{"method":"Notify","args":["Hello"]}"#))
        #expect(notified?["ok"]?.isTrue == true && r.notifier.toasts.contains("Hello"))
        let set = JSONValue.parse(await server.handle(#"{"method":"SetSetting","args":["screen_off","true"]}"#))
        #expect(set?["ok"]?.isTrue == true && r.agent.state.settings.screenOff)
        let quality = JSONValue.parse(await server.handle(#"{"method":"SetSetting","args":["quality",70]}"#))
        #expect(quality?["ok"]?.isTrue == true && r.agent.state.settings.quality == 70)
        let auto = JSONValue.parse(await server.handle(#"{"method":"SetSetting","args":["quality","auto"]}"#))
        #expect(auto?["ok"]?.isTrue == true && r.agent.state.settings.quality == 0)
        let badQuality = JSONValue.parse(await server.handle(#"{"method":"SetSetting","args":["quality","65"]}"#))
        #expect(badQuality?["error"]?["name"]?.string == "BadSetting" && r.agent.state.settings.quality == 0)
        let nobody = JSONValue.parse(await server.handle(#"{"method":"Forget","args":["nobody"]}"#))
        #expect(nobody?["error"]?["name"]?.string == "NoPhone")
        let status = JSONValue.parse(await server.handle(#"{"method":"GetPhoneStatus","args":["aq1serial"]}"#))
        #expect(status?["ok"]?.isTrue == true)
        let fit = JSONValue.parse(await server.handle(#"{"method":"ToggleFit","args":["aq1serial","com.x"]}"#))
        #expect(fit?["result"]?.string == "phone")
        let quit = await server.respond(#"{"method":"Quit"}"#)
        #expect(quit.quit && JSONValue.parse(quit.reply)?["ok"]?.isTrue == true)
    }

    @Test func socketRoundTripInATemporaryHome() async throws {
        let r = Rig.connected()
        let server = SocketServer(agent: r.agent, path: r.places.socketPath)
        var shown = 0
        server.onShowPhoneWindow = { shown += 1 }
        #expect(server.start())
        defer { server.stop() }
        // the socket is this user's alone
        let mode = (try FileManager.default.attributesOfItem(atPath: r.places.socketPath)[.posixPermissions] as? NSNumber)?.intValue
        #expect(mode == 0o600)
        // a second instance does not take it over
        let other = SocketServer(agent: r.agent, path: r.places.socketPath)
        #expect(!other.start())
        let path = r.places.socketPath
        let replies = await Task.detached { () -> [String] in
            guard let fd = UnixSocket.connect(path) else { return [] }
            defer { close(fd) }
            let reader = LineReader(fd)
            var out: [String] = []
            for request in [#"{"method":"GetState"}"#, #"{"method":"Show"}"#, #"{"method":"ListApps","args":["aq1serial"]}"#,
                            #"{"method":"CloseApp","args":["aq1serial"]}"#] {
                _ = UnixSocket.writeAll(fd, request + "\n")
                out.append(reader.next(timeout: 10) ?? "")
            }
            return out
        }.value
        #expect(replies.count == 4)
        #expect(JSONValue.parse(replies[0])?["result"]?["phones"]?.array?.count == 1)
        #expect(JSONValue.parse(replies[1])?["ok"]?.isTrue == true && shown == 1)
        #expect(JSONValue.parse(replies[2])?["result"]?.array?.isEmpty == true)
        #expect(JSONValue.parse(replies[3])?["error"]?["message"]?.string == "Missing package.")
    }

    @Test func staleSocketIsReplaced() throws {
        let r = Rig()
        // a socket file nobody listens on (an app that crashed)
        try Data().write(to: URL(fileURLWithPath: r.places.socketPath))
        let server = SocketServer(agent: r.agent, path: r.places.socketPath)
        #expect(server.start())
        server.stop()
        #expect(!Files.exists(r.places.socketPath))
    }

    @Test func commandLineNames() throws {
        #expect(Cli.parseAppId("phone.p1.com.x")! == ("p1", "com.x"))
        #expect(Cli.parseAppId(Paths.appIdFor("p1", "com.x.y"))! == ("p1", "com.x.y"))
        #expect(Cli.parseAppId("phone.../x.com.x") == nil)
        #expect(Cli.parseAppId("other.p1.com.x") == nil)
        let phones = [JSONObject([("id", .string("p1"))]), JSONObject([("id", .string("p2"))])]
        #expect(try Cli.pick(phones, ["com.x"], needPackage: true) == ("p1", "com.x"))
        #expect(try Cli.pick(phones, ["p2", "com.x"], needPackage: true) == ("p2", "com.x"))
        #expect(try Cli.pick(phones, []) == ("p1", nil))
        #expect(throws: Cli.CliError.self) { try Cli.pick([], []) }
        #expect(Cli.isCommand(["status"]) && Cli.isCommand(["launch", "com.x"]) && Cli.isCommand(["--help"]))
        #expect(!Cli.isCommand([]) && !Cli.isCommand(["-psn_0_12345"]) && !Cli.isCommand(["--menu-bar"]))
        #expect(Cli.isCommand(["quality", "phone.p1.com.x"]))
        #expect(Cli.qualityChoice("auto") == 0 && Cli.qualityChoice("80") == 80 && Cli.qualityChoice("50%") == 50)
        #expect(Cli.qualityChoice("65") == nil && Cli.qualityChoice("high") == nil && Cli.qualityChoice("") == nil)
        #expect(Cli.settingNames.map(\.name).allSatisfy { PhoneSettings.boolNames.contains($0) })
        #expect(Cli.openArgs().contains("--menu-bar"))
    }

    @Test func libraryFilesFlow() async throws {
        let r = Rig.connected()
        let lib = r.agent.library
        r.adb.answers["shell cd /sdcard/DCIM && stat"] = AdbResult(0, "directory/4096/1/Camera\nregular file/5/2/.hidden\nregular file/9/3/a.jpg\n")
        let files = try await lib.list(phoneId: "aq1serial", folder: "/sdcard/DCIM", hidden: false)
        #expect(files.map(\.name) == ["Camera", "a.jpg"])
        #expect(try await lib.list(phoneId: "aq1serial", folder: "/sdcard/DCIM", hidden: true).count == 3)
        #expect(await phoneError { _ = try await lib.list(phoneId: "aq1serial", folder: "/data", hidden: false) } == "Failed")
        #expect(await phoneError { _ = try await lib.list(phoneId: "nobody", folder: "/sdcard", hidden: false) } == "NoPhone")
        // pull: a file and a folder, into a folder here, progress after each
        let here = Paths.join(r.places.home, "Downloads")
        r.adb.folders = ["/sdcard/DCIM/Camera"]
        var steps: [Double] = []
        let got = try await lib.pull(phoneId: "aq1serial", phonePaths: ["/sdcard/DCIM/a.jpg", "/sdcard/DCIM/Camera"],
                                     localFolder: here, progress: { steps.append($0) })
        #expect(got == [Paths.join(here, "a.jpg"), Paths.join(here, "Camera")])
        #expect(steps == [0.5, 1.0])
        #expect(Files.isFile(Paths.join(here, "a.jpg")) && Files.isDir(Paths.join(here, "Camera")))
        // again: a free name
        let again = try await lib.pull(phoneId: "aq1serial", phonePaths: ["/sdcard/DCIM/a.jpg"], localFolder: here, progress: nil)
        #expect(again == [Paths.join(here, "a (2).jpg")])
        // push: quoted, scanned
        try await lib.push(phoneId: "aq1serial", localPaths: [Paths.join(here, "a.jpg")], phoneFolder: "", progress: nil)
        #expect(r.adb.called("AQ1|push \(here)/a.jpg /sdcard/Download/a.jpg"))
        #expect(r.adb.called("MEDIA_SCANNER_SCAN_FILE -d file:///sdcard/Download/a.jpg"))
        // delete: the roots never; a file with a quoted path
        #expect(await phoneError { try await lib.delete(phoneId: "aq1serial", phonePaths: ["/sdcard/Android"]) } == "Failed")
        try await lib.delete(phoneId: "aq1serial", phonePaths: ["/sdcard/DCIM/my photo.jpg"])
        #expect(r.adb.called("shell rm -rf -- '/sdcard/DCIM/my photo.jpg'"))
        // a memory card: listed by `sm list-volumes public`; its root never deleted, what is on it may be
        r.adb.answers["shell sm list-volumes public"] = AdbResult(0, "private mounted null\npublic:179,2 mounted 6AB8-DE0D\n")
        #expect(await lib.volumes(phoneId: "aq1serial") == [PhoneVolume(path: "/storage/6AB8-DE0D", name: "SD card", isCard: true)])
        #expect(await lib.volumes(phoneId: "nobody").isEmpty)
        #expect(await phoneError { try await lib.delete(phoneId: "aq1serial", phonePaths: ["/storage/6AB8-DE0D"]) } == "Failed")
        #expect(await phoneError { try await lib.delete(phoneId: "aq1serial", phonePaths: ["/storage/6AB8-DE0D/Android"]) } == "Failed")
        try await lib.delete(phoneId: "aq1serial", phonePaths: ["/storage/6AB8-DE0D/DCIM/a.jpg"])
        #expect(r.adb.called("shell rm -rf -- /storage/6AB8-DE0D/DCIM/a.jpg"))
        r.adb.answers["shell sm list-volumes public"] = AdbResult(1, "", "no")
        #expect(await lib.volumes(phoneId: "aq1serial").isEmpty)
        // rename and a new folder
        r.adb.answers["shell test -e"] = AdbResult(0, "taken\n")
        #expect(await phoneError { try await lib.rename(phoneId: "aq1serial", phonePath: "/sdcard/DCIM/a.jpg", newName: "b.jpg") } == "Failed")
        try await lib.newFolder(phoneId: "aq1serial", parent: "/sdcard", name: "New $(folder)")
        #expect(r.adb.called("shell mkdir '/sdcard/New $(folder)'"))
        // open: pulled into the cache, quarantined, opened; programs never
        try await lib.open(phoneId: "aq1serial", phonePath: "/sdcard/DCIM/a.jpg")
        let opened = try #require(r.rt.opened.last)
        #expect(opened.hasPrefix(r.places.cache("browse", "aq1serial")))
        #expect(getxattr(opened, "com.apple.quarantine", nil, 0, 0, 0) > 0)
        #expect(await phoneError { try await lib.open(phoneId: "aq1serial", phonePath: "/sdcard/Download/x.command") } == "Failed")
        // a drag out: into the cache too
        let dragged = try await lib.pullForDrag(phoneId: "aq1serial", phonePaths: ["/sdcard/DCIM/a.jpg"])
        #expect(dragged.count == 1 && dragged[0].hasPrefix(r.places.cacheDir))
        // away: NotConnected
        r.agent.onDevices([])
        #expect(await phoneError { _ = try await lib.list(phoneId: "aq1serial", folder: "/sdcard", hidden: false) } == "NotConnected")
    }

    @Test func libraryPhotosAndApps() async throws {
        let r = Rig.connected()
        let lib = r.agent.library
        r.adb.reads[Companion.mediaUri(0, 120)] = Data(#"{"total":1,"offset":0,"items":[{"id":5,"kind":"photo","name":"a.jpg","path":"/sdcard/DCIM/a.jpg","size":3}]}"#.utf8)
        let page = try await lib.media(phoneId: "aq1serial", offset: 0, count: 120)
        #expect(page.total == 1 && page.items[0].key == "i5")
        let jpeg = Data([0xff, 0xd8, 0xff, 1, 2])
        r.adb.reads[Companion.thumbsUri(["i5"])] = Data([0, 0, 0, 2, 0x69, 0x35, 0, 0, 0, 5]) + jpeg
        let thumbs = try await lib.thumbs(phoneId: "aq1serial", items: page.items)
        #expect(thumbs["i5"].map { FileManager.default.contents(atPath: $0) } == jpeg)
        r.adb.reads[Companion.packagesUri] = Data(#"{"apps":[{"package":"com.x","label":"X","version":"1.2","apk":100,"system":false,"launchable":true}]}"#.utf8)
        let apps = try await lib.packages(phoneId: "aq1serial")
        #expect(apps.count == 1 && apps[0].appBytes == 100 && apps[0].launchable)
        #expect(r.adb.called("appops set org.kiteos.phone.companion GET_USAGE_STATS allow"))
        // save APK: one file, or a folder of parts
        let here = Paths.join(r.places.home, "Downloads")
        r.adb.answers["shell pm path com.x"] = AdbResult(0, "package:/data/app/x/base.apk\n")
        let one = try await lib.saveApk(phoneId: "aq1serial", app: apps[0], localFolder: here)
        #expect(one == Paths.join(here, "X 1.2.apk"))
        r.adb.answers["shell pm path com.x"] = AdbResult(0, "package:/d/base.apk\npackage:/d/split_en.apk\n")
        let parts = try await lib.saveApk(phoneId: "aq1serial", app: apps[0], localFolder: here)
        #expect(parts == Paths.join(here, "X 1.2") && Files.isFile(Paths.join(parts, "split_en.apk")))
        // install the folder back: install-multiple with its parts in order
        r.adb.answers["install-multiple"] = AdbResult(0, "Success\n")
        try await lib.install(phoneId: "aq1serial", apkPaths: [parts], progress: nil)
        #expect(r.adb.called("install-multiple -r \(parts)/base.apk \(parts)/split_en.apk"))
        r.adb.answers["install -r"] = AdbResult(1, "", "Failure [INSTALL_FAILED_OLDER_SDK]")
        #expect(await phoneError { try await lib.install(phoneId: "aq1serial", apkPaths: [one], progress: nil) } == "Failed")
        r.adb.answers["shell pm uninstall"] = AdbResult(0, "Success\n")
        try await lib.uninstall(phoneId: "aq1serial", package: "com.x")
        try await lib.stop(phoneId: "aq1serial", package: "com.x")
        #expect(r.adb.called("shell am force-stop com.x"))
        #expect(await phoneError { try await lib.uninstall(phoneId: "aq1serial", package: "com.x; reboot") } == "BadPackage")
    }

    @Test nonisolated func realChildProcesses() throws {
        // one-shot: exit codes, output, a missing program, a timeout
        let ok = ProcessRunner.run("/bin/echo", ["hello"], env: [:], timeout: 10)
        #expect(ok.code == 0 && Text.utf8(ok.out) == "hello\n")
        #expect(ProcessRunner.run("/nonexistent/tool", [], env: [:], timeout: 5).code == 127)
        let slow = ProcessRunner.run("/bin/sleep", ["5"], env: [:], timeout: 0.3)
        #expect(slow.code == 124 && slow.err == "timed out")
        // the environment goes to the child
        let env = ProcessRunner.run("/usr/bin/env", [], env: ["ANDROID_ADB_SERVER_PORT": "5039"], timeout: 10)
        #expect(Text.utf8(env.out).contains("ANDROID_ADB_SERVER_PORT=5039"))
        // long-lived: lines in order, then the end; standard input written
        let lines = Locked<[String]>([])
        let ended = DispatchSemaphore(value: 0)
        let child = try RealChild(ChildSpec("/bin/cat", [], [:], stdin: true),
                                  onLine: { line in lines.with { $0.append(line) } },
                                  onExit: { _ in ended.signal() })
        #expect(child.write("one\ntwo\r\n"))
        Thread.sleep(forTimeInterval: 0.3)
        child.stop()
        #expect(ended.wait(timeout: .now() + 5) == .success)
        #expect(lines.value == ["one", "two"])
        #expect(!child.write("late\n"))
    }

    @Test func machineNameIsShort() {
        let name = Agent.machineName()
        #expect(!name.isEmpty && !name.hasSuffix(".local"))
    }
}
