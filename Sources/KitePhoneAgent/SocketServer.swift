// The resident app's door for the CLI (KiteOS: org.kiteos.Phone1 on the session bus; Windows Agent/PipeServer.cs).
// A Unix socket only this user may open (Paths.socketPath, 0600); one JSON object a line each way:
//   {"method":"LaunchApp","args":["id","pkg"]}  ->  {"ok":true,"result":...}
//                                               or  {"ok":false,"error":{"name":"NotConnected","message":"..."}}
// Calls run on the main actor, as the agent expects. Nothing polls: the listener waits in poll(2) on the socket and
// a pipe that stop() writes to.
import AppKit
import Foundation
import KitePhoneCore

@MainActor
public final class SocketServer {
    private let agent: Agent
    private let path: String
    private var listenFd: Int32 = -1
    private var wakeRead: Int32 = -1
    private var wakeWrite: Int32 = -1
    private let connections = Locked(Set<Int32>())
    private let stopped = Locked(false)

    /// `KitePhone show` (or a second start of the app): the composition root shows the Phone window.
    public var onShowPhoneWindow: (() -> Void)?
    /// `KitePhone quit`, or after "Remove from this Mac" over the socket: the app should quit (after the agent's
    /// shutdown). When nil, the agent is shut down and NSApp is asked to terminate.
    public var onQuit: (() -> Void)?

    public convenience init(agent: Agent) { self.init(agent: agent, path: agent.places.socketPath) }

    init(agent: Agent, path: String) {
        self.agent = agent
        self.path = path
    }

    /// Starts listening. False when another instance listens already (it owns the socket) or it could not be made.
    @discardableResult
    public func start() -> Bool {
        if listenFd >= 0 { return true }
        let folder = Files.parent(path)
        if !Files.isDir(folder) {
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true,
                                                     attributes: [.posixPermissions: 0o700])
        }
        guard let fd = UnixSocket.listen(path) else { return false }
        var pipeFds: [Int32] = [0, 0]
        guard pipe(&pipeFds) == 0 else {
            close(fd)
            return false
        }
        listenFd = fd
        wakeRead = pipeFds[0]
        wakeWrite = pipeFds[1]
        stopped.value = false
        let wake = wakeRead
        Thread.detachNewThread { [self] in acceptLoop(fd, wake) }
        return true
    }

    public func stop() {
        guard listenFd >= 0 else { return }
        stopped.value = true
        _ = UnixSocket.writeAll(wakeWrite, "x")
        for c in connections.value { shutdown(c, SHUT_RDWR) }
        close(wakeWrite)
        wakeWrite = -1
        listenFd = -1
        unlink(path)
    }

    private nonisolated func acceptLoop(_ fd: Int32, _ wake: Int32) {
        defer {
            close(fd)
            close(wake)
        }
        while !stopped.value {
            var fds = [pollfd(fd: fd, events: Int16(POLLIN), revents: 0), pollfd(fd: wake, events: Int16(POLLIN), revents: 0)]
            let r = poll(&fds, 2, -1)
            if r < 0 {
                if errno == EINTR { continue }
                return
            }
            if fds[1].revents != 0 || stopped.value { return }
            if fds[0].revents & Int16(POLLIN) == 0 { continue }
            let conn = accept(fd, nil, nil)
            if conn < 0 { continue }
            var one: Int32 = 1
            setsockopt(conn, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
            connections.with { _ = $0.insert(conn) }
            Thread.detachNewThread { [self] in serve(conn) }
        }
    }

    private nonisolated func serve(_ conn: Int32) {
        var handedToFrame = false
        defer {
            connections.with { _ = $0.remove(conn) }
            if !handedToFrame { close(conn) }
        }
        let reader = LineReader(conn)
        while !stopped.value, let line = reader.next() {
            if let hello = SocketServer.frameHello(line) {
                handedToFrame = true
                serveFrame(conn, reader, hello)
                return
            }
            let answer = Locked<(reply: String, quit: Bool)>(("", false))
            let done = DispatchSemaphore(value: 0)
            Task { @MainActor [self] in
                answer.value = await respond(line)
                done.signal()
            }
            done.wait()
            if !UnixSocket.writeAll(conn, answer.value.reply + "\n") { return }
            if answer.value.quit {
                DispatchQueue.main.async { MainActor.assumeIsolated { self.requestQuit() } }
            }
        }
    }

    /// A window app's hello (FrameWire): its app id, phone and package; nil for any other request.
    nonisolated static func frameHello(_ line: String) -> (appId: String, phoneId: String, package: String)? {
        guard line.contains(FrameWire.hello), let doc = JSONValue.parse(line), doc["method"]?.string == FrameWire.hello
        else { return nil }
        let a = doc["args"]?.array ?? []
        let appId = a.count > 0 ? a[0].string ?? "" : ""
        let phoneId = a.count > 1 ? a[1].string ?? "" : ""
        let package = a.count > 2 ? a[2].string ?? "" : ""
        return (appId, phoneId, package)
    }

    /// The line of a window app (RemoteFrames): no longer request and answer, but its frame's messages both ways
    /// for as long as it runs. Read here; handled on the main thread in order; written from the main thread.
    private nonisolated func serveFrame(_ conn: Int32, _ reader: LineReader,
                                        _ hello: (appId: String, phoneId: String, package: String)) {
        let channel = FrameChannel(fd: conn, appId: hello.appId, phoneId: hello.phoneId, package: hello.package)
        let valid = Names.validId(hello.phoneId) && (hello.package == Streaming.screen || Names.validPackage(hello.package))
            && hello.appId == Paths.appIdFor(hello.phoneId, hello.package)
        DispatchQueue.main.async { [self] in
            MainActor.assumeIsolated {
                guard valid, let remote = agent.frames as? RemoteFrames else {
                    Log.write("window", "a window app said hello for \(hello.appId) and was turned away")
                    channel.sendLine(SocketServer.error("BadRequest", "Not a window this app shows."))
                    channel.send(.quit)
                    return
                }
                remote.hello(channel)
            }
        }
        while !stopped.value, let line = reader.next() {
            guard let e = FrameWire.decodeEvent(line) else { continue }
            DispatchQueue.main.async { [self] in
                MainActor.assumeIsolated { (agent.frames as? RemoteFrames)?.event(channel, e) }
            }
        }
        // closed here, under the channel's lock, so the main thread never writes to a number used again
        connections.with { _ = $0.remove(conn) }
        channel.closeSocket()
        DispatchQueue.main.async { [self] in
            MainActor.assumeIsolated { (agent.frames as? RemoteFrames)?.dropped(channel) }
        }
    }

    private func requestQuit() {
        if let onQuit {
            onQuit()
        } else {
            agent.shutdown()
            NSApp?.terminate(nil)
        }
    }

    /// One request line -> its reply line.
    func handle(_ line: String) async -> String { await respond(line).reply }

    /// One request line -> its reply, and whether the app should quit once it is sent.
    func respond(_ line: String) async -> (reply: String, quit: Bool) {
        guard let doc = JSONValue.parse(line), doc.object != nil, let method = doc["method"]?.string else {
            return (SocketServer.error("BadRequest", "A request is {\"method\": ..., \"args\": [...]}."), false)
        }
        let args = doc["args"]?.array ?? []
        do {
            let (result, quit) = try await call(method, args)
            return (JSONValue.object(JSONObject([("ok", .bool(true)), ("result", result)])).text(), quit)
        } catch let e as PhoneError {
            return (SocketServer.error(e.name, e.message), false)
        } catch {
            return (SocketServer.error("Failed", "\(type(of: error)): \(error.localizedDescription)"), false)
        }
    }

    static func error(_ name: String, _ message: String) -> String {
        JSONValue.object(JSONObject([("ok", .bool(false)), ("error", .object(JSONObject([
            ("name", .string(name)), ("message", .string(message)),
        ])))])).text()
    }

    private static func str(_ a: [JSONValue], _ i: Int, _ what: String) throws -> String {
        guard i < a.count, let s = a[i].string else { throw PhoneError("BadRequest", "Missing \(what).") }
        return s
    }

    private static func int(_ a: [JSONValue], _ i: Int, _ what: String) throws -> Int {
        guard i < a.count, let d = a[i].number, d.isFinite, abs(d) < 1e9 else { throw PhoneError("BadRequest", "Missing \(what).") }
        return Int(d)
    }

    /// Settings' "Picture quality": a number or its text ("80"); "auto" or 0 for Automatic.
    static func quality(_ a: [JSONValue], _ i: Int) throws -> Int {
        if i < a.count {
            if let d = a[i].number, d.isFinite, abs(d) < 1000 { return Int(d) }
            if let s = a[i].string { return s == "auto" ? 0 : (Int(s) ?? -1) }
        }
        throw PhoneError("BadSetting", "Picture quality is 0 (automatic) or a step.")
    }

    private static func bool(_ a: [JSONValue], _ i: Int) throws -> Bool {
        if i < a.count {
            if let b = a[i].bool { return b }
            if let s = a[i].string, s == "true" || s == "false" { return s == "true" }
        }
        throw PhoneError("BadSetting", "A setting is true or false.")
    }

    /// What `KitePhone keys` prints (Core's PhoneKeymap).
    static let keysText = """
        In a phone app's window every key goes to the app as typed, except:
          ↑ / ↓      one mouse-wheel step (next or previous video, scrolling); held, it repeats
          ⌥↑ / ⌥↓    the arrow keys themselves (a cursor in a text field)
          ⌘[         Android Back (the title bar has a Back button too)
          ⌘W         closes the window
          ⌘C ⌘V ⌘X ⌘A  the phone's own copy, paste, cut and select all
        Other ⌘ shortcuts are the Mac's.

        Mapped keys (per app; the title bar's keyboard button has Edit Keys… and the switch):
          ⌃⌘K        mapped keys on or off (remembered per app)
          a mapped key (without ⌘, ⌃ or ⌥) plays its tap, swipe, hold, joystick or macro instead
          TikTok, Instagram, YouTube: ↓ next video, ↑ previous, Space play/pause, ← / → double tap left / right

        """

    private func call(_ method: String, _ a: [JSONValue]) async throws -> (JSONValue, Bool) {
        typealias S = SocketServer
        let agent = self.agent
        switch method {
        case "GetState": return (JSONValue.from(agent.state), false)
        case "Ping": agent.ping()
        case "Show":
            agent.ping()
            onShowPhoneWindow?()
        case "Notify": agent.notifier.notify(try S.str(a, 0, "text"))
        case "StartPairing": return (.string(try await agent.startPairing()), false)
        case "CancelPairing": agent.cancelPairing()
        case "PairWithCode": try await agent.pairWithCode(address: try S.str(a, 0, "address"), code: try S.str(a, 1, "code"))
        case "ConnectAddress": try await agent.connectAddress(try S.str(a, 0, "address"))
        case "ListApps":
            let phone = try S.str(a, 0, "phone")
            try agent.needPhone(phone)
            return (JSONValue.from(agent.listApps(phoneId: phone)), false)
        case "RefreshApps": try agent.refreshAppsChecked(try S.str(a, 0, "phone"))
        case "LaunchApp": try await agent.launchApp(phoneId: try S.str(a, 0, "phone"), package: try S.str(a, 1, "package"))
        case "CloseApp": agent.closeApp(phoneId: try S.str(a, 0, "phone"), package: try S.str(a, 1, "package"))
        case "Forget": try agent.forgetChecked(try S.str(a, 0, "phone"))
        case "Disconnect": try agent.disconnectChecked(try S.str(a, 0, "phone"))
        case "SetSetting":
            let name = try S.str(a, 0, "name")
            if name == "quality" {
                try agent.setQuality(try S.quality(a, 1))
            } else {
                try agent.setSetting(name, try S.bool(a, 1))
            }
        case "Keys": return (.string(S.keysText), false)
        case "GetPhoneStatus":
            guard let st = try agent.getPhoneStatus(try S.str(a, 0, "phone")) else { return (.null, false) }
            return (JSONValue.from(st), false)
        case "Reconnect": try agent.reconnectChecked(try S.str(a, 0, "phone"))
        case "RestartConnection": agent.restartConnection()
        case "SwitchToWifi": try await agent.switchToWifi(phoneId: try S.str(a, 0, "phone"))
        case "MirrorScreen": try await agent.mirrorScreen(phoneId: try S.str(a, 0, "phone"))
        case "MediaKey": try agent.mediaKeyChecked(try S.str(a, 0, "phone"), try S.str(a, 1, "key"))
        case "ToggleFit": return (.string(try agent.toggleFitChecked(try S.str(a, 0, "phone"), try S.str(a, 1, "package"))), false)
        case "QualityMenu": try agent.qualityMenuChecked(try S.str(a, 0, "phone"), try S.str(a, 1, "package"))
        case "SetRinger": try agent.setRingerChecked(try S.str(a, 0, "phone"), try S.str(a, 1, "mode"))
        case "SetVolume": try agent.setVolumeChecked(try S.str(a, 0, "phone"), try S.int(a, 1, "level"))
        case "SetActivePhone": try agent.setActivePhoneChecked(try S.str(a, 0, "phone"))
        case "Quit":
            // as the menu's Quit: the agent stops (windows closed, adb's server stopped) once this answer is sent
            return (.null, true)
        case "RemoveFromThisMac":
            await agent.removeFromThisMac(keepPairings: a.isEmpty ? false : try S.bool(a, 0))
            return (.null, true)    // nothing is left to run for: quit once this answer is on its way
        default:
            throw PhoneError("BadRequest", "No method called \(method).")
        }
        return (.null, false)
    }
}
