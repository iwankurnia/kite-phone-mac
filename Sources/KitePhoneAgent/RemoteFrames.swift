// The app frames for the agent when every phone app window lives in a window app of its own (Launchers): each
// open() starts (or finds) the app's KitePhoneWindow helper, which says FrameHello on the agent's socket; the
// returned AppFrame is a stand-in whose calls and callbacks travel over that line (Core's FrameWire). The helper
// shows the very window StreamFrames shows in this app; only the window moves, everything else (the agent, sound,
// notifications, clipboard) stays here.
//
// A helper started by the person (Launchpad, Spotlight, a Dock pin) says hello with no window asked for: the agent
// is asked to open its app as if it had been chosen in the Phone window, and the frame it opens finds the helper
// waiting. Without the helper program (a `swift run` without it) the windows stay in this app (LOCAL).
import AppKit
import Foundation
import KitePhoneCore

/// One helper's line, on the socket server's reader thread for reading; written from the main thread.
final class FrameChannel: @unchecked Sendable {
    let fd: Int32
    let appId: String
    let phoneId: String
    let package: String
    private let lock = NSLock()
    private var gone = false
    /// The frame it shows (main thread only).
    weak var frame: RemoteFrame?
    /// Waiting for the agent to open its app (main thread only).
    var waitTimer: Timer?

    init(fd: Int32, appId: String, phoneId: String, package: String) {
        self.fd = fd; self.appId = appId; self.phoneId = phoneId; self.package = package
    }

    var isGone: Bool { lock.lock(); defer { lock.unlock() }; return gone }

    @discardableResult
    func send(_ c: FrameWire.Command) -> Bool { sendLine(FrameWire.encode(c)) }

    @discardableResult
    func sendLine(_ text: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if gone { return false }
        return UnixSocket.writeAll(fd, text + "\n")
    }

    /// The reader has finished: the socket is closed here, and nothing is written to its number again.
    func closeSocket() {
        lock.lock(); defer { lock.unlock() }
        if gone { return }
        gone = true
        close(fd)
    }
}

@MainActor
public final class RemoteFrames: AppFrames {
    /// A helper that does not say hello within this long did not start (it ends like a stream that never showed).
    nonisolated static let helloWait: TimeInterval = 15
    /// A helper started by the person waits this long for the agent's window (the agent's own launch wait, and
    /// the measuring over Wi-Fi) before it is told to quit.
    nonisolated static let unclaimedWait: TimeInterval = Agent.launchWait + 5

    let launchers: Launchers?
    let local: AppFrames
    weak var agent: Agent?
    /// Open stand-ins by app id.
    private var frames: [String: RemoteFrame] = [:]
    /// Helpers that said hello with no window asked for, by app id.
    private var unclaimed: [String: FrameChannel] = [:]
    /// Tests: called instead of NSWorkspace with the bundle's path and id.
    var startHelper: (@MainActor (_ path: String, _ bundleId: String) -> Void)?

    public init(launchers: Launchers?, local: AppFrames) {
        self.launchers = launchers
        self.local = local
    }

    public func screen() -> ScreenInfo { local.screen() }

    public func open(_ request: StreamRequest) -> AppFrame {
        guard launchers != nil else { return local.open(request) }
        frames[request.appId]?.detach()
        let frame = RemoteFrame(request: request, owner: self)
        frames[request.appId] = frame
        if let channel = unclaimed.removeValue(forKey: request.appId), !channel.isGone {
            Log.write("window", "\(request.appId): the window app is waiting; opening there")
            attach(frame, channel)
        } else {
            launch(frame)
        }
        return frame
    }

    // ------------------------------------------------------------------ helpers

    /// The helper for FRAME's app is made sure of, then started (activated); it says hello within helloWait.
    func launch(_ frame: RemoteFrame) {
        guard let launchers, let agent else { return }
        let r = frame.request
        let package = r.package ?? Streaming.screen
        Log.write("window", "\(r.appId): starting its window app")
        frame.startHelloTimer()
        let token = frame.newLaunch()
        let fallback = LauncherApp(package: package, label: package == Streaming.screen ? Launchers.screenLabel : r.title,
                                   iconPng: r.iconPng, iconStamp: "")
        launchers.ensure(phones: agent.launcherSnapshot(), phoneId: r.phoneId, package: package, fallback: fallback) { [weak self, weak frame] path in
            // (a helper that said hello meanwhile, or a newer launch, has this one's place)
            guard let self, let frame, frame.waitingForHelper, frame.launchToken == token else { return }
            guard let path else {
                frame.helperFailed("The window app could not be made.")
                return
            }
            self.openHelper(path, frame)
        }
    }

    private func openHelper(_ path: String, _ frame: RemoteFrame) {
        let bid = Launchers.bundleId(phoneId: frame.request.phoneId, package: frame.request.package ?? Streaming.screen)
        if let startHelper {
            startHelper(path, bid)
            return
        }
        // macOS 14's polite activation: this app (the person just clicked in it) gives way to the window app
        NSApp?.yieldActivation(toApplicationWithBundleIdentifier: bid)
        let url = URL(fileURLWithPath: path)
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        config.addsToRecentItems = false
        // one still quitting (its window was just closed, e.g. Fit) would only be brought forward: a new one
        config.createsNewApplicationInstance = !NSRunningApplication.runningApplications(withBundleIdentifier: bid).isEmpty
        let appId = frame.request.appId
        NSWorkspace.shared.openApplication(at: url, configuration: config) { _, error in
            if let error { Log.write("window", "\(appId): the window app would not start: \(error.localizedDescription)") }
        }
    }

    /// A helper said hello (on the main thread).
    func hello(_ channel: FrameChannel) {
        guard channel.sendLine(FrameWire.helloAccepted) else { return }
        let appId = channel.appId
        if let frame = frames[appId], frame.waitingForHelper {
            attach(frame, channel)
            return
        }
        if let frame = frames[appId], frame.isOpen {
            // a second copy (started by the person while the first was starting): the first one has the window
            Log.write("window", "\(appId): a second window app; it quits")
            channel.send(.activate)
            frame.activate()
            channel.send(.quit)
            return
        }
        guard let agent, launchers != nil else {
            channel.send(.quit)
            return
        }
        // started by the person: the agent opens the app as if it had been chosen in the Phone window
        Log.write("window", "\(appId): started from the Mac; asking the agent to open it")
        unclaimed.removeValue(forKey: appId)?.send(.quit)
        unclaimed[appId] = channel
        channel.waitTimer = Timer.scheduledTimer(withTimeInterval: Self.unclaimedWait, repeats: false) { [weak self, weak channel] _ in
            MainActor.assumeIsolated {
                guard let self, let channel, self.unclaimed[appId] === channel else { return }
                self.unclaimed[appId] = nil
                Log.write("window", "\(appId): no window was opened; the window app quits")
                channel.send(.quit)
            }
        }
        let phoneId = channel.phoneId, package = channel.package
        Task { @MainActor [weak self, weak channel] in
            do {
                if package == Streaming.screen {
                    try await agent.mirrorScreen(phoneId: phoneId)
                } else {
                    try await agent.launchApp(phoneId: phoneId, package: package)
                }
            } catch {
                let message = (error as? PhoneError)?.message ?? error.localizedDescription
                Log.write("window", "\(appId): the agent could not open it: \(message)")
                agent.say("error", message, notify: true)
                guard let self, let channel, self.unclaimed[appId] === channel else { return }
                self.unclaimed[appId] = nil
                channel.waitTimer?.invalidate()
                channel.send(.quit)
            }
        }
    }

    /// A line from a helper.
    func event(_ channel: FrameChannel, _ e: FrameWire.Event) {
        channel.frame?.received(e)
    }

    /// A helper's line ended (it quit, or was made to).
    func dropped(_ channel: FrameChannel) {
        channel.waitTimer?.invalidate()
        if unclaimed[channel.appId] === channel { unclaimed[channel.appId] = nil }
        channel.frame?.helperGone(channel)
    }

    private func attach(_ frame: RemoteFrame, _ channel: FrameChannel) {
        channel.waitTimer?.invalidate()
        channel.waitTimer = nil
        frame.attach(channel)
    }

    func forget(_ frame: RemoteFrame) {
        if frames[frame.appId] === frame { frames[frame.appId] = nil }
    }
}

/// The agent's AppFrame for a window in a helper.
@MainActor
final class RemoteFrame: AppFrame {
    private(set) var request: StreamRequest
    private weak var owner: RemoteFrames?
    private var channel: FrameChannel?
    private var closed = false
    private var started = false
    private var helloTimer: Timer?
    private(set) var launchToken = 0
    /// The Dock badge as last set (sent again when a window app connects).
    private(set) var badge = ""

    func newLaunch() -> Int {
        launchToken += 1
        return launchToken
    }

    var onStarted: (@MainActor () -> Void)?
    var onFps: (@MainActor (Int) -> Void)?
    var onEnded: (@MainActor (StreamEnd) -> Void)?
    var onFitPressed: (@MainActor () -> Void)?
    var onQualityChosen: (@MainActor (Int) -> Void)?
    var onDisplayId: (@MainActor (Int) -> Void)?

    init(request: StreamRequest, owner: RemoteFrames) {
        self.request = request
        self.owner = owner
    }

    var appId: String { request.appId }
    var isOpen: Bool { !closed }
    var waitingForHelper: Bool { !closed && channel == nil }
    private var bundleId: String { Launchers.bundleId(phoneId: request.phoneId, package: request.package ?? Streaming.screen) }

    func activate() {
        guard !closed, let channel else { return }
        // macOS 14's polite activation: this app (if in front) gives way, the helper takes it
        NSApp?.yieldActivation(toApplicationWithBundleIdentifier: bundleId)
        channel.send(.activate)
    }

    func close() {
        guard !closed else { return }
        closed = true
        helloTimer?.invalidate(); helloTimer = nil
        channel?.send(.close)
        channel?.frame = nil
        channel = nil
        owner?.forget(self)
    }

    func restart(_ request: StreamRequest) {
        guard !closed else { return }
        self.request = request
        started = false
        if let channel {
            channel.send(.restart(request))
        } else {
            owner?.launch(self)
        }
    }

    func setFit(_ fitIsPhone: Bool) {
        request.fitIsPhone = fitIsPhone
        channel?.send(.setFit(fitIsPhone))
    }

    func showQualityMenu() {
        guard !closed, let channel else { return }
        NSApp?.yieldActivation(toApplicationWithBundleIdentifier: bundleId)
        channel.send(.qualityMenu)
    }

    func setBadge(_ text: String) {
        guard !closed, text != badge else { return }
        badge = text
        channel?.send(.badge(text))
    }

    /// The agent opened another window for this app: this one is no longer its.
    func detach() {
        onStarted = nil; onFps = nil; onEnded = nil; onFitPressed = nil; onQualityChosen = nil; onDisplayId = nil
        close()
    }

    // ------------------------------------------------------------------ the helper

    func startHelloTimer() {
        helloTimer?.invalidate()
        helloTimer = Timer.scheduledTimer(withTimeInterval: RemoteFrames.helloWait, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.waitingForHelper else { return }
                self.helloTimer = nil
                Log.write("window", "\(self.appId): the window app did not say hello within \(Int(RemoteFrames.helloWait)) s")
                self.onEnded?(.ended(log: "The window app did not start.", started: false))
            }
        }
    }

    func helperFailed(_ why: String) {
        helloTimer?.invalidate(); helloTimer = nil
        Log.write("window", "\(appId): \(why)")
        onEnded?(.ended(log: why, started: false))
    }

    func attach(_ channel: FrameChannel) {
        helloTimer?.invalidate(); helloTimer = nil
        launchToken += 1                         // a launch still on its way is not wanted now
        self.channel = channel
        channel.frame = self
        Log.write("window", "\(appId): window app connected")
        NSApp?.yieldActivation(toApplicationWithBundleIdentifier: bundleId)
        channel.send(.open(request))
        if !badge.isEmpty { channel.send(.badge(badge)) }
    }

    func received(_ e: FrameWire.Event) {
        guard !closed else { return }
        switch e {
        case .started:
            started = true
            onStarted?()
        case .fps(let n): onFps?(n)
        case .fitPressed: onFitPressed?()
        case .quality(let n): onQualityChosen?(n)
        case .displayId(let n): onDisplayId?(n)
        case .ended(.closedByUser):
            closed = true
            channel?.frame = nil
            channel = nil
            owner?.forget(self)
            onEnded?(.closedByUser)
        case .ended(let end):
            started = false
            onEnded?(end)
        }
    }

    func helperGone(_ gone: FrameChannel) {
        guard channel === gone else { return }
        channel = nil
        guard !closed else { return }
        if started {
            // quit while showing the app (Force Quit, a crash): as if the window were closed
            Log.write("window", "\(appId): the window app went while streaming")
            closed = true
            owner?.forget(self)
            onEnded?(.closedByUser)
        } else {
            Log.write("window", "\(appId): the window app went before the picture")
            onEnded?(.ended(log: "The window app quit.", started: false))
        }
    }
}
