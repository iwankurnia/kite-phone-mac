// The phone's photos, files and apps for the Phone window's Photos, Files and Manage (KiteOS kitephone/library.py
// and the Files back end of pages.py; Windows Agent/Library.cs): read through the companion (1.0.27+) and moved
// with adb.
//   cache/thumbs/<phone>/<i|v><id>.jpg        thumbnails (kept, small)
//   cache/browse/<phone>/<sha1[:16]>/<name>   a file opened or dragged out from the phone
// Everything from the phone is checked (phone_path_ok, safe_name, PKG_RE) and every shell value quoted.
import Foundation
import KitePhoneCore

enum LibraryText {
    static let phoneDownloads = "/sdcard/Download"
    /// Where Files may go on the phone: its shared storage and memory cards.
    static let phoneRoots = ["/sdcard", "/storage"]
    /// Memory cards and USB drives (owner, 2026-12-15: the Files tab shows the microSD card too): Android's
    /// public volumes, mounted at /storage/<id>; block major 179 is an SD/MMC card, anything else a USB drive.
    static let cardMajor = "179"
    static let pullTimeout = 30.0 * 60       // a long video over Wi-Fi
    static let installTimeout = 10.0 * 60

    private static let unsafe = Rx("[/:\\x00-\\x1f]")

    /// KiteOS library.safe_name: a file name from the phone, safe as one name here. The Mac refuses "/" (and
    /// Finder shows ":" as "/"); a leading dot would hide it.
    static func safeName(_ name: String?, _ fallback: String = "file") -> String {
        var n = (name ?? "").replacingOccurrences(of: "\0", with: "")
        n = (n.components(separatedBy: "/").last ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        n = unsafe.replace(n, "_")
        if n.isEmpty || n == "." || n == ".." { return fallback }
        if n.utf8.count > 255 { n = String(n.prefix(200)) }
        return n
    }

    /// KiteOS library.free_path: FOLDER/NAME, or "NAME (2)" and so on when that is taken.
    static func freePath(_ folder: String, _ name: String) -> String {
        let ext = (name as NSString).pathExtension
        let stem = ext.isEmpty ? name : String(name.dropLast(ext.count + 1))
        let dot = ext.isEmpty ? "" : "." + ext
        var path = Paths.join(folder, name)
        var n = 2
        while Files.exists(path) {
            path = Paths.join(folder, "\(stem) (\(n))\(dot)")
            n += 1
        }
        return path
    }

    /// posixpath.normpath for an absolute path without . or .. parts: repeated slashes and a trailing one go.
    static func norm(_ path: String) -> String {
        "/" + path.split(separator: "/", omittingEmptySubsequences: true).joined(separator: "/")
    }

    /// KiteOS library.phone_path_ok: absolute, under PHONE_ROOTS, no . or .. parts and no line breaks.
    static func phonePathOk(_ path: String?) -> Bool {
        guard let path, path.hasPrefix("/"), !path.contains("\n"), !path.contains("\0"), !path.contains("\r") else {
            return false
        }
        if (path + "/").contains("/../") || (path + "/").contains("/./") { return false }
        let n = norm(path)
        return phoneRoots.contains { n == $0 || n.hasPrefix($0 + "/") }
    }

    private static let volumeId = Rx("^[A-Za-z0-9][A-Za-z0-9-]*\\z")
    private static let storageRoot = Rx("^/storage/[^/]+(/Android)?\\z")

    /// KiteOS library.parse_volumes: `sm list-volumes public` lines ("public:179,2 mounted 6AB8-DE0D") -> each
    /// mounted memory card or USB drive, in order; a second of a kind is numbered ("SD card 2").
    static func parseVolumes(_ text: String?) -> [PhoneVolume] {
        var out: [PhoneVolume] = []
        var seen: [String: Int] = [:]
        for raw in (text ?? "").components(separatedBy: "\n") {
            let parts = raw.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\r" }).map(String.init)
            guard parts.count >= 3, parts[0].hasPrefix("public:"), parts[1] == "mounted" else { continue }
            let id = parts[2]
            guard id != "null", volumeId.test(id) else { continue }
            let major = parts[0].dropFirst("public:".count).split(separator: ",", omittingEmptySubsequences: false)
                .first.map(String.init) ?? ""
            let card = major == cardMajor
            let kind = card ? "SD card" : "USB drive"
            seen[kind, default: 0] += 1
            let n = seen[kind] ?? 1
            out.append(PhoneVolume(path: "/storage/" + id, name: n == 1 ? kind : "\(kind) \(n)", isCard: card))
        }
        return out
    }

    /// KiteOS library.kept_path: a folder Files never deletes or renames: a storage root (the phone's, a card's)
    /// or its Android folder.
    static func keptPath(_ path: String) -> Bool {
        let n = norm(path)
        if (phoneRoots + ["/sdcard/Android", "/storage/emulated", "/storage/emulated/0", "/storage/emulated/0/Android"])
            .contains(n) { return true }
        return storageRoot.test(n)
    }

    /// Paths that are never deleted (keptPath; the name the callers knew).
    static func isProtected(_ path: String) -> Bool { keptPath(path) }

    static func parent(_ path: String) -> String {
        let n = norm(path)
        guard let i = n.lastIndex(of: "/"), i != n.startIndex else { return "/" }
        return String(n[..<i])
    }

    static func join(_ folder: String, _ name: String) -> String {
        var f = folder
        while f.hasSuffix("/") { f.removeLast() }
        return f + "/" + name
    }

    /// KiteOS library.parse_listing: `stat -L -c '%F/%s/%Y/%n'` lines, folders first, then by name.
    static func parseListing(_ text: String?, _ folder: String) -> [PhoneFile] {
        var output: [PhoneFile] = []
        for raw in (text ?? "").components(separatedBy: "\n") {
            let line = raw.hasSuffix("\r") ? String(raw.dropLast()) : raw
            let parts = line.split(separator: "/", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 4, !["", ".", ".."].contains(parts[3]), Text.isDigits(parts[1]), Text.isDigits(parts[2]),
                  let size = Int64(parts[1]), let modified = Int64(parts[2]) else { continue }
            output.append(PhoneFile(path: join(folder, parts[3]), name: parts[3], isFolder: parts[0] == "directory",
                                    size: size, modified: modified))
        }
        return output.enumerated().sorted { x, y in
            let a = x.element, b = y.element
            if a.isFolder != b.isFolder { return a.isFolder }
            let an = a.name.lowercased(), bn = b.name.lowercased()
            return an == bn ? x.offset < y.offset : Text.ordinalLess(an, bn)
        }.map(\.element)
    }

    /// `pm path PACKAGE` -> its APK paths.
    static func apkPaths(_ text: String?) -> [String] {
        (text ?? "").components(separatedBy: "\n")
            .map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }
            .filter { $0.hasPrefix("package:") }
            .map { String($0.dropFirst(8)).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.hasSuffix(".apk") }
    }

    /// Files the Mac would run rather than show (Windows' MayOpen list, for the Mac): never opened straight from
    /// the phone. What is opened is marked as downloaded (quarantine), so Gatekeeper asks first anyway.
    static let runnable: Set<String> = [
        "app", "command", "tool", "sh", "bash", "zsh", "csh", "ksh", "fish", "pkg", "mpkg", "dmg", "terminal",
        "workflow", "action", "scpt", "scptd", "applescript", "jar", "py", "pl", "rb", "php", "js", "jxa", "osax",
        "prefpane", "kext", "plugin", "bundle", "framework", "dylib", "so", "saver", "qlgenerator", "mdimporter",
        "systemextension", "appex", "webloc", "inetloc", "fileloc", "url", "service", "definition", "shortcut",
        "configprofile", "mobileconfig", "xpc", "widget", "wdgt",
    ]

    static func mayOpen(_ name: String) -> Bool { !runnable.contains((name as NSString).pathExtension.lowercased()) }
}

@MainActor
final class Library: PhoneLibrary {
    private unowned let agent: Agent

    init(_ agent: Agent) { self.agent = agent }

    private var adb: any AdbRunner { agent.adb }
    private var places: Places { agent.places }

    nonisolated private static func failed(_ text: String) -> PhoneError { PhoneError("Failed", text) }

    private func report(_ progress: (@MainActor (Double) -> Void)?, _ value: Double) {
        guard let progress else { return }
        let box = Carried(progress)
        agent.rt.post { box.value(value) }
    }

    // ------------------------------------------------------------------ photos
    func media(phoneId: String, offset: Int, count: Int) async throws -> MediaPage {
        let serial = try agent.librarySerial(phoneId)
        let adb = self.adb
        let uri = Companion.mediaUri(max(0, offset), min(max(count, 1), 500))
        let page = try await agent.offMain { Companion.parseMedia(adb.read(serial, uri)) }
        guard let page else {
            throw Library.failed("The phone's photos could not be read. The KiteOS app on the phone may need updating: connect the phone again.")
        }
        return MediaPage(total: page.total, offset: page.offset, items: page.items)
    }

    // KiteOS Library.thumbs
    func thumbs(phoneId: String, items: [MediaItem]) async throws -> [String: String] {
        let serial = try agent.librarySerial(phoneId)
        let folder = places.cache("thumbs", phoneId)
        let adb = self.adb
        return try await agent.offMain {
            var output: [String: String] = [:]
            var need: [String] = []
            for it in items {
                let name = Companion.thumbName(it.kind, it.id)
                let path = Paths.join(folder, name + ".jpg")
                if Files.size(path) > 0 {
                    output[name] = path
                } else if !need.contains(name) {
                    need.append(name)
                }
            }
            if !need.isEmpty { try Files.makeDir(folder) }
            for start in stride(from: 0, to: need.count, by: Companion.thumbsAtOnce) {
                let part = Array(need[start..<min(start + Companion.thumbsAtOnce, need.count)])
                for (name, jpeg) in Companion.parseThumbs(adb.read(serial, Companion.thumbsUri(part))) where part.contains(name) {
                    let path = Paths.join(folder, name + ".jpg")
                    try Files.replace(path, jpeg)
                    output[name] = path
                }
            }
            return output
        }
    }

    // ------------------------------------------------------------------ files
    // KiteOS Library.listing (hidden files only when asked)
    func list(phoneId: String, folder: String, hidden: Bool) async throws -> [PhoneFile] {
        let serial = try agent.librarySerial(phoneId)
        guard LibraryText.phonePathOk(folder) else { throw Library.failed("That folder cannot be shown.") }
        let q = Text.shellQuote(folder)
        let adb = self.adb
        let r = try await agent.offMain {
            adb.run(["shell", "cd \(q) && stat -L -c '%F/%s/%Y/%n' -- * .[!.]* ..?* 2>/dev/null; cd \(q)"],
                    serial: serial, timeout: 30)
        }
        guard r.ok else { throw Library.failed("That folder could not be read.") }
        let files = LibraryText.parseListing(r.out, folder)
        return hidden ? files : files.filter { !$0.name.hasPrefix(".") }
    }

    /// KiteOS Library.volumes: the phone's memory cards and USB drives; none when it cannot say. Asked only when
    /// the Files tab opens and on its rescan (one adb call, nothing while idle).
    func volumes(phoneId: String) async -> [PhoneVolume] {
        guard let serial = try? agent.librarySerial(phoneId) else { return [] }
        let adb = self.adb
        let r = try? await agent.offMain { adb.run(["shell", "sm", "list-volumes", "public"], serial: serial, timeout: 15) }
        guard let r, r.ok else { return [] }
        return LibraryText.parseVolumes(r.out)
    }

    /// Copies phone files or folders into LOCALFOLDER (a new name when one is taken). Returns the paths made; fails
    /// only when none could be copied. Progress after each item.
    func pull(phoneId: String, phonePaths: [String], localFolder: String,
              progress: (@MainActor (Double) -> Void)?) async throws -> [String] {
        let serial = try agent.librarySerial(phoneId)
        for p in phonePaths where !LibraryText.phonePathOk(p) { throw Library.failed("That file cannot be copied.") }
        var done: [String] = []
        for (i, p) in phonePaths.enumerated() {
            let adb = self.adb
            if let path = try await agent.offMain({ Library.pullAny(adb, serial, p, localFolder, nil) }) { done.append(path) }
            report(progress, Double(i + 1) / Double(phonePaths.count))
        }
        if done.isEmpty && !phonePaths.isEmpty { throw Library.failed("The files could not be copied from the phone.") }
        return done
    }

    /// KiteOS Library.pull: REMOTE into FOLDER through a partial file; its path here, or nil.
    nonisolated static func pull(_ adb: any AdbRunner, _ serial: String, _ remote: String, _ folder: String, _ name: String?) -> String? {
        do { try Files.makeDir(folder) } catch { return nil }
        let target = LibraryText.freePath(folder, LibraryText.safeName(name ?? remote.components(separatedBy: "/").last))
        let part = Paths.join(folder, ".kite-phone-" + String(UUID().uuidString.prefix(8)) + ".part")
        let r = adb.run(["pull", remote, part], serial: serial, timeout: LibraryText.pullTimeout)
        guard r.ok, Files.exists(part) else {
            Files.remove(part)
            return nil
        }
        do {
            try Files.move(part, target)
        } catch {
            Files.remove(part)
            return nil
        }
        return target
    }

    /// KiteOS Library.pull_any: a file or a whole folder.
    nonisolated static func pullAny(_ adb: any AdbRunner, _ serial: String, _ remote: String, _ folder: String, _ name: String?) -> String? {
        let r = adb.shell(serial, 20, "test -d \(Text.shellQuote(remote)) && echo dir")
        if !r.out.contains("dir") { return pull(adb, serial, remote, folder, name) }
        do { try Files.makeDir(folder) } catch { return nil }
        var trimmed = remote
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        let target = LibraryText.freePath(folder, LibraryText.safeName(name ?? trimmed.components(separatedBy: "/").last))
        let p = adb.run(["pull", remote, target], serial: serial, timeout: LibraryText.pullTimeout)
        return p.ok && Files.isDir(target) ? target : nil
    }

    // KiteOS Library.push_into
    func push(phoneId: String, localPaths: [String], phoneFolder: String,
              progress: (@MainActor (Double) -> Void)?) async throws {
        let serial = try agent.librarySerial(phoneId)
        let folder = phoneFolder.isEmpty ? LibraryText.phoneDownloads : phoneFolder
        guard LibraryText.phonePathOk(folder) else { throw Library.failed("Files cannot be sent to that folder.") }
        var bad = 0
        for (i, local) in localPaths.enumerated() {
            var trimmed = local
            while trimmed.count > 1 && trimmed.hasSuffix("/") { trimmed.removeLast() }
            let remote = LibraryText.join(folder, LibraryText.safeName((trimmed as NSString).lastPathComponent))
            let adb = self.adb
            let ok = try await agent.offMain { () -> Bool in
                let r = adb.run(["push", local, remote], serial: serial, timeout: LibraryText.pullTimeout)
                if r.ok && Files.isFile(local) { Library.scan(adb, serial, remote) }
                return r.ok
            }
            if !ok { bad += 1 }
            report(progress, Double(i + 1) / Double(localPaths.count))
        }
        if bad > 0 {
            throw Library.failed(bad == localPaths.count ? "The files could not be sent to the phone."
                                 : "\(bad) of \(localPaths.count) could not be sent to the phone.")
        }
    }

    /// KiteOS Library.scan: have Android list a file sent to it (or gone) now.
    nonisolated static func scan(_ adb: any AdbRunner, _ serial: String, _ remote: String) {
        adb.shell(serial, 20, "am", "broadcast", "-a", "android.intent.action.MEDIA_SCANNER_SCAN_FILE",
                  "-d", Text.shellQuote("file://" + remote))
    }

    // KiteOS Library.delete (no bin on the phone)
    func delete(phoneId: String, phonePaths: [String]) async throws {
        let serial = try agent.librarySerial(phoneId)
        for p in phonePaths where !LibraryText.phonePathOk(p) || LibraryText.isProtected(p) {
            throw Library.failed("That cannot be deleted.")
        }
        let adb = self.adb
        let failed = try await agent.offMain { () -> Int in
            phonePaths.filter { p in
                let r = adb.shell(serial, 120, "rm", "-rf", "--", Text.shellQuote(p))
                if r.ok { Library.scan(adb, serial, p) }   // a scan of a gone file takes it out of the gallery's list
                return !r.ok
            }.count
        }
        if failed > 0 { throw Library.failed("Some of it could not be deleted.") }
    }

    // KiteOS Library.rename
    func rename(phoneId: String, phonePath: String, newName: String) async throws {
        let serial = try agent.librarySerial(phoneId)
        let name = LibraryText.safeName(newName, "")
        let target = LibraryText.join(LibraryText.parent(phonePath), name)
        guard !name.isEmpty, LibraryText.phonePathOk(phonePath), LibraryText.phonePathOk(target),
              !LibraryText.isProtected(phonePath) else { throw Library.failed("That name cannot be used.") }
        let q = Text.shellQuote(target), p = Text.shellQuote(phonePath)
        let adb = self.adb
        let r = try await agent.offMain { adb.shell(serial, 20, "test -e \(q) && echo taken || mv -- \(p) \(q)") }
        if r.out.contains("taken") { throw Library.failed("There is already something with that name.") }
        if !r.ok { throw Library.failed("It could not be renamed.") }
    }

    // KiteOS Library.make_folder
    func newFolder(phoneId: String, parent: String, name: String) async throws {
        let serial = try agent.librarySerial(phoneId)
        let safe = LibraryText.safeName(name, "")
        let path = LibraryText.join(parent, safe)
        guard !safe.isEmpty, LibraryText.phonePathOk(path) else { throw Library.failed("That name cannot be used.") }
        let adb = self.adb
        let r = try await agent.offMain { adb.shell(serial, 20, "mkdir", Text.shellQuote(path)) }
        if !r.ok { throw Library.failed("The folder could not be made.") }
    }

    /// KiteOS pages.local_copy: into the cache, a folder of its own per phone path (emptied first).
    private func localCopy(_ serial: String, _ phoneId: String, _ phonePath: String, _ name: String) async throws -> String? {
        let folder = places.cache("browse", phoneId, String(Text.sha1Hex(phonePath).prefix(16)))
        let adb = self.adb
        return try await agent.offMain {
            Files.remove(folder)
            guard let got = Library.pullAny(adb, serial, phonePath, folder, name) else { return nil }
            Library.quarantine(got)
            return got
        }
    }

    /// Marks a file from the phone as downloaded (com.apple.quarantine, as a browser does), so Gatekeeper checks
    /// it before anything would run it (Windows: the Mark of the Web).
    nonisolated static func quarantine(_ path: String) {
        let value = String(format: "0081;%08x;KiteOS Phone;", Int(Date().timeIntervalSince1970))
        _ = value.withCString { setxattr(path, "com.apple.quarantine", $0, strlen($0), 0, 0) }
    }

    /// Pulls into the cache and opens with the Mac's default app. A file the Mac would run (an app, a script, an
    /// installer) is never opened from here.
    func open(phoneId: String, phonePath: String) async throws {
        let serial = try agent.librarySerial(phoneId)
        guard LibraryText.phonePathOk(phonePath) else { throw Library.failed("That file cannot be opened.") }
        let name = LibraryText.safeName(phonePath.components(separatedBy: "/").last)
        guard LibraryText.mayOpen(name) else {
            throw Library.failed("Programs and scripts are not opened from the phone. Copy it to this Mac first.")
        }
        guard let path = try await localCopy(serial, phoneId, phonePath, name) else {
            throw Library.failed("The file could not be copied from the phone.")
        }
        if !agent.rt.openWithDefaultApp(path) { throw Library.failed("No app on this Mac opens \(name).") }
    }

    /// Pulls into the cache and returns the local paths, for a drag out of the Phone window (KiteOS DragOut with
    /// local_copy).
    func pullForDrag(phoneId: String, phonePaths: [String]) async throws -> [String] {
        let serial = try agent.librarySerial(phoneId)
        for p in phonePaths where !LibraryText.phonePathOk(p) { throw Library.failed("That file cannot be copied.") }
        var out: [String] = []
        for p in phonePaths {
            var trimmed = p
            while trimmed.count > 1 && trimmed.hasSuffix("/") { trimmed.removeLast() }
            let name = LibraryText.safeName(trimmed.components(separatedBy: "/").last)
            if let got = try await localCopy(serial, phoneId, p, name) { out.append(got) }
        }
        if out.isEmpty && !phonePaths.isEmpty { throw Library.failed("It could not be copied from the phone.") }
        return out
    }

    // ------------------------------------------------------------------ apps
    /// KiteOS Library.packages and icons. The companion gives the APK's size, not its path: apk is "" and parts
    /// empty (saveApk reads the paths); appBytes falls back to the APK's size without usage access.
    func packages(phoneId: String) async throws -> [PackageInfo] {
        let serial = try agent.librarySerial(phoneId)
        let places = self.places
        let adb = self.adb
        let apps = try await agent.offMain { () -> [CompanionPackage] in
            adb.shell(serial, 15, Companion.usageGrantArgs())
            guard let apps = Companion.parsePackages(adb.read(serial, Companion.packagesUri, 90)) else {
                throw Library.failed("The phone's apps could not be read. The KiteOS app on the phone may need updating: connect the phone again.")
            }
            let need = apps.map(\.package).filter { !Files.exists(places.iconFile(phoneId, $0)) }
            for start in stride(from: 0, to: need.count, by: Companion.iconsAtOnce) {
                let part = Array(need[start..<min(start + Companion.iconsAtOnce, need.count)])
                for (pkg, png) in Companion.parseIconBundle(adb.read(serial, Companion.iconsUri(part))) where part.contains(pkg) {
                    try Files.replace(places.iconFile(phoneId, pkg), png)
                }
            }
            return apps
        }
        return apps.map { a in
            let icon = places.iconFile(phoneId, a.package)
            return PackageInfo(package: a.package, label: a.label, version: a.version, code: a.code, system: a.system,
                               updatedSystem: a.updatedSystem, enabled: a.enabled, launchable: a.launchable,
                               installed: a.installed, updated: a.updated, apk: "", parts: [], iconHash: a.iconHash,
                               appBytes: a.appBytes ?? a.apk, dataBytes: a.dataBytes ?? 0, cacheBytes: a.cacheBytes ?? 0,
                               icon: Files.exists(icon) ? icon : "")
        }
    }

    /// KiteOS Library.save_apk: "<name> <version>.apk", or a folder of parts for split APKs.
    func saveApk(phoneId: String, app: PackageInfo, localFolder: String) async throws -> String {
        let serial = try agent.librarySerial(phoneId)
        guard Names.validPackage(app.package) else { throw PhoneError("BadPackage", "That is not an app name.") }
        let adb = self.adb
        let made = try await agent.offMain { () -> String? in
            let r = adb.shell(serial, 20, "pm", "path", app.package)
            let paths = r.ok ? LibraryText.apkPaths(r.out) : []
            if paths.isEmpty { return nil }
            let label = app.label.isEmpty ? app.package : app.label
            let title = LibraryText.safeName("\(label) \(app.version)".trimmingCharacters(in: .whitespaces), app.package)
            if paths.count == 1 { return Library.pull(adb, serial, paths[0], localFolder, title + ".apk") }
            let target = LibraryText.freePath(localFolder, title)
            try Files.makeDir(target)
            for p in paths where Library.pull(adb, serial, p, target, nil) == nil { return nil }
            return target
        }
        guard let made else { throw Library.failed("The app could not be saved.") }
        return made
    }

    /// KiteOS Library.install, for each entry: an APK, or a folder of one app's APKs (saveApk's).
    func install(phoneId: String, apkPaths: [String], progress: (@MainActor (Double) -> Void)?) async throws {
        let serial = try agent.librarySerial(phoneId)
        var words: [String] = []
        for (i, path) in apkPaths.enumerated() {
            let adb = self.adb
            let said = try await agent.offMain { () -> String? in
                let args: [String]
                if Files.isDir(path) {
                    let parts = ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [])
                        .filter { $0.lowercased().hasSuffix(".apk") }.sorted(by: Text.ordinalLess).map { Paths.join(path, $0) }
                    if parts.isEmpty { return "No APK in that folder." }
                    args = ["install-multiple", "-r"] + parts
                } else {
                    args = ["install", "-r", path]
                }
                let r = adb.run(args, serial: serial, timeout: LibraryText.installTimeout)
                let text = (r.out + r.err).trimmingCharacters(in: .whitespacesAndNewlines)
                if r.ok && text.contains("Success") { return nil }
                return text.isEmpty ? "The app could not be installed." : Text.cleanText(text, 200)
            }
            if let said { words.append(said) }
            report(progress, Double(i + 1) / Double(apkPaths.count))
        }
        if !words.isEmpty { throw Library.failed(words.joined(separator: "\n")) }
    }

    // KiteOS Library.uninstall
    func uninstall(phoneId: String, package: String) async throws {
        let serial = try agent.librarySerial(phoneId)
        guard Names.validPackage(package) else { throw PhoneError("BadPackage", "That is not an app name.") }
        let adb = self.adb
        let r = try await agent.offMain { adb.shell(serial, 60, "pm", "uninstall", package) }
        let words = (r.out + r.err).trimmingCharacters(in: .whitespacesAndNewlines)
        if !r.ok || !words.contains("Success") {
            throw Library.failed(words.isEmpty ? "The app could not be removed." : Text.cleanText(words, 200))
        }
    }

    // KiteOS Library.stop
    func stop(phoneId: String, package: String) async throws {
        let serial = try agent.librarySerial(phoneId)
        guard Names.validPackage(package) else { throw PhoneError("BadPackage", "That is not an app name.") }
        let adb = self.adb
        _ = try await agent.offMain { adb.shell(serial, 20, "am", "force-stop", package) }
    }
}
