// KiteOS Phone for macOS: the composition root. The same binary is the app (no arguments, or opened by Finder /
// the Dock / the login item) and the CLI (`KitePhone <command>`, which talks to the running app and exits).
import AppKit
import KitePhoneCore
import KitePhoneAgent
import KitePhoneStream
import KitePhoneMac
import KitePhoneUI

let rawArgs = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-psn_") && !$0.hasPrefix("-NS") }
/// `--menu-bar`: start in the menu bar without the Phone window (the CLI starts the app this way; Windows --tray).
let startInMenuBar = rawArgs.contains("--menu-bar")
let cliArgs = rawArgs.filter { $0 != "--menu-bar" }
if !cliArgs.isEmpty && Cli.isCommand(Array(cliArgs)) {
    exit(Cli.run(Array(cliArgs)))
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var agent: Agent!
    private var server: SocketServer!
    private var menuBar: StatusMenu!
    private var phoneWindow: PhoneWindowController!
    private var policyObservers: [NSObjectProtocol] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        // One resident instance: a second copy (another path, `swift run`) hands over to the first and quits.
        let me = ProcessInfo.processInfo.processIdentifier
        if NSRunningApplication.runningApplications(withBundleIdentifier: Paths.bundleId)
            .contains(where: { $0.processIdentifier != me }) {
            _ = Cli.run(["show"])
            NSApp.terminate(nil)
            return
        }
        Log.write("app", "KiteOS Phone \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev") starting")
        buildMainMenu()

        // phone app windows live in window apps of their own (their own Dock icons; Launchers), or here without
        // the helper program
        let launchers = Launchers.standard()
        let frames = RemoteFrames(launchers: launchers, local: StreamFrames())
        let loginItem = MacLoginItem()
        agent = Agent(frames: frames, notifier: MacNotifier(), clipboard: MacClipboard(), power: MacPower(),
                      loginItem: loginItem)
        phoneWindow = PhoneWindowController(agent: agent)
        menuBar = StatusMenu(agent: agent)
        menuBar.openPhoneWindow = { [weak self] in self?.showPhone() }
        menuBar.show()
        server = SocketServer(agent: agent)
        server.onShowPhoneWindow = { [weak self] in self?.showPhone() }
        server.onQuit = { NSApp.terminate(nil) }
        if !server.start() {
            // another instance owns the socket after all: it shows its window, this one goes
            Log.write("app", "another instance answers on the socket; handing over")
            _ = Cli.run(["show"])
            exit(0)
        }
        agent.start()
        agent.launchers = launchers

        // Dock icon only while a window is shown; the menu-bar icon always.
        let nc = NotificationCenter.default
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.willCloseNotification,
                     NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification] {
            policyObservers.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.updateActivationPolicy() } }
            })
        }

        if startInMenuBar || launchedAsLoginItem() {
            NSApp.setActivationPolicy(.accessory)
        } else {
            showPhone()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { showPhone() }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        server?.stop()
        agent?.shutdown()
    }

    private func showPhone() {
        NSApp.setActivationPolicy(.regular)
        if agent.state.phones.isEmpty { phoneWindow.showPairing() } else { phoneWindow.show() }
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Regular (Dock icon, menus) while any of our windows is on screen or minimised; accessory otherwise.
    private func updateActivationPolicy() {
        let shown = NSApp.windows.contains { w in
            (w.isVisible || w.isMiniaturized) && w.canBecomeMain && !(w is NSPanel)
        }
        let want: NSApplication.ActivationPolicy = shown ? .regular : .accessory
        if NSApp.activationPolicy() != want { NSApp.setActivationPolicy(want) }
    }

    /// SMAppService.mainApp starts the app with the "launched as login item" Apple event property.
    private func launchedAsLoginItem() -> Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent else { return false }
        return event.eventID == kAEOpenApplication
            && event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }

    private func buildMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem(); main.addItem(appItem)
        let app = NSMenu()
        app.addItem(withTitle: "About KiteOS Phone", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Hide KiteOS Phone", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let others = app.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        others.keyEquivalentModifierMask = [.command, .option]
        app.addItem(.separator())
        app.addItem(withTitle: "Quit KiteOS Phone", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = app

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

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
