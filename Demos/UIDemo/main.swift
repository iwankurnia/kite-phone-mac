// The Phone window on its own, with a pretend agent (no phone needed).
//
//   swift run --scratch-path .build-ui UIDemo                    the window; closing it quits
//   swift run --scratch-path .build-ui UIDemo --render <folder>  every page in light and dark as PNGs, then quits
//
// The render draws the window in this process (cacheDisplay); it never captures the screen and never shows the
// window. Its files stay under /tmp/kitephone-ui (KITE_PHONE_HOME and the demo's pictures).
import AppKit
import KitePhoneCore
import KitePhoneUI

setenv("KITE_PHONE_HOME", "/tmp/kitephone-ui/home", 1)
try? FileManager.default.createDirectory(atPath: Assets.folder, withIntermediateDirectories: true)
try? FileManager.default.createDirectory(atPath: "/tmp/kitephone-ui/home", withIntermediateDirectories: true)

let args = CommandLine.arguments
let renderTo: String? = args.firstIndex(of: "--render").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }

@MainActor
final class Demo: NSObject, NSApplicationDelegate {
    let agent = FakeAgent()
    var controller: PhoneWindowController!

    func applicationDidFinishLaunching(_ note: Notification) {
        controller = PhoneWindowController(agent: agent)
        if let out = renderTo {
            Task { @MainActor in
                await self.render(out)
                NSApp.terminate(nil)
            }
            return
        }
        buildMenu()
        controller.onClose = { NSApp.terminate(nil) }
        controller.show()
        // a message as the agent would send one
        after(1.5) { self.agent.say("info", "Pixel 8 Pro is paired too. Choose it in Switch phone.") }
    }

    func after(_ s: Double, _ act: @escaping @MainActor () -> Void) {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(s * 1e9))
            act()
        }
    }

    func buildMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit UIDemo", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)
        NSApp.mainMenu = main
    }

    // ------------------------------------------------------------------------------------ the render

    func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }

    func render(_ out: String) async {
        try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        let window = controller.window
        // the window counts as shown (the pages read) without being put on the screen
        controller.windowDidDeminiaturize(Notification(name: NSWindow.didDeminiaturizeNotification))
        let phones = agent.state.phones
        let steps: [(String, @MainActor () async -> Void)] = [
            ("apps", { self.controller.selectTab("apps") }),
            ("photos", { self.controller.selectTab("photos") }),
            ("files", { self.controller.selectTab("files") }),
            ("manage", { self.controller.selectTab("manage") }),
            ("settings", { self.controller.showSettings() }),
            ("pairing", {
                // no phone paired yet: the pairing page, with its code
                self.agent.state.phones = []
                _ = try? await self.agent.startPairing()
            }),
            ("away", {
                self.agent.cancelPairing()
                self.agent.state.phones = phones
                self.agent.setAway(true)
                self.controller.selectTab("apps")
            }),
            ("tools", {
                self.agent.state.installed = false
                self.agent.fire()
            }),
        ]
        for (look, appearance) in [("light", NSAppearance.Name.aqua), ("dark", NSAppearance.Name.darkAqua)] {
            window.appearance = NSAppearance(named: appearance)
            agent.state.installed = true
            agent.state.phones = phones
            agent.setAway(false)
            agent.state.sessions = [SessionInfo(phone: phones[0].id, package: FakeAgent.package("WhatsApp"), label: "WhatsApp"),
                                    SessionInfo(phone: phones[0].id, package: FakeAgent.package("Spotify"), label: "Spotify")]
            agent.fire()
            for (name, step) in steps {
                await step()
                await wait(name == "photos" ? 1.5 : 0.8)
                snapshot(window, "\(out)/\(name)-\(look).png")
                if look == "light" && ["photos", "files", "manage"].contains(name) { hitCheck(window, name) }
            }
        }
        print("rendered to \(out)")
    }

    /// Clicks reach the AppKit view under a tile or row (the middle of it), and the row's own buttons at its
    /// right end are not covered by it.
    func hitCheck(_ window: NSWindow, _ page: String) {
        guard let root = window.contentView else { return }
        var catchers: [NSView] = []
        func walk(_ v: NSView) {
            if String(describing: type(of: v)) == "MouseCatcherView", v.frame.width < 3000 { catchers.append(v) }
            v.subviews.forEach(walk)
        }
        walk(root)
        let rows = catchers.filter { $0.bounds.width > 20 && $0.bounds.height < 200 }
        var middle = 0, rightEnd = 0
        for c in rows.prefix(8) {
            let mid = c.convert(NSPoint(x: c.bounds.width * 0.3, y: c.bounds.midY), to: root.superview)
            if root.hitTest(mid) === c { middle += 1 } else if middle == 0 && rightEnd == 0 {
                let got = root.hitTest(mid)
                print("  at \(mid) got \(got.map { String(describing: type(of: $0)) } ?? "nil"), catcher in window \(c.window != nil)")
            }
            let end = c.convert(NSPoint(x: c.bounds.width - 20, y: c.bounds.midY), to: root.superview)
            if root.hitTest(end) === c { rightEnd += 1 }
        }
        print("hit \(page): \(rows.count) catchers, middle hits \(middle)/\(min(8, rows.count)), right-end hits \(rightEnd)")
    }

    func snapshot(_ window: NSWindow, _ path: String) {
        guard let frame = window.contentView?.superview else { return }
        frame.layoutSubtreeIfNeeded()
        frame.displayIfNeeded()
        let rect = frame.bounds
        guard let rep = frame.bitmapImageRepForCachingDisplay(in: rect) else { return }
        frame.cacheDisplay(in: rect, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(renderTo == nil ? .regular : .prohibited)
    let demo = Demo()
    app.delegate = demo
    app.run()
}
