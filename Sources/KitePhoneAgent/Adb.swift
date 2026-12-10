// Running adb (KiteOS kitephone/adb.py class Adb; Windows Agent/Adb.cs): only the adb KiteOS Phone carries
// (Paths.adb), with its own server port 5039 so an adb server Android Studio runs is neither taken over nor stopped.
import Foundation
import KitePhoneCore

/// What one run printed. out is the text (empty for binary runs, see bytes).
struct AdbResult: Sendable {
    let code: Int32
    let out: String
    let err: String
    let bytes: Data
    var ok: Bool { code == 0 }

    init(_ code: Int32, _ out: String, _ err: String = "", _ bytes: Data = Data()) {
        self.code = code; self.out = out; self.err = err; self.bytes = bytes
    }
}

/// The adb the agent and the Library use (a fake in the tests).
protocol AdbRunner: Sendable {
    var path: String { get }
    /// Environment for adb and scrcpy (ANDROID_ADB_SERVER_PORT).
    var env: [String: String] { get }
    func run(_ args: [String], serial: String?, timeout: Double, binary: Bool, cancel: CancelFlag?) -> AdbResult
}

extension AdbRunner {
    func run(_ args: [String], serial: String? = nil, timeout: Double = 20, binary: Bool = false) -> AdbResult {
        run(args, serial: serial, timeout: timeout, binary: binary, cancel: nil)
    }

    /// `adb -s SERIAL shell WORDS...` (text).
    @discardableResult
    func shell(_ serial: String, _ timeout: Double, _ words: [String]) -> AdbResult {
        run(["shell"] + words, serial: serial, timeout: timeout)
    }

    @discardableResult
    func shell(_ serial: String, _ timeout: Double, _ words: String...) -> AdbResult { shell(serial, timeout, words) }

    /// KiteOS Adb.shell: exec-out, no tty, bytes kept as they are.
    func execOut(_ serial: String, _ timeout: Double, binary: Bool, _ words: [String]) -> AdbResult {
        run(["exec-out"] + words, serial: serial, timeout: timeout, binary: binary)
    }

    /// `content read --uri URI` through exec-out: the bytes, or nil when it failed.
    func read(_ serial: String, _ uri: String, _ timeout: Double = 60) -> Data? {
        let r = execOut(serial, timeout, binary: true, ["content", "read", "--uri", uri])
        return r.ok ? r.bytes : nil
    }

    @discardableResult func startServer() -> Bool { run(["start-server"], timeout: 30).ok }
    func killServer() { _ = run(["kill-server"], timeout: 10) }

    func devices() -> [Device] {
        let r = run(["devices", "-l"], timeout: 15)
        return r.ok ? AdbText.parseDevices(r.out) : []
    }

    func mdns() -> [MdnsService] {
        let r = run(["mdns", "services"], timeout: 10)
        return r.ok ? AdbText.parseMdns(r.out) : []
    }

    func pair(_ addr: String, _ code: String) -> String? {
        let r = run(["pair", addr, code], timeout: 30)
        return AdbText.pairOk(r.out + "\n" + r.err)
    }

    @discardableResult
    func connect(_ addr: String) -> Bool {
        let r = run(["connect", addr], timeout: 20)
        return AdbText.connectOk(r.out + "\n" + r.err)
    }

    func disconnect(_ serial: String) { _ = run(["disconnect", serial], timeout: 10) }

    func install(_ serial: String, _ apk: String) -> Bool {
        let r = run(["install", "-r", apk], serial: serial, timeout: 120)
        return r.ok && (r.out + r.err).contains("Success")
    }
}

final class Adb: AdbRunner {
    /// KiteOS adb.PORT; KITE_PHONE_ADB_PORT overrides it (tests).
    static var port: String {
        if let p = ProcessInfo.processInfo.environment["KITE_PHONE_ADB_PORT"], !p.isEmpty { return p }
        return "5039"
    }

    let path: String
    let env: [String: String]

    init(path: String = Paths.adb) {
        self.path = path
        env = Adb.ownServer()
    }

    /// KiteOS adb.own_server: our adb port, unless ADB_SERVER_SOCKET points at another computer's server.
    static func ownServer() -> [String: String] {
        remoteServer ? [:] : ["ANDROID_ADB_SERVER_PORT": port]
    }

    static var remoteServer: Bool {
        !(ProcessInfo.processInfo.environment["ADB_SERVER_SOCKET"] ?? "").isEmpty
    }

    func run(_ args: [String], serial: String?, timeout: Double, binary: Bool, cancel: CancelFlag?) -> AdbResult {
        var argv: [String] = []
        if let serial { argv += ["-s", serial] }
        argv += args
        let r = ProcessRunner.run(path, argv, env: env, timeout: timeout, cancel: cancel)
        return AdbResult(r.code, binary ? "" : Text.utf8(r.out), r.err, binary ? r.out : Data())
    }
}
