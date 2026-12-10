// Every test writes only under a temporary KITE_PHONE_HOME (the log included).
import Foundation

enum TestHome {
    static let path: String = {
        let dir = (NSTemporaryDirectory() as NSString).appendingPathComponent("kitephone-stream-tests-\(getpid())")
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        setenv("KITE_PHONE_HOME", dir, 1)
        return dir
    }()

    static func setUp() { _ = path }
}
