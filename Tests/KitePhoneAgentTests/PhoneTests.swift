// Ports of KiteOS test_phone_status.py and the pure parts of test_phone_extras.py (Windows tests/PhoneTests.cs): the
// phone's own state from a real phone's dumpsys (Infinix HOT 60 Pro+, Android 16), the companion's lines and reads,
// and the Library's names and paths.
import Foundation
import KitePhoneCore
import Testing
@testable import KitePhoneAgent

@Suite struct PhoneTests {
    @Test func infinixOnWifiWithoutMobile() {
        let st = StatusText.parse(Fixture.text("status-infinix.txt"))
        #expect(st == PhoneRead(battery: 76, charging: true, wifi: "Residence4", wifiBars: 4, mobile: nil, mobileBars: 0, wifiLink: 65))
        #expect(StatusText.phoneWords(st) == "Battery 76 %, charging · Wi-Fi Residence4 · No mobile network")
    }

    @Test func onMobileWithoutWifi() {
        let st = StatusText.parse(Fixture.text("status-on-mobile.txt"))
        #expect(st.battery == 41 && !st.charging)
        #expect(st.wifi == nil && st.wifiBars == 0)
        #expect(st.mobile == "Telkomsel" && st.mobileBars == 3)
    }

    @Test func nothingAnswered() {
        #expect(StatusText.parse("").battery == nil)
        #expect(StatusText.phoneWords(nil) == "")
    }

    @Test func wifiBarsAndLinkWords() {
        #expect([-40, -60, -70, -80, -95, nil].map(StatusText.wifiBars) == [4, 3, 2, 1, 0, 0])
        var l = LinkInfo()
        l.connected = true
        l.how = "wifi"
        l.ms = 204
        #expect(StatusText.linkWords(l) == "Connected by Wi-Fi · 204 ms")
        l.fps = 30
        l.ms = 5
        #expect(StatusText.linkWords(l) == "Connected by Wi-Fi · 5 ms · 30 fps")
        var c = LinkInfo()
        c.connected = true
        c.how = "cable"
        #expect(StatusText.linkWords(c) == "Connected by cable")
        #expect(StatusText.linkWords(LinkInfo()) == "Not connected")
    }

    @Test func nowPlayingFromTheSessionsStack() {
        let sessions = Fixture.text("media-sessions.txt").components(separatedBy: "\n").filter { !$0.isEmpty }
        let m = StatusText.parseMedia(sessions)
        #expect(m?.package == "com.iwankurnia.music" && m?.title == "Rose Petals" && m?.artist == "S. Carey"
                && m?.album == "Hundred Acres" && m?.playing == true)
        #expect(StatusText.parseMedia(sessions.map { $0.replacingOccurrences(of: "PLAYING(3)", with: "PAUSED(2)") })?.playing == false)
        #expect(StatusText.parseMedia(Array(sessions[4...])) == nil)
        #expect(StatusText.parseMedia([]) == nil)
        #expect(StatusText.parse("@@MEDIA\n" + sessions.joined(separator: "\n")).media?.title == "Rose Petals")
        #expect(StatusText.mediaKeyArgs("next") == ["cmd", "media_session", "dispatch", "next"])
        #expect(StatusText.mediaKeyArgs("rm -rf") == nil)
    }

    @Test func statusReadSucceedsWithNothingPlaying() { #expect(StatusText.command.hasSuffix("true")) }

    @Test func ringerReadWithTheStatus() {
        #expect(StatusText.parse("level: 50\n@@WIFI\n@@TEL\n@@RINGER\n1\n@@MEDIA\n").ringer == "vibrate")
        #expect(StatusText.parse("level: 50\n").ringer == nil)
    }

    @Test func eventLines() {
        let line = #"{"type":"posted","key":"0|com.whatsapp|1|x|10","package":"com.whatsapp","app":"WhatsApp","title":"Ann","text":"Hi","when":5,"actions":[{"index":1,"title":"Mark as read"},{"index":"x","title":"bad"}]}"#
        let e = Companion.parseEvent(line)
        #expect(e?.type == "posted" && e?.app == "WhatsApp" && e?.when == 5)
        #expect(e?.actions == [NoteAction(1, "Mark as read")])
        // companion 1.0.44: already in the phone's tray when the stream opened; only a JSON true counts
        #expect(e?.earlier == false)
        #expect(Companion.parseEvent(#"{"type":"posted","key":"k","earlier":true}"#)?.earlier == true)
        #expect(Companion.parseEvent(#"{"type":"posted","key":"k","earlier":"true"}"#)?.earlier == false)
        #expect(Companion.parseEvent(#"{"type":"posted","key":"k","earlier":1}"#)?.earlier == false)
        #expect(Companion.parseEvent(#"{"type":"removed","key":"k"}"#)?.key == "k")
        let hello = Companion.parseEvent(#"{"type":"hello","ringer":"vibrate","media":4,"mediaMax":15}"#)
        #expect(hello?.ringer == "vibrate" && hello?.volume == 4 && hello?.volumeMax == 15)
        let loud = Companion.parseEvent(#"{"type":"ringer","mode":"loud"}"#)
        #expect(loud?.type == "ringer" && loud?.ringer == nil)
        for junk in ["", "nonsense", #"{"type":"posted"}"#, #"{"type":"other","key":"k"}"#, "[1]"] {
            #expect(Companion.parseEvent(junk) == nil, "\(junk)")
        }
    }

    @Test func clipboardLines() {
        let line = Companion.clipLine("héllo\nthere")!
        #expect(line.hasPrefix("S ") && line.hasSuffix("\n") && !line.dropLast().contains("\n"))
        let back = Companion.parseClipLine("C " + line.dropFirst(2).trimmingCharacters(in: .whitespacesAndNewlines))
        #expect(back?.kind == "clip" && back?.value == "héllo\nthere")
        #expect(Companion.parseClipLine("READY")?.kind == "ready")
        let err = Companion.parseClipLine("ERROR listen")
        #expect(err?.kind == "error" && err?.value == "listen")
        #expect(Companion.clipLine("") == nil)
        #expect(Companion.clipLine(String(repeating: "x", count: Companion.maxClip + 1)) == nil)
        for junk in ["C !!!", "C ", "N", "", "hello"] { #expect(Companion.parseClipLine(junk) == nil, "\(junk)") }
    }

    @Test func commandsAreQuotedForThePhone() {
        let args = Companion.dismissArgs("0|com.x|1|null|10123")
        #expect(Array(args.prefix(6)) == ["am", "broadcast", "-n", "org.kiteos.phone.companion/.CommandReceiver", "-a", "org.kiteos.phone.companion.DISMISS"])
        #expect(args.last == "'0|com.x|1|null|10123'")
        #expect(Array(Companion.pressArgs("k", 2).suffix(3)) == ["--ei", "index", "2"])
        #expect(Companion.ringerArgs("silent") == ["cmd", "audio", "set-ringer-mode", "SILENT"])
        #expect(Companion.ringerArgs("loud") == nil)
        #expect(Companion.listenerArgs(true)[2] == "allow_listener")
        #expect(Companion.listenerArgs(false)[3] == "org.kiteos.phone.companion/org.kiteos.phone.companion.PhoneNotifications")
        #expect(Array(Companion.volumeArgs(-3).suffix(3)) == ["--ei", "level", "0"])
    }

    @Test func keepAwakeCommands() {
        let a = Companion.connectedArgs(150, "eyvan's laptop")
        #expect(a[11] == "'eyvan'\"'\"'s laptop'")
        // low-latency Wi-Fi on the phone only over Wi-Fi (companion 1.0.40)
        let s = Companion.connectedArgs(75, "k", streaming: true)
        #expect(s[13] == "streaming" && s[14] == "true" && s[16] == "wifi_link" && s[17] == "false")
        #expect(Companion.connectedArgs(75, "k", streaming: true, wifiLink: true)[17] == "true")
        // managed sleep instead of the KiteOS lock (companion 1.0.41): the screen held only while dark
        #expect(s[21] == "--ez" && s[22] == "managed_sleep" && s[23] == "true")
        #expect(s[25] == "dark" && s[26] == "false")
        #expect(Companion.connectedArgs(75, "k", dark: true)[26] == "true")
        #expect(Companion.minVersion == 44)
        #expect(Companion.screenCommand.contains("app_process / org.kiteos.phone.companion.ScreenBridge"))
        #expect(Companion.screenCommand.hasPrefix("CLASSPATH=$(pm path org.kiteos.phone.companion | "))
        #expect([Companion.screenDark, Companion.screenLight, Companion.screenEnd] == ["DARK\n", "LIGHT\n", "END\n"])
        #expect(Companion.parseScreenLine("READY")?.kind == "ready")
        #expect(Companion.parseScreenLine("DARK\r")?.kind == "dark")
        #expect(Companion.parseScreenLine(" LIGHT")?.kind == "light")
        let err = Companion.parseScreenLine("ERROR lock nope")
        #expect(err?.kind == "error" && err?.value == "lock nope")
        #expect(Companion.parseScreenLine("READY")?.value == nil)
        for junk in ["", "DEBUG display on=true", "dark", "LIGHTS"] { #expect(Companion.parseScreenLine(junk) == nil, "\(junk)") }
        #expect(Companion.awakeArgs("reboot") == nil)
        #expect(Companion.awakeArgs("start")?.contains(".AwakeActivity") == false)
        #expect(Companion.awakeArgs("start")?.contains("org.kiteos.phone.companion/.AwakeActivity") == true)
        #expect(Companion.awakeArgs("renew")?[3] == "org.kiteos.phone.companion.RENEW")
    }

    @Test func mediaAndPackagesReads() {
        let doc = """
            {"total": 3, "offset": 0, "items": [
              {"id": 5, "kind": "video", "name": "a.mp4", "path": "/sdcard/DCIM/a.mp4", "size": 10, "duration": 3000},
              {"id": 6, "kind": "photo", "name": "b.jpg", "path": "relative/b.jpg"},
              {"id": 7, "kind": "photo", "name": "c.jpg", "path": "/sdcard/../etc/c.jpg"},
              {"id": "8", "path": "/sdcard/d.jpg"}]}
            """
        let m = Companion.parseMedia(Data(doc.utf8))
        #expect(m?.total == 3)
        #expect(m?.items.map(\.id) == [5])
        #expect(m?.items[0].kind == "video" && m?.items[0].key == "v5" && m?.items[0].duration == 3000)
        #expect(Companion.parseMedia(Data("oops".utf8)) == nil)
        #expect(Companion.thumbName("video", 5) == "v5")
        #expect(Companion.thumbName("photo", 6) == "i6")
        let jpeg = Data([0xff, 0xd8, 0xff] + [UInt8](repeating: 0x31, count: 10))
        let blob = Data([0, 0, 0, 2, 0x76, 0x35, 0, 0, 0, UInt8(jpeg.count)]) + jpeg + Data("junk".utf8)
        let thumbs = Companion.parseThumbs(blob)
        #expect(thumbs.count == 1 && thumbs[0].name == "v5" && thumbs[0].data == jpeg)
        let apps = Companion.parsePackages(Data("""
            {"apps": [{"package": "com.x", "label": "X", "version": "1.2", "apk": 100, "data_bytes": 5},
                      {"package": "bad name"}, {"label": "no package"}]}
            """.utf8))
        #expect(apps?.map(\.package) == ["com.x"])
        #expect(apps?[0].dataBytes == 5 && apps?[0].cacheBytes == nil && apps?[0].parts == 1 && apps?[0].enabled == true)
    }

    private func frame(_ name: String, _ data: Data) -> Data {
        func be(_ n: Int) -> Data { Data([UInt8(n >> 24 & 0xff), UInt8(n >> 16 & 0xff), UInt8(n >> 8 & 0xff), UInt8(n & 0xff)]) }
        return be(name.utf8.count) + Data(name.utf8) + be(data.count) + data
    }

    @Test func iconBundles() {
        let png = Data(Companion.pngMagic + [UInt8](repeating: 0, count: 20))
        // KiteOS test_parse_icon_bundle; the names are checked by the reader against the packages it asked for
        let both = frame("com.a", png) + frame("com.b", png)
        #expect(Companion.parseIconBundle(both).map(\.name) == ["com.a", "com.b"])
        #expect(Companion.parseIconBundle(Data("Error: java.io.FileNotFoundException".utf8)).isEmpty)
        #expect(Companion.parseIconBundle(both.dropLast(3)).map(\.name) == ["com.a"])   // a cut-off read keeps what came whole
        #expect(Companion.parseIconBundle(frame("com.a", Data("GIF89a".utf8))).isEmpty)
    }

    @Test func companionVersionAndState() {
        #expect(Companion.parseVersion("package:org.kiteos.phone.companion versionCode:28\n") == 28)
        #expect(Companion.parseVersion("") == 0)
        #expect(Companion.readState(Data(#"{"auto_connect":true,"lock":false,"usb_on_demand":true}"#.utf8))
                == CompanionState(autoConnect: true, lock: false, usbOnDemand: true))
        #expect(Companion.readState(nil) == CompanionState(autoConnect: false, lock: false, usbOnDemand: false))
    }

    @Test func pullNamesAreSafe() throws {
        #expect(LibraryText.safeName("../../etc/passwd") == "passwd")
        #expect(LibraryText.safeName("..") == "file")
        #expect(LibraryText.safeName("we:ird\u{1}name.jpg") == "we_ird_name.jpg")
        #expect(LibraryText.safeName("../b") == "b")
        #expect(LibraryText.safeName("", "") == "")
        let dir = Temp.dir()
        #expect(LibraryText.freePath(dir, "a.jpg") == Paths.join(dir, "a.jpg"))
        try Data("x".utf8).write(to: URL(fileURLWithPath: Paths.join(dir, "a.jpg")))
        #expect(LibraryText.freePath(dir, "a.jpg") == Paths.join(dir, "a (2).jpg"))
        try Files.makeDir(Paths.join(dir, "Folder"))
        #expect(LibraryText.freePath(dir, "Folder") == Paths.join(dir, "Folder (2)"))
        Files.remove(dir)
    }

    @Test func filesStayInThePhonesStorage() {
        for ok in ["/sdcard", "/sdcard/DCIM/a b.jpg", "/storage/ABCD-1234/x"] { #expect(LibraryText.phonePathOk(ok), "\(ok)") }
        for bad in ["/sdcard/../data", "/data/x", "sdcard/x", "/sdcard/x\ny", "/sdcardx", "/sdcard/./x", nil] as [String?] {
            #expect(!LibraryText.phonePathOk(bad), "\(bad ?? "nil")")
        }
        #expect(LibraryText.isProtected("/sdcard") && LibraryText.isProtected("/sdcard/Android") && !LibraryText.isProtected("/sdcard/DCIM"))
        #expect(LibraryText.parent("/sdcard/DCIM/a.jpg") == "/sdcard/DCIM")
    }

    /// The Files tab shows the microSD card too (owner, 2026-12-15): Android's mounted public volumes, an SD/MMC
    /// card by block major 179 (KiteOS test_memory_cards_from_the_phones_volumes).
    @Test func memoryCardsFromThePhonesVolumes() {
        let out = "private mounted null\npublic:179,2 mounted 6AB8-DE0D\nemulated;0 mounted null\n"
            + "public:8,1 mounted 1234-ABCD\npublic:179,9 unmounted 9999-0000\npublic:8,3 mounted ../x\n"
            + "public:8,5 mounted 5555-EEEE\r\npublic:8,6 mounted null\npublic:8,7 mounted -bad\n"
        #expect(LibraryText.parseVolumes(out) == [
            PhoneVolume(path: "/storage/6AB8-DE0D", name: "SD card", isCard: true),
            PhoneVolume(path: "/storage/1234-ABCD", name: "USB drive", isCard: false),
            PhoneVolume(path: "/storage/5555-EEEE", name: "USB drive 2", isCard: false),
        ])
        #expect(LibraryText.parseVolumes("public:179,1 mounted AAAA-0001\npublic:179,2 mounted AAAA-0002\n").map(\.name)
                == ["SD card", "SD card 2"])
        #expect(LibraryText.parseVolumes("").isEmpty && LibraryText.parseVolumes(nil).isEmpty)
        // a card's root and its Android folder are never deleted; what is in it may be
        for kept in ["/storage/6AB8-DE0D", "/storage/6AB8-DE0D/Android", "/storage/emulated/0", "/storage/emulated/0/Android",
                     "/storage/6AB8-DE0D/", "/storage", "/storage/emulated", "/sdcard", "/sdcard/Android", "/sdcard/"] {
            #expect(LibraryText.keptPath(kept), "\(kept)")
        }
        for gone in ["/storage/6AB8-DE0D/DCIM", "/sdcard/DCIM", "/storage/emulated/0/DCIM", "/storage/6AB8-DE0D/Android/data"] {
            #expect(!LibraryText.keptPath(gone), "\(gone)")
        }
        #expect(LibraryText.phonePathOk("/storage/6AB8-DE0D/DCIM/a.jpg"))
    }

    @Test func listingFoldersFirst() {
        let got = LibraryText.parseListing("regular file/12/2/b.txt\ndirectory/4096/1/DCIM\nsymbolic link/9/1/x\nnonsense\ndirectory/0/0/.\n", "/sdcard/")
        #expect(got.map(\.name) == ["DCIM", "b.txt", "x"])
        #expect(got.map(\.isFolder) == [true, false, false])
        #expect(got[0].path == "/sdcard/DCIM")
        #expect(got[1].size == 12)
    }

    @Test func apkOneFileOrParts() {
        #expect(LibraryText.apkPaths("package:/data/app/x/base.apk\n") == ["/data/app/x/base.apk"])
        #expect(LibraryText.apkPaths("package:/d/base.apk\npackage:/d/split_en.apk\nnonsense\n") == ["/d/base.apk", "/d/split_en.apk"])
    }

    @Test func runnableFilesAreNotOpened() {
        #expect(LibraryText.mayOpen("a.jpg") && LibraryText.mayOpen("notes.txt") && LibraryText.mayOpen("a.pdf"))
        for bad in ["Setup.app", "x.COMMAND", "a.sh", "run.pkg", "evil.webloc", "a.scpt", "a.dmg", "x.terminal", "a.jar"] {
            #expect(!LibraryText.mayOpen(bad), "\(bad)")
        }
    }
}
