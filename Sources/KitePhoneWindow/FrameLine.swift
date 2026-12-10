// The window app's line to the resident app (Core's FrameWire over Paths.socketPath): plain BSD sockets, as the
// agent's UnixSocket (which lives in KitePhoneAgent; this program links only Core and Stream).
import Foundation
import KitePhoneCore

final class FrameLine: @unchecked Sendable {
    let fd: Int32
    private let lock = NSLock()
    private var buffer: [UInt8] = []
    private var closed = false

    private init(_ fd: Int32) { self.fd = fd }

    /// Connected to the resident app, or nil when nobody listens.
    static func connect(_ path: String) -> FrameLine? {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            for (i, b) in bytes.enumerated() { raw[i] = b }
            raw[bytes.count] = 0
        }
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        if fd < 0 { return nil }
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        let ok = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) == 0
            }
        }
        if !ok {
            Darwin.close(fd)
            return nil
        }
        return FrameLine(fd)
    }

    @discardableResult
    func send(_ text: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if closed { return false }
        let data = Array((text + "\n").utf8)
        var sent = 0
        while sent < data.count {
            let n = data[sent...].withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
            if n < 0 {
                if errno == EINTR { continue }
                return false
            }
            sent += n
        }
        return true
    }

    func send(_ e: FrameWire.Event) { send(FrameWire.encode(e)) }

    /// The next line (blocking), nil at the end or after TIMEOUT seconds.
    func next(timeout: Double? = nil) -> String? {
        while true {
            if let nl = buffer.firstIndex(of: 0x0a) {
                var line = Array(buffer[..<nl])
                buffer.removeFirst(nl + 1)
                if line.last == 0x0d { line.removeLast() }
                return String(decoding: line, as: UTF8.self)
            }
            if buffer.count > 16 * 1024 * 1024 { return nil }
            if let timeout {
                var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                let r = poll(&p, 1, Int32(timeout * 1000))
                if r == 0 { return nil }
                if r < 0 {
                    if errno == EINTR { continue }
                    return nil
                }
            }
            var chunk = [UInt8](repeating: 0, count: 16384)
            let n = chunk.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
            if n < 0 && errno == EINTR { continue }
            if n <= 0 { return nil }
            buffer += chunk[0..<n]
        }
    }

    /// Ends the line both ways (the reader thread sees its end); the number is left to the process's exit, so the
    /// reader never reads from a number used again.
    func close() {
        lock.lock(); defer { lock.unlock() }
        if closed { return }
        closed = true
        shutdown(fd, SHUT_RDWR)
    }
}
