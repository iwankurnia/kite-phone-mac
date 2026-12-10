// Clicks, right-clicks, keys and drags out of the Photos, Files and Manage pages, done in AppKit: SwiftUI's
// gestures cannot tell a ⌘-click from a click without waiting, and its drags cannot promise a file that is still
// on the phone. A drag out is a set of file promises (NSFilePromiseProvider): the copies from the phone start
// as the drag starts (KiteOS pages.DragOut, Windows LibraryPage.DragOut) and each promise waits for its copy
// when Finder asks for it.
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import KitePhoneCore

/// What a drag out carries: one promised file or folder per entry; the copies are made once, from drag start.
@MainActor
final class DragOut {
    struct Entry {
        let name: String
        let isFolder: Bool
        let image: NSImage?
    }

    let entries: [Entry]
    private let task: Task<[String], Never>

    /// FETCH copies everything into the cache here and returns the local paths (in the same order when it got
    /// them all; otherwise matched by name).
    init(entries: [Entry], fetch: @escaping @MainActor () async -> [String]) {
        self.entries = entries
        task = Task { @MainActor in await fetch() }
    }

    /// The local copy for entry INDEX, once it is made; nil when it could not be copied.
    func local(for index: Int) async -> String? {
        let paths = await task.value
        guard index >= 0, index < entries.count else { return nil }
        if paths.count == entries.count { return paths[index] }
        let name = entries[index].name
        return paths.first { ($0 as NSString).lastPathComponent == name }
            ?? paths.first { ($0 as NSString).deletingPathExtension.hasSuffix(name) }
    }

    /// The dragging items for an AppKit drag session: a file promise each, the picture under the pointer.
    func draggingItems(at point: NSPoint) -> [NSDraggingItem] {
        var items: [NSDraggingItem] = []
        for (i, e) in entries.enumerated() {
            let ext = (e.name as NSString).pathExtension
            let type = e.isFolder ? UTType.folder : (UTType(filenameExtension: ext) ?? .data)
            let promise = Promise(drag: self, index: i, name: e.name)
            let provider = NSFilePromiseProvider(fileType: type.identifier, delegate: promise)
            provider.userInfo = promise             // the provider holds its delegate only weakly
            let item = NSDraggingItem(pasteboardWriter: provider)
            let picture = e.image ?? NSWorkspace.shared.icon(for: type)
            let side: CGFloat = 64
            let offset = CGFloat(min(i, 4)) * 6
            item.setDraggingFrame(NSRect(x: point.x - side / 2 + offset, y: point.y - side / 2 - offset,
                                         width: side, height: side), contents: picture)
            items.append(item)
        }
        return items
    }

    /// One promised file: written where Finder asks, from the copy in the cache.
    final class Promise: NSObject, NSFilePromiseProviderDelegate {
        let drag: DragOut
        let index: Int
        let name: String

        init(drag: DragOut, index: Int, name: String) {
            self.drag = drag
            self.index = index
            self.name = name
        }

        func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType fileType: String) -> String { name }

        func filePromiseProvider(_ provider: NSFilePromiseProvider, writePromiseTo url: URL,
                                 completionHandler: @escaping (Error?) -> Void) {
            let drag = drag, index = index
            Task { @MainActor in
                guard let src = await drag.local(for: index) else {
                    completionHandler(PhoneError("Failed", "It could not be copied from the phone."))
                    return
                }
                let ok = await Task.detached(priority: .userInitiated) { () -> Bool in
                    DragOut.copy(src, to: url)
                }.value
                completionHandler(ok ? nil : PhoneError("Failed", "It could not be copied here."))
            }
        }

        func operationQueue(for filePromiseProvider: NSFilePromiseProvider) -> OperationQueue { .main }
    }

    /// Copies a file or folder from the cache to where it was dropped (the promised name; a split APK folder
    /// keeps its own name beside it).
    nonisolated static func copy(_ src: String, to url: URL) -> Bool {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: src, isDirectory: &isDir) else { return false }
        var dest = url
        if !fm.fileExists(atPath: dest.path) {
            do {
                try fm.copyItem(at: URL(fileURLWithPath: src), to: dest)
                return true
            } catch {}
        }
        // the promised name is taken or does not fit what was made: beside it, with the copy's own name
        let folder = url.deletingLastPathComponent()
        let base = (src as NSString).lastPathComponent
        dest = folder.appendingPathComponent(base)
        var n = 2
        while fm.fileExists(atPath: dest.path) {
            let stem = (base as NSString).deletingPathExtension, ext = (base as NSString).pathExtension
            dest = folder.appendingPathComponent(ext.isEmpty ? "\(stem) \(n)" : "\(stem) \(n).\(ext)")
            n += 1
        }
        return (try? fm.copyItem(at: URL(fileURLWithPath: src), to: dest)) != nil
    }
}

/// The AppKit view under a tile or row.
final class MouseCatcherView: NSView, NSDraggingSource {
    var onDown: ((NSEvent) -> Void)?
    var onUp: ((NSEvent) -> Void)?
    /// A drag past the system's distance: what to drag (nil: none).
    var onDragStart: (() -> DragOut?)?
    var onDragEnd: (() -> Void)?
    var onMenu: (() -> NSMenu?)?
    /// A key while this view has the focus: true when handled.
    var onKey: ((NSEvent) -> Bool)?

    private var downAt: NSPoint?
    private var dragged = false

    override var acceptsFirstResponder: Bool { onKey != nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        downAt = convert(event.locationInWindow, from: nil)
        dragged = false
        if onKey != nil { window?.makeFirstResponder(self) }
        onDown?(event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = downAt, !dragged else { return }
        let p = convert(event.locationInWindow, from: nil)
        guard hypot(p.x - start.x, p.y - start.y) >= 4 else { return }
        dragged = true
        guard let drag = onDragStart?() else { return }
        let items = drag.draggingItems(at: p)
        guard !items.isEmpty else { return }
        let session = beginDraggingSession(with: items, event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
        session.draggingFormation = .pile
    }

    override func mouseUp(with event: NSEvent) {
        if !dragged { onUp?(event) }
        downAt = nil
        dragged = false
    }

    override func menu(for event: NSEvent) -> NSMenu? { onMenu?() }

    override func keyDown(with event: NSEvent) {
        if onKey?(event) != true { super.keyDown(with: event) }
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        onDragEnd?()
    }
}

/// SwiftUI's handle on MouseCatcherView: laid over a tile or row.
struct MouseCatcher: NSViewRepresentable {
    var onDown: ((NSEvent) -> Void)? = nil
    var onUp: ((NSEvent) -> Void)? = nil
    var onDragStart: (() -> DragOut?)? = nil
    var onDragEnd: (() -> Void)? = nil
    var onMenu: (() -> NSMenu?)? = nil
    var onKey: ((NSEvent) -> Bool)? = nil

    func makeNSView(context: Context) -> MouseCatcherView {
        let v = MouseCatcherView()
        apply(v)
        return v
    }

    func updateNSView(_ v: MouseCatcherView, context: Context) { apply(v) }

    private func apply(_ v: MouseCatcherView) {
        v.onDown = onDown
        v.onUp = onUp
        v.onDragStart = onDragStart
        v.onDragEnd = onDragEnd
        v.onMenu = onMenu
        v.onKey = onKey
    }
}

/// The modifier keys of a click, as the pages read them (Windows LibraryPage.Ctrl / Shift).
struct ClickKeys {
    let command: Bool
    let shift: Bool
    let count: Int

    init(_ e: NSEvent) {
        command = e.modifierFlags.contains(.command)
        shift = e.modifierFlags.contains(.shift)
        count = e.clickCount
    }
}

/// The keys the pages answer (Windows: Ctrl+A, Delete, Enter, Esc, Backspace, F2; here the Mac's own).
enum KeyName {
    case selectAll, delete, open, escape, up, rename, other

    init(_ e: NSEvent) {
        let cmd = e.modifierFlags.contains(.command)
        switch e.keyCode {
        case 0 where cmd: self = .selectAll             // ⌘A
        case 51, 117: self = .delete                    // ⌫ (with or without ⌘), ⌦
        case 36, 76: self = .open                       // Return, Enter
        case 31 where cmd: self = .open                 // ⌘O
        case 125 where cmd: self = .open                // ⌘↓
        case 126 where cmd: self = .up                  // ⌘↑
        case 53: self = .escape
        case 120: self = .rename                        // F2
        default: self = .other
        }
    }
}

/// Choosing items in a grid or list (Windows PhotosPage.TileDown / TileUp, FilesPage.OnPress): a click
/// chooses one, ⌘-click adds or takes away, ⇧-click chooses a run from the last one; a press on a chosen
/// item keeps the choice for a drag and chooses only it on the release.
@MainActor
struct Chooser {
    var chosen: Set<String> = []
    var anchor: String?
    private var pressed: String?
    private var chooseOnRelease = false

    mutating func only(_ key: String?) {
        chosen = key.map { [$0] } ?? []
        anchor = key
    }

    /// A press on KEY; ORDER is every key in the order shown (for ⇧).
    mutating func down(_ key: String, _ k: ClickKeys, order: [String]) {
        pressed = key
        chooseOnRelease = false
        if k.command {
            if chosen.contains(key) { chosen.remove(key) } else { chosen.insert(key) }
            anchor = key
        } else if k.shift, let a = anchor, let ia = order.firstIndex(of: a), let ib = order.firstIndex(of: key) {
            chosen = Set(order[min(ia, ib)...max(ia, ib)])
        } else if chosen.contains(key) {
            chooseOnRelease = true          // a drag of the whole choice may follow
        } else {
            only(key)
        }
    }

    mutating func up(_ key: String) {
        if pressed == key && chooseOnRelease { only(key) }
        pressed = nil
        chooseOnRelease = false
    }

    /// The drag starts from KEY: the choice when KEY is in it, else KEY alone (now chosen).
    mutating func dragKeys(_ key: String, order: [String]) -> [String] {
        pressed = nil
        chooseOnRelease = false
        if !chosen.contains(key) { only(key) }
        return order.filter { chosen.contains($0) }
    }

    /// Keeps only keys still shown.
    mutating func keep(_ keys: Set<String>) {
        chosen = chosen.intersection(keys)
        if let a = anchor, !keys.contains(a) { anchor = nil }
    }
}
