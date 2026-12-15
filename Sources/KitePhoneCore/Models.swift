// The data the agent hands to its clients (Phone window, menu-bar flyout, CLI over the socket).
// Mirrors the JSON of KiteOS's org.kiteos.Phone1 GetState / GetPhoneStatus / ListApps (docs/linux-inventory.md §2)
// and the Windows edition's Core/Models.cs, so the CLI prints the same JSON on all three.
import Foundation

/// Settings and their defaults (KiteOS sessions.DEFAULTS). Stored in Paths.settingsFile.
public struct PhoneSettings: Codable, Equatable, Sendable {
    public var screenOff = false
    public var sound = true
    public var preferCable = true
    public var link = true
    public var notifications = true
    public var clipboard = true
    public var vibrate = true
    /// Mac only: open KiteOS Phone in the menu bar at login (SMAppService login item). Default on once a
    /// phone is paired (the Windows edition's start_at_sign_in).
    public var startAtLogin = true
    public var active = ""
    /// The picture quality an app window opens at, in per cent (KiteOS sessions.DEFAULTS "quality"; owner,
    /// 2026-12-15: "set default picture quality for app streaming"): one of PhoneResolution.qualitySteps, or 0 for
    /// Automatic (PhoneResolution.quality(for:) the screen). A window's own quality button still changes that window.
    public var quality = 0

    public init() {}

    enum CodingKeys: String, CodingKey {
        case screenOff = "screen_off", sound, preferCable = "prefer_cable", link, notifications, clipboard,
             vibrate, startAtLogin = "start_at_login", active, quality
    }

    /// Missing keys keep their defaults (a settings file from an older version).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = PhoneSettings()
        screenOff = try c.decodeIfPresent(Bool.self, forKey: .screenOff) ?? d.screenOff
        sound = try c.decodeIfPresent(Bool.self, forKey: .sound) ?? d.sound
        preferCable = try c.decodeIfPresent(Bool.self, forKey: .preferCable) ?? d.preferCable
        link = try c.decodeIfPresent(Bool.self, forKey: .link) ?? d.link
        notifications = try c.decodeIfPresent(Bool.self, forKey: .notifications) ?? d.notifications
        clipboard = try c.decodeIfPresent(Bool.self, forKey: .clipboard) ?? d.clipboard
        vibrate = try c.decodeIfPresent(Bool.self, forKey: .vibrate) ?? d.vibrate
        startAtLogin = try c.decodeIfPresent(Bool.self, forKey: .startAtLogin) ?? d.startAtLogin
        active = try c.decodeIfPresent(String.self, forKey: .active) ?? d.active
        let q = (try? c.decodeIfPresent(Int.self, forKey: .quality)) ?? nil
        quality = q.map { PhoneResolution.isChoice($0) ? $0 : 0 } ?? d.quality
    }

    /// The names setSetting accepts (all booleans).
    public static let boolNames = ["screen_off", "sound", "prefer_cable", "link", "notifications", "clipboard",
                                   "vibrate", "start_at_login"]

    public func value(_ name: String) -> Bool? {
        switch name {
        case "screen_off": return screenOff
        case "sound": return sound
        case "prefer_cable": return preferCable
        case "link": return link
        case "notifications": return notifications
        case "clipboard": return clipboard
        case "vibrate": return vibrate
        case "start_at_login": return startAtLogin
        default: return nil
        }
    }

    /// False for an unknown name.
    @discardableResult
    public mutating func set(_ name: String, _ value: Bool) -> Bool {
        switch name {
        case "screen_off": screenOff = value
        case "sound": sound = value
        case "prefer_cable": preferCable = value
        case "link": link = value
        case "notifications": notifications = value
        case "clipboard": clipboard = value
        case "vibrate": vibrate = value
        case "start_at_login": startAtLogin = value
        default: return false
        }
        return true
    }
}

public struct PhoneInfo: Codable, Equatable, Identifiable, Sendable {
    public var id = ""
    public var name = "Phone"
    public var android = ""
    /// device | away | offline | unauthorized | ...
    public var state = "away"
    public var wifi = false
    public var address = ""
    public var serial = ""
    public var refreshing = false
    public var active = false
    /// Full path of the saved wallpaper JPEG, or "".
    public var wallpaper = ""
    public var connected: Bool { state == "device" }
    public init() {}
    enum CodingKeys: String, CodingKey { case id, name, android, state, wifi, address, serial, refreshing, active, wallpaper }
}

public struct SessionInfo: Codable, Equatable, Sendable {
    public var phone: String
    public var package: String
    public var label: String
    public init(phone: String, package: String, label: String) {
        self.phone = phone; self.package = package; self.label = label
    }
}

public struct PairingInfo: Codable, Equatable, Sendable {
    public var payload = ""
    public var status = ""
    public var error = ""
    public init() {}
}

public struct OtherDevice: Codable, Equatable, Sendable {
    public var serial: String
    /// unauthorized | no-permissions | second-phone
    public var why: String
    public init(serial: String, why: String) { self.serial = serial; self.why = why }
}

public struct AgentState: Codable, Equatable, Sendable {
    public var installed = false
    public var phones: [PhoneInfo] = []
    public var sessions: [SessionInfo] = []
    public var pairing: PairingInfo? = nil
    public var other: [OtherDevice] = []
    /// full | ac | balanced | saving (from KitePhoneMac's PowerInfo).
    public var power = "balanced"
    public var settings = PhoneSettings()
    public init() {}

    public var activePhone: PhoneInfo? { phones.first(where: { $0.active }) ?? phones.first }
}

public struct AppEntry: Codable, Equatable, Hashable, Sendable {
    public var package = ""
    public var label = ""
    public var system = false
    public var iconHash = ""
    /// Full path of the 128 px PNG, or "" (generic phone icon).
    public var icon = ""
    public init(package: String = "", label: String = "", system: Bool = false, iconHash: String = "", icon: String = "") {
        self.package = package; self.label = label; self.system = system; self.iconHash = iconHash; self.icon = icon
    }
    enum CodingKeys: String, CodingKey { case package, label, system, iconHash = "icon_hash", icon }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        package = try c.decodeIfPresent(String.self, forKey: .package) ?? ""
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
        system = try c.decodeIfPresent(Bool.self, forKey: .system) ?? false
        iconHash = try c.decodeIfPresent(String.self, forKey: .iconHash) ?? ""
        icon = try c.decodeIfPresent(String.self, forKey: .icon) ?? ""
    }
}

/// A phone app's notification badge (KiteOS sessions.badge_text; owner, 2026-12-15): how many of its phone
/// notifications are shown on this Mac now, on the app's tile in the Phone window's Apps tab and on its window
/// app's Dock icon.
public enum NoteBadge {
    /// "" for none, "1" to "9", "9+" above nine (as the KiteOS bell).
    public static func text(_ count: Int) -> String { count <= 0 ? "" : (count > 9 ? "9+" : String(count)) }
}

public struct MediaInfo: Codable, Equatable, Sendable {
    public var package = ""
    public var title = ""
    public var artist = ""
    public var album = ""
    public var playing = false
    public init() {}
}

public struct LinkInfo: Codable, Equatable, Sendable {
    public var connected = false
    /// wifi | cable
    public var how = ""
    public var ms: Int? = nil
    public var fps: Int? = nil
    public init() {}
}

public struct PhoneStatus: Codable, Equatable, Sendable {
    public var battery: Int? = nil
    public var charging = false
    public var wifi = ""
    public var wifiBars: Int? = nil
    public var mobile = ""
    public var mobileBars: Int? = nil
    public var wifiLink: Int? = nil
    public var media: MediaInfo? = nil
    /// normal | vibrate | silent
    public var ringer = ""
    /// The phone's media volume as chosen (0...volumeMax), from the companion; nil until it said it.
    public var volume: Int? = nil
    public var volumeMax: Int? = nil
    public var link = LinkInfo()
    public var name = ""
    public init() {}
    enum CodingKeys: String, CodingKey {
        case battery, charging, wifi, wifiBars = "wifi_bars", mobile, mobileBars = "mobile_bars",
             wifiLink = "wifi_link", media, ringer, volume, volumeMax = "volume_max", link, name
    }
}

public struct MediaItem: Codable, Equatable, Hashable, Identifiable, Sendable {
    /// "i<id>" for an image, "v<id>" for a video (the companion's thumbs keys).
    public var key: String
    public var id: Int64
    public var kind: String
    public var name: String
    public var mime: String
    public var size: Int64
    public var taken: Int64
    public var width: Int
    public var height: Int
    public var duration: Int64
    public var path: String
    public var album: String
    public init(key: String, id: Int64, kind: String, name: String, mime: String, size: Int64, taken: Int64,
                width: Int, height: Int, duration: Int64, path: String, album: String) {
        self.key = key; self.id = id; self.kind = kind; self.name = name; self.mime = mime; self.size = size
        self.taken = taken; self.width = width; self.height = height; self.duration = duration; self.path = path
        self.album = album
    }
}

public struct MediaPage: Codable, Equatable, Sendable {
    public var total: Int
    public var offset: Int
    public var items: [MediaItem]
    public init(total: Int, offset: Int, items: [MediaItem]) { self.total = total; self.offset = offset; self.items = items }
}

public struct PhoneFile: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var path: String
    public var name: String
    public var isFolder: Bool
    public var size: Int64
    public var modified: Int64
    public var id: String { path }
    public init(path: String, name: String, isFolder: Bool, size: Int64, modified: Int64) {
        self.path = path; self.name = name; self.isFolder = isFolder; self.size = size; self.modified = modified
    }
}

/// A memory card or USB drive in the phone (KiteOS library.parse_volumes): one of Android's mounted public
/// volumes, at /storage/<id>. name is "SD card" or "USB drive" ("SD card 2" for a second of a kind).
public struct PhoneVolume: Codable, Equatable, Hashable, Sendable {
    public var path: String
    public var name: String
    /// An SD/MMC card (block major 179); otherwise a USB drive.
    public var isCard: Bool
    public init(path: String, name: String, isCard: Bool) {
        self.path = path; self.name = name; self.isCard = isCard
    }
}

public struct PackageInfo: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var package: String
    public var label: String
    public var version: String
    public var code: Int64
    public var system: Bool
    public var updatedSystem: Bool
    public var enabled: Bool
    public var launchable: Bool
    public var installed: Int64
    public var updated: Int64
    public var apk: String
    public var parts: [String]
    public var iconHash: String
    public var appBytes: Int64
    public var dataBytes: Int64
    public var cacheBytes: Int64
    /// Full path of the cached 128 px PNG, or "".
    public var icon: String
    public var id: String { package }
    public init(package: String, label: String, version: String, code: Int64, system: Bool, updatedSystem: Bool,
                enabled: Bool, launchable: Bool, installed: Int64, updated: Int64, apk: String, parts: [String],
                iconHash: String, appBytes: Int64, dataBytes: Int64, cacheBytes: Int64, icon: String) {
        self.package = package; self.label = label; self.version = version; self.code = code; self.system = system
        self.updatedSystem = updatedSystem; self.enabled = enabled; self.launchable = launchable
        self.installed = installed; self.updated = updated; self.apk = apk; self.parts = parts
        self.iconHash = iconHash; self.appBytes = appBytes; self.dataBytes = dataBytes; self.cacheBytes = cacheBytes
        self.icon = icon
    }
}

/// An error the agent reports to a caller (KiteOS's org.kiteos.Phone1.Error.*).
public struct PhoneError: Error, LocalizedError, Equatable, Sendable {
    /// NotInstalled, NoPhone, BadPackage, LinkOff, Away, NotConnected, BadMode, BadKey, BadSetting,
    /// BadAddress, BadCode, NotCable, Failed.
    public var name: String
    public var message: String
    public init(_ name: String, _ message: String) { self.name = name; self.message = message }
    public var errorDescription: String? { message }
}
