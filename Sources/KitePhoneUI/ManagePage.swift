// KiteOS pages.ManagePage (Windows UI/ManagePage.cs): every app on the phone with its version and size (All,
// System or User, the apps a person installed, first), sorted by name or size. Open, Stop, Save APK and
// Uninstall (apps a person installed, and updates of the phone's own); dragging an app into Finder saves its
// APK there. An APK (or a folder of one app's APKs) dropped on the page, or chosen with Install, is installed.
import AppKit
import SwiftUI
import KitePhoneCore

@MainActor
final class ManageModel: LibraryModel {
    @Published private(set) var apps: [PackageInfo] = []
    @Published var search = ""
    /// name | size
    @Published var sort = "name"
    /// all | system | user (KiteOS, owner 2026-12-08: user first)
    @Published var kind = "user"
    @Published var chosen: String?

    var shown: [PackageInfo] {
        let term = search.lowercased()
        let list = apps.filter { a in
            (kind == "all" || (kind == "system") == a.system)
                && (term.isEmpty || a.label.localizedCaseInsensitiveContains(term) || a.package.lowercased().contains(term))
        }
        if sort == "size" { return list.sorted { Words.appSize($0) > Words.appSize($1) } }
        return list.sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
    }

    override func reset() {
        apps = []
        chosen = nil
        showEmpty(phoneId == nil ? "The phone is not connected. Its apps show here when it is." : "")
    }

    override func load() { loadApps(again: false) }

    override func rescan() { loadApps(again: true) }

    private func loadApps(again: Bool) {
        guard let id = phoneId, let lib, !loading, apps.isEmpty || again else { return }
        let gen = generation
        busy(true)
        if apps.isEmpty { showEmpty("Reading the phone's apps...") }
        Task { @MainActor in
            let got = try? await lib.packages(phoneId: id)
            guard gen == self.generation else { return }
            self.busy(false)
            guard let got else {
                if self.apps.isEmpty {
                    self.showEmpty("The phone's apps could not be read. This needs the KiteOS Phone companion "
                        + "1.0.27 or later on the phone (it is updated when the phone connects).")
                }
                return
            }
            if got != self.apps { self.apps = got }       // read again, nothing changed: nothing redrawn
            self.fillEmpty()
        }
    }

    func fillEmpty() {
        guard !apps.isEmpty else { return }
        showEmpty(shown.isEmpty ? "No app is called that." : "")
    }

    // ------------------------------------------------------------------------------------ the menu and its actions

    /// A right-click on an app: it is chosen, then its menu.
    func rightClick(_ a: PackageInfo) -> NSMenu {
        chosen = a.package
        return MenuEntry.menu(menu(a))
    }

    /// The menu of an app (right-click or its "..." button), without side effects (SwiftUI reads it as it draws).
    func menu(_ a: PackageInfo) -> [MenuEntry] {
        [
            MenuEntry(title: "Open", symbol: "arrow.up.forward.app", enabled: a.launchable) { [weak self] in self?.open(a) },
            MenuEntry(title: "Stop", symbol: "stop.circle") { [weak self] in self?.stop(a) },
            MenuEntry(title: "Save APK...", symbol: "square.and.arrow.down") { [weak self] in self?.saveApk(a) },
            .separator,
            MenuEntry(title: "Uninstall...", symbol: "trash", enabled: Words.removable(a), destructive: true) {
                [weak self] in self?.uninstall(a)
            },
        ]
    }

    func open(_ a: PackageInfo) { host?.launch(a.package) }

    func down(_ a: PackageInfo, _ e: NSEvent) {
        chosen = a.package
        if e.clickCount == 2 && a.launchable { open(a) }
    }

    private func stop(_ a: PackageInfo) {
        guard let id = phoneId, let lib else { return }
        Task { @MainActor in
            do {
                try await lib.stop(phoneId: id, package: a.package)
                self.note("\(a.label) stopped.")
            } catch {
                self.note("\(a.label) could not be stopped: \(Words.why(error)).", "error")
            }
        }
    }

    private func saveApk(_ a: PackageInfo) {
        guard let id = phoneId, let lib else { return }
        Task { @MainActor in
            guard let folder = await Dialogs.choose(self.window, title: "Save \(a.label)", files: false, folders: true,
                                                    many: false, prompt: "Save", start: Paths.downloadsDir)?.first
            else { return }
            self.note("Copying \(a.label) from the phone...")
            _ = self.beginWork("Copying \(a.label)")
            do {
                let path = try await lib.saveApk(phoneId: id, app: a, localFolder: folder)
                self.note("Saved \((path as NSString).lastPathComponent).")
            } catch {
                self.note("\(a.label) could not be copied from the phone.", "error")
            }
            self.endWork()
        }
    }

    private func uninstall(_ a: PackageInfo) {
        guard let id = phoneId, let lib, Words.removable(a) else { return }
        let title = a.system ? "Remove the update of \(a.label)?" : "Uninstall \(a.label)?"
        let text = a.system ? "The phone goes back to the version it came with." : "It is removed from the phone with its data."
        Task { @MainActor in
            guard await Dialogs.confirm(self.window, title: title, text: text, ok: "Uninstall", destructive: true) else { return }
            do {
                try await lib.uninstall(phoneId: id, package: a.package)
                self.note("\(a.label) is uninstalled.")
                self.loadApps(again: true)
            } catch {
                self.note("\(a.label) was not uninstalled: \(error is PhoneError ? Words.message(error) : "the phone refused.")",
                          "error")
            }
        }
    }

    /// KiteOS ManagePage.on_drag_begin: the APK (a folder for split APKs) into the cache.
    func dragOut(_ a: PackageInfo) -> DragOut? {
        guard let id = phoneId, let lib else { return nil }
        chosen = a.package
        dragging = true
        let label = a.label.isEmpty ? a.package : a.label
        // the agent names it "<label> <version>" (Windows Library.SaveApkAsync): .apk, or a folder of parts
        let title = "\(label) \(a.version)".trimmingCharacters(in: .whitespaces)
        let split = a.parts.count > 1
        let entry = DragOut.Entry(name: split ? title : title + ".apk", isFolder: split,
                                  image: Images.icon(a.icon))
        return DragOut(entries: [entry]) { [weak self] in
            guard let self else { return [] }
            _ = self.beginWork("Copying \(a.label)")
            let folder = self.cacheFolder(fresh: true, "apks", id, a.package)
            let made = try? await lib.saveApk(phoneId: id, app: a, localFolder: folder)
            self.endWork()
            guard let made else {
                self.note("The app could not be copied from the phone.", "error")
                return []
            }
            return [made]
        }
    }

    func chooseAndInstall() {
        Task { @MainActor in
            if let paths = await Dialogs.choose(self.window, title: "Install on the phone", folders: true, many: false,
                                                types: ["apk"], prompt: "Install") {
                for p in paths { self.install(p) }
            }
        }
    }

    override func dropped(_ paths: [String]) {
        for p in paths { install(p) }
    }

    /// KiteOS ManagePage.install: an APK, or a folder of one app's APKs (split APKs).
    private func install(_ path: String) {
        guard let id = phoneId, let lib else { return note("The phone is not connected.", "error") }
        var p = path
        while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
        let name = (p as NSString).lastPathComponent
        var isDir: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: p, isDirectory: &isDir)
        let folder = exists && isDir.boolValue
        guard folder || name.lowercased().hasSuffix(".apk") else { return note("\(name) is not an Android app (APK).", "error") }
        var parts = [p]
        if folder {
            let inside = (try? FileManager.default.contentsOfDirectory(atPath: p)) ?? []
            parts = inside.filter { $0.lowercased().hasSuffix(".apk") }
                .sorted { $0.lowercased() < $1.lowercased() }
                .map { Paths.join(p, $0) }
        }
        guard !parts.isEmpty else { return note("\(name) is not an Android app (APK).", "error") }
        note("Installing \(name) on the phone... The phone may ask you to allow it.")
        let progress = beginWork("Installing \(name)")
        Task { @MainActor in
            do {
                try await lib.install(phoneId: id, apkPaths: parts, progress: progress)
                self.note("\(name) is installed on the phone.")
                self.loadApps(again: true)
            } catch {
                let words = Words.message(error)
                let last = words.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
                    .last { !$0.isEmpty }
                self.note("\(name) was not installed: \(last ?? "the phone refused.")", "error")
            }
            self.endWork()
        }
    }
}

struct ManagePage: View {
    @ObservedObject var model: ManageModel

    var body: some View {
        LibraryFrame(model: model) {
            PageHead {
                TitleAndCount(title: "Manage apps", count: model.apps.isEmpty ? "" : "\(model.shown.count)")
            } right: {
                Button { model.chooseAndInstall() } label: { Label("Install...", systemImage: "plus") }
                    .disabled(model.phoneId == nil)
                RefreshButton(spinning: model.loading, help: "Read the phone again") { model.rescan() }
                    .disabled(model.phoneId == nil)
            }
        } bar: {
            // the search and the two choices on their own row under the title, so the title is never cut
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    SearchField(text: $model.search, prompt: "Search apps", width: 200)
                    Spacer(minLength: 8)
                    filters
                }
                VStack(alignment: .leading, spacing: 8) {
                    SearchField(text: $model.search, prompt: "Search apps", width: 200)
                    filters
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 8)
            .onChange(of: model.search) { _, _ in model.fillEmpty() }
            .onChange(of: model.kind) { _, _ in model.fillEmpty() }
        } content: {
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(model.shown) { a in
                        AppRow(app: a, chosen: model.chosen == a.package, model: model)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
        }
    }

    private var filters: some View {
        HStack(spacing: 10) {
            Picker("Sort by", selection: $model.sort) {
                Text("Name").tag("name")
                Text("Size").tag("size")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help("Sort by")
            Picker("Which apps", selection: $model.kind) {
                Text("All").tag("all")
                Text("System").tag("system")
                Text("User").tag("user")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help("Which apps")
        }
        .disabled(model.phoneId == nil)
    }
}

/// One app of Manage (KiteOS ManagePage.row): icon, name, "Version · size · Off", Open and "...".
struct AppRow: View {
    let app: PackageInfo
    let chosen: Bool
    let model: ManageModel
    private let hoverBox = State(initialValue: false)
    private var hover: Bool { hoverBox.wrappedValue }

    var body: some View {
        let size = Words.appSize(app)
        let sub = [app.version.isEmpty ? "" : "Version \(app.version)", size > 0 ? Words.size(size) : "",
                   app.enabled ? "" : "Off"].filter { !$0.isEmpty }.joined(separator: " · ")
        HStack(spacing: 12) {
            AppIcon(path: app.icon, size: 32)
            VStack(alignment: .leading, spacing: 1) {
                Text(app.label.isEmpty ? app.package : app.label).lineLimit(1)
                if !sub.isEmpty { Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 8)
            Color.clear.frame(width: app.launchable ? 96 : 28, height: 20)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .frame(minHeight: 46)
        .background(RoundedRectangle(cornerRadius: 6).fill(
            chosen ? Color.accentColor.opacity(0.22) : (hover ? Color.primary.opacity(0.05) : .clear)))
        .overlay(
            MouseCatcher(onDown: { e in model.down(app, e) },
                         onDragStart: { model.dragOut(app) },
                         onDragEnd: { model.dragging = false },
                         onMenu: { model.rightClick(app) })
        )
        .overlay(alignment: .trailing) {
            HStack(spacing: 6) {
                if app.launchable {
                    Button("Open") { model.open(app) }.controlSize(.small)
                }
                MoreButton { model.menu(app) }
            }
            .padding(.trailing, 8)
        }
        .onHover { hoverBox.wrappedValue = $0 }
        .help(app.package)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(app.label)
    }
}
