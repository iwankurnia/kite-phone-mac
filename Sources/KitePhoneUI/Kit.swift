// Small builders for the Phone window (KiteOS kiteui: banner, Card, Row, round_button, search_entry; Windows
// UI/Ui.cs, Images.cs, Dialogs.cs), in the Mac's own look: system colours, materials and SF Symbols, so light,
// dark and the accent colour follow macOS.
import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import KitePhoneCore

// ---------------------------------------------------------------------------------------------- materials

/// An NSVisualEffectView (the sidebar's material behind the phone's column).
struct VisualEffect: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .sidebar
    var blending: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = blending
        v.state = .followsWindowActiveState
        return v
    }

    func updateNSView(_ v: NSVisualEffectView, context: Context) {
        v.material = material
        v.blendingMode = blending
    }
}

// ---------------------------------------------------------------------------------------------- banners

/// A note at the top of the window (KiteOS kiteui.banner): info, warning or error, closable or not.
struct BannerView: View {
    let text: String
    let kind: String?
    var close: (() -> Void)?

    private var tint: Color {
        switch kind {
        case "warning": return Color(nsColor: .systemOrange)
        case "error": return Color(nsColor: .systemRed)
        default: return .accentColor
        }
    }

    private var symbol: String {
        switch kind {
        case "warning": return "exclamationmark.triangle.fill"
        case "error": return "xmark.octagon.fill"
        default: return "info.circle.fill"
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(tint)
                .font(.system(size: 14))
                .padding(.top, 1)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            if let close {
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .help("Close")
                .accessibilityLabel("Close")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 8).fill(tint.opacity(0.13)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(tint.opacity(0.35), lineWidth: 0.5))
    }
}

// ---------------------------------------------------------------------------------------------- cards

/// A group of rows on a rounded card (KiteOS kiteui.Card), as System Settings groups them.
struct Card<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
    }
}

/// A row of a card (KiteOS kiteui.Row): icon, title, subtitle, control.
struct CardRow<Control: View>: View {
    var symbol: String? = nil
    let title: String
    var subtitle: String = ""
    @ViewBuilder var control: Control

    var body: some View {
        HStack(spacing: 12) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 18))
                    .foregroundStyle(.secondary)
                    .frame(width: 24)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            control
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(minHeight: 44)
    }
}

/// A line between the rows of a card.
struct RowDivider: View {
    var body: some View { Divider().padding(.leading, 14) }
}

/// A section's heading over a card (KiteOS kiteui.section_label).
struct SectionLabel: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.headline)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 18)
            .padding(.bottom, 6)
    }
}

// ---------------------------------------------------------------------------------------------- controls

/// The Mac's search field (NSSearchField), which a SwiftUI TextField does not draw.
struct SearchField: NSViewRepresentable {
    @Binding var text: String
    var prompt: String
    var width: CGFloat = 200

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSSearchField {
        let f = NSSearchField()
        f.placeholderString = prompt
        f.delegate = context.coordinator
        f.sendsSearchStringImmediately = true
        f.controlSize = .regular
        f.setAccessibilityLabel(prompt)
        f.translatesAutoresizingMaskIntoConstraints = false
        f.widthAnchor.constraint(equalToConstant: width).isActive = true
        return f
    }

    func updateNSView(_ f: NSSearchField, context: Context) {
        context.coordinator.parent = self
        if f.stringValue != text { f.stringValue = text }
    }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var parent: SearchField
        init(_ parent: SearchField) { self.parent = parent }
        func controlTextDidChange(_ note: Notification) {
            guard let f = note.object as? NSSearchField else { return }
            parent.text = f.stringValue
        }
    }
}

/// The rescan button: its arrow turns while the phone is read (KiteOS pages.scanning). The turning runs
/// only while reading (a paused timeline otherwise).
struct RefreshButton: View {
    let spinning: Bool
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !spinning)) { tl in
                let angle = spinning ? (tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.0)) * 360 : 0
                Image(systemName: "arrow.clockwise")
                    .rotationEffect(.degrees(angle))
            }
            .frame(width: 16, height: 16)
        }
        .help(help)
        .accessibilityLabel(help)
    }
}

/// The page title row (KiteOS head_row): title and count at the left, the buttons at the right; when both do
/// not fit side by side the buttons move under the title, so the title is never cut (Windows LibraryPage.FitHead).
struct PageHead<Left: View, Right: View>: View {
    @ViewBuilder var left: Left
    @ViewBuilder var right: Right

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                left.fixedSize()
                Spacer(minLength: 0)
                HStack(spacing: 8) { right }.fixedSize()
            }
            VStack(alignment: .leading, spacing: 8) {
                left
                HStack(spacing: 8) { right }.fixedSize()
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 16)
        .padding(.bottom, 10)
    }
}

/// A page's big title (KiteOS kiteui.page_title).
struct PageTitle: View {
    let text: String
    var body: some View { Text(text).font(.system(size: 22, weight: .bold)) }
}

// ---------------------------------------------------------------------------------------------- menus

/// One entry of a menu, drawn both as an AppKit menu (right-click) and a SwiftUI menu (the "..." button).
struct MenuEntry {
    var title: String = ""
    var symbol: String? = nil
    var enabled = true
    var destructive = false
    var action: (@MainActor () -> Void)? = nil
    var isSeparator = false

    static var separator: MenuEntry { MenuEntry(isSeparator: true) }

    /// An AppKit menu of the entries.
    @MainActor static func menu(_ entries: [MenuEntry]) -> NSMenu {
        let m = NSMenu()
        m.autoenablesItems = false
        for e in entries {
            if e.isSeparator {
                m.addItem(.separator())
                continue
            }
            let item = ClosureMenuItem(title: e.title, action: e.action)
            if let s = e.symbol { item.image = NSImage(systemSymbolName: s, accessibilityDescription: nil) }
            item.isEnabled = e.enabled && e.action != nil
            m.addItem(item)
        }
        return m
    }
}

/// An NSMenuItem that runs a closure.
final class ClosureMenuItem: NSMenuItem {
    private var run: (@MainActor () -> Void)?

    init(title: String, action run: (@MainActor () -> Void)?) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func fire() {
        MainActor.assumeIsolated { run?() }
    }
}

/// The SwiftUI side of MenuEntry: the "..." button's menu.
struct MenuEntries: View {
    let entries: [MenuEntry]

    var body: some View {
        ForEach(Array(entries.enumerated()), id: \.offset) { _, e in
            if e.isSeparator {
                Divider()
            } else {
                Button(role: e.destructive ? .destructive : nil) {
                    e.action?()
                } label: {
                    if let s = e.symbol { Label(e.title, systemImage: s) } else { Text(e.title) }
                }
                .disabled(!e.enabled || e.action == nil)
            }
        }
    }
}

/// The "..." button of a row.
struct MoreButton: View {
    let entries: () -> [MenuEntry]

    var body: some View {
        Menu {
            MenuEntries(entries: entries())
        } label: {
            Image(systemName: "ellipsis")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("More")
        .accessibilityLabel("More")
    }
}

// ---------------------------------------------------------------------------------------------- images

/// Icons, wallpapers and thumbnails read from the agent's files, decoded off the main thread and kept a while
/// (Windows Images.cs; KiteOS kiteui.square_pixbuf). Keys carry the file's change time, so a new file is read
/// again.
@MainActor
enum Images {
    private static let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 600              // Windows PhotosPage.KeepDecoded and the icons
        return c
    }()

    private static func key(_ path: String, _ px: Int) -> NSString? {
        guard !path.isEmpty,
              let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let date = attrs[.modificationDate] as? Date else { return nil }
        return "\(path)|\(date.timeIntervalSince1970)|\(px)" as NSString
    }

    /// An image already decoded, or nil.
    static func cached(_ path: String, px: Int) -> NSImage? {
        guard let k = key(path, px) else { return nil }
        return cache.object(forKey: k)
    }

    /// The image at PATH scaled so its longer side is at most PX pixels (0 = as it is).
    static func load(_ path: String, px: Int) async -> NSImage? {
        guard let k = key(path, px) else { return nil }
        if let hit = cache.object(forKey: k) { return hit }
        let made = await Task.detached(priority: .userInitiated) { () -> CGImage? in
            decode(path, px: px)
        }.value
        guard let cg = made else { return nil }
        let img = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        cache.setObject(img, forKey: k)
        return img
    }

    /// Small icons (48 pt tiles, 32 pt rows) are read at once: they are tiny PNGs.
    static func icon(_ path: String) -> NSImage? {
        guard let k = key(path, 0) else { return nil }
        if let hit = cache.object(forKey: k) { return hit }
        guard let img = NSImage(contentsOfFile: path) else { return nil }
        cache.setObject(img, forKey: k)
        return img
    }

    nonisolated static func decode(_ path: String, px: Int) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
        if px <= 0 { return CGImageSourceCreateImageAtIndex(src, 0, nil) }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: px,
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }
}

/// An app's icon from the agent's PNG, or the generic phone icon (Windows Images.GenericPhone).
struct AppIcon: View {
    let path: String
    let size: CGFloat

    var body: some View {
        if let img = Images.icon(path) {
            Image(nsImage: img)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
        } else {
            Image(systemName: "app.dashed")
                .resizable()
                .scaledToFit()
                .fontWeight(.light)
                .foregroundStyle(.secondary)
                .frame(width: size * 0.8, height: size * 0.8)
                .frame(width: size, height: size)
        }
    }
}

// ---------------------------------------------------------------------------------------------- dialogs

/// Confirm and ask-for-a-name sheets on the Phone window (KiteOS kiteui.confirm, ask_text; Windows Dialogs.cs),
/// and the Mac's open panels.
@MainActor
enum Dialogs {
    /// True when OK was chosen.
    static func confirm(_ window: NSWindow?, title: String, text: String, ok: String, destructive: Bool) async -> Bool {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.alertStyle = destructive ? .warning : .informational
        let okButton = a.addButton(withTitle: ok)
        let cancel = a.addButton(withTitle: "Cancel")
        if destructive {
            okButton.hasDestructiveAction = true
            // Return chooses Cancel: a destructive step is never the default (Windows Dialog: Cancel focused)
            okButton.keyEquivalent = ""
            cancel.keyEquivalent = "\r"
        } else {
            cancel.keyEquivalent = "\u{1b}"
        }
        return await run(a, window) == .alertFirstButtonReturn
    }

    /// The text typed (trimmed), or nil. The name without its extension is chosen, as Finder does.
    static func askText(_ window: NSWindow?, title: String, value: String, ok: String) async -> String? {
        let a = NSAlert()
        a.messageText = title
        a.addButton(withTitle: ok)
        a.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        let field = NSTextField(string: value)
        field.frame = NSRect(x: 0, y: 0, width: 280, height: 24)
        field.setAccessibilityLabel(title)
        a.accessoryView = field
        a.window.initialFirstResponder = field
        DispatchQueue.main.async {
            if let editor = field.currentEditor() {
                let dot = (value as NSString).range(of: ".", options: .backwards).location
                editor.selectedRange = NSRange(location: 0, length: dot != NSNotFound && dot > 0 ? dot : (value as NSString).length)
            }
        }
        guard await run(a, window) == .alertFirstButtonReturn else { return nil }
        return field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func run(_ a: NSAlert, _ window: NSWindow?) async -> NSApplication.ModalResponse {
        if let window, window.isVisible {
            return await withCheckedContinuation { c in
                a.beginSheetModal(for: window) { r in c.resume(returning: r) }
            }
        }
        return a.runModal()
    }

    /// Files (and folders when FOLDERS) to send; nil when cancelled.
    static func choose(_ window: NSWindow?, title: String, files: Bool = true, folders: Bool = false,
                       many: Bool = true, types: [String]? = nil, prompt: String? = nil,
                       start: String? = nil) async -> [String]? {
        let p = NSOpenPanel()
        p.message = title
        p.canChooseFiles = files
        p.canChooseDirectories = folders
        p.allowsMultipleSelection = many
        if let prompt { p.prompt = prompt }
        if let start { p.directoryURL = URL(fileURLWithPath: start, isDirectory: true) }
        if let types {
            p.allowedContentTypes = types.compactMap { UTType(filenameExtension: $0) }
            p.allowsOtherFileTypes = false
        }
        let r: NSApplication.ModalResponse
        if let window, window.isVisible {
            r = await withCheckedContinuation { c in p.beginSheetModal(for: window) { c.resume(returning: $0) } }
        } else {
            r = p.runModal()
        }
        guard r == .OK else { return nil }
        return p.urls.map(\.path)
    }
}

// ---------------------------------------------------------------------------------------------- timing

/// A repeating timer on the main actor (KiteOS GLib.timeout_add_seconds), stopped by stop() or deinit.
@MainActor
final class Repeater {
    private var task: Task<Void, Never>?
    var isRunning: Bool { task != nil }

    func start(every seconds: Double, _ tick: @escaping @MainActor () -> Void) {
        stop()
        task = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                if Task.isCancelled { break }
                tick()
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }
}

/// Runs ACT once after SECONDS on the main actor.
@MainActor
func after(_ seconds: Double, _ act: @escaping @MainActor () -> Void) {
    Task { @MainActor in
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        act()
    }
}
