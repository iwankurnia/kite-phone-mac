// Tests that may write (the log) do it under a temporary KITE_PHONE_HOME, set before Paths is first read.
import Foundation

enum TestHome {
    static let path: String = {
        let dir = (NSTemporaryDirectory() as NSString).appendingPathComponent("kitephone-mac-tests-\(getpid())")
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        setenv("KITE_PHONE_HOME", dir, 1)
        return dir
    }()

    static func ensure() { _ = path }
}
