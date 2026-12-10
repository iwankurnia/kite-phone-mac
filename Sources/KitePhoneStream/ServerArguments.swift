// scrcpy-server's command line from a StreamRequest, as scrcpy 5.0.1's client builds it (app/src/server.c
// execute_server) and the server parses it (Options.java). Only non-default values are passed, as scrcpy does.
//
// What the agent asked for (KiteOS sessions.scrcpy_args / mirror_args, Windows Agent/Streaming.cs) maps to:
//   --new-display=WxH/dpi       new_display=WxH/dpi         (apps; none for the phone's own screen)
//   --flex-display              flex_display=true           (follow the window)
//   --max-size=N                max_size=N
//   --no-vd-system-decorations  vd_system_decorations=false (apps)
//   --display-ime-policy=hide   display_ime_policy=hide     (apps: the phone's keyboard stays hidden)
//   --max-fps / --video-codec / --video-bit-rate / --video-codec-options   max_fps, video_codec, video_bit_rate,
//                               video_codec_options
//   --no-audio                  audio=false                 (phone sound is its own headless scrcpy)
//   --start-app=[+]pkg          a START_APP control message after connecting (client side in scrcpy 5)
//   --turn-screen-off           a SET_DISPLAY_POWER(off) control message after connecting (client side)
//   (no clipboard sync)         clipboard_autosync=false    (the companion carries the clipboard)
//   --video-buffer, --keyboard=sdk, --raw-key-events      client side only (our frame)
import Foundation
import KitePhoneCore

public enum ServerArguments {
    /// SC_DEVICE_SERVER_PATH, one file per session: the server deletes its own file as it starts
    /// (CleanUp.unlinkSelf), so windows opening together (and the phone's sound, which the scrcpy binary
    /// starts from scrcpy-server.jar) must not share one.
    public static func devicePath(scid: UInt32) -> String { String(format: "/data/local/tmp/kitephone-%08x.jar", scid) }
    /// SC_SOCKET_NAME_PREFIX
    public static let socketPrefix = "scrcpy_"

    /// registry.PKG_RE (KiteOS) / Windows AppFrames PkgRe: what a package name may look like.
    public static func validPackage(_ s: String) -> Bool {
        s.range(of: #"^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)+$"#, options: .regularExpression) != nil
    }

    /// scrcpy's validate_string: no shell-special characters in a value given to the server.
    public static func validValue(_ s: String) -> Bool {
        let bad = Set(" ;'\"*$?&`#\\|<>[]{}()!~\r\n")
        return !s.contains(where: { bad.contains($0) })
    }

    /// A random 31-bit session id (scrcpy: sc_rand_u32 & 0x7FFFFFFF).
    public static func randomScid() -> UInt32 {
        UInt32.random(in: 0...0x7FFF_FFFF)
    }

    /// "%08x"
    public static func hex8(_ scid: UInt32) -> String {
        let s = String(scid, radix: 16)
        return String(repeating: "0", count: max(0, 8 - s.count)) + s
    }

    /// The abstract socket the server listens on: scrcpy_<scid as 8 hex digits>.
    public static func socketName(_ scid: UInt32) -> String { socketPrefix + hex8(scid) }

    public struct BuildError: Error, Equatable, CustomStringConvertible {
        public var description: String
    }

    /// The server's own arguments (after "com.genymobile.scrcpy.Server"): the version, then key=value.
    public static func serverOptions(_ r: StreamRequest, scid: UInt32) throws -> [String] {
        var a = [r.serverVersion]
        a.append("scid=" + hex8(scid))
        a.append("log_level=info")                     // "New display: ... (id=N)" is an info line
        a.append("audio=false")
        if r.videoBitRate > 0 { a.append("video_bit_rate=\(r.videoBitRate)") }
        let codec = r.videoCodec == "h265" ? "h265" : "h264"
        if codec != "h264" { a.append("video_codec=" + codec) }
        if r.maxSize > 0 { a.append("max_size=\(r.maxSize)") }
        if r.maxFps > 0 { a.append("max_fps=\(r.maxFps)") }
        a.append("tunnel_forward=true")
        if !r.codecOptions.isEmpty {
            guard validValue(r.codecOptions) else { throw BuildError(description: "Invalid server param: [\(r.codecOptions)]") }
            a.append("video_codec_options=" + r.codecOptions)
        }
        a.append("clipboard_autosync=false")
        if r.package != nil {
            // an app on a display of its own
            guard r.displayWidth > 0, r.displayHeight > 0 else {
                throw BuildError(description: "Invalid display size: \(r.displayWidth)x\(r.displayHeight)")
            }
            var nd = "\(r.displayWidth)x\(r.displayHeight)"
            if r.displayDpi > 0 { nd += "/\(r.displayDpi)" }
            a.append("new_display=" + nd)
            if r.flex { a.append("flex_display=true") }
            a.append("display_ime_policy=hide")
            a.append("vd_system_decorations=false")
        }
        return a
    }

    /// The full `adb` argument array: -s SERIAL shell CLASSPATH=... app_process / com.genymobile.scrcpy.Server
    /// <options>. adb joins the words after "shell" with spaces for the phone's sh, so each is quoted
    /// (KiteOS: shlex.quote).
    public static func shellCommand(_ r: StreamRequest, scid: UInt32) throws -> [String] {
        let words = ["CLASSPATH=" + devicePath(scid: scid), "app_process", "/", "com.genymobile.scrcpy.Server"]
            + (try serverOptions(r, scid: scid))
        return ["-s", r.serial, "shell"] + words.map(shellQuote)
    }

    /// The control message that starts the app, or nil (the phone's own screen).
    public static func startAppMessage(_ r: StreamRequest) throws -> ControlMessage? {
        guard r.package != nil, let start = r.startApp, !start.isEmpty else { return nil }
        let name = start.hasPrefix("+") ? String(start.dropFirst()) : start
        guard validPackage(name) else { throw BuildError(description: "Invalid package: \(name)") }
        return .startApp(start)
    }

    /// shlex.quote: safe words as they are, anything else in single quotes.
    public static func shellQuote(_ s: String) -> String {
        if s.isEmpty { return "''" }
        let safe = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_@%+=:,./-")
        if s.allSatisfy({ safe.contains($0) }) { return s }
        return "'" + s.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
    }
}
