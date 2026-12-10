// What the agent needs from the world besides adb (Windows Agent/Runtime.cs): KiteOS's GLib main loop (idle_add,
// timeout_add, threads), child processes, pings and the Mac's default apps. The tests replace it with one that runs
// everything at once, in order.
import AppKit
import Foundation

/// A link as measured (KiteOS sessions.parse_ping's {rtt, jitter, loss}: ms, ms, per cent).
struct LinkQuality: Equatable, Sendable {
    var rtt: Double
    var jitter: Double?
    var loss: Double
    var time: Double = 0

    init(_ rtt: Double, _ jitter: Double?, _ loss: Double, time: Double = 0) {
        self.rtt = rtt; self.jitter = jitter; self.loss = loss; self.time = time
    }
}

/// ping's summary. KiteOS runs Linux `ping -n -q -c 6 -i 0.2 -W 1`; the Mac's ping is BSD's: -W is in
/// milliseconds there and -t is the whole run's limit; an interval of 0.2 s needs no root (only under 0.002 s does,
/// man ping). Both print "N% packet loss" and "= min/avg/max/mdev|stddev ms", so KiteOS's parse_ping reads both.
enum PingText {
    private static let loss = Rx("([\\d.]+)% packet loss")
    private static let rtt = Rx("= [\\d.]+/([\\d.]+)/[\\d.]+/([\\d.]+) ms")

    /// The six pings KiteOS measures the link with (0.2 s apart, a second each, three seconds in all).
    static func measureArgs(_ host: String) -> [String] {
        ["-n", "-q", "-c", "6", "-i", "0.2", "-W", "1000", "-t", "3", host]
    }

    /// KiteOS ping_once.
    static func onceArgs(_ host: String) -> [String] { ["-n", "-q", "-c", "1", "-W", "1000", "-t", "2", host] }

    /// KiteOS sessions.parse_ping: (rtt, jitter, loss), or nil (nothing came back: no round-trip line).
    static func parse(_ text: String?) -> LinkQuality? {
        let t = text ?? ""
        guard let l = loss.first(t), let r = rtt.first(t),
              let lossValue = Double(l[1] ?? ""), let avg = Double(r[1] ?? ""), let dev = Double(r[2] ?? "")
        else { return nil }
        return LinkQuality(avg, dev, lossValue)
    }

    private static let hostOk = Rx("^[A-Za-z0-9][A-Za-z0-9.:-]*\\z")

    /// A host ping may be given (never an option).
    static func validHost(_ host: String) -> Bool { host.count <= 255 && hostOk.test(host) }
}

class AgentRuntime: @unchecked Sendable {
    static let ping = "/sbin/ping"

    init() {}

    /// KiteOS idle_add: run on the agent's (main) thread, after what is queued there already.
    func post(_ action: @escaping @MainActor @Sendable () -> Void) {
        DispatchQueue.main.async { MainActor.assumeIsolated { action() } }
    }

    /// KiteOS threading.Thread(...).start(): blocking work off the main thread.
    func background(_ work: @escaping @Sendable () -> Void) {
        DispatchQueue.global(qos: .utility).async(execute: work)
    }

    @MainActor private var timers = Set<Int>()
    @MainActor private var nextTimer = 0

    /// KiteOS GLib.timeout_add(_seconds): TICK on the main thread after SECONDS, again each time it returns true.
    /// Returns an id for cancel.
    @MainActor func after(_ seconds: Double, _ tick: @escaping @MainActor () -> Bool) -> Int {
        nextTimer += 1
        let id = nextTimer
        timers.insert(id)
        schedule(id, seconds, Carried(tick))
        return id
    }

    @MainActor private func schedule(_ id: Int, _ seconds: Double, _ tick: Carried<@MainActor () -> Bool>) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [self] in
            MainActor.assumeIsolated {
                guard timers.contains(id) else { return }
                if tick.value() {
                    if timers.contains(id) { schedule(id, seconds, tick) }
                } else {
                    timers.remove(id)
                }
            }
        }
    }

    @MainActor func cancel(_ id: Int) { timers.remove(id) }

    /// Monotonic seconds.
    var now: Double { ProcessInfo.processInfo.systemUptime }

    func sleep(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    /// Waits SECONDS or until FLAG is cancelled (a worker's one-second look).
    func wait(_ flag: CancelFlag, _ seconds: Double) { flag.wait(seconds) }

    /// A long-lived child; its lines and its end come on the main thread, in order.
    @MainActor func spawn(_ spec: ChildSpec, onLine: (@MainActor (String) -> Void)?,
                          onExit: (@MainActor (Int32) -> Void)?) throws -> ChildProcess {
        let line = onLine.map { Carried($0) }
        let exit = onExit.map { Carried($0) }
        let lineHandler: (@Sendable (String) -> Void)? = line.map { box in
            { @Sendable text in DispatchQueue.main.async { MainActor.assumeIsolated { box.value(text) } } }
        }
        let exitHandler: (@Sendable (Int32) -> Void)? = exit.map { box in
            { @Sendable code in DispatchQueue.main.async { MainActor.assumeIsolated { box.value(code) } } }
        }
        return try RealChild(spec, onLine: lineHandler, onExit: exitHandler)
    }

    /// A one-shot run of a tool (scrcpy --list-encoders, --list-apps).
    func runTool(_ file: String, _ args: [String], _ env: [String: String], _ timeout: Double) -> RunResult {
        ProcessRunner.run(file, args, env: env, timeout: timeout)
    }

    /// KiteOS measure_link: six pings 0.2 s apart (BSD ping's summary, see PingText).
    func measureLink(_ host: String) -> LinkQuality? {
        guard PingText.validHost(host) else { return nil }
        let r = ProcessRunner.run(AgentRuntime.ping, PingText.measureArgs(host), env: [:], timeout: 6)
        return r.code == 124 || r.code == 127 ? nil : PingText.parse(Text.utf8(r.out))
    }

    /// KiteOS ping_once: one ping, its round trip in ms, or nil.
    func pingOnce(_ host: String) -> Int? {
        guard PingText.validHost(host) else { return nil }
        let r = ProcessRunner.run(AgentRuntime.ping, PingText.onceArgs(host), env: [:], timeout: 4)
        guard r.code != 124 && r.code != 127, let q = PingText.parse(Text.utf8(r.out)) else { return nil }
        return Int(q.rtt.rounded())
    }

    /// Opens a file with the Mac's default app for it (KiteOS Gio.AppInfo.launch_default_for_uri).
    @MainActor func openWithDefaultApp(_ path: String) -> Bool {
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
    }
}
