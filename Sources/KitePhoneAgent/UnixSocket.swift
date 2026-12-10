// The resident app's door (KiteOS: org.kiteos.Phone1 on the session bus; Windows: a named pipe): a Unix domain
// socket at Paths.socketPath, mode 0600, one JSON object a line each way. Plain BSD sockets (no packages).
import Foundation

enum UnixSocket {
    /// sun_path holds 104 bytes on the Mac.
    static func address(_ path: String) -> sockaddr_un? {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        let capacity = MemoryLayout.size(ofValue: addr.sun_path)
        guard bytes.count < capacity else { return nil }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            for (i, b) in bytes.enumerated() { raw[i] = b }
            raw[bytes.count] = 0
        }
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        return addr
    }

    private static func noSigPipe(_ fd: Int32) {
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
    }

    /// A connected socket, or nil when nobody listens there.
    static func connect(_ path: String) -> Int32? {
        guard var addr = address(path) else { return nil }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        if fd < 0 { return nil }
        noSigPipe(fd)
        let ok = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) == 0
            }
        }
        if !ok {
            close(fd)
            return nil
        }
        return fd
    }

    /// A listening socket at PATH, mode 0600; a stale file nobody answers on is removed first. nil when another
    /// instance listens there already (or it could not be made).
    static func listen(_ path: String) -> Int32? {
        if FileManager.default.fileExists(atPath: path) {
            if let other = connect(path) {
                close(other)
                return nil              // another instance owns it
            }
            unlink(path)
        }
        guard var addr = address(path) else { return nil }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        if fd < 0 { return nil }
        noSigPipe(fd)
        // Made 0600 straight after bind, before listening: only this user may connect. (Not with umask(): that is
        // the whole process's, and files made on other threads meanwhile came out 0600 too, folders unusable.) The
        // folder is this user's alone (0700) besides.
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) == 0
            }
        }
        guard bound, chmod(path, 0o600) == 0, Darwin.listen(fd, 8) == 0 else {
            close(fd)
            return nil
        }
        return fd
    }

    /// Writes all of TEXT; false when the other side has gone.
    static func writeAll(_ fd: Int32, _ text: String) -> Bool {
        let data = Array(text.utf8)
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
}

/// Reads lines from a socket (a request or a reply a line).
final class LineReader {
    let fd: Int32
    private var buffer: [UInt8] = []
    let maxLine: Int

    init(_ fd: Int32, maxLine: Int = 64 * 1024) {
        self.fd = fd
        self.maxLine = maxLine
    }

    /// The next line without its "\n", or nil at the end, on an error, a line too long or after TIMEOUT seconds.
    func next(timeout: Double? = nil) -> String? {
        while true {
            if let nl = buffer.firstIndex(of: 0x0a) {
                var line = Array(buffer[..<nl])
                buffer.removeFirst(nl + 1)
                if line.last == 0x0d { line.removeLast() }
                return String(decoding: line, as: UTF8.self)
            }
            if buffer.count > maxLine { return nil }
            if let timeout {
                var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                let r = poll(&p, 1, Int32(timeout * 1000))
                if r == 0 { return nil }
                if r < 0 {
                    if errno == EINTR { continue }
                    return nil
                }
            }
            var chunk = [UInt8](repeating: 0, count: 4096)
            let n = chunk.withUnsafeMutableBytes { read(fd, $0.baseAddress, 4096) }
            if n < 0 && errno == EINTR { continue }
            if n <= 0 {
                if buffer.isEmpty { return nil }
                let rest = buffer
                buffer = []
                return String(decoding: rest, as: UTF8.self)
            }
            buffer += chunk[0..<n]
        }
    }
}
