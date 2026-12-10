// StreamSession end to end without a phone: a fake adb (a shell script: push and forward succeed, "shell"
// prints the server's "New display" line and waits) and a fake scrcpy-server in the test, listening on the
// port the session forwards, speaking scrcpy 5.0.1's protocol with pictures VideoToolbox encoded.
import AVFoundation
import CoreMedia
import Darwin
import Foundation
import KitePhoneCore
import Testing
@testable import KitePhoneStream

private final class Events: @unchecked Sendable {
    let lock = NSLock()
    var started = false
    var ended: (String, Bool)?
    var displayId: Int?
    var frameSize: (Int, Int)?
    var control: [UInt8] = []

    /// Locked access, usable from async code.
    func with<T>(_ body: (Events) -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        return body(self)
    }
}

private final class FramesBox: @unchecked Sendable {
    let frames: [CMSampleBuffer]
    init(_ frames: [CMSampleBuffer]) { self.frames = frames }
}

private func writeAll(_ fd: Int32, _ bytes: [UInt8]) {
    var sent = 0
    while sent < bytes.count {
        let r = bytes.withUnsafeBytes { send(fd, $0.baseAddress! + sent, bytes.count - sent, 0) }
        if r <= 0 { return }
        sent += r
    }
}

private func be32(_ v: UInt32) -> [UInt8] { [UInt8(v >> 24), UInt8((v >> 16) & 0xff), UInt8((v >> 8) & 0xff), UInt8(v & 0xff)] }
private func be64(_ v: UInt64) -> [UInt8] { be32(UInt32(v >> 32)) + be32(UInt32(v & 0xffff_ffff)) }

/// Listens on 127.0.0.1:port; returns the listening descriptor.
private func listen(port: UInt16) -> Int32? {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    guard fd >= 0 else { return nil }
    var one: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
    var addr = sockaddr_in()
    addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_port = port.bigEndian
    addr.sin_addr.s_addr = inet_addr("127.0.0.1")
    let ok = withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
    }
    guard ok == 0, Darwin.listen(fd, 4) == 0 else { close(fd); return nil }
    return fd
}

@Suite struct StreamSessionTests {
    init() { TestHome.setUp() }

    @MainActor
    @Test func aWholeSessionAgainstAFakeServer() async throws {
        let dir = (TestHome.path as NSString).appendingPathComponent("fake-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let adb = (dir as NSString).appendingPathComponent("adb")
        try """
        #!/bin/sh
        dir="$(dirname "$0")"
        case "$3" in
          push) exit 0 ;;
          forward)
            if [ "$4" = "--remove" ]; then echo "$5" >> "$dir/removed"; exit 0; fi
            echo "$4" > "$dir/forward.tmp"; mv "$dir/forward.tmp" "$dir/forward"; exit 0 ;;
          shell)
            echo "$@" > "$dir/shell-args"
            echo "[server] INFO: Device: [Fake] Fake Phone (Android 16)"
            echo "[server] INFO: New display: 320x640/160 (id=7)"
            trap 'exit 0' TERM
            while :; do sleep 0.05; done ;;
        esac
        exit 1
        """.write(toFile: adb, atomically: true, encoding: .utf8)
        chmod(adb, 0o755)
        let server = (dir as NSString).appendingPathComponent("scrcpy-server")
        try Data([1, 2, 3]).write(to: URL(fileURLWithPath: server))

        var request = makeRequest(screenOff: true)
        request.adbPath = adb
        request.serverPath = server
        request.serial = "FAKE\(UUID().uuidString.prefix(6))"

        let frames = FramesBox(try #require(encode(codec: .h264, width: 320, height: 640, frames: 4)))
        let events = Events()

        // the fake server: waits for the forward, then speaks the protocol
        let serverThread = Thread {
            let forwardFile = (dir as NSString).appendingPathComponent("forward")
            var port: UInt16 = 0
            for _ in 0..<200 {
                if let text = try? String(contentsOfFile: forwardFile, encoding: .utf8),
                   let p = UInt16(text.trimmingCharacters(in: .whitespacesAndNewlines).dropFirst(4)) {
                    port = p; break
                }
                usleep(20_000)
            }
            guard port > 0, let lfd = listen(port: port) else { return }
            defer { close(lfd) }
            let video = accept(lfd, nil, nil)
            writeAll(video, [0])                                   // the dummy byte
            let control = accept(lfd, nil, nil)
            var name = [UInt8](repeating: 0, count: 64)
            let n = Array("Fake Phone".utf8)
            name.replaceSubrange(0..<n.count, with: n)
            writeAll(video, name)
            writeAll(video, be32(StreamProtocol.codecH264))
            writeAll(video, [0x80, 0, 0, 0] + be32(320) + be32(640))   // session header
            for (i, sample) in frames.frames.enumerated() {
                let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]]
                let key = !(attachments?.first?[kCMSampleAttachmentKey_NotSync] as? Bool ?? false)
                if key, let fd = CMSampleBufferGetFormatDescription(sample) {
                    let config = annexB(parameterSets(fd, codec: .h264))
                    writeAll(video, be64(StreamProtocol.flagConfig) + be32(UInt32(config.count)) + config)
                }
                let pic = annexB(units(sample))
                let pts = UInt64(i) * 33_333 | (key ? StreamProtocol.flagKeyFrame : 0)
                writeAll(video, be64(pts) + be32(UInt32(pic.count)) + pic)
            }
            // read the control messages: screen off (2 bytes) + start app (1 + 1 + 15)
            var got: [UInt8] = []
            var buf = [UInt8](repeating: 0, count: 256)
            var tv = timeval(tv_sec: 5, tv_usec: 0)
            setsockopt(control, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
            while got.count < 19 {
                let r = buf.withUnsafeMutableBytes { recv(control, $0.baseAddress!, 256, 0) }
                if r <= 0 { break }
                got += buf[0..<r]
            }
            events.with { $0.control = got }
            usleep(300_000)
            close(video)                                           // the phone goes away
            close(control)
        }
        serverThread.start()

        var cb = StreamSession.Callbacks()
        cb.onStarted = { events.with { $0.started = true } }
        cb.onEnded = { log, started in events.with { $0.ended = (log, started) } }
        cb.onDisplayId = { id in events.with { $0.displayId = id } }
        cb.onFrameSize = { w, h in events.with { $0.frameSize = (w, h) } }
        let layer = AVSampleBufferDisplayLayer()
        let session = StreamSession(request: request, layer: layer, callbacks: cb)
        session.start()

        for _ in 0..<200 {
            if events.with({ $0.ended != nil }) { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        let (started, displayId, frameSize, endedEvent, control) = events.with {
            ($0.started, $0.displayId, $0.frameSize, $0.ended, $0.control)
        }
        #expect(started)
        #expect(displayId == 7)
        #expect(frameSize?.0 == 320 && frameSize?.1 == 640)
        let ended = try #require(endedEvent)
        #expect(ended.1 == true)
        #expect(ended.0.contains("[server] INFO: New display: 320x640/160 (id=7)"))
        #expect(control == ControlMessage.setDisplayPower(on: false).serialized().map { $0 }
            + ControlMessage.startApp("com.example.app").serialized().map { $0 })
        // the forward was opened and removed again, the server started with our arguments
        let forward = try String(contentsOfFile: (dir as NSString).appendingPathComponent("forward"), encoding: .utf8)
        let removed = try String(contentsOfFile: (dir as NSString).appendingPathComponent("removed"), encoding: .utf8)
        #expect(removed.trimmingCharacters(in: .whitespacesAndNewlines) == forward.trimmingCharacters(in: .whitespacesAndNewlines))
        let shell = try String(contentsOfFile: (dir as NSString).appendingPathComponent("shell-args"), encoding: .utf8)
        #expect(shell.contains("com.genymobile.scrcpy.Server 5.0.1"))
        #expect(shell.contains("new_display=1080x2160/320"))
        #expect(shell.contains("tunnel_forward=true"))
    }

    @MainActor
    @Test func stoppedBeforeConnectingTellsNothing() async throws {
        var request = makeRequest()
        request.adbPath = "/usr/bin/false"
        request.serverPath = "/nonexistent/scrcpy-server"
        let events = Events()
        var cb = StreamSession.Callbacks()
        cb.onEnded = { log, started in events.with { $0.ended = (log, started) } }
        let session = StreamSession(request: request, layer: AVSampleBufferDisplayLayer(), callbacks: cb)
        session.start()
        for _ in 0..<100 {
            if events.with({ $0.ended != nil }) { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        let ended = try #require(events.with { $0.ended })
        #expect(ended.1 == false)
        #expect(ended.0.contains("ERROR: '/nonexistent/scrcpy-server' does not exist or is not a regular file"))

        let quiet = Events()
        var cb2 = StreamSession.Callbacks()
        cb2.onEnded = { log, started in quiet.with { $0.ended = (log, started) } }
        let s2 = StreamSession(request: request, layer: AVSampleBufferDisplayLayer(), callbacks: cb2)
        s2.stop()
        s2.start()
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(quiet.with { $0.ended == nil })
    }
}
