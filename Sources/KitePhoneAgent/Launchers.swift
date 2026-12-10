// The phone's apps on the Mac (KiteOS: the Start section "Apps on <phone>", there only while the phone is
// connected; Windows: Start shortcuts). One small window app per phone app, and one for the phone's own screen,
// under the app's own folder (~/Library/Application Support/KitePhone, KITE_PHONE_LAUNCHERS overrides it):
//
//   Apps on <phone name>/                the phone's section (with KiteOS Phone's icon); its window apps are here
//     .kite-phone                        only while the phone is connected, registered with LaunchServices
//     <App label>.app                    (Spotlight finds them)
//   Phone apps.noindex/<phone id>/       the store: the window apps while the phone is away, unregistered and out
//     .dock-folder                       of Spotlight's sight (".noindex"); a record that an earlier build put
//                                        the section in the Dock (taken out again once; no Dock folder now)
//     <App label>.app
//
//   <App label>.app/Contents/Info.plist              org.kiteos.Phone.app.<phone>.<package>, the label, KitePhone*
//   <App label>.app/Contents/MacOS/KitePhoneWindow   an APFS clone of KitePhone.app/Contents/Helpers/KitePhoneWindow
//                                                    (a copy on another volume; a symbolic link makes
//                                                    Bundle.main the main app's, and a hard link makes
//                                                    LaunchServices take all window apps for one)
//   <App label>.app/Contents/Resources/AppIcon.icns  the app's icon (Icns), or KiteOS Phone's own
//
// so every phone app window has its own Dock icon, name and ⌘-Tab entry. A connection or a disconnection only
// moves bundles (rename(2)); a bundle is rewritten only when its label, icon or version changed. Forgetting the
// phone and "Remove from this Mac" take all of it away. macOS 27's Apps view lists
// ~/Applications by fixed categories only, so nothing is put there (the first version did; that is undone once).
// All the file work runs on one serial queue.
import Foundation
import KitePhoneCore

/// One window app to have: a phone app, or the phone's own screen (package Streaming.screen).
public struct LauncherApp: Equatable, Sendable {
    public var package: String
    public var label: String
    /// The app's PNG icon, "" for KiteOS Phone's own.
    public var iconPng: String
    /// Changes when the icon does (the companion's icon hash, else the PNG's size and time).
    public var iconStamp: String

    public init(package: String, label: String, iconPng: String, iconStamp: String) {
        self.package = package; self.label = label; self.iconPng = iconPng; self.iconStamp = iconStamp
    }
}

public struct LauncherPhone: Equatable, Sendable {
    public var id: String
    public var name: String
    /// Connected now: its window apps are in its section; otherwise in the store.
    public var connected: Bool
    public var apps: [LauncherApp]

    public init(id: String, name: String, connected: Bool, apps: [LauncherApp]) {
        self.id = id; self.name = name; self.connected = connected; self.apps = apps
    }
}

/// A window app as it should be on disk.
struct LauncherSpec: Equatable, Sendable {
    var phoneId: String
    var package: String
    var label: String
    var iconPng: String
    var iconStamp: String
    /// Relative to the root: "Apps on <phone>" (connected) or "Phone apps.noindex/<id>" (away).
    var folder: String
    /// "<label>.app"
    var file: String

    var key: String { phoneId + "\u{0}" + package }
    var appId: String { Paths.appIdFor(phoneId, package) }
    var bundleId: String { Launchers.bundleId(phoneId: phoneId, package: package) }
    var visible: Bool { Launchers.isSection(folder) }
}

/// A window app found on disk (only bundles with our keys, in our folders).
struct InstalledLauncher: Equatable, Sendable {
    var folder: String
    var file: String
    var phoneId: String
    var package: String
    var label: String
    var version: String
    var iconStamp: String

    var key: String { phoneId + "\u{0}" + package }
    var visible: Bool { Launchers.isSection(folder) }

    func same(_ spec: LauncherSpec, version v: String) -> Bool {
        label == spec.label && version == v && iconStamp == spec.iconStamp
    }
}

/// What a sync does.
struct LauncherChanges: Equatable {
    var write: [LauncherSpec] = []
    /// Unchanged bundles that only change place (connected / away, the phone renamed): renamed, never rewritten.
    var move: [Move] = []
    var remove: [InstalledLauncher] = []

    struct Move: Equatable {
        var from: InstalledLauncher
        var to: LauncherSpec
    }

    var isEmpty: Bool { write.isEmpty && move.isEmpty && remove.isEmpty }
}

public final class Launchers: @unchecked Sendable {
    static let screenLabel = "Phone screen"
    static let executable = "KitePhoneWindow"
    static let sectionPrefix = "Apps on "
    static let storeFolder = "Phone apps.noindex"
    /// A section of ours carries this file (the phone's id in it): no other folder is ever touched or removed.
    static let mark = ".kite-phone"
    /// In the store: the section the Dock was given once (never added again, even after the person took it out).
    static let dockRecord = ".dock-folder"
    /// Files of the Mac's own in a folder (the custom icon, Finder's) that do not keep it from being empty.
    static let ignored: Set<String> = [mark, ".DS_Store", ".localized", "Icon\r"]
    /// Changes come in bursts (an app list, its icons, the state): one sync a second at most.
    static let settle = 1.0

    public let root: String
    let helperBinary: String
    let version: String
    let fallbackIcon: String?
    let shell: LauncherShell
    /// Where the first version put the sections (~/Applications): emptied of ours once.
    let legacyRoot: String?
    private let queue = DispatchQueue(label: "org.kiteos.Phone.launchers")
    /// What the last sync left on disk (queue only); nil until the first, which looks at every bundle.
    private var applied: [LauncherPhone]?
    private var migrated = false
    private let pending = Locked<(@Sendable () -> [LauncherPhone])?>(nil)
    private let off = Locked(false)

    init(root: String, helperBinary: String, version: String, fallbackIcon: String?, shell: LauncherShell,
         legacyRoot: String?) {
        self.root = root; self.helperBinary = helperBinary; self.version = version
        self.fallbackIcon = fallbackIcon; self.shell = shell; self.legacyRoot = legacyRoot
    }

    /// The app's own: the root under Paths.home (KITE_PHONE_LAUNCHERS overrides it), the helper inside the bundle
    /// (Contents/Helpers/KitePhoneWindow, or beside the executable for `swift run`). nil without a helper: the
    /// windows then stay in the app itself.
    public static func standard() -> Launchers? {
        let env = ProcessInfo.processInfo.environment
        let fm = FileManager.default
        var candidates = [Paths.join(Bundle.main.bundlePath, "Contents", "Helpers", executable)]
        if let exe = Bundle.main.executableURL {
            candidates.append(exe.deletingLastPathComponent().appendingPathComponent(executable).path)
        }
        guard let helper = candidates.first(where: { fm.isExecutableFile(atPath: $0) }) else {
            Log.write("launchers", "no \(executable) next to the app: phone windows stay in the app")
            return nil
        }
        let root = env["KITE_PHONE_LAUNCHERS"].flatMap { $0.isEmpty ? nil : $0 } ?? Paths.home
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        let icon = Bundle.main.path(forResource: "AppIcon", ofType: "icns")
        return Launchers(root: root, helperBinary: helper, version: version, fallbackIcon: icon,
                         shell: MacLauncherShell(folderIcon: icon), legacyRoot: Paths.join(NSHomeDirectory(), "Applications"))
    }

    // ------------------------------------------------------------------ names (pure)

    /// org.kiteos.Phone.app.<phone>.<package>, with only [A-Za-z0-9.-] (a package's "_" becomes "-").
    static func bundleId(phoneId: String, package: String) -> String {
        "\(Paths.bundleId).app.\(sanitiseId(phoneId)).\(sanitiseId(package))"
    }

    static func sanitiseId(_ s: String) -> String {
        let ok = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-")
        let mapped = String(s.map { ok.contains($0) ? $0 : "-" })
        let trimmed = mapped.trimmingCharacters(in: CharacterSet(charactersIn: ".-"))
        return trimmed.isEmpty ? "x" : trimmed
    }

    /// A name Finder can show: no "/" or ":", no leading dot, no control characters, at most 80 characters.
    static func safeName(_ s: String, _ fallback: String) -> String {
        var out = ""
        for ch in s {
            if ch == "/" || ch == ":" { out.append("-") }
            else if ch.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) { out.append(ch) }
        }
        out = out.trimmingCharacters(in: .whitespacesAndNewlines)
        while out.hasPrefix(".") { out.removeFirst() }
        out = String(out.prefix(80)).trimmingCharacters(in: .whitespacesAndNewlines)
        return out.isEmpty ? fallback : out
    }

    static func folderName(_ phoneName: String) -> String { sectionPrefix + safeName(phoneName, "Phone") }
    static func storeName(_ phoneId: String) -> String { Paths.join(storeFolder, phoneId) }
    static func isSection(_ folder: String) -> Bool { folder.hasPrefix(sectionPrefix) && !folder.contains("/") }

    /// Each phone's section ("Apps on <name>"; two phones of one name get their ids in it).
    static func sections(_ phones: [LauncherPhone]) -> [String: String] {
        var out: [String: String] = [:]
        var taken = Set<String>()
        for phone in phones {
            var folder = folderName(phone.name)
            if !taken.insert(folder.lowercased()).inserted {
                folder += " (\(phone.id))"
                taken.insert(folder.lowercased())
            }
            out[phone.id] = folder
        }
        return out
    }

    /// Every window app the phones want, the phone's own screen first, in the phone's section when it is
    /// connected and in the store when not. Two apps of one label (Finder ignores case) get their package in the
    /// file's name.
    static func plan(_ phones: [LauncherPhone]) -> [LauncherSpec] {
        let sections = sections(phones)
        var specs: [LauncherSpec] = []
        for phone in phones {
            let folder = phone.connected ? sections[phone.id]! : storeName(phone.id)
            var files = Set<String>()
            var seen = Set<String>()
            // KiteOS Phone's own icon; its stamp changes with tools/make-icon.swift's drawing so the bundle is redrawn
            let screen = LauncherApp(package: Streaming.screen, label: screenLabel, iconPng: "", iconStamp: "app-icon-2")
            for app in [screen] + phone.apps where seen.insert(app.package).inserted {
                let label = safeName(app.label, app.package)
                var file = label + ".app"
                if !files.insert(file.lowercased()).inserted {
                    file = "\(label) (\(safeName(app.package, "app"))).app"
                    if !files.insert(file.lowercased()).inserted { continue }
                }
                specs.append(LauncherSpec(phoneId: phone.id, package: app.package, label: app.label.isEmpty ? app.package : app.label,
                                          iconPng: app.iconPng,
                                          iconStamp: app.iconStamp.isEmpty ? "" : app.iconStamp + "." + Icns.style,
                                          folder: folder, file: file))
            }
        }
        return specs
    }

    static func infoPlist(_ spec: LauncherSpec, version: String) -> [String: Any] {
        [
            "CFBundleIdentifier": spec.bundleId,
            "CFBundleName": spec.label,
            "CFBundleDisplayName": spec.label,
            "CFBundleExecutable": executable,
            "CFBundleIconFile": "AppIcon",
            "CFBundlePackageType": "APPL",
            "CFBundleInfoDictionaryVersion": "6.0",
            "CFBundleShortVersionString": version,
            "CFBundleVersion": "1",
            "CFBundleDevelopmentRegion": "en-GB",
            "LSMinimumSystemVersion": "14.0",
            "LSApplicationCategoryType": "public.app-category.utilities",
            "NSHighResolutionCapable": true,
            "NSSupportsAutomaticTermination": false,
            "KitePhoneAppId": spec.appId,
            "KitePhonePhoneId": spec.phoneId,
            "KitePhonePackage": spec.package,
            "KitePhoneVersion": version,
            "KitePhoneIconStamp": spec.iconStamp,
        ]
    }

    /// What to write (new, or changed: label, icon, version), move (unchanged, another place) and remove (gone,
    /// or a spare copy).
    static func changes(desired: [LauncherSpec], installed: [InstalledLauncher], version: String) -> LauncherChanges {
        var byKey: [String: [InstalledLauncher]] = [:]
        for i in installed { byKey[i.key, default: []].append(i) }
        var c = LauncherChanges()
        var wanted = Set<String>()
        for spec in desired {
            wanted.insert(spec.key)
            var have = byKey[spec.key] ?? []
            if let i = have.firstIndex(where: { $0.folder == spec.folder && $0.file == spec.file }) {
                if !have[i].same(spec, version: version) { c.write.append(spec) }
                have.remove(at: i)
            } else if let i = have.firstIndex(where: { $0.same(spec, version: version) }) {
                c.move.append(.init(from: have[i], to: spec))
                have.remove(at: i)
            } else {
                c.write.append(spec)
            }
            c.remove += have
        }
        c.remove += installed.filter { !wanted.contains($0.key) }
        return c
    }

    // ------------------------------------------------------------------ the agent's calls

    /// The window apps follow the phones (KiteOS refreshes Start's section when the app list or the connection
    /// changes). Coalesced: the latest snapshot runs, about a second after the first call of a burst.
    func sync(_ snapshot: @escaping @Sendable () -> [LauncherPhone]) {
        if off.value { return }
        let first = pending.with { p -> Bool in
            let was = p == nil
            p = snapshot
            return was
        }
        guard first else { return }
        queue.asyncAfter(deadline: .now() + Self.settle) { [self] in
            guard let take = pending.with({ p -> (@Sendable () -> [LauncherPhone])? in
                let t = p
                p = nil
                return t
            }), !off.value else { return }
            apply(take())
        }
    }

    /// Makes sure the window app for one phone app is there (an app opened before the first sync, or one the list
    /// does not have); DONE gets its path on the main thread, or nil.
    func ensure(phones: @escaping @Sendable () -> [LauncherPhone], phoneId: String, package: String,
                fallback: LauncherApp, done: @escaping @MainActor (String?) -> Void) {
        queue.async { [self] in
            let path = off.value ? nil : ensureNow(phones(), phoneId: phoneId, package: package, fallback: fallback)
            DispatchQueue.main.async { MainActor.assumeIsolated { done(path) } }
        }
    }

    /// "Remove from this Mac": every window app, the sections, the store and the Dock folders go, and nothing is
    /// made again.
    func removeAll() async {
        off.value = true
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            queue.async { [self] in
                migrateOnce()
                let ids = Set(knownPhones().keys)
                var dock = false
                for id in ids { dock = forgetPhone(id) || dock }
                try? FileManager.default.removeItem(atPath: Paths.join(root, Self.storeFolder))
                if dock { shell.restartDock() }
                applied = []
                Log.write("launchers", "removed the window apps of \(ids.count) phones")
                c.resume()
            }
        }
    }

    // ------------------------------------------------------------------ on the queue

    func apply(_ phones: [LauncherPhone]) {
        migrateOnce()
        if let applied, applied == phones { return }
        let desired = Self.plan(phones)
        let sections = Self.sections(phones)
        var dock = false
        // phones forgotten: everything of theirs goes
        let paired = Set(phones.map(\.id))
        for id in knownPhones().keys where !paired.contains(id) {
            dock = forgetPhone(id) || dock
            Log.write("launchers", "\(id): forgotten; its window apps and section are removed")
        }
        for phone in phones { dock = prepare(phone, sections[phone.id]!) || dock }
        let installed = scan().filter { paired.contains($0.phoneId) }
        let c = Self.changes(desired: desired, installed: installed, version: version)
        let written = execute(c)
        // kept bundles whose program is not the app's own any more (the app was updated or rebuilt): linked again
        var relinked = 0
        for spec in desired where !written.contains(bundlePath(spec)) {
            if relinkIfStale(bundlePath(spec)) { relinked += 1 }
        }
        removeOldSections(keep: Set(sections.values))
        if dock { shell.restartDock() }
        applied = phones
        if !c.isEmpty || relinked > 0 {
            let shown = desired.filter(\.visible).count
            Log.write("launchers", "\(desired.count) window apps (\(shown) in sections, \(desired.count - shown) stored): " +
                      "\(c.write.count) written, \(c.move.count) moved, \(c.remove.count) removed, \(relinked) relinked")
        }
    }

    func ensureNow(_ phones: [LauncherPhone], phoneId: String, package: String, fallback: LauncherApp) -> String? {
        migrateOnce()
        guard let phone = phones.first(where: { $0.id == phoneId }) else { return nil }
        var spec = Self.plan(phones).first { $0.phoneId == phoneId && $0.package == package }
        if spec == nil {
            // an app the list does not have (yet): its own file with the phone's
            let more = phones.map { $0.id == phoneId ? LauncherPhone(id: $0.id, name: $0.name, connected: $0.connected,
                                                                    apps: $0.apps + [fallback]) : $0 }
            spec = Self.plan(more).first { $0.phoneId == phoneId && $0.package == package }
        }
        guard let spec else { return nil }
        if prepare(phone, Self.sections(phones)[phoneId]!) { shell.restartDock() }
        let path = bundlePath(spec)
        let c = Self.changes(desired: [spec], installed: scan().filter { $0.key == spec.key }, version: version)
        let written = execute(c)
        if !written.contains(path) { _ = relinkIfStale(path) }
        guard Files.isFile(Paths.join(path, "Contents", "Info.plist")) else { return nil }
        if !c.isEmpty { Log.write("launchers", "\(spec.appId): window app made ready") }
        return path
    }

    /// Writes, moves and removes; LaunchServices learns of what is in a section and forgets what left one.
    /// Returns the paths written.
    @discardableResult
    func execute(_ c: LauncherChanges) -> Set<String> {
        let fm = FileManager.default
        var register: [String] = []
        shell.unregister(c.remove.filter(\.visible).map(path))
        for b in c.remove { try? fm.removeItem(atPath: path(b)) }
        var written = Set<String>()
        var rewrite: [LauncherSpec] = []
        for m in c.move {
            let from = path(m.from), to = bundlePath(m.to)
            if m.from.visible {
                // away: its stream ends anyway; a window app still quitting is moved all the same (APFS renames a
                // running bundle without harm)
                if !m.to.visible && shell.isRunning(m.to.bundleId) {
                    Log.write("launchers", "\(m.to.appId): still running; moved to the store all the same")
                }
                shell.unregister([from])
            }
            do {
                try Files.makeDir(Paths.join(root, m.to.folder))
                if fm.fileExists(atPath: to) { try fm.removeItem(atPath: to) }
                if rename(from, to) != 0 { throw CocoaError(.fileWriteUnknown) }
                Self.hideExtension(to)
                if m.to.visible { register.append(to) }
            } catch {
                Log.write("launchers", "\(m.to.appId): could not move \(m.from.folder)/\(m.from.file); written afresh")
                try? fm.removeItem(atPath: from)
                rewrite.append(m.to)
            }
        }
        for spec in c.write + rewrite where writeBundle(spec) {
            written.insert(bundlePath(spec))
            if spec.visible { register.append(bundlePath(spec)) }
        }
        shell.register(register)
        return written
    }

    func bundlePath(_ spec: LauncherSpec) -> String { Paths.join(root, spec.folder, spec.file) }
    func path(_ b: InstalledLauncher) -> String { Paths.join(root, b.folder, b.file) }

    /// The phone's section (marked, with KiteOS Phone's icon, kept even when empty) and store. True when the Dock
    /// changed (an earlier build's Dock folder taken out).
    func prepare(_ phone: LauncherPhone, _ section: String) -> Bool {
        let fm = FileManager.default
        let dir = Paths.join(root, section)
        let store = Paths.join(root, Self.storeName(phone.id))
        do {
            try Files.makeDir(dir)
            try Files.makeDir(store)
            let mark = Paths.join(dir, Self.mark)
            if !Files.isFile(mark) { try Data((phone.id + "\n").utf8).write(to: URL(fileURLWithPath: mark)) }
        } catch {
            Log.write("launchers", "\(phone.id): could not make \(section): \(error.localizedDescription)")
            return false
        }
        if !fm.fileExists(atPath: Paths.join(dir, "Icon\r")) { shell.setFolderIcon(dir) }
        // No Dock folder any more (owner, 2026-12-11: "I dont need dock folder"): one an earlier build added (its
        // record is in the store) is taken out of the Dock once; a folder the person put there is left alone.
        let record = Paths.join(store, Self.dockRecord)
        guard let recorded = (try? String(contentsOfFile: record, encoding: .utf8))?.trimmingCharacters(in: .newlines)
        else { return false }
        var changed = false
        for f in Set([recorded, dir]) where shell.dockFolders().contains(where: { Self.samePath($0, f) }) {
            changed = shell.removeDockFolder(f) || changed
        }
        if changed { Log.write("launchers", "\(phone.id): \(section) taken out of the Dock") }
        try? fm.removeItem(atPath: record)
        return changed
    }

    /// A forgotten phone: its bundles (unregistered), sections, store and Dock folder go. True when the Dock
    /// changed.
    func forgetPhone(_ id: String) -> Bool {
        let fm = FileManager.default
        let all = scan().filter { $0.phoneId == id }
        shell.unregister(all.filter(\.visible).map(path))
        for b in all { try? fm.removeItem(atPath: path(b)) }
        var folders = knownPhones()[id] ?? []
        let store = Paths.join(root, Self.storeName(id))
        if let recorded = (try? String(contentsOfFile: Paths.join(store, Self.dockRecord), encoding: .utf8))?
            .trimmingCharacters(in: .newlines) {
            folders.append(recorded)
        }
        var dock = false
        for f in Set(folders) where shell.dockFolders().contains(where: { Self.samePath($0, f) }) {
            dock = shell.removeDockFolder(f) || dock
        }
        for f in Set(folders) where Files.isFile(Paths.join(f, Self.mark)) { removeIfOursOnly(f) }
        try? fm.removeItem(atPath: store)
        return dock
    }

    /// Sections of a renamed phone, emptied by the moves: they go.
    func removeOldSections(keep: Set<String>) {
        for (_, folders) in knownPhones() {
            for f in folders where !keep.contains(URL(fileURLWithPath: f).lastPathComponent) { removeIfOursOnly(f) }
        }
    }

    private func removeIfOursOnly(_ dir: String) {
        let rest = ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { !Self.ignored.contains($0) }
        if rest.isEmpty { try? FileManager.default.removeItem(atPath: dir) }
    }

    /// Phone id -> its marked sections (absolute paths), and the phones that have a store.
    func knownPhones() -> [String: [String]] {
        let fm = FileManager.default
        var out: [String: [String]] = [:]
        for folder in (try? fm.contentsOfDirectory(atPath: root)) ?? [] where Self.isSection(folder) {
            let dir = Paths.join(root, folder)
            guard let id = Self.markedId(dir) else { continue }
            out[id, default: []].append(dir)
        }
        for id in (try? fm.contentsOfDirectory(atPath: Paths.join(root, Self.storeFolder))) ?? [] where !id.hasPrefix(".") {
            if out[id] == nil { out[id] = [] }
        }
        return out
    }

    static func markedId(_ dir: String) -> String? {
        guard let text = try? String(contentsOfFile: Paths.join(dir, mark), encoding: .utf8) else { return nil }
        let id = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return id.isEmpty ? nil : id
    }

    static func samePath(_ a: String, _ b: String) -> Bool {
        func norm(_ p: String) -> String { URL(fileURLWithPath: p).standardizedFileURL.resolvingSymlinksInPath().path }
        return norm(a) == norm(b)
    }

    /// Our window apps on disk: bundles with our keys in our sections and the store.
    func scan() -> [InstalledLauncher] {
        let fm = FileManager.default
        var folders: [String] = []
        for folder in ((try? fm.contentsOfDirectory(atPath: root)) ?? []).sorted() where Self.isSection(folder) {
            if Files.isFile(Paths.join(root, folder, Self.mark)) { folders.append(folder) }
        }
        for id in ((try? fm.contentsOfDirectory(atPath: Paths.join(root, Self.storeFolder))) ?? []).sorted() where !id.hasPrefix(".") {
            folders.append(Self.storeName(id))
        }
        var out: [InstalledLauncher] = []
        for folder in folders {
            for file in ((try? fm.contentsOfDirectory(atPath: Paths.join(root, folder))) ?? []).sorted() where file.hasSuffix(".app") {
                if let found = readBundle(root, folder, file) { out.append(found) }
            }
        }
        return out
    }

    func readBundle(_ base: String, _ folder: String, _ file: String) -> InstalledLauncher? {
        let path = Paths.join(base, folder, file)
        guard let data = FileManager.default.contents(atPath: Paths.join(path, "Contents", "Info.plist")),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let phoneId = plist["KitePhonePhoneId"] as? String, let package = plist["KitePhonePackage"] as? String
        else { return nil }
        return InstalledLauncher(folder: folder, file: file, phoneId: phoneId, package: package,
                                 label: plist["CFBundleName"] as? String ?? "",
                                 version: plist["KitePhoneVersion"] as? String ?? "",
                                 iconStamp: plist["KitePhoneIconStamp"] as? String ?? "")
    }

    /// The first version's sections in ~/Applications (marked ones only): unregistered and removed, once.
    func migrateOnce() {
        guard !migrated else { return }
        migrated = true
        guard let legacyRoot, !Self.samePath(legacyRoot, root) else { return }
        let fm = FileManager.default
        for folder in (try? fm.contentsOfDirectory(atPath: legacyRoot)) ?? [] where Self.isSection(folder) {
            let dir = Paths.join(legacyRoot, folder)
            guard Files.isFile(Paths.join(dir, Self.mark)) else { continue }
            let ours = ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".app") }
                .filter { readBundle(legacyRoot, folder, $0) != nil }.map { Paths.join(dir, $0) }
            shell.unregister(ours)
            for b in ours { try? fm.removeItem(atPath: b) }
            removeIfOursOnly(dir)
            Log.write("launchers", "moved away from ~/Applications: \(folder) (\(ours.count) window apps) removed")
        }
    }

    /// Writes the bundle beside its place, then puts it there (an older one at that path goes).
    @discardableResult
    func writeBundle(_ spec: LauncherSpec) -> Bool {
        let fm = FileManager.default
        let dir = Paths.join(root, spec.folder)
        let final = Paths.join(dir, spec.file)
        let tmp = Paths.join(dir, ".\(spec.file).\(getpid()).tmp")
        do {
            try Files.makeDir(dir)
            try? fm.removeItem(atPath: tmp)
            let contents = Paths.join(tmp, "Contents")
            try Files.makeDir(Paths.join(contents, "MacOS"))
            try Files.makeDir(Paths.join(contents, "Resources"))
            let plist = try PropertyListSerialization.data(fromPropertyList: Self.infoPlist(spec, version: version),
                                                           format: .xml, options: 0)
            try plist.write(to: URL(fileURLWithPath: Paths.join(contents, "Info.plist")))
            try Data("APPL????".utf8).write(to: URL(fileURLWithPath: Paths.join(contents, "PkgInfo")))
            let icns = Paths.join(contents, "Resources", "AppIcon.icns")
            if !spec.iconPng.isEmpty, let png = fm.contents(atPath: spec.iconPng), let data = Icns.make(png: png) {
                try data.write(to: URL(fileURLWithPath: icns))
            } else if let fallbackIcon, Files.isFile(fallbackIcon) {
                try fm.copyItem(atPath: fallbackIcon, toPath: icns)
            }
            try placeBinary(Paths.join(contents, "MacOS", Self.executable))
            if fm.fileExists(atPath: final) { try fm.removeItem(atPath: final) }
            try fm.moveItem(atPath: tmp, toPath: final)
            Self.hideExtension(final)
            return true
        } catch {
            try? fm.removeItem(atPath: tmp)
            Log.write("launchers", "\(spec.appId): could not write \(spec.folder)/\(spec.file): \(error.localizedDescription)")
            return false
        }
    }

    /// Names without ".app", as Finder shows Mac apps (the Dock folder showed "TikTok.app"; owner, 2026-12-11).
    static func hideExtension(_ bundle: String) {
        var url = URL(fileURLWithPath: bundle)
        var values = URLResourceValues()
        values.hasHiddenExtension = true
        try? url.setResourceValues(values)
    }

    /// The helper program as a file of the bundle's own: an APFS clone (no extra space), or a copy on another
    /// volume, with the helper's modification time (sameProgram). Never a hard link: LaunchServices took every
    /// window app sharing one file for one running app, so with one phone app open, opening a second only brought
    /// the first forward (owner, 2026-12-11).
    private func placeBinary(_ dest: String) throws {
        unlink(dest)
        if clonefile(helperBinary, dest, 0) != 0 {
            try FileManager.default.copyItem(atPath: helperBinary, toPath: dest)
        }
        var st = stat()
        if stat(helperBinary, &st) == 0 {
            var times = [timeval(tv_sec: st.st_atimespec.tv_sec, tv_usec: 0), timeval(tv_sec: st.st_mtimespec.tv_sec, tv_usec: 0)]
            utimes(dest, &times)
        }
    }

    /// True when the bundle's program was not the helper's any more and was put back.
    func relinkIfStale(_ bundle: String) -> Bool {
        let exe = Paths.join(bundle, "Contents", "MacOS", Self.executable)
        guard Files.exists(Paths.join(bundle, "Contents")), !Self.sameProgram(exe, helperBinary) else { return false }
        let tmp = exe + ".new"
        do {
            try placeBinary(tmp)
            if rename(tmp, exe) != 0 { throw CocoaError(.fileWriteUnknown) }
            return true
        } catch {
            unlink(tmp)
            Log.write("launchers", "\(bundle): the program could not be linked again: \(error.localizedDescription)")
            return false
        }
    }

    /// A file of its own (not a hard link of the helper, which earlier builds made) with the helper's size and time.
    static func sameProgram(_ a: String, _ b: String) -> Bool {
        var sa = stat(), sb = stat()
        guard stat(a, &sa) == 0, stat(b, &sb) == 0 else { return false }
        if sa.st_dev == sb.st_dev && sa.st_ino == sb.st_ino { return false }
        return sa.st_size == sb.st_size && sa.st_mtimespec.tv_sec == sb.st_mtimespec.tv_sec
    }
}
