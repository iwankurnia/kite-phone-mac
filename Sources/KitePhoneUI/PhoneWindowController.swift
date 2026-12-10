// KiteOS Phone's window (KiteOS kite-phone PhoneWindow; Windows UI/PhoneWindow.xaml.cs): laid out as Phone Link,
// the phone in a column at the left, its apps, photos, files and app manager at the right. On the Mac: a
// SwiftUI view in an NSWindow with a unified toolbar, the Apps / Photos / Files / Manage choice centred in it and
// Back at its left on Phone settings and Add a phone.
//
// Closing the window only hides it (the app runs on in the menu bar); show() brings the same one back. Nothing
// runs while it is closed (PhoneModel: no ping, no status reads, no library reads).
import AppKit
import Combine
import SwiftUI
import KitePhoneCore

@MainActor
public final class PhoneWindowController: NSObject, NSWindowDelegate, NSToolbarDelegate {
    private static let backId = NSToolbarItem.Identifier("org.kiteos.Phone.back")
    private static let tabsId = NSToolbarItem.Identifier("org.kiteos.Phone.tabs")
    private static let tabs = [("apps", "Apps"), ("photos", "Photos"), ("files", "Files"), ("manage", "Manage")]

    private let model: PhoneModel
    /// The Phone window (for the composition root: its Window menu, activation policy).
    public let window: NSWindow
    private let toolbar = NSToolbar(identifier: "org.kiteos.Phone.toolbar")
    private let segments: NSSegmentedControl
    private var watching: AnyCancellable?
    private var toolbarDue = false

    /// The window was closed (hidden): the composition root may give up the Dock icon.
    public var onClose: (() -> Void)?

    public init(agent: PhoneAgent) {
        model = PhoneModel(agent: agent)
        segments = NSSegmentedControl(labels: Self.tabs.map(\.1), trackingMode: .selectOne, target: nil, action: nil)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1080, height: 760),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: true)
        super.init()

        let host = NSHostingController(rootView: RootView(model: model))
        host.sizingOptions = []
        window.contentViewController = host
        window.title = "Phone"
        window.setContentSize(NSSize(width: 1080, height: 760))
        window.contentMinSize = NSSize(width: 980, height: 600)
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.delegate = self
        window.center()
        model.window = window

        segments.target = self
        segments.action = #selector(tabChosen(_:))
        segments.selectedSegment = 0
        segments.segmentStyle = .automatic
        segments.setAccessibilityLabel("Pages")
        for (i, t) in Self.tabs.enumerated() { segments.setToolTip(t.1, forSegment: i) }

        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        toolbar.centeredItemIdentifiers = [Self.tabsId]
        window.toolbar = toolbar
        window.toolbarStyle = .unified
        window.titleVisibility = .visible

        watching = model.objectWillChange.sink { [weak self] _ in self?.toolbarSoon() }
        model.refresh()
        updateToolbar()
    }

    // ------------------------------------------------------------------------------------ public

    /// Brings the window to the front and makes the app active.
    public func show() {
        if !window.isVisible { window.center() }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        model.setVisible(true)
    }

    /// The pairing page (menu bar › Add a phone): Back returns to the phone when one is paired.
    public func showPairing() {
        model.refresh()
        if model.phone != nil { model.addPhone() }
        show()
    }

    /// Shows a page of the phone: apps, photos, files or manage.
    public func selectTab(_ name: String) {
        model.openSettings(false)
        model.selectTab(name)
        updateToolbar()
    }

    /// Phone settings.
    public func showSettings() {
        model.openSettings(true)
        updateToolbar()
    }

    public func close() { window.close() }

    public var isVisible: Bool { window.isVisible }

    // ------------------------------------------------------------------------------------ the window

    public func windowWillClose(_ notification: Notification) {
        model.setVisible(false)
        onClose?()
    }

    public func windowDidMiniaturize(_ notification: Notification) { model.setVisible(false) }

    public func windowDidDeminiaturize(_ notification: Notification) { model.setVisible(true) }

    // ------------------------------------------------------------------------------------ the toolbar

    @objc private func tabChosen(_ sender: NSSegmentedControl) {
        let i = sender.selectedSegment
        guard i >= 0 && i < Self.tabs.count else { return }
        model.selectTab(Self.tabs[i].0)
    }

    @objc private func back(_ sender: Any?) { model.goBack() }

    /// @Published says it before the change: the toolbar follows once the change is made.
    private func toolbarSoon() {
        guard !toolbarDue else { return }
        toolbarDue = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.toolbarDue = false
            self.updateToolbar()
        }
    }

    private func updateToolbar() {
        segments.isHidden = model.page != "main"
        if let i = Self.tabs.firstIndex(where: { $0.0 == model.tab }), segments.selectedSegment != i {
            segments.selectedSegment = i
        }
        let hasBack = toolbar.items.contains { $0.itemIdentifier == Self.backId }
        if model.showsBack && !hasBack {
            toolbar.insertItem(withItemIdentifier: Self.backId, at: 0)
        } else if !model.showsBack, let i = toolbar.items.firstIndex(where: { $0.itemIdentifier == Self.backId }) {
            toolbar.removeItem(at: i)
        }
    }

    public func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.flexibleSpace, Self.tabsId, .flexibleSpace]
    }

    public func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Self.backId, Self.tabsId, .flexibleSpace]
    }

    public func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                        willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch id {
        case Self.backId:
            let item = NSToolbarItem(itemIdentifier: id)
            item.image = NSImage(systemSymbolName: "chevron.left", accessibilityDescription: "Back")
            item.label = "Back"
            item.toolTip = "Back"
            item.isBordered = true
            item.isNavigational = true
            item.target = self
            item.action = #selector(back(_:))
            return item
        case Self.tabsId:
            let item = NSToolbarItem(itemIdentifier: id)
            item.view = segments
            item.label = "Pages"
            return item
        default:
            return nil
        }
    }
}
