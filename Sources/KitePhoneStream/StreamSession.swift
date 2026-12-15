// Our scrcpy client for one window: scrcpy 5.0.1's app/src/server.c run_server + demuxer.c + controller.c
// + receiver.c, on threads of its own (never the main thread):
//
//   1. adb push scrcpy-server (every time: the server deletes itself)  server.c push_server
//   2. adb forward tcp:<free port> localabstract:scrcpy_<scid>         sc_adb_tunnel_open (tunnel_forward)
//   3. adb shell CLASSPATH=... app_process / ...Server 5.0.1 k=v ...   execute_server
//   4. connect video (dummy byte), then control; forward removed       sc_server_connect_to
//   5. device name, codec id, session header, then packets             device_read_info, run_demuxer
//   6. after the video starts: screen off, start the app               scrcpy.c (control messages)
//
// The server's output (stdout and stderr) is the log handed back in StreamEnd.ended, with our own and adb's
// lines in scrcpy's words, so the agent's failure_reason reads it as it reads scrcpy's.
import AVFoundation
import Foundation
import KitePhoneCore

final class StreamSession: @unchecked Sendable {
    struct Callbacks {
        var onStarted: (@MainActor () -> Void)?
        var onFps: (@MainActor (Int) -> Void)?
        var onEnded: (@MainActor (_ log: String, _ started: Bool) -> Void)?
        var onDisplayId: (@MainActor (Int) -> Void)?
        /// The video frame's size in pixels (each session header).
        var onFrameSize: (@MainActor (Int, Int) -> Void)?
    }

    let request: StreamRequest
    private let output: VideoOutput
    private let callbacks: Callbacks
    private let lock = NSLock()
    private let controlQueue = DispatchQueue(label: "org.kiteos.Phone.stream.control", qos: .userInteractive)
    private let name: String

    // under lock
    private var stopped = false
    private var started = false
    private var serverRun: ToolRun?
    private var helperRun: ToolRun?
    private var videoSocket: TCPSocket?
    private var controlSocket: TCPSocket?
    private var forwardPort: UInt16?
    private var logLines: [String] = []
    private var pendingControl = 0
    private var frameWidth = 0
    private var frameHeight = 0
    private var needKey = false
    private var lastReset = Date.distantPast
    private let controlReaderDone = DispatchGroup()
    private var controlReaderStarted = false
    /// The app's display on the phone, from the server's "New display" line (BackCheck).
    private var displayId: Int?
    private var backChecking = false

    /// scrcpy's controller queue holds at most 60 droppable messages.
    static let controlQueueLimit = 60
    /// Connection attempts to the server behind the tunnel: 100 × 100 ms (server.c).
    static let connectAttempts = 100
    static let connectDelayMs: UInt32 = 100
    /// Server watchdog after the sockets close (server.c WATCHDOG_DELAY).
    static let watchdogSeconds = 1.0
    static let logLimit = 300

    init(request: StreamRequest, layer: AVSampleBufferDisplayLayer, callbacks: Callbacks) {
        self.request = request
        self.output = VideoOutput(layer: layer)
        self.callbacks = callbacks
        self.name = request.appId
    }

    // ------------------------------------------------------------------ public

    func start() {
        output.onFirstPicture = { [weak self] in self?.firstPicture() }
        let onFps = callbacks.onFps
        output.onFps = { [weak self] n in self?.main { onFps?(n) } }
        output.onDecoderFailed = { [weak self] in self?.decoderFailed() }
        let t = Thread { [self] in self.run() }
        t.name = "kitephone-stream \(name)"
        t.qualityOfService = .userInitiated
        t.start()
    }

    /// Ends the stream without telling (the window closed it or starts a new one).
    func stop() {
        lock.lock()
        guard !stopped else { lock.unlock(); return }
        stopped = true
        let sockets = [videoSocket, controlSocket]
        let helper = helperRun
        let server = serverRun
        lock.unlock()
        Log.write("stream", "\(name): stopping")
        output.stop()
        for s in sockets { s?.interrupt() }
        helper?.terminate()
        // the server ends when its sockets close; the reader thread waits for it and cleans up. Before the
        // sockets exist, the shell is ended here.
        if sockets.allSatisfy({ $0 == nil }) { server?.terminate() }
    }

    var isStopped: Bool {
        lock.lock(); defer { lock.unlock() }
        return stopped
    }

    /// The current frame size in pixels (0 × 0 until the first session header).
    var frameSize: (width: Int, height: Int) {
        lock.lock(); defer { lock.unlock() }
        return (frameWidth, frameHeight)
    }

    /// Queues a control message (controller.c sc_controller_push_msg): dropped before the control socket is
    /// up, and touch moves and scrolls dropped when 60 are already waiting.
    func send(_ msg: ControlMessage) {
        lock.lock()
        guard !stopped, let socket = controlSocket else { lock.unlock(); return }
        if msg.isDroppable && pendingControl >= Self.controlQueueLimit {
            lock.unlock()
            return
        }
        pendingControl += 1
        lock.unlock()
        let data = msg.serialized()
        controlQueue.async { [weak self] in
            let ok = socket.writeAll(data)
            guard let self else { return }
            self.lock.lock()
            self.pendingControl -= 1
            let stopped = self.stopped
            self.lock.unlock()
            if !ok && !stopped { Log.write("stream", "\(self.name): could not send \(msg.logDescription)") }
        }
    }

    /// BackCheck (KiteOS check_after_back), a moment after the last Back: the app gone from its display, it is started
    /// again, so the window never stays empty. One adb call, off the main thread; nothing when it cannot be told
    /// (the phone's own screen, the display not known yet, adb failed).
    func checkAfterBack() {
        guard let package = request.package, let again = BackCheck.startAgainMessage(request) else { return }
        lock.lock()
        let display = displayId
        let ready = !stopped && !backChecking && controlSocket != nil && display != nil
        if ready { backChecking = true }
        lock.unlock()
        guard ready, let display else { return }
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            defer { lock.lock(); backChecking = false; lock.unlock() }
            let res = ToolRun.run(request.adbPath, BackCheck.shellArgs(serial: request.serial),
                                  environment: request.adbEnvironment, timeout: BackCheck.timeout)
            let text = res.output.joined(separator: "\n")
            guard BackCheck.readable(status: res.status, output: text), !isStopped else { return }
            if !BackCheck.appShown(text, displayId: display, package: package) {
                Log.write("stream", "\(name): the app left its display after Back: started again")
                send(again)
            }
        }
    }

    // ------------------------------------------------------------------ the session thread

    private func run() {
        let r = request
        Log.write("stream", "\(name): opening on \(r.serial) (\(r.package ?? "screen"), \(r.videoCodec), " +
                  "\(r.maxFps) fps, \(r.videoBitRate) b/s, buffer \(r.videoBufferMs) ms, " +
                  (r.package != nil ? "display \(r.displayWidth)x\(r.displayHeight)/\(r.displayDpi)\(r.flex ? " flex" : "")"
                                    : "max size \(r.maxSize)") + ")")
        let scid = ServerArguments.randomScid()
        guard pushServer(scid: scid) else { return finish() }
        let socketName = ServerArguments.socketName(scid)
        guard let port = TCPSocket.freePort() else {
            addLog("ERROR: Could not find a free local port for the tunnel")
            return finish()
        }
        guard openForward(port: port, socketName: socketName) else { return finish() }
        guard startServer(scid: scid) else { return finish() }
        guard let video = connectVideo(port: port) else {
            if !isStopped && !serverEnded { addLog("ERROR: Could not connect to the server on the phone") }
            return finish()
        }
        guard let control = TCPSocket.connect(port: port) else {
            addLog("ERROR: Could not connect the control socket")
            video.close()
            return finish()
        }
        control.setNoDelay()
        lock.lock()
        let wasStopped = stopped
        videoSocket = video
        controlSocket = control
        lock.unlock()
        if wasStopped { video.interrupt(); control.interrupt() }
        removeForward()                         // the tunnel is not needed once connected

        // device meta (server.c device_read_info)
        video.setReceiveTimeout(10)
        guard let nameField = video.readExactly(StreamProtocol.deviceNameLength) else {
            if !isStopped { addLog("ERROR: Could not retrieve device information") }
            return finish()
        }
        Log.write("stream", "\(name): device \"\(StreamProtocol.deviceName(nameField))\"")
        video.setReceiveTimeout(0)

        // the video stream (demuxer.c run_demuxer)
        guard let idBytes = video.readExactly(4) else {
            if !isStopped { addLog("ERROR: Demuxer 'video': stream disabled due to connection error") }
            return finish()
        }
        let codec: VideoCodec
        switch StreamProtocol.codecId(StreamProtocol.be32(idBytes, 0)) {
        case .h264: codec = .h264
        case .h265: codec = .h265
        case .disabled:
            addLog("ERROR: Demuxer 'video': stream explicitly disabled by the device")
            return finish()
        case .configurationError:
            addLog("ERROR: Demuxer 'video': stream configuration error on the device")
            return finish()
        case let .unsupported(v):
            addLog("ERROR: Demuxer 'video': stream disabled due to unsupported codec 0x\(String(v, radix: 16))")
            return finish()
        }
        guard let first = video.readExactly(StreamProtocol.headerSize),
              case let .session(w, h, _)? = StreamProtocol.parseHeader(first), w > 0, h > 0 else {
            if !isStopped { addLog("ERROR: Unexpected packet (not a session header)") }
            return finish()
        }
        setFrameSize(Int(w), Int(h))
        startControlReader(control)

        // scrcpy.c: once everything is set up, turn the screen off, then start the app
        if r.screenOff { send(.setDisplayPower(on: false)) }
        do {
            if let start = try ServerArguments.startAppMessage(r) { send(start) }
        } catch {
            addLog("ERROR: \(error)")
        }

        let builder = SampleBuilder(codec: codec)
        var clock = FrameClock(bufferMs: r.videoBufferMs)
        frames: while true {
            guard let header = video.readExactly(StreamProtocol.headerSize),
                  let parsed = StreamProtocol.parseHeader(header) else { break frames }
            switch parsed {
            case let .session(w, h, resized):
                Log.write("stream", "\(name): new session \(w)x\(h)\(resized ? " (resized by us)" : "")")
                if w > 0 && h > 0 { setFrameSize(Int(w), Int(h)) }
                clock.reset()
            case let .media(pts, config, keyFrame, size):
                guard size > 0 else {
                    addLog("ERROR: Invalid packet length: 0")
                    break frames
                }
                guard let payload = video.readExactly(Int(size)) else { break frames }
                if takeNeedKey() { builder.waitingForKey = true }
                if config {
                    builder.config(payload)
                } else if let sample = builder.picture(payload, pts: pts, keyFrame: keyFrame) {
                    output.show(sample, after: clock.delay(pts: pts, now: ProcessInfo.processInfo.systemUptime))
                }
            }
        }
        Log.write("stream", "\(name): end of frames")
        finish()
    }

    // ------------------------------------------------------------------ steps

    /// adb push, every time (scrcpy server.c push_server): the server deletes its own file as it starts
    /// (CleanUp.unlinkSelf), so a file pushed for an earlier window is gone by the next one.
    private func pushServer(scid: UInt32) -> Bool {
        let r = request
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: r.serverPath, isDirectory: &isDir), !isDir.boolValue else {
            addLog("ERROR: '\(r.serverPath)' does not exist or is not a regular file")
            return false
        }
        guard !isStopped else { return false }
        return runHelper(["-s", r.serial, "push", r.serverPath, ServerArguments.devicePath(scid: scid)], what: "push the server")
    }

    private func openForward(port: UInt16, socketName: String) -> Bool {
        guard !isStopped else { return false }
        let ok = runHelper(["-s", request.serial, "forward", "tcp:\(port)", "localabstract:" + socketName],
                           what: "open the adb tunnel")
        if ok {
            lock.lock(); forwardPort = port; lock.unlock()
        }
        return ok
    }

    private func removeForward() {
        lock.lock()
        let port = forwardPort
        forwardPort = nil
        lock.unlock()
        guard let port else { return }
        let res = ToolRun.run(request.adbPath, ["-s", request.serial, "forward", "--remove", "tcp:\(port)"],
                              environment: request.adbEnvironment, timeout: 10)
        if res.status != 0 { Log.write("stream", "\(name): could not remove the forward tcp:\(port)") }
    }

    /// Runs one adb command; its output goes into the log when it fails.
    private func runHelper(_ args: [String], what: String) -> Bool {
        let run = ToolRun(path: request.adbPath, arguments: args, environment: request.adbEnvironment)
        lock.lock()
        if stopped { lock.unlock(); return false }
        helperRun = run
        lock.unlock()
        defer { lock.lock(); helperRun = nil; lock.unlock() }
        do {
            try run.start()
        } catch {
            addLog("ERROR: Could not execute \"\(request.adbPath)\": \(error.localizedDescription)")
            return false
        }
        if !run.wait(timeout: 60) {
            run.terminate()
            run.wait(timeout: 2)
            addLog("ERROR: Could not \(what): adb did not answer")
            return false
        }
        let status = run.process.terminationStatus
        if status != 0 {
            for line in run.output where !line.isEmpty { addLog(line) }
            if !isStopped { addLog("ERROR: Could not \(what) (adb exit code \(status))") }
            return false
        }
        return true
    }

    private var serverEnded: Bool {
        lock.lock(); defer { lock.unlock() }
        return serverRun.map { !$0.process.isRunning } ?? true
    }

    private func startServer(scid: UInt32) -> Bool {
        let args: [String]
        do {
            args = try ServerArguments.shellCommand(request, scid: scid)
        } catch {
            addLog("ERROR: \(error)")
            return false
        }
        Log.write("stream", "\(name): adb \(args.joined(separator: " "))")
        let run = ToolRun(path: request.adbPath, arguments: args, environment: request.adbEnvironment) { [weak self] line in
            self?.serverLine(line)
        }
        run.onExit = { [weak self, weak run] in
            // the server is gone: wake whatever waits on its sockets (server.c sc_server_on_terminated)
            guard let self else { return }
            Log.write("stream", "\(self.name): server ended (\(run?.process.terminationStatus ?? -1))")
            self.lock.lock()
            let sockets = [self.videoSocket, self.controlSocket]
            self.lock.unlock()
            for s in sockets { s?.interrupt() }
        }
        lock.lock()
        if stopped { lock.unlock(); return false }
        serverRun = run
        lock.unlock()
        do {
            try run.start()
        } catch {
            addLog("ERROR: Could not execute \"\(request.adbPath)\": \(error.localizedDescription)")
            lock.lock(); serverRun = nil; lock.unlock()
            return false
        }
        return true
    }

    private func serverLine(_ line: String) {
        addLog(line, quiet: true)
        if line.contains("ERROR") || line.contains("WARN") || line.contains("New display") || line.contains("Starting app") {
            Log.write("stream", "\(name): \(line)")
        }
        if let id = BackCheck.displayId(of: line) {
            lock.lock(); displayId = id; lock.unlock()
            let cb = callbacks.onDisplayId
            main { cb?(id) }
        }
    }

    /// connect_to_server: up to 100 attempts 100 ms apart, each one reading the dummy byte.
    private func connectVideo(port: UInt16) -> TCPSocket? {
        for attempt in 0..<Self.connectAttempts {
            if isStopped || serverEnded { return nil }
            if let s = TCPSocket.connect(port: port) {
                lock.lock()
                videoSocket = s                    // so stop() can wake the read
                let wasStopped = stopped
                lock.unlock()
                if wasStopped { s.close(); return nil }
                s.setReceiveTimeout(5)
                let byte = s.readExactly(1)
                lock.lock(); videoSocket = nil; lock.unlock()
                if byte != nil {
                    s.setReceiveTimeout(0)
                    Log.write("stream", "\(name): connected after \(attempt + 1) attempt(s)")
                    return s
                }
                s.close()
            }
            usleep(Self.connectDelayMs * 1000)
        }
        return nil
    }

    /// receiver.c: device messages on the control socket (only read so it never fills up).
    private func startControlReader(_ socket: TCPSocket) {
        lock.lock(); controlReaderStarted = true; lock.unlock()
        controlReaderDone.enter()
        let done = controlReaderDone
        let t = Thread { [weak self] in
            defer { done.leave() }
            var buffer: [UInt8] = []
            while let chunk = socket.readSome(max: 4096) {
                buffer += chunk
                var stop = false
                while !buffer.isEmpty {
                    switch DeviceMessage.parse(buffer) {
                    case let .message(msg, used):
                        buffer.removeFirst(used)
                        if let self {
                            switch msg {
                            case let .clipboard(text): Log.write("stream", "\(self.name): device clipboard (\(text.utf8.count) bytes)")
                            case let .ackClipboard(seq): Log.write("stream", "\(self.name): clipboard ack \(seq)")
                            case .uhidOutput: break
                            }
                        }
                        continue
                    case .incomplete:
                        break
                    case .invalid:
                        if let self { Log.write("stream", "\(self.name): unknown device message, control reader stopped") }
                        stop = true
                    }
                    break
                }
                if stop || buffer.count > ControlMessage.maxSize { break }
            }
        }
        t.name = "kitephone-control \(name)"
        t.qualityOfService = .utility
        t.start()
    }

    // ------------------------------------------------------------------ events

    private func firstPicture() {
        lock.lock()
        let first = !started && !stopped
        started = true
        lock.unlock()
        guard first else { return }
        Log.write("stream", "\(name): first picture")
        let cb = callbacks.onStarted
        main { cb?() }
    }

    private func decoderFailed() {
        lock.lock()
        needKey = true
        let now = Date()
        let ask = now.timeIntervalSince(lastReset) > 1
        if ask { lastReset = now }
        lock.unlock()
        if ask { send(.resetVideo) }
    }

    private func takeNeedKey() -> Bool {
        lock.lock(); defer { lock.unlock() }
        let v = needKey
        needKey = false
        return v
    }

    private func setFrameSize(_ w: Int, _ h: Int) {
        lock.lock()
        frameWidth = w
        frameHeight = h
        lock.unlock()
        let cb = callbacks.onFrameSize
        main { cb?(w, h) }
    }

    private func addLog(_ line: String, quiet: Bool = false) {
        lock.lock()
        logLines.append(line)
        if logLines.count > Self.logLimit { logLines.removeFirst(logLines.count - Self.logLimit) }
        lock.unlock()
        if !quiet { Log.write("stream", "\(name): \(line)") }
    }

    private func main(_ body: @escaping @MainActor () -> Void) {
        DispatchQueue.main.async { MainActor.assumeIsolated { body() } }
    }

    /// The end of the session thread: sockets closed, the tunnel removed, the server given a second to end
    /// and then stopped (server.c), and the end told unless the window stopped it.
    private func finish() {
        output.stop()
        lock.lock()
        let sockets = [videoSocket, controlSocket]
        let server = serverRun
        lock.unlock()
        for s in sockets { s?.interrupt() }
        removeForward()
        if let server {
            if !server.wait(timeout: Self.watchdogSeconds) {
                Log.write("stream", "\(name): killing the server...")
                server.terminate()
                server.wait(timeout: 2)
            }
        }
        // the control queue may still hold writes, the control reader may still be in recv: close once
        // both are done, so no descriptor is closed under them
        controlQueue.sync {}
        lock.lock(); let reader = controlReaderStarted; lock.unlock()
        if reader { _ = controlReaderDone.wait(timeout: .now() + 2) }
        for s in sockets { s?.close() }
        lock.lock()
        let wasStopped = stopped
        stopped = true
        let started = self.started
        let log = logLines.joined(separator: "\n")
        videoSocket = nil
        controlSocket = nil
        serverRun = nil
        lock.unlock()
        Log.write("stream", "\(name): ended\(wasStopped ? " (closed)" : "")\(started ? "" : " before the first picture")")
        if !wasStopped {
            let cb = callbacks.onEnded
            main { cb?(log, started) }
        }
    }
}
