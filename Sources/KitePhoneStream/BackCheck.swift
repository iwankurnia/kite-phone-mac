// Back at an app's first screen (KiteOS kitephone/client/server.py APP_SHOWN_COMMAND, app_shown, start_again_message
// and window.py back_check_soon / check_after_back; owner, 2026-12-15: "dont let the app back to blank screen").
// Android closes the app, or puts its task behind, and the app's own display is left empty, so its window here
// would stay blank. A moment after the last Back from the window (Android's closing animation first) the window
// asks the phone once whether the app still shows on its display, and if not starts it again, as it is (never
// "+", which would stop it first): its task comes back, or it opens at its first screen. One adb call per Back
// (or burst of Backs); nothing runs otherwise.
import Foundation
import KitePhoneCore

public enum BackCheck {
    /// How long after the last Back the phone is asked (KiteOS BACK_CHECK_MS).
    public static let delay = 0.7
    /// The phone's displays and their tasks, one line each (adb joins it for the phone's sh, pipe and all).
    public static let command = "dumpsys activity activities | grep -E '^Display #|\\* Task\\{'"
    /// adb waits this long at most for the answer.
    public static let timeout = 10.0

    private static let displayRegex = try? NSRegularExpression(pattern: #"New display: .*\(id=(\d+)\)"#)

    /// The server's "New display: 1080x2400/420 (id=62)" -> 62, else nil.
    public static func displayId(of line: String?) -> Int? {
        guard let line else { return nil }
        let ns = line as NSString
        guard let m = displayRegex?.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return Int(ns.substring(with: m.range(at: 1)))
    }

    /// adb's arguments for `command` on SERIAL's phone.
    public static func shellArgs(serial: String) -> [String] { ["-s", serial, "shell", command] }

    /// In `dumpsys activity activities` (or command's lines): does PACKAGE have a visible task on DISPLAY_ID? False
    /// when that display lists none (the app closed) or only hidden ones (its task put behind).
    public static func appShown(_ text: String, displayId: Int, package: String) -> Bool {
        let tag = "Display #\(displayId) "
        var mine = false
        for line in text.components(separatedBy: "\n") {
            if line.hasPrefix("Display #") {
                mine = line.hasPrefix(tag)
                continue
            }
            guard mine, line.contains("* Task{") else { continue }
            let before = line.components(separatedBy: "visibleRequested").first ?? line
            guard before.contains("visible=true") else { continue }
            if line.contains(":\(package) ") || line.contains("=\(package)/") || line.contains(":\(package)}") {
                return true
            }
        }
        return false
    }

    /// Whether an answer can be read at all (adb ran and listed displays); when not, nothing is done.
    public static func readable(status: Int32, output: String) -> Bool { status == 0 && output.contains("Display #") }

    /// START_APP for the request's app as it is (never "+"), or nil (the phone's own screen, a bad name).
    public static func startAgainMessage(_ r: StreamRequest) -> ControlMessage? {
        guard let package = r.package, ServerArguments.validPackage(package) else { return nil }
        return .startApp(package)
    }
}
