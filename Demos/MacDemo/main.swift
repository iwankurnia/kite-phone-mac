// MacDemo: the menu-bar icon and its flyout against a fake agent (no phone, no adb).
//
//   swift run --scratch-path .build-mac MacDemo                 the icon and flyout; quit from its menu
//   swift run --scratch-path .build-mac MacDemo --seconds 20    ... and quit by itself after 20 s
//   swift run --scratch-path .build-mac MacDemo --render DIR    renders the flyout (light and dark) to PNGs
//                                                               in DIR, opens the real popover once and
//                                                               renders that too, then quits
// Everything it writes goes under /tmp/kitephone-mac (KITE_PHONE_HOME), removed with --clean.
import AppKit
import SwiftUI
import KitePhoneCore
import KitePhoneMac

let root = "/tmp/kitephone-mac"
setenv("KITE_PHONE_HOME", root + "/home", 1)       // before Paths is first read
setenv("KITE_PHONE_DEBUG", "1", 0)

let args = CommandLine.arguments
func argValue(_ flag: String) -> String? {
    guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
    return args[i + 1]
}

@MainActor
func writePNG(_ rep: NSBitmapImageRep?, _ path: String) {
    guard let data = rep?.representation(using: .png, properties: [:]) else {
        print("render failed: \(path)")
        return
    }
    try? data.write(to: URL(fileURLWithPath: path))
    print("wrote \(path) (\(rep!.pixelsWide)×\(rep!.pixelsHigh))")
}

/// The flyout in an off-screen window with an appearance, drawn with cacheDisplay (real AppKit controls).
@MainActor
func renderHosted(_ agent: PhoneAgent, dark: Bool, to path: String) {
    let host = NSHostingView(rootView: StatusMenu.flyoutView(agent: agent))
    let size = host.fittingSize
    host.frame = NSRect(origin: .zero, size: size)
    let back = NSVisualEffectView(frame: host.frame)
    back.material = .popover
    back.state = .active
    back.blendingMode = .withinWindow
    back.addSubview(host)
    let w = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false
    w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    w.contentView = back
    back.layoutSubtreeIfNeeded()
    host.layoutSubtreeIfNeeded()
    w.displayIfNeeded()
    let rep = back.bitmapImageRepForCachingDisplay(in: back.bounds)
    if let rep { back.cacheDisplay(in: back.bounds, to: rep) }
    writePNG(rep, path)
    w.close()
}

/// The same view through SwiftUI's ImageRenderer (AppKit-backed controls may not draw there).
@MainActor
func renderImageRenderer(_ agent: PhoneAgent, dark: Bool, to path: String) {
    let view = StatusMenu.flyoutView(agent: agent)
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.colorScheme, dark ? .dark : .light)
    let r = ImageRenderer(content: view)
    r.scale = 2
    guard let cg = r.cgImage else { print("ImageRenderer gave nothing"); return }
    writePNG(NSBitmapImageRep(cgImage: cg), path)
}

/// The status item's button, found among the app's windows (to print what the menu bar shows).
@MainActor
func statusButton() -> NSStatusBarButton? {
    func find(_ v: NSView) -> NSStatusBarButton? {
        if let b = v as? NSStatusBarButton { return b }
        for s in v.subviews { if let b = find(s) { return b } }
        return nil
    }
    for w in NSApp.windows { if let v = w.contentView, let b = find(v) { return b } }
    return nil
}

@MainActor
func report(_ what: String) {
    let b = statusButton()
    print("\(what): title=\"\(b?.title ?? "?")\" tooltip=\"\(b?.toolTip ?? "?")\" dimmed=\(b?.appearsDisabled ?? false)")
}

@MainActor
final class Demo: NSObject, NSApplicationDelegate {
    var agent: FakeAgent!
    var menu: StatusMenu!

    func applicationDidFinishLaunching(_ notification: Notification) {
        agent = FakeAgent(iconsFolder: root + "/home/icons")
        menu = StatusMenu(agent: agent)
        menu.openPhoneWindow = { print("open the Phone window") }
        menu.show()

        if let dir = argValue("--render") {
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            renderHosted(agent, dark: false, to: dir + "/flyout-light.png")
            renderHosted(agent, dark: true, to: dir + "/flyout-dark.png")
            renderImageRenderer(agent, dark: false, to: dir + "/flyout-imagerenderer-light.png")
            renderImageRenderer(agent, dark: true, to: dir + "/flyout-imagerenderer-dark.png")
            // no phone paired, and a phone away
            let none = FakeAgent(iconsFolder: root + "/home/icons")
            none.state.phones = []; none.state.sessions = []
            renderHosted(none, dark: false, to: dir + "/flyout-none.png")
            let away = FakeAgent(iconsFolder: root + "/home/icons")
            away.state.phones[0].state = "away"; away.state.sessions = []
            renderHosted(away, dark: true, to: dir + "/flyout-away-dark.png")
            steps(renderTo: dir)
            return
        }
        if let s = argValue("--seconds"), let n = Double(s) {
            steps(renderTo: nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + n) { NSApp.terminate(nil) }
        }
    }

    /// The pill through a connection's life, then the real popover opened and drawn.
    func steps(renderTo dir: String?) {
        let a = agent!
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            MainActor.assumeIsolated {
                report("streaming")
                a.setStreaming(false)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            MainActor.assumeIsolated {
                report("connected")
                a.setConnected(false)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            MainActor.assumeIsolated {
                report("away")
                a.setConnected(true)
                a.setStreaming(true)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            MainActor.assumeIsolated {
                report("back")
                // a click on the icon: the popover
                statusButton()?.performClick(nil)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
            MainActor.assumeIsolated {
                let pop = NSApp.windows.first { String(describing: type(of: $0)).contains("Popover") && $0.isVisible }
                print("popover shown: \(pop != nil), size \(pop.map { "\(Int($0.frame.width))×\(Int($0.frame.height))" } ?? "-")")
                if let dir, let v = pop?.contentView?.superview ?? pop?.contentView {
                    let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)
                    if let rep { v.cacheDisplay(in: v.bounds, to: rep) }
                    writePNG(rep, dir + "/popover-live.png")
                }
                print("agent calls: \(a.log)")
                if dir != nil { NSApp.terminate(nil) }
            }
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = MainActor.assumeIsolated { Demo() }
app.delegate = delegate
if args.contains("--clean") {
    try? FileManager.default.removeItem(atPath: root)
    print("removed \(root)")
    exit(0)
}
app.run()
