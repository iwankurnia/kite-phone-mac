// KiteOS pages.FilesPage (Windows UI/FilesPage.cs): the phone's storage, folder by folder (hidden files behind
// a switch). A click chooses (⌘ or ⇧ for more, to drag several), a double-click opens, a right-click gives the
// menu; dragging into Finder copies; files and folders dropped on the page go into the folder shown. Its menu
// saves to Downloads, renames and deletes (on the phone: there is no bin).
import AppKit
import CryptoKit
import SwiftUI
import KitePhoneCore

@MainActor
final class FilesModel: LibraryModel {
    static let home = "/sdcard"                         // KiteOS library.PHONE_HOME
    static let roots = ["/sdcard", "/storage"]          // KiteOS library.PHONE_ROOTS

    @Published private(set) var folder = FilesModel.home
    @Published private(set) var entries: [PhoneFile] = []
    @Published var hidden = false
    @Published var chooser = Chooser()
    /// Bumped when a new folder is shown: the list goes back to its top.
    @Published private(set) var shownFolder = 0

    /// Folders first, then by name (as Finder); hidden ones only with the switch.
    var shown: [PhoneFile] {
        entries.filter { hidden || !$0.name.hasPrefix(".") }
            .sorted { a, b in
                if a.isFolder != b.isFolder { return a.isFolder }
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
    }

    var canGoUp: Bool { trimmed(folder) != "/storage" }

    /// KiteOS library.phone_path_ok: under /sdcard or /storage, no "..".
    static func pathOk(_ path: String) -> Bool {
        guard !path.isEmpty, !path.split(separator: "/").contains("..") else { return false }
        return roots.contains { path == $0 || path.hasPrefix($0 + "/") }
    }

    private func trimmed(_ p: String) -> String {
        var s = p
        while s.count > 1 && s.hasSuffix("/") { s.removeLast() }
        return s
    }

    /// The folder above (Windows: /sdcard's is /storage, where the memory cards are).
    func parentFolder(_ path: String) -> String {
        let p = trimmed(path)
        if p == Self.home { return "/storage" }
        guard let i = p.lastIndex(of: "/"), i > p.startIndex else { return p }
        return String(p[..<i])
    }

    /// KiteOS's "Phone/DCIM/Camera" line: each part goes there.
    var crumbs: [(name: String, path: String)] {
        let home = folder == Self.home || folder.hasPrefix(Self.home + "/")
        let root = home ? Self.home : "/storage"
        var parts: [(String, String)] = [(home ? "Phone" : "Storage", root)]
        var at = root
        for p in folder.dropFirst(root.count).split(separator: "/") {
            at += "/" + p
            parts.append((String(p), at))
        }
        // a deep folder: its first parts give way (KiteOS: the start of a long path goes first)
        while parts.count > 4 { parts.remove(at: 1) }
        return parts
    }

    override func reset() {
        folder = Self.home
        entries = []
        chooser = Chooser()
        showEmpty(phoneId == nil ? "The phone is not connected. Its files show here when it is." : "")
    }

    override func load() { if entries.isEmpty { go(folder) } }

    override func rescan() { go(folder, again: true) }

    /// KiteOS FilesPage.go: show TO; AGAIN: the same folder read again, the list changed only if what is in it
    /// did, the scroll kept.
    func go(_ to: String, again: Bool = false) {
        guard let id = phoneId, let lib, Self.pathOk(to) else { return }
        let gen = generation
        busy(true)
        Task { @MainActor in
            let got = try? await lib.list(phoneId: id, folder: to, hidden: true)
            guard gen == self.generation else { return }
            self.busy(false)
            guard let got else {
                self.note("\(to) could not be opened on the phone.", "error")
                return
            }
            let same = to == self.folder
            if same && !self.entries.isEmpty && got == self.entries { return }
            self.folder = to
            self.entries = got
            if same { self.chooser.keep(Set(got.map(\.path))) } else { self.chooser = Chooser() }
            if !(again && same) { self.shownFolder += 1 }
            self.fillEmpty()
        }
    }

    func fillEmpty() {
        showEmpty(phoneId == nil ? "The phone is not connected. Its files show here when it is."
                  : shown.isEmpty && !entries.isEmpty || entries.isEmpty ? "This folder is empty." : "")
    }

    // ------------------------------------------------------------------------------------ choosing

    func down(_ f: PhoneFile, _ e: NSEvent) {
        let k = ClickKeys(e)
        if k.count == 2 {
            chooser.only(f.path)
            activate(f)
            return
        }
        chooser.down(f.path, k, order: shown.map(\.path))
    }

    func up(_ f: PhoneFile) { chooser.up(f.path) }

    var chosenFiles: [PhoneFile] { shown.filter { chooser.chosen.contains($0.path) } }

    func key(_ e: NSEvent) -> Bool {
        switch KeyName(e) {
        case .selectAll: chooser.chosen = Set(shown.map(\.path))
        case .open:
            guard let f = chosenFiles.first, chosenFiles.count == 1 else { return false }
            activate(f)
        case .up: if canGoUp { go(parentFolder(folder)) }
        case .delete:
            guard let f = chosenFiles.first, chosenFiles.count == 1 else { return false }
            delete(f)
        case .rename:
            guard let f = chosenFiles.first, chosenFiles.count == 1 else { return false }
            rename(f)
        case .escape: chooser.only(nil)
        case .other: return false
        }
        return true
    }

    /// A right-click on a row: it is chosen (unless it already is), then its menu.
    func rightClick(_ f: PhoneFile) -> NSMenu {
        if !chooser.chosen.contains(f.path) { chooser.only(f.path) }
        return MenuEntry.menu(menu(f))
    }

    /// The menu of a row (right-click or its "..." button). Built without side effects: SwiftUI reads the "..."
    /// menu's entries whenever it draws the row.
    func menu(_ f: PhoneFile) -> [MenuEntry] {
        [
            MenuEntry(title: "Open", symbol: "arrow.up.forward.app") { [weak self] in self?.activate(f) },
            MenuEntry(title: "Save to Downloads", symbol: "arrow.down.circle") { [weak self] in self?.save(f) },
            MenuEntry(title: "Rename...", symbol: "pencil") { [weak self] in self?.rename(f) },
            .separator,
            MenuEntry(title: "Delete...", symbol: "trash", destructive: true) { [weak self] in self?.delete(f) },
        ]
    }

    // ------------------------------------------------------------------------------------ acting

    func activate(_ f: PhoneFile) {
        if f.isFolder { go(f.path) } else { open(f) }
    }

    private func open(_ f: PhoneFile) {
        guard let id = phoneId, let lib else { return }
        Task { @MainActor in
            do { try await lib.open(phoneId: id, phonePath: f.path) } catch {
                self.note("\(f.name) could not be opened: \(Words.why(error)).", "error")
            }
        }
    }

    private func save(_ f: PhoneFile) {
        guard let id = phoneId, let lib else { return }
        note("Copying \(f.name) from the phone...")
        let progress = beginWork("Copying \(f.name)")
        Task { @MainActor in
            let got = (try? await lib.pull(phoneId: id, phonePaths: [f.path], localFolder: Paths.downloadsDir,
                                           progress: progress)) ?? []
            self.endWork()
            if let first = got.first {
                self.note("Saved \((first as NSString).lastPathComponent) in Downloads.")
            } else {
                self.note("\(f.name) could not be copied from the phone.", "error")
            }
        }
    }

    private func rename(_ f: PhoneFile) {
        guard let id = phoneId, let lib else { return }
        Task { @MainActor in
            guard let name = await Dialogs.askText(self.window, title: "Rename", value: f.name, ok: "Rename"),
                  !name.isEmpty, name != f.name else { return }
            do {
                try await lib.rename(phoneId: id, phonePath: f.path, newName: name)
                self.go(self.folder, again: true)
            } catch {
                self.note("\(f.name) could not be renamed (is the name taken?).", "error")
            }
        }
    }

    private func delete(_ f: PhoneFile) {
        guard let id = phoneId, let lib else { return }
        let what = f.isFolder ? "the folder \(f.name) and everything in it" : f.name
        Task { @MainActor in
            guard await Dialogs.confirm(self.window, title: "Delete \(f.name)?",
                                        text: "It is deleted from the phone for good: \(what).",
                                        ok: "Delete", destructive: true) else { return }
            do {
                try await lib.delete(phoneId: id, phonePaths: [f.path])
                self.go(self.folder, again: true)
            } catch {
                self.note("\(f.name) could not be deleted.", "error")
            }
        }
    }

    func newFolder() {
        guard let id = phoneId, let lib else { return }
        let parent = folder
        Task { @MainActor in
            guard let name = await Dialogs.askText(self.window, title: "New folder", value: "New folder", ok: "Create"),
                  !name.isEmpty else { return }
            do {
                try await lib.newFolder(phoneId: id, parent: parent, name: name)
                self.go(parent, again: true)
            } catch {
                self.note("The folder could not be made.", "error")
            }
        }
    }

    /// KiteOS FilesPage.local_copy's folder: one per phone path, emptied first.
    private func browseFolder(_ id: String, _ path: String) -> String {
        let hash = Insecure.SHA1.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined().prefix(16)
        return cacheFolder(fresh: true, "browse", id, String(hash))
    }

    func dragOut(from f: PhoneFile) -> DragOut? {
        guard let id = phoneId, let lib else { return nil }
        let keys = chooser.dragKeys(f.path, order: shown.map(\.path))
        let chosen = shown.filter { keys.contains($0.path) }
        guard !chosen.isEmpty else { return nil }
        dragging = true
        let entries = chosen.map { DragOut.Entry(name: $0.name, isFolder: $0.isFolder, image: nil) }
        return DragOut(entries: entries) { [weak self] in
            guard let self else { return [] }
            let progress = self.beginWork("Copying from the phone")
            var got: [String] = []
            for (i, e) in chosen.enumerated() {
                let to = self.browseFolder(id, e.path)
                let one: @MainActor (Double) -> Void = { p in progress((Double(i) + p) / Double(chosen.count)) }
                if let paths = try? await lib.pull(phoneId: id, phonePaths: [e.path], localFolder: to, progress: one),
                   let first = paths.first {
                    got.append(first)
                }
            }
            self.endWork()
            if got.isEmpty { self.note("It could not be copied from the phone.", "error") }
            return got
        }
    }

    func chooseAndSend() {
        Task { @MainActor in
            if let paths = await Dialogs.choose(self.window, title: "Send to the phone", folders: true, prompt: "Send") {
                self.send(paths)
            }
        }
    }

    override func dropped(_ paths: [String]) { send(paths) }

    /// KiteOS FilesPage.send: files and folders into the folder shown.
    private func send(_ paths: [String]) {
        guard let id = phoneId, let lib, !paths.isEmpty else { return }
        let to = folder
        note(paths.count > 1 ? "Sending \(paths.count) to the phone..."
             : "Sending \((paths[0] as NSString).lastPathComponent) to the phone...")
        let progress = beginWork("Sending to the phone")
        let gen = generation
        Task { @MainActor in
            var n = 0
            for (i, p) in paths.enumerated() {
                let one: @MainActor (Double) -> Void = { v in progress((Double(i) + v) / Double(paths.count)) }
                if (try? await lib.push(phoneId: id, localPaths: [p], phoneFolder: to, progress: one)) != nil { n += 1 }
                if gen != self.generation { self.endWork(); return }
            }
            self.endWork()
            let name = (self.trimmed(to) as NSString).lastPathComponent
            if n == paths.count {
                self.note("Sent to \(name.isEmpty ? "the phone" : name) on the phone.")
            } else {
                self.note("\(paths.count - n) of \(paths.count) could not be sent.", "error")
            }
            if self.folder == to { self.go(to, again: true) }
        }
    }
}

struct FilesPage: View {
    @ObservedObject var model: FilesModel

    var body: some View {
        LibraryFrame(model: model) {
            PageHead {
                HStack(spacing: 8) {
                    Button { model.go(model.parentFolder(model.folder)) } label: { Image(systemName: "chevron.up") }
                        .help("Up a folder")
                        .accessibilityLabel("Up a folder")
                        .disabled(!model.canGoUp || model.phoneId == nil)
                    PageTitle(text: "Files")
                    if model.phoneId != nil { Crumbs(model: model).padding(.leading, 6) }
                }
            } right: {
                Toggle("Hidden files", isOn: $model.hidden)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .onChange(of: model.hidden) { _, _ in model.fillEmpty() }
                Button { model.newFolder() } label: { Label("New folder", systemImage: "folder.badge.plus") }
                    .disabled(model.phoneId == nil)
                Button { model.chooseAndSend() } label: { Label("Send here...", systemImage: "paperplane") }
                    .disabled(model.phoneId == nil)
                RefreshButton(spinning: model.loading, help: "Read the phone again") { model.rescan() }
                    .disabled(model.phoneId == nil)
            }
        } bar: {
            EmptyView()
        } content: {
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(spacing: 1) {
                        Color.clear.frame(height: 0).id("top")
                        ForEach(model.shown) { f in
                            FileRow(file: f, chosen: model.chooser.chosen.contains(f.path), model: model)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)
                    .background(MouseCatcher(onDown: { e in
                        if !ClickKeys(e).command && !ClickKeys(e).shift { model.chooser.only(nil) }
                    }))
                }
                .onChange(of: model.shownFolder) { _, _ in reader.scrollTo("top", anchor: .top) }
            }
        }
    }
}

/// The breadcrumb: each part a button that goes there; the last one is where you are.
struct Crumbs: View {
    @ObservedObject var model: FilesModel

    var body: some View {
        let parts = model.crumbs
        HStack(spacing: 2) {
            ForEach(Array(parts.enumerated()), id: \.offset) { i, part in
                if i > 0 {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                Button { model.go(part.path) } label: {
                    Text(part.name)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: 160)
                        .fixedSize()
                        .foregroundStyle(i == parts.count - 1 ? .primary : .secondary)
                }
                .buttonStyle(.borderless)
            }
        }
    }
}

/// One row of the Files list (KiteOS FilesPage.row): icon, name, size and date, the "..." menu.
struct FileRow: View {
    let file: PhoneFile
    let chosen: Bool
    let model: FilesModel
    private let hoverBox = State(initialValue: false)
    private var hover: Bool { hoverBox.wrappedValue }

    static func symbol(_ f: PhoneFile) -> String {
        if f.isFolder { return "folder.fill" }
        switch (f.name as NSString).pathExtension.lowercased() {
        case "jpg", "jpeg", "png", "gif", "webp", "heic", "heif", "bmp", "dng": return "photo"
        case "mp4", "mkv", "webm", "3gp", "mov", "avi": return "film"
        case "mp3", "m4a", "ogg", "opus", "flac", "wav", "aac", "amr": return "music.note"
        case "zip", "7z", "rar", "tar", "gz": return "doc.zipper"
        case "apk", "apks", "xapk": return "shippingbox"
        case "pdf": return "doc.richtext"
        case "txt", "md", "log", "json", "xml", "csv": return "doc.text"
        default: return "doc"
        }
    }

    var body: some View {
        let sub = [file.isFolder ? "" : Words.size(file.size), Words.when(file.modified, shortMonth: true)]
            .filter { !$0.isEmpty }.joined(separator: " · ")
        HStack(spacing: 10) {
            Image(systemName: Self.symbol(file))
                .font(.system(size: 18))
                .foregroundStyle(file.isFolder ? AnyShapeStyle(Color(nsColor: .systemBlue).opacity(0.85))
                                 : AnyShapeStyle(.secondary))
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(file.name).lineLimit(1).truncationMode(.middle)
                if !sub.isEmpty {
                    Text(sub).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            Color.clear.frame(width: 28, height: 20)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .frame(minHeight: 40)
        .background(RoundedRectangle(cornerRadius: 6).fill(
            chosen ? Color.accentColor.opacity(0.22) : (hover ? Color.primary.opacity(0.05) : .clear)))
        .overlay(
            MouseCatcher(onDown: { e in model.down(file, e) },
                         onUp: { _ in model.up(file) },
                         onDragStart: { model.dragOut(from: file) },
                         onDragEnd: { model.dragging = false },
                         onMenu: { model.rightClick(file) },
                         onKey: { e in model.key(e) })
        )
        .overlay(alignment: .trailing) {
            MoreButton { model.menu(file) }
                .padding(.trailing, 8)
                .opacity(hover || chosen ? 1 : 0.55)
        }
        .onHover { hoverBox.wrappedValue = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(file.name)
        .accessibilityAddTraits(chosen ? [.isSelected] : [])
    }
}
