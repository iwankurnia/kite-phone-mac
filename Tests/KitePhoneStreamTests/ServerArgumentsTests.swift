// scrcpy-server's command line from a StreamRequest (server.c execute_server, Options.java names).
import Foundation
import KitePhoneCore
import Testing
@testable import KitePhoneStream

func makeRequest(package: String? = "com.example.app", flex: Bool = true, codec: String = "h264",
                 codecOptions: String = "priority:int=0,i-frame-interval:int=60,latency:int=1",
                 startApp: String? = "com.example.app", screenOff: Bool = false, maxSize: Int = 0) -> StreamRequest {
    StreamRequest(appId: "phone.abc123.com.example.app", title: "Example", iconPng: "", phoneId: "abc123",
                  package: package, serial: "R5CT1234ABC", adbPath: "/usr/bin/false", serverPath: "/nonexistent",
                  serverVersion: "5.0.1", adbEnvironment: ["ANDROID_ADB_SERVER_PORT": "5039"],
                  displayWidth: package == nil ? 0 : 1080, displayHeight: package == nil ? 0 : 2160,
                  displayDpi: package == nil ? 0 : 320, flex: flex, maxSize: maxSize, startApp: startApp,
                  maxFps: 60, videoCodec: codec, videoBitRate: 8_000_000, videoBufferMs: 0,
                  codecOptions: codecOptions, screenOff: screenOff, windowWidth: 540, windowHeight: 1080,
                  showFit: package != nil, fitIsPhone: !flex)
}

@Suite struct ServerArgumentsTests {
    init() { TestHome.setUp() }

    @Test func appOnItsOwnFlexDisplay() throws {
        let a = try ServerArguments.serverOptions(makeRequest(), scid: 0x1234abcd)
        #expect(a == [
            "5.0.1", "scid=1234abcd", "log_level=info", "audio=false", "video_bit_rate=8000000", "max_fps=60",
            "tunnel_forward=true", "video_codec_options=priority:int=0,i-frame-interval:int=60,latency:int=1",
            "clipboard_autosync=false", "new_display=1080x2160/320", "flex_display=true",
            "display_ime_policy=hide", "vd_system_decorations=false",
        ])
    }

    @Test func phoneSizeH265WithoutOptions() throws {
        let a = try ServerArguments.serverOptions(makeRequest(flex: false, codec: "h265", codecOptions: "", maxSize: 1600),
                                                  scid: 7)
        #expect(a.contains("video_codec=h265"))
        #expect(a.contains("max_size=1600"))
        #expect(a.contains("scid=00000007"))
        #expect(!a.contains("flex_display=true"))
        #expect(!a.contains { $0.hasPrefix("video_codec_options=") })
    }

    @Test func thePhonesOwnScreen() throws {
        let a = try ServerArguments.serverOptions(makeRequest(package: nil, flex: false, startApp: nil, maxSize: 1920), scid: 1)
        #expect(!a.contains { $0.hasPrefix("new_display") || $0.hasPrefix("display_ime_policy") || $0.hasPrefix("vd_") })
        #expect(a.contains("max_size=1920"))
        #expect(try ServerArguments.startAppMessage(makeRequest(package: nil, startApp: nil)) == nil)
    }

    @Test func unsafeCodecOptionsAreRefused() {
        #expect(throws: ServerArguments.BuildError.self) {
            try ServerArguments.serverOptions(makeRequest(codecOptions: "a=1;reboot"), scid: 1)
        }
    }

    @Test func shellCommand() throws {
        let c = try ServerArguments.shellCommand(makeRequest(), scid: 0xff)
        #expect(Array(c[0..<7]) == ["-s", "R5CT1234ABC", "shell", "CLASSPATH=/data/local/tmp/kitephone-000000ff.jar",
                                    "app_process", "/", "com.genymobile.scrcpy.Server"])
        #expect(c[7] == "5.0.1")
        #expect(c[8] == "scid=000000ff")
    }

    @Test func startApp() throws {
        #expect(try ServerArguments.startAppMessage(makeRequest()) == .startApp("com.example.app"))
        #expect(try ServerArguments.startAppMessage(makeRequest(startApp: "+com.example.app")) == .startApp("+com.example.app"))
        #expect(throws: ServerArguments.BuildError.self) { try ServerArguments.startAppMessage(makeRequest(startApp: "x; rm -rf /")) }
    }

    @Test func socketNameAndScid() {
        #expect(ServerArguments.socketName(0x1234abcd) == "scrcpy_1234abcd")
        #expect(ServerArguments.hex8(0) == "00000000")
        for _ in 0..<50 { #expect(ServerArguments.randomScid() <= 0x7FFF_FFFF) }
    }

    @Test func shellQuote() {
        #expect(ServerArguments.shellQuote("max_fps=60") == "max_fps=60")
        #expect(ServerArguments.shellQuote("a b") == "'a b'")
        #expect(ServerArguments.shellQuote("it's") == "'it'\"'\"'s'")
        #expect(ServerArguments.shellQuote("") == "''")
    }

    @Test func packageNames() {
        #expect(ServerArguments.validPackage("com.whatsapp"))
        #expect(ServerArguments.validPackage("org.telegram.messenger_beta"))
        #expect(!ServerArguments.validPackage("whatsapp"))
        #expect(!ServerArguments.validPackage("com.x;ls"))
    }
}
