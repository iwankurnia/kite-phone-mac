// A blocking TCP socket to the adb forward on 127.0.0.1 (scrcpy util/net.c), used from the stream's own
// threads. shutdown() from another thread wakes a blocked read, as scrcpy's net_interrupt does.
import Darwin
import Foundation

final class TCPSocket: @unchecked Sendable {
    private let lock = NSLock()
    private var fd: Int32

    private init(fd: Int32) { self.fd = fd }

    /// Connects to 127.0.0.1:port; nil when refused.
    static func connect(port: UInt16) -> TCPSocket? {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        var one: Int32 = 1
        // never die of SIGPIPE when the phone goes away while we write
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let r = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if r != 0 {
            Darwin.close(fd)
            return nil
        }
        return TCPSocket(fd: fd)
    }

    /// A free local port (bound to 127.0.0.1:0 and let go), for adb forward.
    static func freePort() -> UInt16? {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { Darwin.close(fd) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0 else { return nil }
        var out = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let got = withUnsafeMutablePointer(to: &out) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) }
        }
        guard got == 0 else { return nil }
        return UInt16(bigEndian: out.sin_port)
    }

    private var currentFd: Int32 {
        lock.lock(); defer { lock.unlock() }
        return fd
    }

    /// TCP_NODELAY (the control socket: scrcpy disables Nagle's algorithm for it).
    func setNoDelay() {
        var one: Int32 = 1
        setsockopt(currentFd, IPPROTO_TCP, TCP_NODELAY, &one, socklen_t(MemoryLayout<Int32>.size))
    }

    /// A receive timeout in seconds (0 = none).
    func setReceiveTimeout(_ seconds: Int) {
        var tv = timeval(tv_sec: seconds, tv_usec: 0)
        setsockopt(currentFd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    }

    /// Reads exactly `count` bytes (net_recv_all); nil at the end of the stream or on an error.
    func readExactly(_ count: Int) -> [UInt8]? {
        if count == 0 { return [] }
        var out = [UInt8](repeating: 0, count: count)
        var got = 0
        let fd = currentFd
        guard fd >= 0 else { return nil }
        while got < count {
            let r = out.withUnsafeMutableBytes { raw in
                recv(fd, raw.baseAddress! + got, count - got, 0)
            }
            if r > 0 {
                got += r
            } else if r < 0 && errno == EINTR {
                continue
            } else {
                return nil
            }
        }
        return out
    }

    /// Whatever is there (up to max), blocking until something is; nil at the end.
    func readSome(max: Int) -> [UInt8]? {
        var out = [UInt8](repeating: 0, count: max)
        let fd = currentFd
        guard fd >= 0 else { return nil }
        while true {
            let r = out.withUnsafeMutableBytes { raw in recv(fd, raw.baseAddress!, max, 0) }
            if r > 0 { return Array(out[0..<r]) }
            if r < 0 && errno == EINTR { continue }
            return nil
        }
    }

    /// Writes all of it (net_send_all); false on an error.
    func writeAll(_ data: Data) -> Bool {
        let fd = currentFd
        guard fd >= 0 else { return false }
        return data.withUnsafeBytes { raw -> Bool in
            var sent = 0
            while sent < raw.count {
                let r = send(fd, raw.baseAddress! + sent, raw.count - sent, 0)
                if r > 0 {
                    sent += r
                } else if r < 0 && errno == EINTR {
                    continue
                } else {
                    return false
                }
            }
            return true
        }
    }

    /// Wakes any blocked read or write (net_interrupt); the descriptor stays until close().
    func interrupt() {
        let fd = currentFd
        if fd >= 0 { shutdown(fd, SHUT_RDWR) }
    }

    func close() {
        lock.lock()
        let old = fd
        fd = -1
        lock.unlock()
        if old >= 0 { Darwin.close(old) }
    }

    deinit { close() }
}
