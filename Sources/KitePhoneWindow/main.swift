// KitePhoneWindow: one phone app's window as an app of its own, so that it has its own Dock icon, name and ⌘-Tab
// entry. The same program serves every phone app: Launchers clones it (APFS) into each window app
// (~/Applications/Apps on <phone>/<App>.app), whose Info.plist says which app it is (KitePhoneAppId,
// KitePhonePhoneId, KitePhonePackage). It shows the very window KiteOS Phone shows (StreamFrames); the agent in the
// resident app decides everything and drives it over its socket (Core's FrameWire). Started from Launchpad,
// Spotlight or a Dock pin, it starts KiteOS Phone first when that is not running, and asks for its app.
import AppKit
import KitePhoneCore
import KitePhoneStream

@MainActor
final class WindowApp: NSObject, NSApplicationDelegate {
    /// KiteOS Phone started from here has this long to answer on its socket (as the CLI waits).
    nonisolated static let startWait: TimeInterval = 10
    /// The stream is given this long to tidy up (its tunnel, the server's sockets) before the app goes.
    nonisolated static let tidyUp: TimeInterval = 0.5

    let appId: String
    let phoneId: String
    let package: String
    let label: String
    private var line: FrameLine?
    private let frames = StreamFrames()
    private var frame: AppFrame?
    private var quitting = false

    init(appId: String, phoneId: String, package: String, label: String) {
        self.appId = appId; self.phoneId = phoneId; self.package = package; self.label = label
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMainMenu()
        Log.write("window", "\(appId): window app started (pid \(getpid()))")
        let appId = self.appId, phoneId = self.phoneId, package = self.package
        Thread.detachNewThread { [weak self] in
            let line = WindowApp.connect()
            let hello = line.map { l -> Bool in
                l.send(FrameWire.helloLine(appId: appId, phoneId: phoneId, package: package))
                return l.next(timeout: WindowApp.startWait) == FrameWire.helloAccepted
            } ?? false
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.connected(hello ? line : nil) }
            }
            guard hello, let line else { return }
            while let text = line.next() {
                guard let c = FrameWire.decodeCommand(text) else { continue }
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.handle(c) } }
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.lost() } }
        }
    }

    /// The resident app's socket; KiteOS Phone is started in the menu bar when nobody answers (Cli.connect).
    nonisolated static func connect() -> FrameLine? {
        if let l = FrameLine.connect(Paths.socketPath) { return l }
        Log.write("window", "KiteOS Phone is not running; starting it")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Paths.bundleId) {
            p.arguments = ["-g", "-a", url.path, "--args", "--menu-bar"]
        } else {
            p.arguments = ["-g", "-b", Paths.bundleId, "--args", "--menu-bar"]
        }
        do {
            try p.run()
            p.waitUntilExit()
        } catch {
            Log.write("window", "KiteOS Phone would not start: \(error.localizedDescription)")
            return nil
        }
        let until = Date(timeIntervalSinceNow: startWait)
        while Date() < until {
            if let l = FrameLine.connect(Paths.socketPath) { return l }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return nil
    }

    private func connected(_ line: FrameLine?) {
        guard let line else {
            Log.write("window", "\(appId): KiteOS Phone did not answer; quitting")
            quit(tidy: false)
            return
        }
        self.line = line
    }

    // ------------------------------------------------------------------ the resident app's calls

    private func handle(_ c: FrameWire.Command) {
        guard !quitting else { return }
        switch c {
        case .open(let r):
            if let frame, frame.isOpen {
                frame.restart(r)
            } else {
                open(r)
            }
            bringForward()
        case .restart(let r):
            frame?.restart(r)
        case .activate:
            bringForward()
        case .setFit(let b):
            frame?.setFit(b)
        case .qualityMenu:
            bringForward()
            frame?.showQualityMenu()
        case .badge(let text):
            // how many of this app's phone notifications are on the Mac now, on its Dock icon (owner, 2026-12-15)
            NSApp.dockTile.badgeLabel = text.isEmpty ? nil : text
        case .close, .quit:
            Log.write("window", "\(appId): told to \(c == .close ? "close" : "quit")")
            quit(tidy: true)
        }
    }

    private func open(_ r: StreamRequest) {
        Log.write("window", "\(appId): opening the window")
        let f = frames.open(r)
        frame = f
        f.onStarted = { [weak self] in self?.line?.send(.started) }
        f.onFps = { [weak self] n in self?.line?.send(.fps(n)) }
        f.onFitPressed = { [weak self] in self?.line?.send(.fitPressed) }
        f.onQualityChosen = { [weak self] q in self?.line?.send(.quality(q)) }
        f.onDisplayId = { [weak self] n in self?.line?.send(.displayId(n)) }
        f.onEnded = { [weak self] end in
            guard let self else { return }
            self.line?.send(.ended(end))
            if end == .closedByUser {
                // the person closed the window: this app has nothing else to show
                self.quitting = true
                self.frame = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.tidyUp) { NSApp.terminate(nil) }
            }
        }
    }

    /// To the front, above the app the person was in (opened from the flyout, Launchpad, a Dock pin or the CLI):
    /// the resident app yields activation to this one before it asks (macOS 14's cooperative activation).
    private func bringForward() {
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        NSApp.activate()
        if let frame, frame.isOpen { frame.activate() }
        for w in NSApp.windows where w.isVisible || w.isMiniaturized {
            if w.isMiniaturized { w.deminiaturize(nil) }
            w.makeKeyAndOrderFront(nil)
        }
    }

    /// The resident app went (it quit, or crashed): the window goes with it.
    private func lost() {
        guard !quitting else { return }
        Log.write("window", "\(appId): KiteOS Phone went; closing")
        quit(tidy: true)
    }

    /// Closes the window (no closedByUser: the resident app asked, or has gone) and quits.
    private func quit(tidy: Bool) {
        quitting = true
        let had = frame?.isOpen == true
        frame?.close()
        frame = nil
        line?.close()
        if tidy && had {
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.tidyUp) { NSApp.terminate(nil) }
        } else {
            NSApp.terminate(nil)
        }
    }

    // ------------------------------------------------------------------ NSApplicationDelegate

    /// ⌘Q, the Dock's Quit, logging out: as closing the window.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if quitting { return .terminateNow }
        quitting = true
        guard let frame, frame.isOpen else {
            line?.send(.ended(.closedByUser))
            return .terminateNow
        }
        line?.send(.ended(.closedByUser))
        frame.close()
        self.frame = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.tidyUp) { sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        bringForward()
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        line?.close()
        Log.write("window", "\(appId): window app quits")
    }

    // ------------------------------------------------------------------ the menu (as KitePhone's own)

    private func buildMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem(); main.addItem(appItem)
        let app = NSMenu()
        app.addItem(withTitle: "Hide \(label)", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let others = app.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        others.keyEquivalentModifierMask = [.command, .option]
        app.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Quit \(label)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = app

        // the window takes ⌘C ⌘V ⌘X ⌘A first (the phone's own copy, paste, cut, select all; PhoneKeymap)
        let editItem = NSMenuItem(); main.addItem(editItem)
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit

        let windowItem = NSMenuItem(); main.addItem(windowItem)
        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Minimise", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        window.addItem(.separator())
        window.addItem(withTitle: "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        windowItem.submenu = window
        NSApp.windowsMenu = window
        NSApp.mainMenu = main
    }
}

// build.sh: the launch splash drawn off screen, light and dark (SplashPreview), for a look without a Mac at hand
if CommandLine.arguments.count >= 3, CommandLine.arguments[1] == "--splash-preview" {
    let args = CommandLine.arguments
    exit(MainActor.assumeIsolated { SplashPreview.write(to: args[2], iconPath: args.count > 3 ? args[3] : "") })
}

let info = Bundle.main.infoDictionary ?? [:]
guard let appId = info["KitePhoneAppId"] as? String, let phoneId = info["KitePhonePhoneId"] as? String,
      let package = info["KitePhonePackage"] as? String else {
    FileHandle.standardError.write(Data("KitePhoneWindow runs inside a phone app's window app (~/Applications/Apps on <phone>).\n".utf8))
    exit(2)
}
let label = (info["CFBundleName"] as? String) ?? package

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = WindowApp(appId: appId, phoneId: phoneId, package: package, label: label)
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    app.run()
}
