// Ports of KiteOS test_phone_core.py's sessions tests (Windows tests/StreamingTests.cs): the stream's settings,
// display sizes, stream profiles; plus the Mac's own window plan and BSD ping's summary (real output fixtures).
import Foundation
import KitePhoneCore
import Testing
@testable import KitePhoneAgent

@Suite struct StreamingTests {
    static let clean = LinkQuality(4.0, 2.0, 0.0)
    static let infinix = LinkQuality(70.793, 57.465, 0.0)     // KiteOS PING fixture, as parse_ping read it

    @Test func scrcpyArgs() {
        var a = Streaming.scrcpyArgs("emulator-5554", "com.whatsapp", "WhatsApp", mode: "saving")
        for x in ["--serial=emulator-5554", "--start-app=com.whatsapp", "--max-fps=15", "--new-display=360x640/160",
                  "--flex-display", "--no-vd-system-decorations", "--keyboard=sdk", "--raw-key-events",
                  "--display-ime-policy=hide", "--window-title=WhatsApp"] {
            #expect(a.contains(x), "\(x)")
        }
        #expect(!(a.contains("--no-audio") || a.contains("--turn-screen-off")))
        #expect(Streaming.scrcpyArgs("s", "com.x", "X", screenOff: true).contains("--turn-screen-off"))
        a = Streaming.scrcpyArgs("s", "com.x", "X\nY", mode: "ac", audio: false, restart: true, size: "720x1280/320")
        for x in ["--new-display=720x1280/320", "--start-app=+com.x", "--max-fps=30", "--no-audio", "--video-bit-rate=8M", "--window-title=X Y"] {
            #expect(a.contains(x), "\(x)")
        }
        #expect(Streaming.scrcpyArgs("s", "com.x", "X", mode: "ac", rate: "3M").contains("--video-bit-rate=3M"))
    }

    @Test func bitRateFollowsTheConnection() {
        #expect(Streaming.bitRate("ac", "cable") == "16M")
        #expect(Streaming.bitRate("balanced", "cable") == "16M")
        #expect(Streaming.bitRate("ac", "wifi", 65) == "6M")
        #expect(Streaming.bitRate("ac", "wifi", 19) == "2M")
        #expect(Streaming.bitRate("ac", "wifi", 390, Self.clean) == "6M")
        #expect(Streaming.bitRate("balanced", "wifi", 390, Self.clean) == "4M")
        #expect(Streaming.bitRate("ac", "wifi", nil) == "4M")
        #expect(Streaming.bitRate("ac", "wifi", 65, LinkQuality(0, 120.0, 0.0)) == "4M")
        #expect(Streaming.bitRate("saving", "wifi", 65) == "2M")
        #expect(Streaming.bitRate("saving", "cable") == "2M")
        #expect(Streaming.bitsPerSecond("16M") == 16_000_000 && Streaming.bitsPerSecond("256K") == 256_000)
    }

    @Test func listAppsAndFailures() {
        let apps = Streaming.parseListApps("[server] INFO: List of apps:\n" +
                                           " * Settings                        com.android.settings\n" +
                                           " - WhatsApp                        com.whatsapp\n" +
                                           " - Two  Spaces  Name               org.example.two\n" +
                                           " - bad                             ../../x\n")
        #expect(apps == [AppRecord("com.android.settings", "Settings", system: true), AppRecord("com.whatsapp", "WhatsApp"),
                         AppRecord("org.example.two", "Two  Spaces  Name")])
        #expect(Streaming.failureReason("ERROR: Could not find any ADB device").contains("not connected"))
        #expect(Streaming.failureReason("adb: device unauthorized.").contains("allowed"))
        #expect(Streaming.failureReason("ERROR: Something odd\nERROR: Server died") == "Server died")
        #expect(Streaming.failureReason("") == "The app could not be opened.")
    }

    @Test func displayFollowsScreenScale() {
        #expect(Streaming.displaySize() == "360x640/160")
        #expect(Streaming.displaySize(2) == "720x1280/320")
        #expect(Streaming.displaySize(1.25) == "448x800/200")
        #expect(Streaming.displaySize(1, 700) == "344x608/152")
        #expect(Streaming.displaySize(1, 300) == "216x384/96")
        #expect(Streaming.displaySize(0.5) == "176x320/80")             // a low picture quality at 1x
        #expect(Streaming.displaySize(0.25) == "176x320/80")            // never under half a pixel a point (KiteOS MIN_DRAW)
    }

    @Test func windowsTakeThePhonesShape() {
        let infinix = Streaming.parsePhoneScreen("Physical size: 1080x2400\nPhysical density: 420")!
        #expect(infinix == [1080, 2400, 420])
        #expect(Streaming.phoneScreenDp(infinix) == (411, 914))
        let fixed = Streaming.newDisplay(infinix, 1.25, 864.0, follow: false)
        #expect(fixed.size == "1080x2400/420" && fixed.window! == (432, 968))
        let follow = Streaming.newDisplay(infinix, 1.25, 864.0)
        #expect(follow.size == "512x968/200" && follow.window == nil)
        #expect(Streaming.windowPoints(1.25, 864.0, (411, 914), follow: true) == (410, 774))
        #expect(Streaming.followDisplay(1, nil, (411, 914)) == "408x912/160")
        #expect(Streaming.windowPoints(1.25, 864.0, Streaming.phoneScreenDp(infinix)) == (346, 774))
        #expect(Streaming.newDisplay(nil, 1.25).size == "448x800/200")
        #expect(Streaming.parsePhoneScreen("Physical size: 1080x2400\nOverride size: 720x1600\nPhysical density: 420\nOverride density: 320") == [720, 1600, 320])
        #expect(Streaming.parsePhoneScreen("Physical size: 2400x1080\nPhysical density: 420") == [1080, 2400, 420])
        #expect(Streaming.parsePhoneScreen("") == nil)
        let a = Streaming.scrcpyArgs("s", "com.x", "X", size: "1080x2400/420", window: (432, 968))
        #expect(a.contains("--new-display=1080x2400/420") && a.contains("--max-size=968") && !a.contains("--flex-display"))
        #expect(Streaming.scrcpyArgs("s", "com.x", "X").contains("--flex-display"))
    }

    /// The Mac: one dp a point; the display is the window's points × 70 % of the backing scale (1.4 on Retina) in
    /// pixels at 160 × that dpi.
    @Test func macWindowPlan() {
        let infinix = [1080, 2400, 420]          // 411 × 914 dp
        // a 14-inch MacBook Pro's visible frame (1512 × 944 points, Retina): the phone's width, the height that fits
        var p = Streaming.plan(phoneScreen: infinix, screen: ScreenInfo(width: 1512, height: 944, scale: 2), follow: true, isScreen: false, quality: 70)
        #expect(p == Streaming.WindowPlan(displayWidth: 576, displayHeight: 1264, displayDpi: 224, flex: true, maxSize: 1920,
                                          windowWidth: 411, windowHeight: 903))
        // room for the whole phone: its own dp height (914 points)
        p = Streaming.plan(phoneScreen: infinix, screen: ScreenInfo(width: 2560, height: 1400, scale: 2), follow: true, isScreen: false, quality: 70)
        #expect(p.displayHeight == 1280 && p.windowHeight == 914 && p.windowWidth == 411)
        // a small screen: not under 320 dp
        p = Streaming.plan(phoneScreen: infinix, screen: ScreenInfo(width: 800, height: 300, scale: 1), follow: true, isScreen: false)
        #expect(p.displayHeight == 320 && p.displayDpi == 160 && p.windowHeight == 320)
        // a non-Retina display: one pixel a point
        p = Streaming.plan(phoneScreen: nil, screen: ScreenInfo(width: 1920, height: 1055, scale: 1), follow: true, isScreen: false)
        #expect(p.displayWidth == 360 && p.displayHeight == 640 && p.displayDpi == 160 && p.windowWidth == 360)
        // the phone's own size (the fit switch): its own display, the video scaled to the window's long side
        p = Streaming.plan(phoneScreen: infinix, screen: ScreenInfo(width: 1512, height: 944, scale: 2), follow: false, isScreen: false, quality: 70)
        #expect(p.displayWidth == 1080 && p.displayHeight == 2400 && p.displayDpi == 420 && !p.flex)
        #expect(p.maxSize == 1264)                                 // 903 points × 1.4
        #expect(p.windowWidth == 406 && p.windowHeight == 903)     // KiteOS display_size at 902 points of room, to 8 px
        // the phone's own screen: display 0, scaled to the window
        p = Streaming.plan(phoneScreen: infinix, screen: ScreenInfo(width: 1512, height: 944, scale: 2), follow: true, isScreen: true, quality: 70)
        #expect(p.displayWidth == 0 && p.displayHeight == 0 && !p.flex && p.maxSize > 0)
        // no phone screen read yet: still a size
        p = Streaming.plan(phoneScreen: nil, screen: ScreenInfo(width: 1512, height: 944, scale: 2), follow: true, isScreen: true, quality: 70)
        #expect(p.maxSize == 896 && p.windowWidth == 360 && p.windowHeight == 640)
    }

    /// The window's picture quality (the title bar's quality button, KiteOS QUALITY_STEPS): every window opens at
    /// 80 % (100 % on a screen at 1x); the display is that share of the Mac's pixels, the window keeps its points.
    @Test func pictureQuality() {
        #expect(PhoneResolution.qualitySteps == [100, 90, 80, 70, 60, 50])
        #expect(PhoneResolution.quality(for: 2) == 80)
        #expect(PhoneResolution.quality(for: 1) == 100)        // 80 % would be under one pixel a point
        #expect(PhoneResolution.quality(for: 1.12) == 90)
        #expect(PhoneResolution.scale(2) == 1.6)
        #expect(PhoneResolution.scale(2, quality: 50) == 1.0)
        #expect(PhoneResolution.scale(1, quality: 50) == 0.5)  // KiteOS MIN_DRAW
        #expect(PhoneResolution.scale(1) == 1.0)
        #expect(PhoneResolution.isStep(60) && !PhoneResolution.isStep(65))
        // Settings' "Picture quality" (owner, 2026-12-15): 0 is Automatic, the screen's default; a step is used as it is
        #expect(PhoneResolution.qualityChoices == [0, 100, 90, 80, 70, 60, 50])
        #expect(PhoneResolution.isChoice(0) && PhoneResolution.isChoice(50) && !PhoneResolution.isChoice(65))
        #expect(PhoneResolution.quality(for: 2, chosen: 0) == 80 && PhoneResolution.quality(for: 1, chosen: 0) == 100)
        #expect(PhoneResolution.quality(for: 2, chosen: 60) == 60 && PhoneResolution.quality(for: 1, chosen: 50) == 50)
        #expect(PhoneResolution.quality(for: 2, chosen: 65) == 80)
        let infinix = [1080, 2400, 420]
        let mbp = ScreenInfo(width: 1512, height: 944, scale: 2)
        var p = Streaming.plan(phoneScreen: infinix, screen: mbp, follow: true, isScreen: false)
        #expect(p == Streaming.WindowPlan(displayWidth: 656, displayHeight: 1440, displayDpi: 256, flex: true, maxSize: 1920,
                                          windowWidth: 410, windowHeight: 900))
        p = Streaming.plan(phoneScreen: infinix, screen: mbp, follow: true, isScreen: false, quality: 50)
        #expect(p.displayWidth == 408 && p.displayHeight == 904 && p.displayDpi == 160 && p.windowWidth == 408)
        p = Streaming.plan(phoneScreen: infinix, screen: mbp, follow: false, isScreen: false)
        #expect(p.displayWidth == 1080 && p.maxSize == 1440 && p.windowHeight == 900)
        // a screen at 1x: 100 % by default; 50 % draws half a pixel a point, the window the same size
        let flat = ScreenInfo(width: 1920, height: 1055, scale: 1)
        p = Streaming.plan(phoneScreen: infinix, screen: flat, follow: true, isScreen: false)
        #expect(p.displayWidth == 408 && p.displayHeight == 912 && p.displayDpi == 160)
        p = Streaming.plan(phoneScreen: infinix, screen: flat, follow: true, isScreen: false, quality: 50)
        #expect(p.displayWidth == 208 && p.displayHeight == 456 && p.displayDpi == 80 && p.windowHeight == 912)
    }

    @Test func codecFromThePhonesEncoders() {
        let infinix = Fixture.text("list-encoders-infinix.txt")
        #expect(Streaming.parseEncoders(infinix) == ["h264", "h265"])
        #expect(Streaming.bestCodec(Streaming.parseEncoders(infinix)) == "h265")
        #expect(Streaming.bestCodec(["h264"]) == "h264")
        #expect(Streaming.bestCodec(Streaming.parseEncoders("")) == "h264")
        #expect(Streaming.scrcpyArgs("s", "com.x", "X", codec: "h265").contains("--video-codec=h265"))
        #expect(Streaming.scrcpyArgs("s", "com.x", "X", codec: "vp9").contains("--video-codec=h264"))
    }

    @Test func videoBufferOnlyOverWifi() {
        #expect(Streaming.videoBuffer("wifi") == 50 && Streaming.videoBuffer("cable") == 0)
        #expect(Streaming.scrcpyArgs("s", "com.x", "X", bufferMs: 50).contains("--video-buffer=50"))
        #expect(Streaming.scrcpyArgs("s", "com.x", "X").contains("--video-buffer=0"))
    }

    @Test func linkMeasuredByPing() {
        // KiteOS's fixture (Linux ping) and the Mac's own (BSD ping, captured on this Mac): the same parser
        #expect(PingText.parse(Fixture.text("ping-linux-infinix.txt")) == Self.infinix)
        let mac = PingText.parse(Fixture.text("ping-bsd-ok.txt"))
        #expect(mac?.loss == 0 && (mac?.rtt ?? 0) > 0 && mac?.jitter != nil)
        #expect(PingText.parse(Fixture.text("ping-bsd-lost.txt")) == nil)       // nothing came back: no round-trip line
        #expect(PingText.parse("ping: cannot resolve x: Unknown host") == nil)
        #expect(PingText.parse("""
            --- 192.168.0.181 ping statistics ---
            6 packets transmitted, 5 packets received, 16.7% packet loss
            round-trip min/avg/max/stddev = 10.000/20.000/30.000/6.325 ms
            """) == LinkQuality(20.0, 6.325, 16.7))
        // BSD ping: -W in ms, -t the whole run's limit, -i 0.2 needs no root
        #expect(PingText.measureArgs("192.168.0.181") == ["-n", "-q", "-c", "6", "-i", "0.2", "-W", "1000", "-t", "3", "192.168.0.181"])
        #expect(PingText.validHost("192.168.0.181") && !PingText.validHost("-c") && !PingText.validHost("") && !PingText.validHost("a b"))
    }

    @Test func streamAdjustsToTheConnection() {
        #expect(Streaming.streamProfile("ac", "wifi", 65, Self.infinix) == (30, "6M", 60))
        #expect(Streaming.streamProfile("ac", "cable") == (60, "16M", 0))
        #expect(Streaming.streamProfile("saving", "cable") == (15, "2M", 0))
        #expect(Streaming.streamProfile("ac", "wifi", 400, Self.clean) == (30, "6M", 0))
        #expect(Streaming.streamProfile("ac", "wifi", 80, LinkQuality(0, 20.0, 0.0)) == (30, "6M", 20))
        #expect(Streaming.streamProfile("ac", "wifi", 65, LinkQuality(150.0, 180.0, 3.0)) == (30, "4M", 150))
        #expect(Streaming.streamProfile("ac", "wifi", 19, LinkQuality(90.0, 40.0, 6.0)) == (20, "2M", 40))
        #expect(Streaming.streamProfile("saving", "wifi", 65, Self.infinix) == (15, "2M", 60))
        #expect(Streaming.streamProfile("ac", "wifi", nil, nil) == (30, "4M", 50))
        let a = Streaming.scrcpyArgs("s", "com.x", "X", mode: "ac", rate: "2M", bufferMs: 40, fps: 20)
        #expect(a.contains("--max-fps=20") && a.contains("--video-bit-rate=2M") && a.contains("--video-buffer=40"))
        #expect(Streaming.scrcpyArgs("s", "com.x", "X", mode: "saving", fps: 30).contains("--max-fps=15"))
    }

    @Test func audioFollowsTheConnectionAndThePicture() {
        #expect(Streaming.audioSettings("cable") == ("256K", 50))
        #expect(Streaming.audioSettings("wifi", 72, LinkQuality(0, 20.0, 0.0), 20) == ("128K", 50))
        #expect(Streaming.audioSettings("wifi", 390, LinkQuality(0, 2.0, 0.0), 0) == ("128K", 50))
        #expect(Streaming.audioSettings("wifi", 72, LinkQuality(0, 120.0, 0.0), 120) == ("128K", 120))
        #expect(Streaming.audioSettings("wifi", 19, nil, 50) == ("64K", 50))
        #expect(Streaming.audioSettings("wifi", 72, LinkQuality(0, nil, 6.0), 60) == ("64K", 60))
        #expect(Streaming.audioSettings("cable", mode: "saving") == ("64K", 50))
        var a = Streaming.scrcpyArgs("s", "com.x", "X", audioRate: "64K", audioBufferMs: 120)
        #expect(a.contains("--audio-bit-rate=64K") && a.contains("--audio-buffer=120"))
        a = Streaming.scrcpyArgs("s", "com.x", "X", audio: false)
        #expect(a.contains("--no-audio") && !a.contains { $0.hasPrefix("--audio-") })
    }

    @Test func phoneWifiAddress() {
        let output = "30: wlan0: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc mq state UP group default qlen 3000\n" +
            "    inet 192.168.0.181/24 brd 192.168.0.255 scope global wlan0\n" +
            "       valid_lft forever preferred_lft forever"
        #expect(Streaming.parseWlanIp(output) == "192.168.0.181")
        #expect(Streaming.parseWlanIp("Device \"wlan0\" does not exist.") == nil)
    }

    @Test func encoderSettingsForASteadyStream() {
        #expect(Streaming.scrcpyArgs("s", "com.x", "X", size: "512x968/200")
            .contains("--video-codec-options=priority:int=0,i-frame-interval:int=60,latency:int=1"))
        #expect(!Streaming.scrcpyArgs("s", "com.x", "X", size: "512x968/200", encoderOptions: false)
            .contains { $0.hasPrefix("--video-codec-options") })
    }

    @Test func closeTaskCommand() {
        let cmd = Streaming.closeTaskCommand("com.twitter.android")
        #expect(cmd.contains("am stack remove"))
        #expect(cmd.contains("com\\.twitter\\.android[ }]"))
        #expect(cmd.contains("*' com.twitter.android/'*) exit 0"))
        #expect(!Streaming.closeTaskCommand("com.twitter.android", evenInUse: true).contains("exit 0"))
    }

    @Test func mirrorAndSoundWords() {
        let a = Streaming.mirrorArgs("s", "Iwan's Sense 10", window: (432, 968), rate: "4M", codec: "h265", bufferMs: 40, fps: 30)
        #expect(a.contains("--max-size=968") && a.contains("--no-audio") && a.contains("--video-codec=h265"))
        #expect(!a.contains { $0.hasPrefix("--new-display") || $0.hasPrefix("--start-app") || $0.hasPrefix("--flex-display") })
        #expect(Streaming.mirrorArgs("s", "P", screenOff: true).contains("--turn-screen-off"))
        let s = Streaming.soundArgs("s", "64K", 20)
        #expect(s.contains("--no-video") && s.contains("--no-window") && s.contains("--no-control")
                && s.contains("--audio-buffer=50") && s.contains("--audio-output-buffer=10"))
    }

    @Test func protectedVideoSeenAndLeft() {
        let protected = Fixture.text("dumpsys-input-protected.txt")
        #expect(Streaming.appWindows(protected, "com.ss.android.ugc.trill") == [Streaming.AppWindow(65, 751, true, true)])
        let onPhone = protected.replacingOccurrences(of: "displayId=65, inputConfig=DROP_INPUT | SENSITIVE_FOR_PRIVACY",
                                                     with: "displayId=0, inputConfig=SENSITIVE_FOR_PRIVACY")
        #expect(Streaming.appWindows(onPhone, "com.ss.android.ugc.trill").first == Streaming.AppWindow(0, 751, true, false))
        let normal = protected.replacingOccurrences(of: "inputConfig=DROP_INPUT | SENSITIVE_FOR_PRIVACY", with: "inputConfig=0x0")
        #expect(Streaming.appWindows(normal, "com.ss.android.ugc.trill").first?.sensitive == false)
        #expect(Streaming.appWindows(protected, "com.other").isEmpty)
        #expect(Streaming.droppedPackage(
            "W/InputDispatcher( 2666): Dropping MOTION event targeting f9af83d com.ss.android.ugc.trill/com.ss.android.ugc.aweme.splash.SplashActivity as requested by the input configuration {DROP_INPUT | SENSITIVE_FOR_PRIVACY}")
            == "com.ss.android.ugc.trill")
        #expect(Streaming.droppedPackage("W/InputDispatcher( 2666): channel is unrecoverably broken") == nil)
    }

    @Test func frameRateReadFromScrcpy() {
        #expect(Streaming.fpsOf("INFO: 30 fps") == 30)
        #expect(Streaming.fpsOf("INFO: 58 fps (+2 frames skipped)") == 58)
        #expect(Streaming.fpsOf("INFO: Renderer: opengl") == nil)
        #expect(Streaming.fpsOf(nil) == nil)
        #expect(Streaming.scrcpyArgs("s", "com.x", "X").contains("--print-fps") && Streaming.mirrorArgs("s", "P").contains("--print-fps"))
        #expect(Streaming.newDisplayId("INFO: New display: 1080x2400/420 (id=12)") == 12)
    }
}
