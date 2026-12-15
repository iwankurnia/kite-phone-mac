// Ports of KiteOS tests/shell/test_phone_core.py (Windows tests/CoreTests.cs): what adb prints, QR pairing words,
// the records, settings; plus the Mac's own small parts (shell quoting, SHA-1, JSON).
import Foundation
import KitePhoneCore
import Testing
@testable import KitePhoneAgent

@Suite struct CoreTests {
    @Test func devicesLongList() {
        let d = AdbText.parseDevices(Fixture.text("devices-long.txt"))
        #expect(d.map(\.serial) == ["emulator-5554", "192.168.1.20:41234", "adb-R5CX1-AbCd._adb-tls-connect._tcp", "0123ABC", "XYZ"])
        #expect(d[0].state == "device" && d[0].model == "sdk_gphone64_x86_64" && !d[0].wifi)
        #expect(d[1].state == "offline" && d[1].wifi)
        #expect(d[2].wifi && d[2].model == "SH_M30")
        #expect(d[3].state == "no-permissions")
        #expect(d[4].state == "unauthorized" && d[4].usb == "1-2")
    }

    @Test func daemonNoiseIsSkipped() {
        #expect(AdbText.parseDevices("* daemon not running; starting now at tcp:5037\n* daemon started successfully\nList of devices attached\n").isEmpty)
    }

    @Test func trackBlocksSplitAcrossReads() {
        let p = TrackParser()
        let block = "emulator-5554\tdevice\n"
        let data = String(format: "%04x", block.count) + block
        let chars = Array(data)
        #expect(p.feed(String(chars[0..<3])) == nil)
        #expect(p.feed(String(chars[3..<10])) == nil)
        let output = p.feed(String(chars[10...]))
        #expect(output?.count == 1 && output?[0].serial == "emulator-5554" && output?[0].state == "device" && output?[0].wifi == false)
        #expect(p.feed("0000")?.count == 0)               // the phone went: a block of length 0
        let b2 = "a\toffline\n", b3 = "a\tdevice\n"
        #expect(p.feed(String(format: "%04x", b2.count) + b2 + String(format: "%04x", b3.count) + b3)?[0].state == "device")
    }

    /// adb's real stream from the owner's Windows laptop (2026-12-10): "\r\n" line ends, lengths that count only
    /// "\n", and the phone arriving in the second and third blocks of a fresh server.
    @Test func trackWindowsLineEnds() {
        let serial = "adb-357787510082895-tzVvEL._adb-tls-connect._tcp"
        let p = TrackParser()
        #expect(p.feed("0000")?.count == 0)
        let offline = p.feed("0048\(serial) offline transport_id:1\r\n")
        #expect(offline?.count == 1 && offline?[0].serial == serial && offline?[0].state == "offline")
        let device = p.feed("006f\(serial) device product:SH-M33 model:SH_M33 device:Lyle transport_id:1\r\n")
        #expect(device?.count == 1 && device?[0].state == "device" && device?[0].wifi == true)
        let q = TrackParser()
        #expect(q.feed("0048\(serial) offline transport_id:1\r") == nil)
        #expect(q.feed("\n006f\(serial) device product:SH-M33 model:SH_M33 device:Lyle transport_id:1\r\n")?[0].state == "device")
    }

    @Test func trackPlainTextFallback() {
        #expect(TrackParser().feed("emulator-5554\tdevice\n")?[0].serial == "emulator-5554")
    }

    @Test func mdnsServices() {
        let s = AdbText.parseMdns("List of discovered mdns services\n" +
                                  "kiteos-ab12cd34\t_adb-tls-pairing._tcp\t192.168.1.20:37000\n" +
                                  "adb-R5CX1-AbCd\t_adb-tls-connect._tcp.\t192.168.1.20:41234\n" +
                                  "garbage line\n")
        #expect(s == [MdnsService("kiteos-ab12cd34", "_adb-tls-pairing._tcp", "192.168.1.20:37000"),
                      MdnsService("adb-R5CX1-AbCd", "_adb-tls-connect._tcp", "192.168.1.20:41234")])
        #expect(Pairing.findService(s, "kiteos-ab12cd34") == "192.168.1.20:37000")
        #expect(Pairing.findService(s, "kiteos-other") == nil)
        #expect(Pairing.connectServices(s) == ["adb-R5CX1-AbCd": "192.168.1.20:41234"])
    }

    @Test func pairAndConnectWords() {
        #expect(AdbText.pairOk("Successfully paired to 192.168.1.20:37000 [guid=adb-R5CX1-AbCd]") == "adb-R5CX1-AbCd")
        #expect(AdbText.pairOk("Successfully paired to 192.168.1.20:37000") == "paired")
        #expect(AdbText.pairOk("Failed: Wrong password or connection was dropped.") == nil)
        #expect(AdbText.connectOk("connected to 192.168.1.20:41234"))
        #expect(AdbText.connectOk("already connected to 192.168.1.20:41234"))
        #expect(!AdbText.connectOk("failed to connect to '192.168.1.20:41234': Connection refused"))
        #expect(!AdbText.connectOk("cannot connect to 192.168.1.20:41234: No route to host"))
    }

    @Test func typedAddresses() {
        #expect(AdbText.validAddress("192.168.1.20:41234"))
        for bad in ["192.168.1.20", "999.1.1.1:5555", "1.2.3.4:0", "1.2.3.4:70000", "host:5555", "1.2.3.4:5555; rm -rf ~",
                    "1.2.3.4:5555\n", "", nil] as [String?] {
            #expect(!AdbText.validAddress(bad), "\(bad ?? "nil")")
        }
    }

    @Test func qrPayload() {
        #expect(Pairing.makeName { $0.first! } == "kiteos-aaaaaaaa")
        #expect(Pairing.makePassword { $0.first! } == String(repeating: "a", count: 12))
        #expect(Pairing.qrPayload("kiteos-x", "pw") == "WIFI:T:ADB;S:kiteos-x;P:pw;;")
        #expect(Pairing.qrPayload("a;b", "c:\"d") == "WIFI:T:ADB;S:a\\;b;P:c\\:\\\"d;;")
    }

    @Test func namesAreRandom() {
        let names = Set((0..<50).map { _ in Pairing.makeName() })
        let pws = Set((0..<50).map { _ in Pairing.makePassword() })
        #expect(names.count == 50 && pws.count == 50)
        #expect(pws.allSatisfy { $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) } })
    }

    @Test func idsAndPackages() {
        #expect(Names.phoneIdFor("R5CX1ABCD123") == "r5cx1abcd123")
        #expect(Names.phoneIdFor("a-b-c-d-e-f-g-h-i-j-k-l-m-n-o-p-q") == "abcdefghijklmnop")
        let hashed = Names.phoneIdFor("unknown", "emulator-5554")
        #expect(Names.validId(hashed) && hashed != Names.phoneIdFor("unknown", "emulator-5556"))
        #expect(Names.validId(Names.phoneIdFor("", "192.168.1.2:5555")))
        #expect(Names.phoneIdFor("0123456789ABCDEF", "x") != "0123456789abcdef")   // a well-known fake serial
        #expect(Names.validPackage("com.whatsapp") && Names.validPackage("org.mozilla.firefox_beta"))
        for bad in ["whatsapp", "com..x", "../../etc", "com.x;rm", "com.x y", "com.x\n", ".com.x", "", nil] as [String?] {
            #expect(!Names.validPackage(bad), "\(bad ?? "nil")")
        }
        #expect(!(Names.validId("../x") || Names.validId("ABC") || Names.validId("")))
    }

    @Test func cleanText() {
        #expect(Text.cleanText("  Whats\nApp\u{0} ") == "Whats App")
        #expect(Text.cleanText(String(repeating: "x", count: 200)) == String(repeating: "x", count: 80))
        #expect(Text.cleanText(nil) == "")
    }

    @Test func shellQuoting() {
        // Python's shlex.quote, as KiteOS uses it for every value in an adb shell command
        #expect(Text.shellQuote("") == "''")
        #expect(Text.shellQuote(nil) == "''")
        #expect(Text.shellQuote("abc") == "abc")
        #expect(Text.shellQuote("/sdcard/DCIM/a.jpg") == "/sdcard/DCIM/a.jpg")
        #expect(Text.shellQuote("a b") == "'a b'")
        #expect(Text.shellQuote("eyvan's laptop") == "'eyvan'\"'\"'s laptop'")
        #expect(Text.shellQuote("0|com.x|1|null|10123") == "'0|com.x|1|null|10123'")
        #expect(Text.shellQuote("$(reboot)") == "'$(reboot)'")
        #expect(Text.shellQuote("caf\u{e9}") == "'caf\u{e9}'")    // \w is ASCII in shlex
        #expect(Text.shellQuote("file:///sdcard/a.jpg") == "file:///sdcard/a.jpg")
        #expect(Text.shellQuote("a`b") == "'a`b'")
        #expect(Text.shellQuote("x\ny") == "'x\ny'")
        #expect(Text.shellQuote("-rf") == "-rf")          // as shlex: a word, never an option to the shell itself
    }

    @Test func sha1Vectors() {
        #expect(Text.sha1Hex("") == "da39a3ee5e6b4b0d3255bfef95601890afd80709")
        #expect(Text.sha1Hex("abc") == "a9993e364706816aba3e25717850c26c9cd0d89d")
        #expect(Text.sha1Hex(String(repeating: "a", count: 1000)) == "291e9a6c66994949b57ba5e650361e98fc36b1ba")
    }

    @Test func jsonKeepsOrderAndNumbers() {
        let v = JSONValue.parse(#"{"b":1,"a":[1.5,true,null,"x\n\u00e9\ud83d\ude00"],"c":{}}"#)
        #expect(v?.object?.keys == ["b", "a", "c"])
        #expect(v?["b"] == .int(1))
        #expect(v?["a"]?.array?[0] == .double(1.5))
        #expect(v?["a"]?.array?[3].string == "x\né😀")
        #expect(v?.text() == #"{"b":1,"a":[1.5,true,null,"x\né😀"],"c":{}}"#)
        #expect(v?.text(pretty: true, sortKeys: true) == "{\n  \"a\": [\n    1.5,\n    true,\n    null,\n    \"x\\né😀\"\n  ],\n  \"b\": 1,\n  \"c\": {}\n}")
        for junk in ["", "{", "{\"a\":}", "[1,]", "01", "{} x", "\"\u{1}\"", "nul"] { #expect(JSONValue.parse(junk) == nil, "\(junk)") }
        #expect(JSONValue.parse(Data([0x22, 0xff, 0x22])) == nil)     // not UTF-8
    }

    @Test func registryRoundTripAndForget() throws {
        let places = Places(home: Temp.dir())
        let r = Registry(places)
        r.add("abc123def", "AQUOS sense10", "adb-X._adb-tls-connect._tcp", "17", "adb-X")
        r.add("abc123def", "AQUOS sense10", "ABC123DEF", "17")
        #expect(Registry(places).get("abc123def")?.serials == ["adb-X._adb-tls-connect._tcp", "ABC123DEF"])
        #expect(r.findBySerial("ABC123DEF") == "abc123def")
        #expect(r.findBySerial("adb-X-other._adb-tls-connect._tcp") == "abc123def")    // by the pairing guid
        #expect(r.findBySerial("nobody") == nil)
        let apps = try r.saveApps("abc123def", [AppRecord("com.b", "beta"), AppRecord("com.a", "Alpha"), AppRecord("com.a", "dup"),
                                                AppRecord("../evil", "x"), AppRecord("com.c", "")], "scrcpy")
        #expect(apps.map(\.package) == ["com.a", "com.b", "com.c"])
        #expect(apps[2].label == "com.c")
        #expect(r.apps("abc123def").map(\.package) == ["com.a", "com.b", "com.c"])
        try Files.makeDir(places.iconsDir("abc123def"))
        try Data().write(to: URL(fileURLWithPath: places.iconFile("abc123def", "com.a")))
        let removed = r.forget("abc123def")
        #expect(removed.count == 2)           // apps.json and the icon
        #expect(!Files.exists(places.iconsDir("abc123def")))
        #expect(!Registry(places).contains("abc123def"))
        Files.remove(places.home)
    }

    @Test func registryKeepsUnknownKeysAndTheScreen() throws {
        let places = Places(home: Temp.dir())
        try Files.makeDir(places.stateDir)
        try Data(#"{"version":1,"phones":{"p1":{"name":"A","serials":["S"],"later":{"x":1},"screen":[1080,2400,420],"codec":"h265"}}}"#.utf8)
            .write(to: URL(fileURLWithPath: places.phonesFile))
        let r = Registry(places)
        let rec = try #require(r.get("p1"))
        #expect(rec.screen == [1080, 2400, 420])
        #expect(rec.codec == "h265")
        r.setAddress("p1", "192.168.0.5:5555")
        let text = try String(contentsOfFile: places.phonesFile, encoding: .utf8)
        #expect(text.contains("\"later\""))
        #expect(text.contains("\"address\": \"192.168.0.5:5555\""))
        #expect(text.range(of: "\"address\"")!.lowerBound < text.range(of: "\"name\"")!.lowerBound, "keys sorted")
        // KiteOS: the state folder is the user's alone
        let mode = (try FileManager.default.attributesOfItem(atPath: places.stateDir)[.posixPermissions] as? NSNumber)?.intValue
        #expect(mode == 0o700)
        Files.remove(places.home)
    }

    @Test func corruptRegistryIsEmpty() throws {
        let places = Places(home: Temp.dir())
        try Files.makeDir(places.stateDir)
        try Data("{not json".utf8).write(to: URL(fileURLWithPath: places.phonesFile))
        #expect(Registry(places).count == 0)
        try Data(#"{"phones": {"../x": {}, "good1": {"name": "A"}, "bad2": "str"}}"#.utf8).write(to: URL(fileURLWithPath: places.phonesFile))
        #expect(Registry(places).allIds == ["good1"])
        Files.remove(places.home)
    }

    @Test func settingsFile() throws {
        let dir = Temp.dir()
        let path = Paths.join(dir, "settings.json")
        #expect(SettingsStore.load(path) == PhoneSettings())
        var on = PhoneSettings()
        on.screenOff = true
        try SettingsStore.save(path, on)
        #expect(SettingsStore.load(path) == on)
        // the file is the Models' own JSON too (the UI may read it with Codable)
        #expect(try JSONDecoder().decode(PhoneSettings.self, from: Data(contentsOf: URL(fileURLWithPath: path))) == on)
        try Data("not json".utf8).write(to: URL(fileURLWithPath: path))
        #expect(SettingsStore.load(path) == PhoneSettings())
        try Data(#"{"screen_off": "yes", "sound": false, "active": 5}"#.utf8).write(to: URL(fileURLWithPath: path))
        var quiet = PhoneSettings()
        quiet.sound = false
        #expect(SettingsStore.load(path) == quiet)
        // the picture quality window open at: a choice, else Automatic (KiteOS load_settings)
        var sixty = PhoneSettings()
        sixty.quality = 60
        try SettingsStore.save(path, sixty)
        #expect(SettingsStore.load(path) == sixty)
        #expect(try JSONDecoder().decode(PhoneSettings.self, from: Data(contentsOf: URL(fileURLWithPath: path))) == sixty)
        for bad in [#"{"quality": 65}"#, #"{"quality": "80"}"#, #"{"quality": -1}"#, #"{"quality": true}"#] {
            try Data(bad.utf8).write(to: URL(fileURLWithPath: path))
            #expect(SettingsStore.load(path).quality == 0, "\(bad)")
            #expect(try JSONDecoder().decode(PhoneSettings.self, from: Data(bad.utf8)).quality == 0, "\(bad)")
        }
        #expect(SettingsStore.with(PhoneSettings(), "evil", true) == nil)
        #expect(SettingsStore.with(PhoneSettings(), "start_at_login", false)?.startAtLogin == false)
        Files.remove(dir)
    }

    @Test func noteBadgeText() {
        #expect(NoteBadge.text(0) == "" && NoteBadge.text(-2) == "")
        #expect(NoteBadge.text(1) == "1" && NoteBadge.text(9) == "9")
        #expect(NoteBadge.text(10) == "9+" && NoteBadge.text(250) == "9+")
    }

    @Test func fitIsRememberedPerApp() throws {
        let dir = Temp.dir()
        let path = Paths.join(dir, "phone-fit.txt")
        #expect(SettingsStore.keptPhoneSize(path).isEmpty)
        try SettingsStore.keepPhoneSize(path, "com.zhiliaoapp.musically", true)
        try SettingsStore.keepPhoneSize(path, "com.instagram.android", true)
        #expect(SettingsStore.keptPhoneSize(path) == ["com.zhiliaoapp.musically", "com.instagram.android"])
        try SettingsStore.keepPhoneSize(path, "com.instagram.android", false)
        #expect(try String(contentsOfFile: path, encoding: .utf8) == "com.zhiliaoapp.musically\n")
        let h = try FileHandle(forWritingTo: URL(fileURLWithPath: path))
        h.seekToEndOfFile()
        h.write(Data("not a package!\n".utf8))
        try h.close()
        #expect(SettingsStore.keptPhoneSize(path) == ["com.zhiliaoapp.musically"])
        Files.remove(dir)
    }

    @Test func awayPhoneFoundByItsAnnouncedName() {
        let services = [
            MdnsService("adb-15516705CT003604-CurjuY", "_adb-tls-connect._tcp.", "192.168.0.181:46025"),
            MdnsService("adb-OTHER123-Ab", "_adb-tls-connect._tcp", "192.168.0.9:41000"),
            MdnsService("adb-15516705CT003604-CurjuY", "_adb-tls-pairing._tcp", "192.168.0.181:37000"),
        ]
        let byName = [(id: "15516705ct003604", rec: PhoneRecord(serials: ["adb-15516705CT003604-CurjuY._adb-tls-connect._tcp"]))]
        let t = Pairing.awayTargets(services, byName, [])
        #expect(t.count == 1 && t[0].id == "15516705ct003604" && t[0].name == "adb-15516705CT003604-CurjuY._adb-tls-connect._tcp")
        let bySerial = [(id: "15516705ct003604", rec: PhoneRecord(serials: ["192.168.0.181:37727"]))]
        #expect(Pairing.awayTargets(services, bySerial, []).first?.id == "15516705ct003604")
        #expect(Pairing.awayTargets(services, byName, ["15516705ct003604"]).isEmpty)
        #expect(Pairing.awayTargets([], byName, []).isEmpty)
        let stranger = [(id: "aq1serial", rec: PhoneRecord(serials: ["adb-AQ1SERIAL-x._adb-tls-connect._tcp"]))]
        #expect(Pairing.awayTargets(services, stranger, []).isEmpty)
    }

    @Test func phoneAddressFromItsAnnouncement() {
        let services = [MdnsService("adb-15516705CT003604-CurjuY", "_adb-tls-connect._tcp", "192.168.0.181:43727")]
        let rec = PhoneRecord(serials: ["adb-15516705CT003604-CurjuY._adb-tls-connect._tcp"])
        #expect(Pairing.addressOf(services, "15516705ct003604", rec) == "192.168.0.181:43727")
        #expect(Pairing.addressOf([], "15516705ct003604", rec) == nil)
    }

    @Test func ownAdbPort() {
        #expect(Adb.port == "5039")
        if !Adb.remoteServer { #expect(Adb.ownServer()["ANDROID_ADB_SERVER_PORT"] == "5039") }
        // KiteOS: with ADB_SERVER_SOCKET set the agent never kills the server (it is someone else's)
        #expect(Adb.remoteServer == !(ProcessInfo.processInfo.environment["ADB_SERVER_SOCKET"] ?? "").isEmpty)
    }
}
