// What Launchers asks of the Mac itself: LaunchServices (lsregister), the Dock's folders on its right side
// (com.apple.dock persistent-others), a folder's custom icon. Called on Launchers' queue. Tests use a fake: nothing
// here is ever run against the real Dock or LaunchServices by a test.
import AppKit
import Foundation
import KitePhoneCore

protocol LauncherShell: Sendable {
    /// LaunchServices learns of these bundles (Spotlight, the Dock, Open With).
    func register(_ bundles: [String])
    /// ... and forgets them.
    func unregister(_ bundles: [String])
    func isRunning(_ bundleId: String) -> Bool
    /// The folders kept on the Dock's right side (paths).
    func dockFolders() -> [String]
    /// Adds FOLDER to the Dock's right side (as a folder, sorted by name, shown as a grid); true when added.
    func addDockFolder(_ folder: String, label: String) -> Bool
    func removeDockFolder(_ folder: String) -> Bool
    /// The Dock item for OLD points at NEW instead, where it was.
    func replaceDockFolder(_ old: String, with new: String, label: String) -> Bool
    /// The Dock reads its items again (it is restarted).
    func restartDock()
    /// FOLDER shows KiteOS Phone's icon (in Finder and as its Dock folder).
    func setFolderIcon(_ folder: String)
}

struct MacLauncherShell: LauncherShell {
    static let lsregister = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
    static let dockDomain = "com.apple.dock" as CFString
    static let othersKey = "persistent-others" as CFString

    let folderIcon: String?

    func register(_ bundles: [String]) { lsregister(["-f"], bundles) }
    func unregister(_ bundles: [String]) { lsregister(["-u"], bundles) }

    /// Fifty at a time.
    private func lsregister(_ options: [String], _ paths: [String]) {
        guard !paths.isEmpty, Files.isFile(Self.lsregister) else { return }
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

    func isRunning(_ bundleId: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).isEmpty
    }

    // ---- the Dock: only our own items are added, changed or removed; every other item is written back as read

    private func readOthers() -> NSArray {
        CFPreferencesAppSynchronize(Self.dockDomain)
        return (CFPreferencesCopyAppValue(Self.othersKey, Self.dockDomain) as? NSArray) ?? NSArray()
    }

    private func writeOthers(_ items: NSArray) -> Bool {
        CFPreferencesSetAppValue(Self.othersKey, items, Self.dockDomain)
        return CFPreferencesAppSynchronize(Self.dockDomain)
    }

    static func tilePath(_ item: Any) -> String? {
        guard let d = item as? NSDictionary, (d["tile-type"] as? String) == "directory-tile",
              let tile = d["tile-data"] as? NSDictionary, let file = tile["file-data"] as? NSDictionary,
              let s = file["_CFURLString"] as? String else { return nil }
        if let url = URL(string: s), url.isFileURL { return url.path }
        return s.hasPrefix("/") ? s : nil
    }

    /// A directory tile as the Dock writes one: a folder (displayas 1), by name (arrangement 1), as a grid (showas 2).
    static func tile(_ folder: String, label: String) -> NSDictionary {
        let url = URL(fileURLWithPath: folder, isDirectory: true).absoluteString
        return [
            "tile-type": "directory-tile",
            "tile-data": [
                "file-data": ["_CFURLString": url, "_CFURLStringType": 15] as NSDictionary,
                "file-label": label,
                "file-type": 2,
                "arrangement": 1,
                "displayas": 1,
                "showas": 2,
                "preferreditemsize": -1,
            ] as NSDictionary,
        ] as NSDictionary
    }

    func dockFolders() -> [String] { readOthers().compactMap(Self.tilePath) }

    func addDockFolder(_ folder: String, label: String) -> Bool {
        let items = NSMutableArray(array: readOthers())
        if items.contains(where: { Self.tilePath($0).map { Launchers.samePath($0, folder) } ?? false }) { return false }
        items.add(Self.tile(folder, label: label))
        return writeOthers(items)
    }

    func removeDockFolder(_ folder: String) -> Bool {
        let items = readOthers()
        let kept = items.filter { !(Self.tilePath($0).map { Launchers.samePath($0, folder) } ?? false) }
        guard kept.count != items.count else { return false }
        return writeOthers(kept as NSArray)
    }

    func replaceDockFolder(_ old: String, with new: String, label: String) -> Bool {
        let items = NSMutableArray(array: readOthers())
        guard let i = (items as Array).firstIndex(where: { Self.tilePath($0).map { Launchers.samePath($0, old) } ?? false })
        else { return false }
        items.replaceObject(at: i, with: Self.tile(new, label: label))
        return writeOthers(items)
    }

    func restartDock() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        p.arguments = ["Dock"]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
        p.waitUntilExit()
        Log.write("launchers", "the Dock was restarted to show its folders")
    }

    func setFolderIcon(_ folder: String) {
        guard let folderIcon, let image = NSImage(contentsOfFile: folderIcon) else { return }
        if !NSWorkspace.shared.setIcon(image, forFile: folder, options: []) {
            Log.write("launchers", "\(folder): its icon could not be set")
        }
    }
}
