// The agent's own bookkeeping (KiteOS agent.py: Session and the dicts of Agent.__init__; Windows Agent/AgentTypes.cs).
import Foundation
import KitePhoneCore

/// A phone's connection as adb lists it: KiteOS live[id] = {serial, state, wifi}.
struct Live: Equatable, Sendable {
    var serial: String
    var state: String
    var wifi: Bool
    init(_ serial: String, _ state: String, _ wifi: Bool) { self.serial = serial; self.state = state; self.wifi = wifi }
}

/// (phone, package): a window's key (KiteOS sessions[(phone, package)]).
struct SessionKey: Hashable, Sendable {
    var phone: String
    var package: String
    init(_ phone: String, _ package: String) { self.phone = phone; self.package = package }
}

struct OnPhone: Equatable, Sendable {
    var task: Int
    var display: Int
    var since: Double
}

/// One window: a phone app (or the phone's own screen) and its stream (KiteOS agent.Session). On the Mac the
/// window is our own AppFrame (KitePhoneStream), where KiteOS and Windows had a scrcpy process.
@MainActor
final class Session {
    let phoneId: String
    let package: String
    let label: String
    var serial: String
    var frame: AppFrame?
    /// When the stream was (re)started: QUICK_FAIL counts from here. 0 = not started yet.
    var started: Double = 0
    var restarted = false
    /// Streaming.encoderOptions (off when the phone refused them).
    var encoderOptions = true
    var closing = false
    var codec: String?
    /// Closed to open again the other way (toggleFit, a quality step).
    var reopen = false
    /// Its picture quality in per cent (PhoneResolution.qualitySteps); nil until its plan is made
    /// (PhoneResolution.quality(for:) the screen). Kept when it reopens, never for the next time the app opens.
    var pictureQuality: Int?
    /// While a protected video sends it to the phone's screen.
    var onPhone: OnPhone?
    var handing = false
    var fps: Int?
    var fpsAt: Double = 0
    /// The window went away by the person's hand: it is not closed again.
    var frameGone = false
    /// scrcpy-server's display on the phone, once the frame knows it.
    var displayId: Int?
    /// What the window was opened with (KiteOS new_display, window_points).
    var plan: Streaming.WindowPlan?
    var follow = true

    init(_ phoneId: String, _ package: String, _ label: String, _ serial: String) {
        self.phoneId = phoneId; self.package = package; self.label = label; self.serial = serial
    }

    var key: SessionKey { SessionKey(phoneId, package) }
}

/// A child kept per phone (sound, events stream, clipboard bridge, ScreenBridge, logcat).
@MainActor
final class Kept {
    let proc: ChildProcess
    let serial: String
    let started: Double
    var stopping = false
    var ready = false
    var lines = 0

    init(_ proc: ChildProcess, _ serial: String, _ started: Double = 0) {
        self.proc = proc; self.serial = serial; self.started = started
    }

    func stop() {
        stopping = true
        proc.stop()
    }
}

/// KiteOS self.pairing = {name, payload, status, error, guid, cancel}.
@MainActor
final class PairingRun {
    let name: String
    let payload: String
    var status: String
    var error = ""
    var guid = ""
    let cancel = CancelFlag()

    init(_ name: String, _ payload: String, _ status: String) {
        self.name = name; self.payload = payload; self.status = status
    }
}

/// KiteOS self.status[id] = {phone, ms, time}.
struct StatusEntry: Sendable {
    var phone: PhoneRead?
    var ms: Int?
    var time: Double = -Double.infinity

    init(phone: PhoneRead? = nil, ms: Int? = nil, time: Double = -Double.infinity) {
        self.phone = phone; self.ms = ms; self.time = time
    }
}

/// A phone notification shown here (KiteOS note_info).
struct NoteInfo: Equatable, Sendable {
    var phone: String
    var key: String
    var package: String
    var picture: String?
}

/// Where the tools are (Paths by default) and whether they are there (KiteOS adb.installed: here, the tools exist
/// and adb and scrcpy are executable).
struct AgentTools: Sendable {
    var adb: String
    var scrcpy: String
    var scrcpyServer: String
    var companionApk: String
    var installed: @Sendable () -> Bool

    static func fromPaths() -> AgentTools {
        let adb = Paths.adb, scrcpy = Paths.scrcpy, server = Paths.scrcpyServer
        return AgentTools(adb: adb, scrcpy: scrcpy, scrcpyServer: server, companionApk: Paths.companionApk) {
            let fm = FileManager.default
            return fm.isExecutableFile(atPath: adb) && fm.isExecutableFile(atPath: scrcpy) && fm.fileExists(atPath: server)
        }
    }
}
