// The phone's apps on the Mac (KiteOS: the Start section "Apps on <phone>"; Windows: Start shortcuts). One small
// window app per phone app, and one for the phone's own screen:
//
//   ~/Applications/Apps on <phone name>/<App label>.app
//     Contents/Info.plist              org.kiteos.Phone.app.<phone>.<package>, the label, KitePhone* keys
//     Contents/MacOS/KitePhoneWindow   a hard link to KitePhone.app/Contents/Helpers/KitePhoneWindow (a copy on
//                                      another volume; a symbolic link would make Bundle.main the main app's)
//     Contents/Resources/AppIcon.icns  the app's icon (Icns), or KiteOS Phone's own
//
// so every phone app window has its own Dock icon, name and ⌘-Tab entry, and every phone app is in Launchpad and
// Spotlight and can be kept in the Dock. They are kept while the phone is paired (connected or not: removing them
// would break Dock pins), rewritten only when something changed (no Launchpad churn), removed when an app goes,
// the phone is forgotten, and by "Remove from this Mac". All the file work runs on one serial queue.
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
    public var apps: [LauncherApp]

    public init(id: String, name: String, apps: [LauncherApp]) { self.id = id; self.name = name; self.apps = apps }
}

/// A window app as it should be on disk.
struct LauncherSpec: Equatable, Sendable {
    var phoneId: String
    var package: String
    var label: String
    var iconPng: String
    var iconStamp: String
    /// "Apps on <phone>"
    var folder: String
    /// "<label>.app"
    var file: String

    var key: String { phoneId + "\u{0}" + package }
    var appId: String { Paths.appIdFor(phoneId, package) }
    var bundleId: String { Launchers.bundleId(phoneId: phoneId, package: package) }
}

/// A window app found on disk (only bundles with our keys, in folders with our mark).
struct InstalledLauncher: Equatable, Sendable {
    var path: String
    var folder: String
    var file: String
    var phoneId: String
    var package: String
    var label: String
    var version: String
    var iconStamp: String

    var key: String { phoneId + "\u{0}" + package }
}

public final class Launchers: @unchecked Sendable {
    static let screenLabel = "Phone screen"
    static let executable = "KitePhoneWindow"
    /// A folder of ours carries this file (the phone's id in it): nothing else is ever touched or removed.
    static let mark = ".kite-phone"
    static let lsregister = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
    /// Changes come in bursts (an app list, its icons, the state): one sync a second at most.
    static let settle = 1.0

    public let root: String
    let helperBinary: String
    let version: String
    let fallbackIcon: String?
    /// Off in tests: LaunchServices is not told.
    let register: Bool
    private let queue = DispatchQueue(label: "org.kiteos.Phone.launchers")
    /// What the last sync left on disk (queue only); nil until the first, which looks at every bundle.
    private var applied: [LauncherSpec]?
    private let pending = Locked<(@Sendable () -> [LauncherPhone])?>(nil)
    private let off = Locked(false)

    init(root: String, helperBinary: String, version: String, fallbackIcon: String?, register: Bool) {
        self.root = root; self.helperBinary = helperBinary; self.version = version
        self.fallbackIcon = fallbackIcon; self.register = register
    }

    /// The app's own: ~/Applications (KITE_PHONE_LAUNCHERS overrides it), the helper inside the bundle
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
        let root = env["KITE_PHONE_LAUNCHERS"].flatMap { $0.isEmpty ? nil : $0 } ?? Paths.join(NSHomeDirectory(), "Applications")
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        let icon = Bundle.main.path(forResource: "AppIcon", ofType: "icns")
        return Launchers(root: root, helperBinary: helper, version: version, fallbackIcon: icon, register: true)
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

    static func folderName(_ phoneName: String) -> String { "Apps on " + safeName(phoneName, "Phone") }

    /// Every window app the phones want, the phone's own screen first. Two phones of one name get their ids in
    /// the folder's name; two apps of one label (Finder ignores case) get their package in the file's name.
    static func plan(_ phones: [LauncherPhone]) -> [LauncherSpec] {
        var specs: [LauncherSpec] = []
        var folders = Set<String>()
        for phone in phones {
            var folder = folderName(phone.name)
            if !folders.insert(folder.lowercased()).inserted {
                folder += " (\(phone.id))"
                folders.insert(folder.lowercased())
            }
            var files = Set<String>()
            var seen = Set<String>()
            let screen = LauncherApp(package: Streaming.screen, label: screenLabel, iconPng: "", iconStamp: "")
            for app in [screen] + phone.apps where seen.insert(app.package).inserted {
                let label = safeName(app.label, app.package)
                var file = label + ".app"
                if !files.insert(file.lowercased()).inserted {
                    file = "\(label) (\(safeName(app.package, "app"))).app"
                    if !files.insert(file.lowercased()).inserted { continue }
                }
                specs.append(LauncherSpec(phoneId: phone.id, package: app.package, label: app.label.isEmpty ? app.package : app.label,
                                          iconPng: app.iconPng, iconStamp: app.iconStamp, folder: folder, file: file))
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

    /// What to write (new, or changed: place, label, icon, version) and what to remove (gone, or moved).
    static func changes(desired: [LauncherSpec], installed: [InstalledLauncher], version: String)
        -> (write: [LauncherSpec], remove: [InstalledLauncher]) {
        var byKey: [String: [InstalledLauncher]] = [:]
        for i in installed { byKey[i.key, default: []].append(i) }
        var write: [LauncherSpec] = []
        var remove: [InstalledLauncher] = []
        var wanted = Set<String>()
        for spec in desired {
            wanted.insert(spec.key)
            let have = byKey[spec.key] ?? []
            let path = Paths.join(spec.folder, spec.file)
            let same = have.first { Paths.join($0.folder, $0.file) == path }
            if let same, same.label == spec.label, same.version == version, same.iconStamp == spec.iconStamp {
                // kept as it is
            } else {
                write.append(spec)
            }
            remove += have.filter { Paths.join($0.folder, $0.file) != path }
        }
        remove += installed.filter { !wanted.contains($0.key) }
        return (write, remove)
    }

    // ------------------------------------------------------------------ the agent's calls

    /// The window apps follow the phones (KiteOS refreshes Start's section when the app list changes). Coalesced:
    /// the latest snapshot runs, about a second after the first call of a burst.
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

    /// "Remove from this Mac": every window app and our folders go, and nothing is made again.
    func removeAll() async {
        off.value = true
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            queue.async { [self] in
                let all = scan()
                removeBundles(all)
                removeEmptyFolders(keep: [])
                applied = []
                Log.write("launchers", "removed \(all.count) window apps")
                c.resume()
            }
        }
    }

    // ------------------------------------------------------------------ on the queue

    func apply(_ phones: [LauncherPhone]) {
        let desired = Self.plan(phones)
        if let applied, applied == desired { return }
        let installed = scan()
        let (write, remove) = Self.changes(desired: desired, installed: installed, version: version)
        removeBundles(remove)
        var written: [String] = []
        for spec in write where writeBundle(spec) { written.append(bundlePath(spec)) }
        // kept bundles whose program is not the app's own any more (the app was updated or rebuilt): linked again
        let writtenSet = Set(written)
        var relinked = 0
        for spec in desired where !writtenSet.contains(bundlePath(spec)) {
            if relinkIfStale(bundlePath(spec)) { relinked += 1 }
        }
        removeEmptyFolders(keep: Set(desired.map(\.folder)))
        registerBundles(written)
        applied = desired
        if !write.isEmpty || !remove.isEmpty || relinked > 0 {
            Log.write("launchers", "\(desired.count) window apps: \(write.count) written, \(remove.count) removed, \(relinked) relinked")
        }
    }

    func ensureNow(_ phones: [LauncherPhone], phoneId: String, package: String, fallback: LauncherApp) -> String? {
        let specs = Self.plan(phones)
        var spec = specs.first { $0.phoneId == phoneId && $0.package == package }
        if spec == nil, phones.contains(where: { $0.id == phoneId }) {
            // an app the list does not have (yet): its own file in the phone's folder
            let more = phones.map { $0.id == phoneId ? LauncherPhone(id: $0.id, name: $0.name, apps: $0.apps + [fallback]) : $0 }
            spec = Self.plan(more).first { $0.phoneId == phoneId && $0.package == package }
        }
        guard let spec else { return nil }
        let path = bundlePath(spec)
        if let have = readBundle(path), have.key == spec.key, have.label == spec.label, have.version == version,
           have.iconStamp == spec.iconStamp, Files.isFile(Paths.join(path, "Contents", "MacOS", Self.executable)) {
            _ = relinkIfStale(path)
            return path
        }
        guard writeBundle(spec) else { return nil }
        registerBundles([path])
        Log.write("launchers", "\(spec.appId): window app written")
        return path
    }

    func bundlePath(_ spec: LauncherSpec) -> String { Paths.join(root, spec.folder, spec.file) }

    /// Our window apps on disk: bundles with our keys in "Apps on ..." folders with our mark.
    func scan() -> [InstalledLauncher] {
        let fm = FileManager.default
        var out: [InstalledLauncher] = []
        for folder in ((try? fm.contentsOfDirectory(atPath: root)) ?? []).sorted() where folder.hasPrefix("Apps on ") {
            let dir = Paths.join(root, folder)
            guard Files.isFile(Paths.join(dir, Self.mark)) else { continue }
            for file in ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).sorted() where file.hasSuffix(".app") {
                if let found = readBundle(Paths.join(dir, file)) { out.append(found) }
            }
        }
        return out
    }

    func readBundle(_ path: String) -> InstalledLauncher? {
        guard let data = FileManager.default.contents(atPath: Paths.join(path, "Contents", "Info.plist")),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let phoneId = plist["KitePhonePhoneId"] as? String, let package = plist["KitePhonePackage"] as? String
        else { return nil }
        let url = URL(fileURLWithPath: path)
        return InstalledLauncher(path: path, folder: url.deletingLastPathComponent().lastPathComponent,
                                 file: url.lastPathComponent, phoneId: phoneId, package: package,
                                 label: plist["CFBundleName"] as? String ?? "",
                                 version: plist["KitePhoneVersion"] as? String ?? "",
                                 iconStamp: plist["KitePhoneIconStamp"] as? String ?? "")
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
            let mark = Paths.join(dir, Self.mark)
            if !Files.isFile(mark) { try Data((spec.phoneId + "\n").utf8).write(to: URL(fileURLWithPath: mark)) }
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
            return true
        } catch {
            try? fm.removeItem(atPath: tmp)
            Log.write("launchers", "\(spec.appId): could not write \(spec.folder)/\(spec.file): \(error.localizedDescription)")
            return false
        }
    }

    /// A hard link to the helper (the same program, its own bundle), or a copy on another volume.
    private func placeBinary(_ dest: String) throws {
        unlink(dest)
        if link(helperBinary, dest) == 0 { return }
        try FileManager.default.copyItem(atPath: helperBinary, toPath: dest)
    }

    /// True when the bundle's program was not the helper's any more and was put back.
    func relinkIfStale(_ bundle: String) -> Bool {
        let exe = Paths.join(bundle, "Contents", "MacOS", Self.executable)
        if Self.sameProgram(exe, helperBinary) { return false }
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

    /// The same file (a hard link), or a copy of the same size and time.
    static func sameProgram(_ a: String, _ b: String) -> Bool {
        var sa = stat(), sb = stat()
        guard stat(a, &sa) == 0, stat(b, &sb) == 0 else { return false }
        if sa.st_dev == sb.st_dev && sa.st_ino == sb.st_ino { return true }
        return sa.st_size == sb.st_size && sa.st_mtimespec.tv_sec == sb.st_mtimespec.tv_sec
    }

    func removeBundles(_ list: [InstalledLauncher]) {
        guard !list.isEmpty else { return }
        lsregister(["-u"], list.map(\.path))
        for b in list { try? FileManager.default.removeItem(atPath: b.path) }
    }

    /// Our folders with no window app left in them go (a renamed or forgotten phone's).
    func removeEmptyFolders(keep: Set<String>) {
        let fm = FileManager.default
        for folder in (try? fm.contentsOfDirectory(atPath: root)) ?? [] where folder.hasPrefix("Apps on ") && !keep.contains(folder) {
            let dir = Paths.join(root, folder)
            guard Files.isFile(Paths.join(dir, Self.mark)) else { continue }
            let rest = ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).filter { ![Self.mark, ".DS_Store", ".localized"].contains($0) }
            if rest.isEmpty { try? fm.removeItem(atPath: dir) }
        }
    }

    func registerBundles(_ paths: [String]) {
        guard !paths.isEmpty else { return }
        lsregister(["-f"], paths)
    }

    /// LaunchServices learns of new and gone bundles at once (Launchpad, Spotlight, the Dock), fifty at a time.
    private func lsregister(_ options: [String], _ paths: [String]) {
        guard register, Files.isFile(Self.lsregister) else { return }
        for start in stride(from: 0, to: paths.count, by: 50) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: Self.lsregister)
            p.arguments = options + Array(paths[start..<min(start + 50, paths.count)])
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            do {
                try p.run()
                p.waitUntilExit()
            } catch {
                Log.write("launchers", "lsregister: \(error.localizedDescription)")
                return
            }
        }
    }
}
