// StreamDemo: a phone window without a phone. `swift run --scratch-path .build-stream StreamDemo` opens a frame
// (splash, title bar) whose stream cannot start: adb is /usr/bin/false, so no adb server is started and no
// phone is touched; the window then shows the end ("Could not open Example.").
//
//   StreamDemo [--icon PNG] [--phone-size] [--screen]   an interactive window; closing it quits
//   StreamDemo --render DIR                              renders the splash and the end to DIR/*.png and quits
import AppKit
import KitePhoneCore
import KitePhoneStream

let args = CommandLine.arguments
func value(_ flag: String) -> String? {
    guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
    return args[i + 1]
}
let renderDir = value("--render")
let phoneSize = args.contains("--phone-size")
let screenOnly = args.contains("--screen")
Log.echo = true

func request() -> StreamRequest {
    StreamRequest(appId: screenOnly ? Paths.screenAppId("demo") : Paths.appIdFor("demo", "com.example.app"),
                  title: screenOnly ? "Demo phone" : "Example", iconPng: value("--icon") ?? "", phoneId: "demo",
                  package: screenOnly ? nil : "com.example.app", serial: "DEMO0000",
                  adbPath: "/usr/bin/false", serverPath: Paths.scrcpyServer, serverVersion: Paths.scrcpyVersion,
                  adbEnvironment: ["ANDROID_ADB_SERVER_PORT": "5039"],
                  displayWidth: screenOnly ? 0 : 1080, displayHeight: screenOnly ? 0 : 2160, displayDpi: screenOnly ? 0 : 320,
                  flex: !phoneSize && !screenOnly, maxSize: phoneSize || screenOnly ? 1600 : 0,
                  startApp: screenOnly ? nil : "com.example.app", maxFps: 60, videoCodec: "h264",
                  videoBitRate: 8_000_000, videoBufferMs: 0, codecOptions: "", screenOff: false,
                  windowWidth: 400, windowHeight: 800, showFit: !screenOnly, fitIsPhone: phoneSize)
}

@MainActor
func render(_ window: NSWindow, to path: String) {
    guard let view = window.contentView?.superview ?? window.contentView else { return }
    view.layoutSubtreeIfNeeded()
    view.display()
    guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
    view.cacheDisplay(in: view.bounds, to: rep)
    if let png = rep.representation(using: .png, properties: [:]) {
        try? png.write(to: URL(fileURLWithPath: path))
        print("rendered \(path) (\(Int(view.bounds.width))x\(Int(view.bounds.height)) pt)")
    }
}

@MainActor
final class Demo: NSObject, NSApplicationDelegate {
    let frames = StreamFrames()
    var frame: AppFrame?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let s = frames.screen()
        print("screen \(s.width)x\(s.height) pt, scale \(s.scale)")
        let f = frames.open(request())
        frame = f
        f.onStarted = { print("started") }
        f.onFps = { print("\($0) fps") }
        f.onFitPressed = { [weak f] in print("fit pressed"); f?.setFit(true) }
        f.onDisplayId = { print("display id \($0)") }
        f.onEnded = { end in
            switch end {
            case .closedByUser:
                print("closed by the person")
                NSApp.terminate(nil)
            case let .ended(log, started):
                print("ended (started: \(started)); log:\n\(log)")
                if let dir = renderDir {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        MainActor.assumeIsolated {
                            if let w = NSApp.windows.first(where: { $0.identifier?.rawValue == request().appId }) {
                                render(w, to: (dir as NSString).appendingPathComponent("stream-end.png"))
                            }
                            NSApp.terminate(nil)
                        }
                    }
                }
            }
        }
        if let dir = renderDir {
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            if let w = NSApp.windows.first(where: { $0.identifier?.rawValue == request().appId }) {
                render(w, to: (dir as NSString).appendingPathComponent("stream-splash.png"))
            }
        }
        NSApp.activate()
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    let delegate = Demo()
    app.delegate = delegate
    app.run()
}
