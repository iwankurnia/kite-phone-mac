// The seams between the parts of KiteOS Phone for macOS. Each part is built against these only:
//
//   KitePhoneAgent   the agent (adb, pairing, phones, sessions, sound, extras, library, socket + CLI)
//                    implements PhoneAgent, PhoneLibrary
//   KitePhoneStream  our own scrcpy client and the app frame windows             implements AppFrames, AppFrame
//   KitePhoneMac     menu-bar icon + flyout, notifications, clipboard, power, login item
//                    implements Notifier, ClipboardHost, PowerInfo, MenuBar, LoginItem
//   KitePhoneUI      the Phone window (Phone Link layout)                         uses PhoneAgent, PhoneLibrary
//
// Threading (as KiteOS's GLib main loop and the Windows edition's dispatcher): every protocol here is
// @MainActor: called on the main thread, events (closures) raised on the main thread. Blocking work (adb,
// sockets, files) runs off the main thread (Task.detached / a DispatchQueue) and hops back with MainActor.
// Methods that would block are async.
//
// Where the Mac differs from Windows: one app cannot take in another app's window, so phone app windows are
// not scrcpy's SDL windows adopted into a frame. KitePhoneStream is a scrcpy client of its own: it starts
// scrcpy-server (tools/scrcpy-server, the pinned version) on the phone over adb, decodes the video with
// VideoToolbox and sends touches, keys and scrolls over scrcpy's control socket, in our own window with our
// own title bar. The agent still decides everything KiteOS's sessions.py decides (display size, frame rate,
// bit rate, codec, buffer, retries); it hands that to the frame as a StreamRequest, where Windows built
// scrcpy's command line. Phone sound stays a headless `scrcpy --no-video --no-window` run by the agent.
import Foundation

/// The agent: KiteOS's org.kiteos.Phone1 (docs/linux-inventory.md §2), one method per D-Bus method.
/// Failures throw PhoneError (same names as the D-Bus errors) or report through onMessage.
@MainActor
public protocol PhoneAgent: AnyObject {
    /// State changed: re-read state (D-Bus Changed()). Several clients listen: add, do not assign.
    func addChangedHandler(_ handler: @escaping @MainActor () -> Void)
    /// kind: info | error | paired (text = the phone's name for paired).
    func addMessageHandler(_ handler: @escaping @MainActor (_ kind: String, _ text: String) -> Void)

    var state: AgentState { get }
    /// Resets the idle timer (the resident app never exits while the menu-bar icon is shown, but the adb
    /// server and watchers follow the same rules as KiteOS).
    func ping()

    /// Returns the QR payload WIFI:T:ADB;S:...;P:...;;
    func startPairing() async throws -> String
    func cancelPairing()
    func pairWithCode(address: String, code: String) async throws
    func connectAddress(_ address: String) async throws
    func listApps(phoneId: String) -> [AppEntry]
    func refreshApps(phoneId: String)
    func launchApp(phoneId: String, package: String) async throws
    func closeApp(phoneId: String, package: String)
    func forget(phoneId: String)
    func disconnect(phoneId: String)
    func setSetting(_ name: String, _ value: Bool) throws
    /// Settings' "Picture quality": the per cent app windows open at (PhoneResolution.qualitySteps), 0 for
    /// Automatic; BadSetting for anything else. Windows open now keep theirs.
    func setQuality(_ percent: Int) throws
    /// How many of the phone's notifications are shown on this Mac now, per app (package -> count; KiteOS
    /// sessions.note_counts): the Apps tab's badges.
    func noteCounts(phoneId: String) -> [String: Int]
    /// noteCounts changed (a phone notification was shown here, or went: removed on the phone, dismissed here).
    /// Raised on the main thread, after the change; several clients listen: add, do not assign.
    func addNoteCountsHandler(_ handler: @escaping @MainActor () -> Void)
    /// Cached status (10 s fresh); a background read is started when older. nil until the first read.
    func phoneStatus(phoneId: String) -> PhoneStatus?
    func reconnect(phoneId: String)
    /// Menu bar › Restart the connection: adb's server stops and starts again and the phone is looked for
    /// anew (open phone windows close with it).
    func restartConnection()
    func switchToWifi(phoneId: String) async throws
    func mirrorScreen(phoneId: String) async throws
    /// play-pause | next | previous
    func mediaKey(phoneId: String, key: String)
    /// Returns "window" | "phone".
    @discardableResult func toggleFit(phoneId: String, package: String) -> String
    /// normal | vibrate | silent
    func setRinger(phoneId: String, mode: String)
    /// The media volume, 0...PhoneStatus.volumeMax.
    func setVolume(phoneId: String, level: Int)
    func setActivePhone(_ phoneId: String)

    /// Photos / Files / Manage for the connected phone (KiteOS library.py + pages.py back ends).
    var library: PhoneLibrary { get }

    /// Undoes everything outside the app bundle (login item, notifications, the data folder unless
    /// keepPairings) after closing all windows; the menu offers it as "Remove from this Mac".
    func removeFromThisMac(keepPairings: Bool) async
}

/// Phone media, storage and packages (companion content URIs + adb pull/push/shell; library.py).
@MainActor
public protocol PhoneLibrary: AnyObject {
    func media(phoneId: String, offset: Int, count: Int) async throws -> MediaPage
    /// JPEG thumbnail paths in the cache, keyed by item key ("i<id>" / "v<id>").
    func thumbs(phoneId: String, items: [MediaItem]) async throws -> [String: String]
    func list(phoneId: String, folder: String, hidden: Bool) async throws -> [PhoneFile]
    /// The phone's memory cards and USB drives (KiteOS Library.volumes); none when it cannot say.
    func volumes(phoneId: String) async -> [PhoneVolume]
    func packages(phoneId: String) async throws -> [PackageInfo]
    /// Copies phone paths into a local folder; returns the local paths. progress 0...1 on the main actor.
    func pull(phoneId: String, phonePaths: [String], localFolder: String,
              progress: (@MainActor (Double) -> Void)?) async throws -> [String]
    func push(phoneId: String, localPaths: [String], phoneFolder: String,
              progress: (@MainActor (Double) -> Void)?) async throws
    func delete(phoneId: String, phonePaths: [String]) async throws
    func rename(phoneId: String, phonePath: String, newName: String) async throws
    func newFolder(phoneId: String, parent: String, name: String) async throws
    /// Pulls the APK (a folder of parts for split APKs) into localFolder; returns the path made.
    func saveApk(phoneId: String, app: PackageInfo, localFolder: String) async throws -> String
    func install(phoneId: String, apkPaths: [String], progress: (@MainActor (Double) -> Void)?) async throws
    func uninstall(phoneId: String, package: String) async throws
    func stop(phoneId: String, package: String) async throws
    /// Pulls into the cache and opens with the Mac's default app (NSWorkspace).
    func open(phoneId: String, phonePath: String) async throws
    /// Pulls into the cache and returns the local paths, for a drag out of the Phone window.
    func pullForDrag(phoneId: String, phonePaths: [String]) async throws -> [String]
}

public extension PhoneAgent {
    /// An agent that cannot (the demos' and tests' fakes): no quality setting, no badges.
    func setQuality(_ percent: Int) throws {}
    func noteCounts(phoneId: String) -> [String: Int] { [:] }
    func addNoteCountsHandler(_ handler: @escaping @MainActor () -> Void) {}
}

public extension PhoneLibrary {
    /// A library that cannot tell (the demos' fakes): no cards.
    func volumes(phoneId: String) async -> [PhoneVolume] { [] }
}

// ------------------------------------------------------------------------------------------------------
// The app frames (KitePhoneStream), used by the agent.

/// Everything one phone window streams with. Built by the agent from KiteOS's sessions.scrcpy_args /
/// mirror_args and stream_settings; the frame turns it into scrcpy-server's arguments.
public struct StreamRequest: Equatable, Sendable, Codable {
    /// Paths.appIdFor(...) or Paths.screenAppId(...): identifies the window.
    public var appId: String
    /// The app's label (or the phone's name for its screen): the window title.
    public var title: String
    /// 128 px PNG or "" for the generic phone icon (splash and title bar).
    public var iconPng: String
    public var phoneId: String
    /// nil for the phone's own screen (display 0, no new display, no app started).
    public var package: String?

    // where and how to reach the phone
    public var serial: String
    public var adbPath: String
    /// scrcpy-server on this Mac and its version (the server checks the client's version string).
    public var serverPath: String
    public var serverVersion: String
    /// Environment for adb (ANDROID_ADB_SERVER_PORT=5039 ...), as the agent runs it.
    public var adbEnvironment: [String: String]

    // the display (KiteOS sessions.new_display / follow_display)
    /// New virtual display size in phone pixels and its dpi; all 0 for the phone's own screen.
    public var displayWidth: Int
    public var displayHeight: Int
    public var displayDpi: Int
    /// KiteOS follow mode (--flex-display): the display follows the window's size; the frame asks the
    /// server to resize the display as the window is resized.
    public var flex: Bool
    /// --max-size (phone-size mode and the phone's own screen), 0 = none.
    public var maxSize: Int
    /// --start-app=[+]package ("+" = force-stop first, used on retry); nil for none.
    public var startApp: String?

    // the stream (KiteOS stream_settings)
    public var maxFps: Int
    /// h264 | h265
    public var videoCodec: String
    /// bits per second
    public var videoBitRate: Int
    /// --video-buffer in ms (the frame's own jitter buffer before showing a frame), 0 = none.
    public var videoBufferMs: Int
    /// --video-codec-options, "" = none (dropped by the agent on retry).
    public var codecOptions: String
    /// --turn-screen-off
    public var screenOff: Bool

    // the window
    /// Wanted size of the picture area in points (KiteOS sessions.window_points).
    public var windowWidth: Int
    public var windowHeight: Int
    /// false for the phone's own screen.
    public var showFit: Bool
    /// The current fit: true = the phone's own size, false = follow the window.
    public var fitIsPhone: Bool
    /// The window's picture quality in per cent (PhoneResolution.qualitySteps): the share of the Mac's pixels the
    /// phone draws, also when the window is resized; the title bar's quality button ticks it.
    public var quality: Int

    public init(appId: String, title: String, iconPng: String, phoneId: String, package: String?, serial: String,
                adbPath: String, serverPath: String, serverVersion: String, adbEnvironment: [String: String],
                displayWidth: Int, displayHeight: Int, displayDpi: Int, flex: Bool, maxSize: Int, startApp: String?,
                maxFps: Int, videoCodec: String, videoBitRate: Int, videoBufferMs: Int, codecOptions: String,
                screenOff: Bool, windowWidth: Int, windowHeight: Int, showFit: Bool, fitIsPhone: Bool,
                quality: Int = PhoneResolution.defaultQuality) {
        self.appId = appId; self.title = title; self.iconPng = iconPng; self.phoneId = phoneId
        self.package = package; self.serial = serial; self.adbPath = adbPath; self.serverPath = serverPath
        self.serverVersion = serverVersion; self.adbEnvironment = adbEnvironment; self.displayWidth = displayWidth
        self.displayHeight = displayHeight; self.displayDpi = displayDpi; self.flex = flex; self.maxSize = maxSize
        self.startApp = startApp; self.maxFps = maxFps; self.videoCodec = videoCodec; self.videoBitRate = videoBitRate
        self.videoBufferMs = videoBufferMs; self.codecOptions = codecOptions; self.screenOff = screenOff
        self.windowWidth = windowWidth; self.windowHeight = windowHeight; self.showFit = showFit
        self.fitIsPhone = fitIsPhone; self.quality = quality
    }
}

/// How a stream ended.
public enum StreamEnd: Equatable, Sendable {
    /// The person closed the window (title-bar close, ⌘W, Dock menu). Not reported for AppFrame.close().
    case closedByUser
    /// The stream ended on its own (the phone went away, the app's display closed, the server quit).
    /// log = what the server and adb printed (KiteOS sessions.failure_reason parses its ERROR: lines);
    /// started = whether a first picture was shown.
    case ended(log: String, started: Bool)
}

/// The usable screen a new window opens on (KiteOS sessions.screen() from wlr-randr; Windows: work area).
public struct ScreenInfo: Equatable, Sendable {
    /// Visible frame (without menu bar and Dock) in points.
    public var width: Int
    public var height: Int
    /// backingScaleFactor (2 on Retina).
    public var scale: Double
    public init(width: Int, height: Int, scale: Double) { self.width = width; self.height = height; self.scale = scale }
}

/// One window per phone app (or the phone's own screen): our title bar (Back, Fit, Full screen and the
/// Mac's own close/minimise/zoom), a splash with the app's icon, name and a spinner until the first picture
/// (KiteOS kite-phone-splash + kite-decor), then the stream.
@MainActor
public protocol AppFrames: AnyObject {
    /// Opens the window and starts streaming at once.
    func open(_ request: StreamRequest) -> AppFrame
    func screen() -> ScreenInfo
}

@MainActor
public protocol AppFrame: AnyObject {
    var appId: String { get }
    var isOpen: Bool { get }
    /// Brings the window to the front (KiteOS focus-view).
    func activate()
    /// Ends the stream and closes the window (no closedByUser).
    func close()
    /// Starts the stream again in the same window with new settings (the agent's retries: without codec
    /// options, with the app force-stopped, H.265 → H.264); the splash shows again meanwhile.
    func restart(_ request: StreamRequest)
    func setFit(_ fitIsPhone: Bool)
    /// Opens the title bar's picture quality menu (KitePhone quality APP-ID).
    func showQualityMenu()
    /// The app's notification badge (NoteBadge.text; "" for none): the window app's Dock icon shows it.
    func setBadge(_ text: String)

    /// The first picture is shown (KiteOS: the window took the splash's place).
    var onStarted: (@MainActor () -> Void)? { get set }
    /// Frames shown in the last second (scrcpy --print-fps), about once a second while streaming.
    var onFps: (@MainActor (Int) -> Void)? { get set }
    var onEnded: (@MainActor (StreamEnd) -> Void)? { get set }
    var onFitPressed: (@MainActor () -> Void)? { get set }
    /// A step was chosen in the picture quality menu (per cent, not the current one): the agent reopens the window
    /// at it (KiteOS session_line QUALITY).
    var onQualityChosen: (@MainActor (Int) -> Void)? { get set }
    /// The id of the virtual display scrcpy-server made (for the protected-video hand-over), once known;
    /// the agent may also find it with dumpsys as KiteOS does.
    var onDisplayId: (@MainActor (Int) -> Void)? { get set }
}

public extension AppFrame {
    /// A frame without a Dock icon of its own (in the resident app, the tests' fakes): nothing to show.
    func setBadge(_ text: String) {}
}

// ------------------------------------------------------------------------------------------------------
// Mac integration (KitePhoneMac), used by the agent and the app.

/// Notifications (KiteOS: org.freedesktop.Notifications, notify-send). UNUserNotificationCenter.
@MainActor
public protocol Notifier: AnyObject {
    /// An agent message (KiteOS notify-send -a Phone).
    func notify(_ text: String)
    /// A phone notification: sender = app name, icon = app PNG, picture = sender picture PNG or "",
    /// buttons = up to 3 (index, title). The same key replaces. quiet: one already in the phone's tray when the
    /// events stream opened (companion 1.0.44's "earlier"; KiteOS x-kite-quiet): into Notification Centre only,
    /// no banner and no sound.
    func showPhoneNotification(key: String, phoneId: String, package: String, app: String, title: String,
                               text: String, iconPng: String, picturePng: String, buttons: [(index: Int, title: String)],
                               quiet: Bool)
    func removePhoneNotification(key: String)
    func removeAllPhoneNotifications()
    /// A click on the body (Open): key.
    var onActivated: (@MainActor (String) -> Void)? { get set }
    /// A button: key, index.
    var onButton: (@MainActor (String, Int) -> Void)? { get set }
    /// The person dismissed it (KiteOS NotificationClosed reason 2): key.
    var onDismissed: (@MainActor (String) -> Void)? { get set }
}

/// The Mac's clipboard (KiteOS wl-copy / wl-paste --watch). macOS has no clipboard-changed event: the
/// change count is checked every 0.5 s, only between start() and stop() (connected, setting on).
@MainActor
public protocol ClipboardHost: AnyObject {
    /// Text copied on this Mac. Not raised for copies marked org.nspasteboard.ConcealedType /
    /// TransientType / AutoGeneratedType (password managers), nor for text set by setText, nor for the
    /// clipboard's contents at start().
    var onCopied: (@MainActor (String) -> Void)? { get set }
    func start()
    func stop()
    func setText(_ text: String)
}

/// KiteOS /run/kite/power: full | ac | balanced | saving. Low Power Mode = saving; on mains = ac;
/// on battery = balanced.
@MainActor
public protocol PowerInfo: AnyObject {
    var mode: String { get }
    var onChanged: (@MainActor () -> Void)? { get set }
}

/// The menu-bar icon and its flyout: KiteOS's taskbar pill (phonelink.py) and Quick settings (PhoneCard,
/// Phone tile, PhonesPage). Built on PhoneAgent; opens the Phone window through openPhoneWindow.
@MainActor
public protocol MenuBar: AnyObject {
    func show()
    func hide()
    var openPhoneWindow: (@MainActor () -> Void)? { get set }
}

/// Open in the menu bar at login (SMAppService.mainApp; KiteOS: XDG autostart `phonectl start`, only when a
/// phone is paired).
@MainActor
public protocol LoginItem: AnyObject {
    var isOn: Bool { get }
    func set(_ on: Bool)
}
