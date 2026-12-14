// KiteOS pages.PhotosPage (Windows UI/PhotosPage.cs): the phone's photos and videos, newest first, 120 at a
// time (more as the grid is scrolled to its end); thumbnails read in bundles and kept in the cache, decoded
// only for the tiles on screen. Double-click opens one here; dragging one or a selection into Finder copies
// them there; Save puts the selection in Pictures > Phone. Files dropped on the page go to the phone's
// Download folder.
import AppKit
import SwiftUI
import KitePhoneCore

@MainActor
final class PhotosModel: LibraryModel {
    static let pageSize = 120               // KiteOS PhotosPage.PAGE
    static let tile: CGFloat = 132          // KiteOS PhotosPage.TILE
    static let gap: CGFloat = 4
    static let sendFolder = "/sdcard/Download"

    @Published private(set) var items: [MediaItem] = []
    @Published private(set) var total = 0
    @Published private(set) var thumbs: [String: String] = [:]
    @Published var chooser = Chooser()

    var keys: [String] { items.map(\.key) }
    var chosenItems: [MediaItem] { items.filter { chooser.chosen.contains($0.key) } }

    override func reset() {
        items = []
        total = 0
        thumbs = [:]
        chooser = Chooser()
        showEmpty(phoneId == nil ? "The phone is not connected. Its photos show here when it is." : "")
    }

    /// The next PAGE photos (the first when there are none yet).
    override func load() {
        guard let id = phoneId, let lib, !loading, items.isEmpty || items.count < total else { return }
        let gen = generation
        busy(true)
        if items.isEmpty { showEmpty("Reading the phone's photos...") }
        let offset = items.count
        Task { @MainActor in
            let res = try? await lib.media(phoneId: id, offset: offset, count: Self.pageSize)
            guard gen == self.generation else { return }
            self.busy(false)
            guard let res else {
                if self.items.isEmpty {
                    self.showEmpty("The phone's photos could not be read. They need the KiteOS Phone companion "
                        + "1.0.27 or later on the phone (it is updated when the phone connects).")
                }
                return
            }
            self.total = res.total
            var known = Set(self.items.map(\.id))
            let fresh = res.items.filter { known.insert($0.id).inserted }
            self.items += fresh
            if self.items.isEmpty {
                self.showEmpty("No photos or videos on the phone.")
                return
            }
            self.showEmpty("")
            self.readThumbs(id, gen, fresh)
        }
    }

    /// KiteOS PhotosPage.rescan: the newest photos again: new ones go in at the top, gone ones go; the rest
    /// stays where it is (no clearing, the scroll kept).
    override func rescan() {
        guard let id = phoneId, let lib, !loading else { return }
        if items.isEmpty { return load() }
        let gen = generation
        busy(true)
        let count = max(Self.pageSize, items.count)
        Task { @MainActor in
            let res = try? await lib.media(phoneId: id, offset: 0, count: count)
            guard gen == self.generation else { return }
            self.busy(false)
            guard let res else { return }
            let had = Set(self.items.map(\.id))
            let keep = Set(res.items.map(\.id))
            let fresh = res.items.filter { !had.contains($0.id) }
            self.items = res.items + self.items.dropFirst(res.items.count).filter { !keep.contains($0.id) }
            self.total = res.total
            self.chooser.keep(Set(self.keys))
            self.showEmpty(self.items.isEmpty ? "No photos or videos on the phone." : "")
            if !fresh.isEmpty { self.readThumbs(id, gen, fresh) }
        }
    }

    private func readThumbs(_ id: String, _ gen: Int, _ list: [MediaItem]) {
        guard !list.isEmpty, let lib else { return }
        Task { @MainActor in
            guard let paths = try? await lib.thumbs(phoneId: id, items: list), gen == self.generation else { return }
            self.thumbs.merge(paths) { _, new in new }
        }
    }

    /// A tile came on screen: near the end, read the next page (KiteOS edge-reached, here a little before it).
    func appeared(_ item: MediaItem, columns: Int) {
        guard items.count < total, let i = items.lastIndex(where: { $0.key == item.key }) else { return }
        if i >= items.count - max(1, columns) * 3 { load() }
    }

    // ------------------------------------------------------------------------------------ choosing

    func down(_ item: MediaItem, _ e: NSEvent) {
        let k = ClickKeys(e)
        if k.count == 2 {
            chooser.only(item.key)
            open(item)
            return
        }
        chooser.down(item.key, k, order: keys)
    }

    func up(_ item: MediaItem) { chooser.up(item.key) }

    func selectAll() { chooser.chosen = Set(keys) }

    /// A right-click: Open, Save to Pictures, Delete (KiteOS PhotosPage.on_press).
    func menu(_ item: MediaItem) -> NSMenu {
        if !chooser.chosen.contains(item.key) { chooser.only(item.key) }
        return MenuEntry.menu(entries())
    }

    private func entries() -> [MenuEntry] {
        let chosen = chosenItems
        let one = chosen.count == 1
        return [
            MenuEntry(title: "Open", symbol: "arrow.up.forward.app", enabled: one) { [weak self] in
                if let first = chosen.first { self?.open(first) }
            },
            MenuEntry(title: "Save to Pictures", symbol: "square.and.arrow.down") { [weak self] in self?.saveSelected() },
            .separator,
            MenuEntry(title: one ? "Delete..." : "Delete \(chosen.count)...", symbol: "trash", destructive: true) {
                [weak self] in self?.delete(chosen)
            },
        ]
    }

    func key(_ e: NSEvent) -> Bool {
        switch KeyName(e) {
        case .selectAll:
            selectAll()
        case .delete:
            let chosen = chosenItems
            if chosen.isEmpty { return false }
            delete(chosen)
        case .open:
            let chosen = chosenItems
            guard chosen.count == 1 else { return false }
            open(chosen[0])
        case .escape:
            chooser.only(nil)
        default:
            return false
        }
        return true
    }

    // ------------------------------------------------------------------------------------ acting

    func open(_ item: MediaItem) {
        guard let id = phoneId, let lib else { return }
        Task { @MainActor in
            do { try await lib.open(phoneId: id, phonePath: item.path) } catch {
                self.note("\(item.name) could not be opened: \(Words.why(error)).", "error")
            }
        }
    }

    func saveSelected() {
        let chosen = chosenItems
        guard let id = phoneId, let lib, !chosen.isEmpty else { return }
        let folder = Paths.picturesPhoneDir
        // several: the bar at the foot counts them (KiteOS each_with); one: the strip under the head
        let many = chosen.count > 1
        let step = copyProgress("Copying from the phone", chosen.count)
        let progress: (@MainActor (Double) -> Void)? = many ? nil : beginWork("Saving to Pictures > Phone")
        Task { @MainActor in
            var n = 0
            if (try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)) != nil {
                for it in chosen {
                    let got = (try? await lib.pull(phoneId: id, phonePaths: [it.path], localFolder: folder,
                                                   progress: progress)) ?? []
                    if !got.isEmpty { n += 1 }
                    step()
                }
            }
            if !many { self.endWork() }
            if n == chosen.count {
                self.note(n > 1 ? "Saved \(n) to Pictures > Phone." : "Saved to Pictures > Phone.")
            } else {
                self.note("\(chosen.count - n) of \(chosen.count) could not be copied from the phone.", "error")
            }
        }
    }

    func delete(_ chosen: [MediaItem]) {
        guard let id = phoneId, let lib, !chosen.isEmpty else { return }
        let what = chosen.count == 1 ? chosen[0].name : "\(chosen.count) photos and videos"
        Task { @MainActor in
            guard await Dialogs.confirm(self.window, title: "Delete \(what)?",
                                        text: chosen.count > 1 ? "They are deleted from the phone." : "It is deleted from the phone.",
                                        ok: "Delete", destructive: true) else { return }
            let gen = self.generation
            var n = 0
            for it in chosen {
                if (try? await lib.delete(phoneId: id, phonePaths: [it.path])) != nil { n += 1 }
                if gen != self.generation { return }
            }
            if n < chosen.count { self.note("\(chosen.count - n) of \(chosen.count) could not be deleted.", "error") }
            self.rescan()
        }
    }

    /// KiteOS PhotosPage.on_drag_begin: copied into the cache as the drag starts (library.cached).
    func dragOut(from item: MediaItem) -> DragOut? {
        guard let id = phoneId, let lib else { return nil }
        let keys = chooser.dragKeys(item.key, order: self.keys)
        let chosen = items.filter { keys.contains($0.key) }
        guard !chosen.isEmpty else { return nil }
        let entries = chosen.map { it in
            DragOut.Entry(name: it.name, isFolder: false,
                          image: thumbs[it.key].flatMap { Images.cached($0, px: Int(Self.tile * 2)) })
        }
        dragging = true
        return DragOut(entries: entries) { [weak self] in
            guard let self else { return [] }
            let many = chosen.count > 1
            let step = self.copyProgress("Copying from the phone", chosen.count)
            let progress: (@MainActor (Double) -> Void)? = many ? nil : self.beginWork("Copying from the phone")
            var got: [String] = []
            for it in chosen {       // one by one, so the bar moves as each file ends (KiteOS DragOut step)
                got += (try? await lib.pullForDrag(phoneId: id, phonePaths: [it.path])) ?? []
                step()
            }
            progress?(1)
            if !many { self.endWork() }
            if got.isEmpty {
                self.note("\(chosen.count) could not be copied from the phone.", "error")
            } else if got.count < chosen.count {
                self.note("\(chosen.count - got.count) could not be copied from the phone.", "error")
            }
            return got
        }
    }

    // ------------------------------------------------------------------------------------ to the phone

    func chooseAndSend() {
        Task { @MainActor in
            if let paths = await Dialogs.choose(self.window, title: "Send to the phone", prompt: "Send") {
                self.send(paths)
            }
        }
    }

    override func dropped(_ paths: [String]) { send(paths) }

    private func send(_ paths: [String]) {
        var isDir: ObjCBool = false
        let files = paths.filter { FileManager.default.fileExists(atPath: $0, isDirectory: &isDir) && !isDir.boolValue }
        guard !files.isEmpty else {
            if !paths.isEmpty { note("Only files can be sent to the phone, not folders.", "error") }
            return
        }
        guard let id = phoneId, let lib else { return note("The phone is not connected.", "error") }
        note(files.count > 1 ? "Sending \(files.count) to the phone..."
             : "Sending \((files[0] as NSString).lastPathComponent) to the phone...")
        let many = files.count > 1
        let step = copyProgress("Sending to the phone", files.count)
        let progress: (@MainActor (Double) -> Void)? = many ? nil : beginWork("Sending to the phone")
        let gen = generation
        Task { @MainActor in
            var n = 0
            for f in files {
                if (try? await lib.push(phoneId: id, localPaths: [f], phoneFolder: Self.sendFolder, progress: progress)) != nil {
                    n += 1
                }
                step()
                if gen != self.generation { if !many { self.endWork() }; return }
            }
            if !many { self.endWork() }
            if n == files.count {
                self.note("Sent to the phone's Download folder.")
                if self.isShown { self.rescan() }     // a photo sent comes in at the top
            } else {
                self.note("\(files.count - n) of \(files.count) could not be sent.", "error")
            }
        }
    }
}

struct PhotosPage: View {
    @ObservedObject var model: PhotosModel
    private let columnsBox = State(initialValue: 4)
    private var columns: Int { columnsBox.wrappedValue }

    var body: some View {
        LibraryFrame(model: model) {
            PageHead {
                TitleAndCount(title: "Photos", count: model.total > 0 ? "\(model.total)" : "")
            } right: {
                Button { model.chooseAndSend() } label: { Label("Send to phone...", systemImage: "paperplane") }
                    .disabled(model.phoneId == nil)
                Button { model.saveSelected() } label: { Label("Save to Pictures", systemImage: "square.and.arrow.down") }
                    .disabled(model.chooser.chosen.isEmpty)
                RefreshButton(spinning: model.loading, help: "Read the phone again") { model.rescan() }
                    .disabled(model.phoneId == nil)
            }
        } bar: {
            EmptyView()
        } content: {
            GeometryReader { geo in
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: PhotosModel.tile, maximum: PhotosModel.tile),
                                                 spacing: PhotosModel.gap, alignment: .topLeading)],
                              alignment: .leading, spacing: PhotosModel.gap) {
                        ForEach(model.items) { it in
                            PhotoTile(item: it, thumb: model.thumbs[it.key] ?? "",
                                      chosen: model.chooser.chosen.contains(it.key), model: model)
                                .onAppear { model.appeared(it, columns: columns) }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 16)
                    .background(
                        // a click on no tile: nothing chosen
                        MouseCatcher(onDown: { e in
                            if !ClickKeys(e).command && !ClickKeys(e).shift { model.chooser.only(nil) }
                        })
                    )
                }
                .onAppear { columnsBox.wrappedValue = Self.columns(geo.size.width) }
                .onChange(of: geo.size.width) { _, w in columnsBox.wrappedValue = Self.columns(w) }
            }
        }
    }

    static func columns(_ width: CGFloat) -> Int {
        max(1, Int((width - 40 + PhotosModel.gap) / (PhotosModel.tile + PhotosModel.gap)))
    }
}

/// A photo or video tile (KiteOS PhotosPage.tile): the thumbnail, a video badge with its length, the accent
/// ring and tick when chosen.
struct PhotoTile: View {
    let item: MediaItem
    let thumb: String
    let chosen: Bool
    let model: PhotosModel
    private let imageBox = State<NSImage?>(initialValue: nil)
    private var image: NSImage? { imageBox.wrappedValue }

    private var tip: String {
        [item.name, item.taken > 0 ? Words.when(item.taken / 1000, shortMonth: false) : "", Words.size(item.size)]
            .filter { !$0.isEmpty }.joined(separator: "\n")
    }

    var body: some View {
        let side = PhotosModel.tile
        ZStack {
            RoundedRectangle(cornerRadius: 4).fill(Color(nsColor: .quaternaryLabelColor))
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: side, height: side)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .opacity(chosen ? 0.85 : 1)
            }
            if item.kind == "video" {
                HStack(spacing: 4) {
                    Image(systemName: "play.fill").font(.system(size: 8))
                    Text(Words.duration(item.duration)).font(.system(size: 11, weight: .medium)).monospacedDigit()
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Capsule().fill(Color.black.opacity(0.55)))
                .padding(6)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            }
            if chosen {
                RoundedRectangle(cornerRadius: 4).strokeBorder(Color.accentColor, lineWidth: 3)
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 18))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, Color.accentColor)
                    .padding(6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .frame(width: side, height: side)
        .overlay(
            MouseCatcher(onDown: { e in model.down(item, e) },
                         onUp: { _ in model.up(item) },
                         onDragStart: { model.dragOut(from: item) },
                         onDragEnd: { model.dragging = false },
                         onMenu: { model.menu(item) },
                         onKey: { e in model.key(e) })
        )
        .help(tip)
        .accessibilityElement()
        .accessibilityLabel(item.name)
        .accessibilityAddTraits(chosen ? [.isSelected] : [])
        .task(id: thumb) {
            guard !thumb.isEmpty else { imageBox.wrappedValue = nil; return }
            imageBox.wrappedValue = Images.cached(thumb, px: Int(side * 2))
            if image == nil { imageBox.wrappedValue = await Images.load(thumb, px: Int(side * 2)) }
        }
    }
}
