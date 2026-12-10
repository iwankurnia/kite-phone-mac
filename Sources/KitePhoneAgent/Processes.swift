// Child processes (Windows Agent/Processes.cs): one-shot runs (adb commands, scrcpy --list-*, ping) and long-lived
// ones read line by line (the events stream, the clipboard bridge, logcat, adb track-devices, the sound-only scrcpy).
// Always Process with an argument array: never a command line built by concatenation.
import Foundation

struct RunResult: Sendable {
    let code: Int32
    let out: Data
    let err: String
}

/// A long-lived child (KiteOS Gio.Subprocess).
struct ChildSpec: Sendable {
    var file: String
    var args: [String]
    var env: [String: String]
    /// Text is written to its standard input (the clipboard bridge).
    var stdin = false
    /// Output handed over as it comes, not by line (adb track-devices' length-prefixed blocks).
    var raw = false
    /// False: output is not read at all (the sound-only scrcpy).
    var readOutput = true
    /// Standard error comes with the output lines (KiteOS STDERR_MERGE); false drops it (STDERR_SILENCE).
    var mergeErrors = true

    init(_ file: String, _ args: [String], _ env: [String: String], stdin: Bool = false, raw: Bool = false,
         readOutput: Bool = true, mergeErrors: Bool = true) {
        self.file = file; self.args = args; self.env = env; self.stdin = stdin; self.raw = raw
        self.readOutput = readOutput; self.mergeErrors = mergeErrors
    }
}

/// A child the agent keeps (the fakes in the tests implement it too).
protocol ChildProcess: AnyObject, Sendable {
    var id: Int32 { get }
    /// Ends it: SIGTERM, SIGKILL 2 s later if it is still there.
    func stop()
    /// Writes TEXT to its standard input; false when that failed.
    func write(_ text: String) -> Bool
}

enum ProcessRunner {
    /// This process's environment with CHANGES over it.
    static func environment(_ changes: [String: String]) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        for (k, v) in changes { env[k] = v }
        return env
    }

    static func make(_ file: String, _ args: [String], _ env: [String: String]) -> Process {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: file)
        p.arguments = args
        p.environment = environment(env)
        let dir = Files.parent(file)
        if !dir.isEmpty && Files.isDir(dir) { p.currentDirectoryURL = URL(fileURLWithPath: dir) }
        return p
    }

    /// KiteOS Adb.run: 124 "timed out" on a timeout (or "cancelled"), 127 when it would not start.
    static func run(_ file: String, _ args: [String], env: [String: String], timeout: Double,
                    cancel: CancelFlag? = nil) -> RunResult {
        let p = make(file, args, env)
        let outPipe = Pipe(), errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe
        p.standardInput = FileHandle.nullDevice
        let ended = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in ended.signal() }
        do {
            try p.run()
        } catch {
            return RunResult(code: 127, out: Data(), err: error.localizedDescription)
        }
        let out = Locked(Data()), err = Locked(Data())
        let readers = DispatchGroup()
        let outHandle = outPipe.fileHandleForReading, errHandle = errPipe.fileHandleForReading
        DispatchQueue.global(qos: .utility).async(group: readers) { out.value = outHandle.readDataToEndOfFile() }
        DispatchQueue.global(qos: .utility).async(group: readers) { err.value = errHandle.readDataToEndOfFile() }
        let deadline = Date(timeIntervalSinceNow: timeout)
        while ended.wait(timeout: .now() + 0.2) == .timedOut {
            if cancel?.isCancelled == true || Date() >= deadline {
                kill(p)
                _ = ended.wait(timeout: .now() + 2)
                return RunResult(code: 124, out: Data(), err: cancel?.isCancelled == true ? "cancelled" : "timed out")
            }
        }
        // a grandchild may hold the pipes (adb's server): do not wait for it forever
        _ = readers.wait(timeout: .now() + 5)
        return RunResult(code: p.terminationStatus, out: out.value, err: Text.utf8(err.value))
    }

    static func kill(_ p: Process) {
        guard p.isRunning else { return }
        p.terminate()
        let pid = p.processIdentifier
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
            if p.isRunning { Darwin.kill(pid, SIGKILL) }
        }
    }
}

/// A child read line by line (or in chunks with raw). Callbacks come on its reader threads.
final class RealChild: ChildProcess, @unchecked Sendable {
    private let process: Process
    private let input: FileHandle?
    private let ended = Locked(false)
    let id: Int32

    /// onLine and onExit are called on the child's own threads, in order; onExit last.
    init(_ spec: ChildSpec, onLine: (@Sendable (String) -> Void)?, onExit: (@Sendable (Int32) -> Void)?) throws {
        let p = ProcessRunner.make(spec.file, spec.args, spec.env)
        var inPipe: Pipe?
        if spec.stdin {
            let pipe = Pipe()
            p.standardInput = pipe
            inPipe = pipe
        } else {
            p.standardInput = FileHandle.nullDevice
        }
        let outPipe = Pipe(), errPipe = Pipe()
        if spec.readOutput {
            p.standardOutput = outPipe
            p.standardError = errPipe
        } else {
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
        }
        let group = DispatchGroup()
        group.enter()
        p.terminationHandler = { _ in group.leave() }
        try p.run()
        process = p
        id = p.processIdentifier
        if let inPipe {
            let fd = inPipe.fileHandleForWriting.fileDescriptor
            _ = fcntl(fd, F_SETNOSIGPIPE, 1)    // a gone reader is a failed write, not a SIGPIPE
            input = inPipe.fileHandleForWriting
        } else {
            input = nil
        }
        if spec.readOutput {
            let out = outPipe.fileHandleForReading, err = errPipe.fileHandleForReading
            let raw = spec.raw
            let errLines = spec.mergeErrors && !spec.raw ? onLine : nil
            group.enter()
            Thread.detachNewThread {
                if raw { RealChild.readRaw(out, onLine) } else { RealChild.readLines(out, onLine) }
                group.leave()
            }
            group.enter()
            Thread.detachNewThread {
                // stderr is read either way (a full pipe would stop the child), handed over only when merged
                RealChild.readLines(err, errLines)
                group.leave()
            }
        }
        let ended = self.ended
        group.notify(queue: DispatchQueue.global(qos: .utility)) {
            ended.value = true
            onExit?(p.terminationStatus)
        }
    }

    static func readLines(_ h: FileHandle, _ onLine: (@Sendable (String) -> Void)?) {
        var pending = Data()
        while true {
            let chunk = h.availableData
            if chunk.isEmpty { break }
            pending.append(chunk)
            while let nl = pending.firstIndex(of: 0x0a) {
                var line = pending[pending.startIndex..<nl]
                if line.last == 0x0d { line = line.dropLast() }
                onLine?(Text.utf8(Data(line)))
                pending = Data(pending[(nl + 1)...])
            }
        }
        if !pending.isEmpty { onLine?(Text.utf8(pending)) }
    }

    static func readRaw(_ h: FileHandle, _ onChunk: (@Sendable (String) -> Void)?) {
        while true {
            let chunk = h.availableData
            if chunk.isEmpty { break }
            onChunk?(Text.utf8(chunk))
        }
    }

    func write(_ text: String) -> Bool {
        guard let input, !ended.value else { return false }
        let data = Array(text.utf8)
        let fd = input.fileDescriptor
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

    func stop() {
        if ended.value { return }
        ProcessRunner.kill(process)
    }
}
