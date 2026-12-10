// Where the agent keeps things (Windows Agent/Places.cs): the same layout as Core's Paths, but under a root the
// tests choose (Paths.home is fixed for the life of the process). Places.standard is exactly Paths.
import Foundation
import KitePhoneCore

struct Places: Sendable {
    let home: String
    let cacheDir: String
    let logFile: String
    /// The app's own places (logging goes through Core's Log then).
    let isStandard: Bool

    static var standard: Places {
        Places(home: Paths.home, cacheDir: Paths.cacheDir, logFile: Paths.logFile, isStandard: true)
    }

    /// For tests: everything under HOME (as KITE_PHONE_HOME does for Paths).
    init(home: String) {
        self.init(home: home, cacheDir: Paths.join(home, "cache"), logFile: Paths.join(home, "kitephone.log"),
                  isStandard: false)
    }

    init(home: String, cacheDir: String, logFile: String, isStandard: Bool) {
        self.home = home; self.cacheDir = cacheDir; self.logFile = logFile; self.isStandard = isStandard
    }

    var settingsFile: String { Paths.join(home, "settings.json") }
    var fitFile: String { Paths.join(home, "phone-fit.txt") }
    var stateDir: String { Paths.join(home, "state") }
    var phonesFile: String { Paths.join(stateDir, "phones.json") }
    func phoneStateDir(_ phoneId: String) -> String { Paths.join(stateDir, phoneId) }
    func appsFile(_ phoneId: String) -> String { Paths.join(stateDir, phoneId, "apps.json") }
    func iconsDir(_ phoneId: String) -> String { Paths.join(home, "icons", phoneId) }
    func iconFile(_ phoneId: String, _ package: String) -> String { Paths.join(iconsDir(phoneId), package + ".png") }
    func wallpaperFile(_ phoneId: String) -> String { Paths.join(home, "wallpaper", phoneId + ".jpg") }
    func cache(_ parts: String...) -> String { parts.reduce(cacheDir) { Paths.join($0, $1) } }
    var notesDir: String { Paths.join(cacheDir, "notes") }
    var socketPath: String { Paths.join(home, "agent.sock") }
}

/// The agent's log of what went wrong in the background (KiteOS logs to the journal): Core's Log in the app, the
/// test home's own file in tests; off after "Remove from this Mac".
final class AgentLog: Sendable {
    private let places: Places
    private let off = Locked(false)
    private let queue = DispatchQueue(label: "org.kiteos.Phone.agent-log")

    init(_ places: Places) { self.places = places }

    func stop() { off.value = true }

    func write(_ text: String) {
        if off.value { return }
        if places.isStandard {
            Log.write("agent", text)
            return
        }
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(text)\n"
        let path = places.logFile
        queue.async {
            try? Files.makeDir(Files.parent(path))
            if let h = FileHandle(forWritingAtPath: path) {
                h.seekToEndOfFile()
                h.write(Data(line.utf8))
                try? h.close()
            } else {
                try? Data(line.utf8).write(to: URL(fileURLWithPath: path))
            }
        }
    }
}
