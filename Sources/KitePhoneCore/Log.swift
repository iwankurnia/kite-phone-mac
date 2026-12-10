// One log for every part (Paths.logFile), kept short: it is cut to its last 256 KB when it passes 1 MB.
import Foundation

public enum Log {
    private static let queue = DispatchQueue(label: "org.kiteos.Phone.log")
    public static var echo = ProcessInfo.processInfo.environment["KITE_PHONE_DEBUG"] == "1"

    public static func write(_ part: String, _ text: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date())) [\(part)] \(text)\n"
        queue.async {
            if echo { FileHandle.standardError.write(line.data(using: .utf8)!) }
            let path = Paths.logFile
            let fm = FileManager.default
            try? fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            if let attrs = try? fm.attributesOfItem(atPath: path), let size = attrs[.size] as? Int, size > 1_048_576,
               let data = fm.contents(atPath: path) {
                try? data.suffix(262_144).write(to: URL(fileURLWithPath: path))
            }
            if let h = FileHandle(forWritingAtPath: path) {
                h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close()
            } else {
                try? line.data(using: .utf8)!.write(to: URL(fileURLWithPath: path))
            }
        }
    }
}
