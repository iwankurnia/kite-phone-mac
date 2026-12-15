// A fake adb and a runtime that runs everything at once, in order (KiteOS tests: FakeAdb, Inline, idle patched;
// Windows tests/Fakes.cs and WinFakes.cs), and stand-ins for the other parts' seams (frames, notifier, clipboard,
// power, login item). They record what they were asked and show nothing; no process is started, nothing is written
// outside the rig's temporary home.
import Foundation
import KitePhoneCore
@testable import KitePhoneAgent

enum Fixture {
    static func text(_ name: String) -> String {
        guard let base = Bundle.module.url(forResource: "Fixtures", withExtension: nil),
              let t = try? String(contentsOf: base.appendingPathComponent(name), encoding: .utf8) else {
            return ""
        }
        return t
    }
}

/// Temporary homes, short enough for a Unix socket path (104 bytes).
enum Temp {
    static let root: String = {
        let tmp = NSTemporaryDirectory()
        // folders of earlier runs that have finished (a failed expectation skips a test's own clean-up)
        for old in (try? FileManager.default.contentsOfDirectory(atPath: tmp)) ?? [] where old.hasPrefix("kpa-") {
            if let pid = Int32(old.dropFirst(4)), pid != getpid(), kill(pid, 0) != 0 {
                try? FileManager.default.removeItem(atPath: (tmp as NSString).appendingPathComponent(old))
            }
        }
        let r = (tmp as NSString).appendingPathComponent("kpa-\(getpid())")
        try? FileManager.default.createDirectory(atPath: r, withIntermediateDirectories: true)
        // a safety net: Core's Paths, if anything touched it, would be under here too
        setenv("KITE_PHONE_HOME", r, 0)
        return r
    }()

    static func dir() -> String {
        let p = (root as NSString).appendingPathComponent(String(UUID().uuidString.prefix(8)).lowercased())
        try? FileManager.default.createDirectory(atPath: p, withIntermediateDirectories: true)
        return p
    }
}

final class FakeAdb: AdbRunner, @unchecked Sendable {
    private let lock = NSLock()
    let path = "/fake/adb"
    let env = ["ANDROID_ADB_SERVER_PORT": "5039"]
    private var _calls: [String] = []
    /// serial -> (serialno, model, android, device name), as KiteOS's FakeAdb.props.
    var props: [String: [String]] = [:]
    var mdnsList: [MdnsService] = []
    var pairAnswer: String?
    var connected: [String] = []
    /// Answers by the start of the joined arguments ("shell pm path" -> ...).
    var answers: [String: AdbResult] = [:]
    var reads: [String: Data] = [:]
    /// Folders `test -d` says are folders.
    var folders: Set<String> = []

    var calls: [String] { lock.lock(); defer { lock.unlock() }; return _calls }

    func run(_ args: [String], serial: String?, timeout: Double, binary: Bool, cancel: CancelFlag?) -> AdbResult {
        let joined = args.joined(separator: " ")
        lock.lock()
        _calls.append((serial.map { $0 + "|" } ?? "") + joined)
        lock.unlock()
        if args[0] == "shell" && args.count > 1 && args[1].contains("getprop ro.serialno") {
            if let serial, let p = props[serial] { return AdbResult(0, p.joined(separator: "\n") + "\n") }
            return AdbResult(1, "", "device offline")
        }
        if args[0] == "shell" && args.count > 1 && args[1].hasPrefix("test -d ") {
            let isDir = folders.contains { args[1].contains(Text.shellQuote($0) + " ") }
            return AdbResult(isDir ? 0 : 1, isDir ? "dir\n" : "")
        }
        if args[0] == "mdns" {
            return AdbResult(0, "List of discovered mdns services\n" +
                             mdnsList.map { "\($0.instance)\t\($0.type)\t\($0.address)\n" }.joined())
        }
        if args[0] == "pair" {
            return pairAnswer == nil ? AdbResult(1, "Failed: Wrong password")
                : AdbResult(0, "Successfully paired to \(args[1]) [guid=\(pairAnswer!)]")
        }
        if args[0] == "connect" {
            lock.lock()
            connected.append(args[1])
            lock.unlock()
            return AdbResult(0, "connected to " + args[1])
        }
        if args[0] == "exec-out" && args.count >= 5 && args[1] == "content" && args[3] == "--uri" {
            if let data = reads[args[4]] { return AdbResult(0, "", "", data) }
            return AdbResult(1, "", "no provider")
        }
        if args[0] == "pull" {
            if folders.contains(args[1]) {
                try? FileManager.default.createDirectory(atPath: args[2], withIntermediateDirectories: true)
                try? Data("x".utf8).write(to: URL(fileURLWithPath: args[2] + "/inside.txt"))
            } else {
                try? Data("pulled \(args[1])".utf8).write(to: URL(fileURLWithPath: args[2]))
            }
            return AdbResult(0, "1 file pulled")
        }
        for (start, answer) in answers.sorted(by: { $0.key.count > $1.key.count }) where joined.hasPrefix(start) {
            return answer
        }
        return AdbResult(0, "")
    }

    func called(_ part: String) -> Bool { calls.contains { $0.contains(part) } }
}

final class FakeChild: ChildProcess, @unchecked Sendable {
    let spec: ChildSpec
    let id: Int32
    var stopped = false
    var written: [String] = []
    private let onLine: (@MainActor (String) -> Void)?
    private let onExit: (@MainActor (Int32) -> Void)?

    init(_ spec: ChildSpec, _ onLine: (@MainActor (String) -> Void)?, _ onExit: (@MainActor (Int32) -> Void)?, _ id: Int32) {
        self.spec = spec; self.onLine = onLine; self.onExit = onExit; self.id = id
    }

    func stop() { stopped = true }

    func write(_ text: String) -> Bool {
        written.append(text)
        return true
    }

    @MainActor func line(_ l: String) { onLine?(l) }
    @MainActor func end(_ code: Int32) { onExit?(code) }
    var args: String { spec.args.joined(separator: " ") }
}

final class FakeRuntime: AgentRuntime, @unchecked Sendable {
    private let clock = Locked(1000.0)
    @MainActor var timers: [(id: Int, seconds: Double, tick: @MainActor () -> Bool)] = []
    @MainActor var children: [FakeChild] = []
    var toolOutput = ""
    var quality: LinkQuality?
    @MainActor var opened: [String] = []
    @MainActor private var next = 0

    var clockValue: Double {
        get { clock.value }
        set { clock.value = newValue }
    }

    override func post(_ action: @escaping @MainActor @Sendable () -> Void) { MainActor.assumeIsolated { action() } }
    override func background(_ work: @escaping @Sendable () -> Void) { work() }
    override var now: Double { clock.value }
    override func sleep(_ seconds: Double) { clock.with { $0 += seconds } }
    override func wait(_ flag: CancelFlag, _ seconds: Double) { clock.with { $0 += seconds } }

    @MainActor override func after(_ seconds: Double, _ tick: @escaping @MainActor () -> Bool) -> Int {
        next += 1
        timers.append((next, seconds, tick))
        return next
    }

    @MainActor override func cancel(_ id: Int) { timers.removeAll { $0.id == id } }

    /// Runs the timers of SECONDS once (those that return true stay).
    @MainActor @discardableResult
    func fire(_ seconds: Double) -> Int {
        let due = timers.filter { abs($0.seconds - seconds) < 1e-9 }
        for t in due where timers.contains(where: { $0.id == t.id }) {
            if !t.tick() { timers.removeAll { $0.id == t.id } }
        }
        return due.count
    }

    @MainActor override func spawn(_ spec: ChildSpec, onLine: (@MainActor (String) -> Void)?,
                                   onExit: (@MainActor (Int32) -> Void)?) throws -> ChildProcess {
        let c = FakeChild(spec, onLine, onExit, Int32(9000 + children.count))
        children.append(c)
        return c
    }

    override func runTool(_ file: String, _ args: [String], _ env: [String: String], _ timeout: Double) -> RunResult {
        RunResult(code: 0, out: Data(toolOutput.utf8), err: "")
    }

    override func measureLink(_ host: String) -> LinkQuality? { quality }
    override func pingOnce(_ host: String) -> Int? { 7 }

    @MainActor override func openWithDefaultApp(_ path: String) -> Bool {
        opened.append(path)
        return true
    }

    @MainActor func running(_ part: String) -> [FakeChild] { children.filter { !$0.stopped && $0.args.contains(part) } }
}

@MainActor
final class FakeFrame: AppFrame {
    let appId: String
    var request: StreamRequest
    var restarts: [StreamRequest] = []
    var activated = 0
    var closed = false
    var fit: Bool?
    var isOpen: Bool { !closed }
    var onStarted: (@MainActor () -> Void)?
    var onFps: (@MainActor (Int) -> Void)?
    var onEnded: (@MainActor (StreamEnd) -> Void)?
    var onFitPressed: (@MainActor () -> Void)?
    var onQualityChosen: (@MainActor (Int) -> Void)?
    var onDisplayId: (@MainActor (Int) -> Void)?
    var qualityMenus = 0

    init(_ request: StreamRequest) {
        appId = request.appId
        self.request = request
    }

    func activate() { activated += 1 }
    func close() { closed = true }
    func restart(_ request: StreamRequest) {
        restarts.append(request)
        self.request = request
    }
    func setFit(_ fitIsPhone: Bool) { fit = fitIsPhone }
    func showQualityMenu() { qualityMenus += 1 }
    /// The badges set, in order.
    var badges: [String] = []
    func setBadge(_ text: String) { badges.append(text) }

    func userCloses() {
        closed = true
        onEnded?(.closedByUser)
    }

    func ends(_ log: String = "", started: Bool = false) { onEnded?(.ended(log: log, started: started)) }
    func pressFit() { onFitPressed?() }
    func chooseQuality(_ q: Int) { onQualityChosen?(q) }
}

@MainActor
final class FakeFrames: AppFrames {
    var opened: [StreamRequest] = []
    var frames: [FakeFrame] = []
    var screenInfo = ScreenInfo(width: 1512, height: 944, scale: 2)

    func open(_ request: StreamRequest) -> AppFrame {
        opened.append(request)
        let f = FakeFrame(request)
        frames.append(f)
        return f
    }

    func screen() -> ScreenInfo { screenInfo }
}

@MainActor
final class FakeNotifier: Notifier {
    var toasts: [String] = []
    var notes: [String: (phone: String, title: String, text: String, buttons: Int, picture: String, quiet: Bool)] = [:]
    /// Every show, in order (a key shown again is listed again).
    var shown: [String] = []
    var onActivated: (@MainActor (String) -> Void)?
    var onButton: (@MainActor (String, Int) -> Void)?
    var onDismissed: (@MainActor (String) -> Void)?

    func notify(_ text: String) { toasts.append(text) }
    func showPhoneNotification(key: String, phoneId: String, package: String, app: String, title: String, text: String,
                               iconPng: String, picturePng: String, buttons: [(index: Int, title: String)], quiet: Bool) {
        notes[key] = (phoneId, title, text, buttons.count, picturePng, quiet)
        shown.append(key)
    }
    func removePhoneNotification(key: String) { notes[key] = nil }
    func removeAllPhoneNotifications() { notes = [:] }
}

@MainActor
final class FakeClipboard: ClipboardHost {
    var watching = false
    var set: [String] = []
    var onCopied: (@MainActor (String) -> Void)?
    func start() { watching = true }
    func stop() { watching = false }
    func setText(_ text: String) { set.append(text) }
    func copy(_ text: String) { onCopied?(text) }
}

@MainActor
final class FakePower: PowerInfo {
    var mode = "balanced"
    var onChanged: (@MainActor () -> Void)?
    func change(_ m: String) {
        mode = m
        onChanged?()
    }
}

@MainActor
final class FakeLoginItem: LoginItem {
    var isOn = false
    var sets: [Bool] = []
    func set(_ on: Bool) {
        isOn = on
        sets.append(on)
    }
}

/// An agent with fakes all round, in a temporary home (KiteOS test make(); Windows Rig).
@MainActor
final class Rig {
    let adb = FakeAdb()
    let rt = FakeRuntime()
    let frames = FakeFrames()
    let notifier = FakeNotifier()
    let clipboard = FakeClipboard()
    let power = FakePower()
    let loginItem = FakeLoginItem()
    let places: Places
    let agent: Agent
    var messages: [(kind: String, text: String)] = []

    /// WRAP: the agent's frames made around the fake ones (RemoteFrames with FakeFrames as its local frames).
    init(_ before: ((Places) -> Void)? = nil, wrap: ((FakeFrames) -> AppFrames)? = nil) {
        places = Places(home: Temp.dir())
        before?(places)
        let tools = AgentTools(adb: "/fake/adb", scrcpy: "/fake/scrcpy", scrcpyServer: "/fake/scrcpy-server",
                               companionApk: "/fake/none.apk", installed: { true })
        agent = Agent(frames: wrap?(frames) ?? frames, notifier: notifier, clipboard: clipboard, power: power, loginItem: loginItem,
                      adb: adb, runtime: rt, places: places, tools: tools)
        agent.addMessageHandler { [weak self] kind, text in self?.messages.append((kind, text)) }
    }

    /// A rig with one phone connected over USB (serial AQ1, id aq1serial).
    static func connected(_ serial: String = "AQ1") -> Rig {
        let r = Rig()
        r.adb.props[serial] = ["AQ1SERIAL", "SH-M30", "17", ""]
        r.agent.onDevices([dev(serial)])
        return r
    }

    static func dev(_ serial: String, _ state: String = "device") -> Device {
        Device(serial, state, serial.contains(":") || serial.contains("._adb-tls-connect."))
    }

    var lastMessage: String { messages.last?.text ?? "" }

    deinit {
        let home = places.home
        try? FileManager.default.removeItem(atPath: home)
    }
}

/// Runs BODY expecting a PhoneError called NAME.
@MainActor
func phoneError(_ body: () async throws -> Void) async -> String? {
    do {
        try await body()
        return nil
    } catch let e as PhoneError {
        return e.name
    } catch {
        return "other"
    }
}
