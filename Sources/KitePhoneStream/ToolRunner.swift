// Running adb for the stream (off the main thread): an argument array, the agent's environment, output kept
// as lines for the log. Waits for the process itself, not for its output to end (a starting adb server could
// keep the pipe open).
import Foundation
import KitePhoneCore

final class ToolRun: @unchecked Sendable {
    let process = Process()
    private let lock = NSLock()
    private var buffer = Data()
    private var lines: [String] = []
    private let onLine: ((String) -> Void)?
    private let exited = DispatchGroup()
    /// Called once when the process has ended (on a background queue).
    var onExit: (() -> Void)?

    /// onLine: each output line as it comes (on a background queue).
    init(path: String, arguments: [String], environment: [String: String], onLine: ((String) -> Void)? = nil) {
        self.onLine = onLine
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        var env = ProcessInfo.processInfo.environment
        for (k, v) in environment { env[k] = v }
        process.environment = env
        process.standardInput = FileHandle.nullDevice
    }

    var output: [String] {
        lock.lock(); defer { lock.unlock() }
        return lines
    }

    /// Starts the process; output (stdout and stderr together, as scrcpy's server prints both) is read as it comes.
    func start() throws {
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard let self else { return }
            if data.isEmpty {
                handle.readabilityHandler = nil
                self.flush(final: true)
            } else {
                self.append(data)
            }
        }
        exited.enter()
        process.terminationHandler = { [weak self] _ in
            guard let self else { return }
            self.onExit?()
            self.exited.leave()
        }
        do {
            try process.run()
        } catch {
            process.terminationHandler = nil
            exited.leave()
            throw error
        }
    }

    private func append(_ data: Data) {
        var done: [String] = []
        lock.lock()
        buffer.append(data)
        while let nl = buffer.firstIndex(of: 0x0A) {
            let lineData = buffer[buffer.startIndex..<nl]
            buffer.removeSubrange(buffer.startIndex...nl)
            let line = String(decoding: lineData, as: UTF8.self).trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
            lines.append(line)
            done.append(line)
        }
        if lines.count > 400 { lines.removeFirst(lines.count - 400) }
        lock.unlock()
        for l in done { onLine?(l) }
    }

    private func flush(final: Bool) {
        lock.lock()
        var rest: String?
        if !buffer.isEmpty {
            rest = String(decoding: buffer, as: UTF8.self).trimmingCharacters(in: CharacterSet(charactersIn: "\r\n"))
            buffer.removeAll()
            if let r = rest, !r.isEmpty { lines.append(r) } else { rest = nil }
        }
        lock.unlock()
        if let r = rest { onLine?(r) }
    }

    /// Waits up to `timeout` seconds for the process to end; true if it did.
    @discardableResult
    func wait(timeout: Double) -> Bool {
        guard exited.wait(timeout: .now() + timeout) == .success else { return false }
        // what was written just before the end reaches the readability handler a moment later
        usleep(30_000)
        return true
    }

    func terminate() {
        if process.isRunning { process.terminate() }
    }

    /// Runs to the end (at most `timeout` s, then stopped): (exit status or -1, output lines).
    static func run(_ path: String, _ arguments: [String], environment: [String: String],
                    timeout: Double = 60) -> (status: Int32, output: [String]) {
        let run = ToolRun(path: path, arguments: arguments, environment: environment)
        do {
            try run.start()
        } catch {
            return (-1, ["ERROR: Could not execute \"\(path)\": \(error.localizedDescription)"])
        }
        if !run.wait(timeout: timeout) {
            run.terminate()
            run.wait(timeout: 2)
            return (-1, run.output + ["ERROR: \((path as NSString).lastPathComponent) did not finish in \(Int(timeout)) s"])
        }
        return (run.process.terminationStatus, run.output)
    }
}
