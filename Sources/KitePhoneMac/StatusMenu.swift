// The menu-bar icon: KiteOS's taskbar phone pill (kite-shell kiteshell/phonelink.py + panel.py) and the way
// into Quick settings' phone parts (quick.py PhoneCard, the Phone tile, PhonesPage), here a popover; Windows
// Win/Tray.cs and Win/TrayFlyout.cs.
//
// - The icon: a phone, always in the menu bar (the app lives there), dimmed while the phone in use is not
//   connected. Beside it while connected, phonelink's response_text: "41 ms" over Wi-Fi, "USB" on a cable,
//   plus " · 30 fps" while a window streams. Its tooltip is tooltip_line.
// - A click: the flyout (FlyoutView). A right-click (or ⌃-click): a plain menu with the same actions.
// - Battery (phonelink.py): the agent's Changed says when to look again; while the phone is connected its
//   status is asked for again every EVERY s (30), every EVERY_STREAMING s (5) while a window streams;
//   nothing runs while it is not connected or none is paired. The open flyout asks every 15 s
//   (quick.PhoneCard.EVERY), only while open.
import AppKit
import SwiftUI
import KitePhoneCore

@MainActor
public final class StatusMenu: NSObject, MenuBar, NSPopoverDelegate {
    static let every: TimeInterval = 30           // phonelink.EVERY
    static let everyStreaming: TimeInterval = 5   // phonelink.EVERY_STREAMING

    public var openPhoneWindow: (@MainActor () -> Void)?

    private let agent: PhoneAgent
    let model: FlyoutModel
    private var item: NSStatusItem?
    private var popover: NSPopover?
    private var poll: Timer?
    private var pollEvery: TimeInterval = 0
    private var flyoutTimer: Timer?
    private var shownLook: (connected: Bool, text: String, tip: String)?

    public init(agent: PhoneAgent) {
        self.agent = agent
        model = FlyoutModel(agent: agent)
        super.init()
        model.openPhone = { [weak self] in self?.openPhone() }
        model.close = { [weak self] in self?.closeFlyout() }
        model.quit = { NSApp.terminate(nil) }
        model.confirmRemove = { [weak self] in self?.confirmRemove() }
        model.isShown = { [weak self] in self?.popover?.isShown ?? false }
        // (handlers cannot be taken off again: one for the life of this object, quiet while hidden)
        agent.addChangedHandler { [weak self] in self?.changed() }
    }

    public func show() {
        guard item == nil else { return }
        let it = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        it.behavior = []                          // always there: the app lives in the menu bar
        if let button = it.button {
            button.image = Self.phoneImage()
            button.imagePosition = .imageLeading
            button.target = self
            button.action = #selector(clicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.setAccessibilityTitle("KiteOS Phone")
        }
        item = it
        shownLook = nil
        update()
    }

    public func hide() {
        guard let it = item else { return }
        stopPoll()
        flyoutTimer?.invalidate()
        flyoutTimer = nil
        popover?.performClose(nil)
        popover = nil
        NSStatusBar.system.removeStatusItem(it)
        item = nil
    }

    // ---- the icon

    static func phoneImage() -> NSImage? {
        let img = NSImage(systemSymbolName: "iphone", accessibilityDescription: "KiteOS Phone")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 14, weight: .regular))
        img?.isTemplate = true
        return img
    }

    private func changed() {
        guard item != nil else { return }
        update()
        if popover?.isShown == true { model.refresh() }
    }

    /// phonelink on_state / on_status: the icon, the pill text, the tooltip and the pace of the status reads.
    private func update() {
        guard let button = item?.button else { return }
        let st = agent.state
        let phone = st.activePhone
        let link = st.settings.link
        let connected = (phone?.connected ?? false) && link
        let status = connected && phone != nil ? agent.phoneStatus(phoneId: phone!.id) : nil
        let pill = PillState.from(phone: phone, link: link, status: status)
        let text = connected ? PhoneWords.responseText(pill) : ""
        let tip = PhoneWords.menuTooltip(phone: phone, link: link, status: status)
        if shownLook == nil || shownLook! != (connected, text, tip) {
            shownLook = (connected, text, tip)
            button.appearsDisabled = !connected
            if text.isEmpty {
                button.attributedTitle = NSAttributedString(string: "")
                button.imagePosition = .imageOnly
            } else {
                let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize(for: .small) + 1,
                                                             weight: .regular)
                button.attributedTitle = NSAttributedString(string: " " + text, attributes: [.font: font])
                button.imagePosition = .imageLeading
            }
            button.toolTip = tip
        }
        if connected {
            schedulePoll(status?.link.fps != nil ? Self.everyStreaming : Self.every)
        } else {
            stopPoll()
        }
    }

    private func schedulePoll(_ every: TimeInterval) {
        if poll != nil && pollEvery == every { return }
        poll?.invalidate()
        pollEvery = every
        let t = Timer(timeInterval: every, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.onPoll() }
        }
        t.tolerance = every / 10
        RunLoop.main.add(t, forMode: .common)
        poll = t
    }

    private func stopPoll() {
        poll?.invalidate()
        poll = nil
        pollEvery = 0
    }

    /// phonelink on_timer: the agent answers from what it last read and reads again at most every 10 s;
    /// Changed follows a new read.
    private func onPoll() {
        guard let phone = agent.state.activePhone, phone.connected else {
            stopPoll()
            return
        }
        update()
    }

    // ---- clicks

    @objc private func clicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            showMenu()
        } else {
            toggleFlyout()
        }
    }

    private func toggleFlyout() {
        if let p = popover, p.isShown {
            p.performClose(nil)
            return
        }
        guard let button = item?.button else { return }
        let p = popover ?? makePopover()
        popover = p
        model.search = ""
        model.refresh()
        NSApp.activate()
        p.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        p.contentViewController?.view.window?.makeKey()
        // no field takes the focus on its own (the search field glowed, cursor blinking, at every opening)
        p.contentViewController?.view.window?.makeFirstResponder(nil)
    }

    private func makePopover() -> NSPopover {
        let p = NSPopover()
        p.behavior = .transient
        p.animates = true
        let host = NSHostingController(rootView: FlyoutView(model: model))
        host.sizingOptions = [.preferredContentSize]
        p.contentViewController = host
        p.delegate = self
        return p
    }

    public func popoverDidShow(_ notification: Notification) {
        flyoutTimer?.invalidate()
        let t = Timer(timeInterval: FlyoutModel.every, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.model.refresh() }
        }
        t.tolerance = 1.5
        RunLoop.main.add(t, forMode: .common)
        flyoutTimer = t
    }

    public func popoverDidClose(_ notification: Notification) {
        flyoutTimer?.invalidate()
        flyoutTimer = nil
    }

    private func closeFlyout() {
        popover?.performClose(nil)
    }

    private func openPhone() {
        closeFlyout()
        openPhoneWindow?()
    }

    // ---- the menu (Windows Tray.Menu)

    private func showMenu() {
        guard let it = item else { return }
        closeFlyout()
        it.menu = makeMenu()
        it.button?.performClick(nil)              // shows the menu under the icon
        it.menu = nil
    }

    func makeMenu() -> NSMenu {
        let st = agent.state
        let m = NSMenu()
        m.autoenablesItems = false
        m.addItem(ActionItem("Open Phone") { [weak self] in self?.openPhone() })
        m.addItem(.separator())
        if !st.phones.isEmpty {
            let link = ActionItem("Phone Link") { [weak self] in
                guard let self else { return }
                self.model.setLink(!self.agent.state.settings.link)
            }
            link.state = st.settings.link ? .on : .off
            m.addItem(link)
        }
        let login = ActionItem("Open at Login") { [weak self] in
            guard let self else { return }
            self.model.setStartAtLogin(!self.agent.state.settings.startAtLogin)
        }
        login.state = st.settings.startAtLogin ? .on : .off
        m.addItem(login)
        m.addItem(ActionItem("Remove from this Mac…") { [weak self] in self?.confirmRemove() })
        m.addItem(.separator())
        m.addItem(ActionItem("Restart the Connection") { [weak self] in self?.agent.restartConnection() })
        m.addItem(ActionItem("Quit KiteOS Phone", key: "q") { NSApp.terminate(nil) })
        return m
    }

    // ---- remove from this Mac (Windows RemoveDialog)

    private func confirmRemove() {
        closeFlyout()
        NSApp.activate()
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Remove KiteOS Phone from this Mac?"
        alert.informativeText = Self.removeText
        let keep = NSButton(checkboxWithTitle: "Keep my paired phones", target: nil, action: nil)
        alert.accessoryView = keep
        let remove = alert.addButton(withTitle: "Remove")
        remove.hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let keepPairings = keep.state == .on
        let agent = self.agent
        Task { @MainActor [weak self] in
            await agent.removeFromThisMac(keepPairings: keepPairings)
            self?.hide()
            NSApp.terminate(nil)
        }
    }

    static var removeText: String {
        "KiteOS Phone closes and removes everything it keeps outside its own app: opening at login, its " +
        "notifications, and its data in " + Paths.home + " (settings, app icons and, unless you keep them, " +
        "your paired phones).\n\nKiteOS Phone itself stays; move it to the Bin yourself afterwards.\n\n" +
        "To take this Mac's access away on the phone too: Developer options > Wireless debugging > Paired " +
        "devices, and Revoke USB debugging authorisations."
    }

    // ---- for checks: the flyout's view, outside the popover

    /// The flyout's SwiftUI content for AGENT, filled in (renders and demos).
    public static func flyoutView(agent: PhoneAgent) -> AnyView {
        let model = FlyoutModel(agent: agent)
        model.refresh()
        return AnyView(FlyoutView(model: model))
    }
}

/// A menu item that runs a closure.
final class ActionItem: NSMenuItem {
    private let run: @MainActor () -> Void

    init(_ title: String, key: String = "", run: @escaping @MainActor () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: key)
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func fire() { MainActor.assumeIsolated { run() } }
}
