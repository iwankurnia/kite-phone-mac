// KiteOS pages.FilesPage (Windows UI/FilesPage.cs): the phone's storage and its memory cards or USB drives,
// folder by folder (hidden files behind a switch). A click chooses (⌘ or ⇧ for more, to drag several), a double-click opens, a right-click gives the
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
    /// The phone's memory cards and USB drives (KiteOS FilesPage.places, library.volumes).
    @Published private(set) var places: [PhoneVolume] = []

    /// A storage the page can show: the phone's own, a memory card or a USB drive.
    struct Place: Equatable {
        var path: String
        var name: String
        var symbol: String
    }

    static let phonePlace = Place(path: home, name: "Phone", symbol: "iphone")

    /// The phone's storage, then each card or drive.
    var allPlaces: [Place] {
        [Self.phonePlace] + places.map { Place(path: $0.path, name: $0.name, symbol: $0.isCard ? "sdcard" : "externaldrive") }
    }

    /// KiteOS FilesPage.place_info: the storage FOLDER is on, or nil.
    func place(of folder: String) -> Place? {
        let n = trimmed(folder)
        return allPlaces.first { n == $0.path || n.hasPrefix($0.path + "/") }
    }

    /// The storage shown (the phone's when the folder is on none).
    var place: Place { place(of: folder) ?? Self.phonePlace }

    /// The folders within the storage shown, for the "›  DCIM   ›  Camera" line.
    var inside: [String] {
        let n = trimmed(folder)
        let root = place(of: n)?.path ?? ""
        return n.dropFirst(root.count).split(separator: "/").map(String.init)
    }

    /// Folders first, then by name (as Finder); hidden ones only with the switch.
    var shown: [PhoneFile] {
        entries.filter { hidden || !$0.name.hasPrefix(".") }
            .sorted { a, b in
                if a.isFolder != b.isFolder { return a.isFolder }
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
    }

    /// Up stops at the top of the phone's storage or of a card.
    var canGoUp: Bool {
        guard let root = place(of: folder)?.path else { return false }
        return trimmed(folder) != root
    }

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

    /// The folder above (the storages' own tops are where Up stops: canGoUp).
    func parentFolder(_ path: String) -> String {
        let p = trimmed(path)
        guard let i = p.lastIndex(of: "/"), i > p.startIndex else { return p }
        return String(p[..<i])
    }

    override func reset() {
        folder = Self.home
        entries = []
        places = []
        chooser = Chooser()
        showEmpty(phoneId == nil ? "The phone is not connected. Its files show here when it is." : "")
    }

    override func load() {
        if entries.isEmpty {
            readPlaces()
            go(folder)
        }
    }

    override func rescan() { readPlaces(rescan: true) }

    /// KiteOS FilesPage.read_places: which memory cards and USB drives the phone has, asked when the tab opens
    /// and on its rescan (one adb call, nothing while idle). If the folder shown was on a card that was taken out,
    /// the phone's storage shows instead; RESCAN: the folder is read again after.
    func readPlaces(rescan: Bool = false) {
        guard let id = phoneId, let lib else { return }
        let gen = generation
        if rescan { busy(true) }
        Task { @MainActor in
            let got = await lib.volumes(phoneId: id)
            guard gen == self.generation else { return }
            self.places = got
            if self.place(of: self.folder) == nil {
                self.go(Self.home)
            } else if rescan {
                self.go(self.folder, again: true)
            }
        }
    }

    /// Show the top of a storage (the place button's menu).
    func show(_ p: Place) {
        if trimmed(folder) != p.path { go(p.path) }
    }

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
            // several: the bar at the foot counts them (KiteOS DragOut step); one: the strip under the head
            let many = chosen.count > 1
            let step = self.copyProgress("Copying from the phone", chosen.count)
            let progress: (@MainActor (Double) -> Void)? = many ? nil : self.beginWork("Copying from the phone")
            var got: [String] = []
            for e in chosen {
                let to = self.browseFolder(id, e.path)
                if let paths = try? await lib.pull(phoneId: id, phonePaths: [e.path], localFolder: to, progress: progress),
                   let first = paths.first {
                    got.append(first)
                }
                step()
            }
            if !many { self.endWork() }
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
        // several: the bar at the foot counts them (KiteOS each_with); one: the strip under the head
        let many = paths.count > 1
        let step = copyProgress("Sending to the phone", paths.count)
        let progress: (@MainActor (Double) -> Void)? = many ? nil : beginWork("Sending to the phone")
        let gen = generation
        Task { @MainActor in
            var n = 0
            for p in paths {
                if (try? await lib.push(phoneId: id, localPaths: [p], phoneFolder: to, progress: progress)) != nil { n += 1 }
                step()
                if gen != self.generation { if !many { self.endWork() }; return }
            }
            if !many { self.endWork() }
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
            VStack(alignment: .leading, spacing: 0) {
                head
                // the phone's storage or a memory card, and the folder in it, on a line of their own under the
                // title (owner, 2026-12-15: "make the phone/sdcard > .... path below the Files")
                PlaceLine(model: model)
                    .padding(.horizontal, 24)
                    .padding(.top, -4)
                    .padding(.bottom, 8)
            }
        } bar: {
            EmptyView()
        } content: {
            list
        }
    }

    private var head: some View {
        PageHead {
            HStack(spacing: 8) {
                Button { model.go(model.parentFolder(model.folder)) } label: { Image(systemName: "chevron.up") }
                    .help("Up a folder")
                    .accessibilityLabel("Up a folder")
                    .disabled(!model.canGoUp || model.phoneId == nil)
                PageTitle(text: "Files")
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
    }

    private var list: some View {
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

/// KiteOS FilesPage's line under the title: a button naming the storage shown (its menu chooses the phone's storage
/// or a memory card or USB drive, the one shown ticked), then the folder within it, "›  DCIM   ›  Camera" (the
/// start of a long path goes first).
struct PlaceLine: View {
    @ObservedObject var model: FilesModel

    var body: some View {
        let here = model.place
        HStack(spacing: 8) {
            Menu {
                ForEach(model.allPlaces, id: \.path) { p in
                    Toggle(p.path == FilesModel.home ? "Phone storage" : p.name, isOn: Binding(
                        get: { here.path == p.path },
                        set: { _ in model.show(p) }))
                }
            } label: {
                Label(here.name, systemImage: here.symbol)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Phone storage or memory card")
            .accessibilityLabel("Storage: \(here.name)")
            .disabled(model.phoneId == nil)
            Text(model.inside.map { "›  \($0)" }.joined(separator: "   "))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.head)
                .frame(maxWidth: .infinity, alignment: .leading)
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
