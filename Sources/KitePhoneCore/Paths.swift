// Where KiteOS Phone for macOS keeps things. KiteOS paths (docs/linux-inventory.md §5.2) in the comments.
import Foundation

public enum Paths {
    private static let env = ProcessInfo.processInfo.environment

    /// Overridable for tests: KITE_PHONE_HOME replaces ~/Library/Application Support/KitePhone.
    public static let home: String = {
        if let h = env["KITE_PHONE_HOME"], !h.isEmpty { return h }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("KitePhone").path
    }()

    /// ~/.config/kite/phone.json
    public static var settingsFile: String { join(home, "settings.json") }
    /// ~/.config/kite/phone-fit (one package per line: apps kept at the phone's own size)
    public static var fitFile: String { join(home, "phone-fit.txt") }
    /// ~/.local/state/kite/phone (phones.json, <id>/apps.json), folder mode 0700
    public static var stateDir: String { join(home, "state") }
    public static var phonesFile: String { join(stateDir, "phones.json") }
    public static func appsFile(_ phoneId: String) -> String { join(stateDir, phoneId, "apps.json") }
    /// ~/.local/share/kite/phone/icons/<id>/<pkg>.png
    public static func iconsDir(_ phoneId: String) -> String { join(home, "icons", phoneId) }
    public static func iconFile(_ phoneId: String, _ package: String) -> String { join(iconsDir(phoneId), package + ".png") }
    /// ~/.local/share/kite/phone/wallpaper/<id>.jpg
    public static func wallpaperFile(_ phoneId: String) -> String { join(home, "wallpaper", phoneId + ".jpg") }
    /// ~/.cache/kite/phone (thumbs, files, browse, apks): ~/Library/Caches/KitePhone (KITE_PHONE_HOME/cache in tests)
    public static let cacheDir: String = {
        if let h = env["KITE_PHONE_HOME"], !h.isEmpty { return join(h, "cache") }
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("KitePhone").path
    }()
    /// $XDG_RUNTIME_DIR/kite/phone-notes (notification pictures)
    public static var notesDir: String { join(cacheDir, "notes") }
    /// ~/Library/Logs/KitePhone.log (KITE_PHONE_HOME/kitephone.log in tests)
    public static let logFile: String = {
        if let h = env["KITE_PHONE_HOME"], !h.isEmpty { return join(h, "kitephone.log") }
        return join(NSHomeDirectory(), "Library", "Logs", "KitePhone.log")
    }()
    /// Unix socket the resident app listens on (CLI talks to it); KiteOS: the session bus name org.kiteos.Phone1.
    public static var socketPath: String { join(home, "agent.sock") }

    /// The tools inside the bundle: KitePhone.app/Contents/Resources/tools (adb, scrcpy, scrcpy-server,
    /// kite-phone-companion.apk). KITE_PHONE_TOOLS overrides it (`swift run`: tools/dist/<arch>).
    public static let toolsDir: String = {
        if let t = env["KITE_PHONE_TOOLS"], !t.isEmpty { return t }
        return join(Bundle.main.resourcePath ?? Bundle.main.bundlePath, "tools")
    }()
    public static var adb: String { join(toolsDir, "adb") }
    public static var scrcpy: String { join(toolsDir, "scrcpy") }
    public static var scrcpyServer: String { join(toolsDir, "scrcpy-server") }
    /// The scrcpy-server version the stream client speaks (tools/tools.conf SCRCPY_VERSION).
    public static let scrcpyVersion = "5.0.1"
    /// KITE_PHONE_COMPANION overrides it, as on KiteOS.
    public static var companionApk: String {
        if let c = env["KITE_PHONE_COMPANION"], !c.isEmpty { return c }
        return join(toolsDir, "kite-phone-companion.apk")
    }

    /// Bundle id of the app (notifications, login item).
    public static let bundleId = "org.kiteos.Phone"
    /// Window identities (KiteOS: SDL_APP_ID phone.<id>.<pkg>).
    public static func appIdFor(_ phoneId: String, _ package: String) -> String { "phone.\(phoneId).\(package)" }
    public static func screenAppId(_ phoneId: String) -> String { "phone.\(phoneId).screen" }

    /// Downloads and Pictures/Phone for saved files (KiteOS XDG user dirs).
    public static var downloadsDir: String {
        FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first!.path
    }
    public static var picturesPhoneDir: String {
        join(FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first!.path, "Phone")
    }

    public static func join(_ parts: String...) -> String {
        parts.dropFirst().reduce(parts.first ?? "") { ($0 as NSString).appendingPathComponent($1) }
    }
}
