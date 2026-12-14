// One phone app in one window: how its stream is set up (KiteOS kitephone/sessions.py; Windows Agent/Streaming.cs).
// Each app gets its own virtual display on the phone (scrcpy-server's new_display + start_app), at KiteOS's own size,
// resized with its window (flex) or kept at the phone's own size (the fit switch). Frame rate and bit rate follow the
// power mode and the connection as measured. Where Windows built scrcpy's command line, the Mac builds a
// StreamRequest (Contracts.swift); scrcpyArgs/mirrorArgs stay as the reference the request is built from, and for
// the tests. The phone's sound is still a headless scrcpy (soundArgs).
import Foundation
import KitePhoneCore

enum Streaming {
    // KiteOS sessions.PROFILES: (fps, most bit rate)
    static let profiles: [String: (fps: Int, rate: String)] = [
        "full": (30, "8M"), "ac": (30, "8M"), "balanced": (30, "4M"), "saving": (15, "2M"),
    ]
    static let phoneDp = (w: 360, h: 640)
    /// KiteOS: title bar, taskbar and a margin, in screen points.
    static let titleRoom = 90.0
    /// The Mac: the visible frame already leaves out the menu bar and the Dock, so only our 32-point title bar and a
    /// margin come off (as Windows' work area, TitleRoomWindows).
    static let titleRoomMac = 42.0
    static let quickFail = 8.0
    static let cableFps = 60
    static let cableRate = "16M", cableAudio = "256K"
    static let wifiMostMbps = 6
    static let wifiVideoBufferMs = 50
    static let audioBufferMin = 50
    static let audioOutputBuffer = 10
    static let encoderOptions = "priority:int=0,i-frame-interval:int=60,latency:int=1"
    static let userStateCommand = "am get-started-user-state $(am get-current-user)"
    /// The phone's own screen in a window: its session's "package".
    static let screen = "screen"

    /// Python's round(): halves to even.
    static func pyRound(_ x: Double) -> Int { Int(x.rounded(.toNearestOrEven)) }

    private static func clampScale(_ scale: Double) -> Double { min(max(scale <= 0 ? 1.0 : scale, 1.0), 4.0) }
    /// The pixels a point a display may be drawn at: down to PhoneResolution.minDraw (KiteOS MIN_DRAW: a low
    /// picture quality on a screen at 1x).
    private static func clampDraw(_ scale: Double) -> Double {
        min(max(scale <= 0 ? 1.0 : scale, PhoneResolution.minDraw), 4.0)
    }

    /// KiteOS sessions.display_size: the phone's dp shape, as tall as ROOM allows (one dp at most one point, never
    /// under 0.6), shown pixel for pixel at SCALE. Multiples of 8.
    static func displaySize(_ scale: Double = 1.0, _ room: Double? = nil, _ phone: (w: Int, h: Int)? = nil,
                            _ titleRoom: Double = titleRoom) -> String {
        let scale = clampDraw(scale)
        let (wDp, hDp) = phone ?? phoneDp
        var k = 1.0
        if let r = room, r != 0 { k = min(1.0, max(0.6, (r - titleRoom) / Double(hDp))) }
        func px(_ dp: Int) -> Int { max(8, pyRound(Double(dp) * k * scale / 8.0) * 8) }
        return "\(px(wDp))x\(px(hDp))/\(pyRound(160 * k * scale))"
    }

    /// (w px, h px, dpi) -> the phone's screen in dp (w, h).
    static func phoneScreenDp(_ screen: [Int]) -> (w: Int, h: Int) {
        (pyRound(Double(screen[0]) * 160.0 / Double(screen[2])), pyRound(Double(screen[1]) * 160.0 / Double(screen[2])))
    }

    /// KiteOS sessions.new_display: (display value, window (w, h) in pixels or nil). Follow: the display follows the
    /// window (flex); else the phone's own screen exactly, the video scaled by max_size.
    static func newDisplay(_ screen: [Int]? = nil, _ scale: Double = 1.0, _ room: Double? = nil, follow: Bool = true,
                           titleRoom: Double = titleRoom) -> (size: String, window: (w: Int, h: Int)?) {
        guard let screen, screen.count == 3, screen[2] > 0 else { return (displaySize(scale, room, nil, titleRoom), nil) }
        let dp = phoneScreenDp(screen)
        if follow { return (followDisplay(scale, room, dp, titleRoom), nil) }
        let window = pixels(displaySize(scale, room, dp, titleRoom))
        return ("\(screen[0])x\(screen[1])/\(screen[2])", window)
    }

    /// KiteOS sessions.follow_display: one dp a point at SCALE, the phone's width in dp, its height or what ROOM
    /// allows (not under 320 dp), multiples of 8.
    static func followDisplay(_ scale: Double = 1.0, _ room: Double? = nil, _ phone: (w: Int, h: Int)? = nil,
                              _ titleRoom: Double = titleRoom) -> String {
        let scale = clampDraw(scale)
        var (wDp, hDp) = phone ?? phoneDp
        if let r = room, r != 0 { hDp = min(hDp, max(320, Int(r - titleRoom))) }
        func px(_ dp: Int) -> Int { max(8, pyRound(Double(dp) * scale / 8.0) * 8) }
        return "\(px(wDp))x\(px(hDp))/\(pyRound(160 * scale))"
    }

    /// KiteOS sessions.window_points: the window's size in points.
    static func windowPoints(_ scale: Double = 1.0, _ room: Double? = nil, _ phone: (w: Int, h: Int)? = nil,
                             follow: Bool = false, titleRoom: Double = titleRoom) -> (w: Int, h: Int) {
        let size = pixels(follow ? followDisplay(scale, room, phone, titleRoom) : displaySize(scale, room, phone, titleRoom))
        let s = clampDraw(scale)
        return (pyRound(Double(size.w) / s), pyRound(Double(size.h) / s))
    }

    /// The pixel size of a display value "WxH/DPI".
    static func pixels(_ display: String) -> (w: Int, h: Int) {
        let wh = (display.components(separatedBy: "/").first ?? "").components(separatedBy: "x")
        return (Int(wh.first ?? "") ?? 0, Int(wh.count > 1 ? wh[1] : "") ?? 0)
    }

    /// The dpi of a display value "WxH/DPI".
    static func dpi(_ display: String) -> Int {
        let parts = display.components(separatedBy: "/")
        return parts.count > 1 ? Int(parts[1]) ?? 0 : 0
    }

    // ---- the Mac's window plan ----
    /// What one window streams at on this Mac: the display on the phone, and the window's picture size in points.
    struct WindowPlan: Equatable, Sendable {
        var displayWidth: Int
        var displayHeight: Int
        var displayDpi: Int
        var flex: Bool
        var maxSize: Int
        var windowWidth: Int
        var windowHeight: Int
    }

    /// On the Mac one Android dp is one point; "pixels" below are the window's quality of the Mac's own. Follow (KiteOS follow_display): the virtual display is the window's
    /// points × the backing scale in pixels, at dpi 160 × scale, the phone's width in dp and a height limited by the
    /// visible frame less the title bar (320 dp at least), resized with the window (flex). Phone size (the fit
    /// switch): the phone's own w×h/dpi, the video scaled to the window's long side in pixels (max_size), no flex.
    /// The phone's own screen: display 0 (all 0), scaled to the window as KiteOS mirror_args.
    /// Follow mode's ceiling for the display's long side in pixels, sent as max_size: scrcpy-server keeps the
    /// dpi and only limits a resized flex display to max_size, so a full-screen window on a Retina Mac asked for
    /// 2940×1846 and the phone's encoder failed (MediaCodec CodecException, first real-phone run 2026-12-11).
    /// 1920 is scrcpy's own advice when an encoder refuses a size (doc/video.md, "-m1920").
    static let flexMaxSize = PhoneResolution.maxSide

    /// QUALITY: the window's picture quality in per cent (PhoneResolution.quality(for:) the screen when nil).
    static func plan(phoneScreen: [Int]?, screen: ScreenInfo, follow: Bool, isScreen: Bool, quality: Int? = nil) -> WindowPlan {
        // the phone draws the window's quality of the Mac's pixels (points stay)
        let scale = PhoneResolution.scale(clampScale(screen.scale), quality: quality)
        let room: Double? = screen.height > 0 ? Double(screen.height) : nil
        let (size, window) = newDisplay(phoneScreen, scale, room, follow: follow && !isScreen, titleRoom: titleRoomMac)
        let px = window ?? pixels(size)
        let points = (w: pyRound(Double(px.w) / scale), h: pyRound(Double(px.h) / scale))
        if isScreen {
            return WindowPlan(displayWidth: 0, displayHeight: 0, displayDpi: 0, flex: false, maxSize: max(px.w, px.h),
                              windowWidth: points.w, windowHeight: points.h)
        }
        let display = pixels(size)
        return WindowPlan(displayWidth: display.w, displayHeight: display.h, displayDpi: dpi(size),
                          flex: window == nil, maxSize: window.map { max($0.w, $0.h) } ?? flexMaxSize,
                          windowWidth: points.w, windowHeight: points.h)
    }

    private static let anySize = Rx("(?:Override|Physical) size: (\\S+)")
    private static let overSize = Rx("Override size: (\\S+)")
    private static let anyDensity = Rx("(?:Override|Physical) density: (\\S+)")
    private static let overDensity = Rx("Override density: (\\S+)")

    /// `wm size; wm density` -> (w px, h px, dpi), portrait, or nil. An override counts over the physical.
    static func parsePhoneScreen(_ text: String?) -> [Int]? {
        let t = text ?? ""
        func last(_ any: Rx, _ over: Rx) -> String? {
            if let o = over.all(t).last { return o[1] ?? nil }
            return any.all(t).last?[1] ?? nil
        }
        guard let size = last(anySize, overSize), let density = last(anyDensity, overDensity) else { return nil }
        let wh = size.components(separatedBy: "x")
        guard wh.count == 2, let w = Int(wh[0]), let h = Int(wh[1]), let d = Int(density), d > 0 else { return nil }
        return [min(w, h), max(w, h), d]
    }

    static func powerMode(_ mode: String?) -> String {
        if let mode, profiles[mode] != nil { return mode }
        return "balanced"
    }

    /// KiteOS sessions.wifi_poor: under 20 Mbit/s, or 5 % of the pings lost.
    static func wifiPoor(_ linkMbps: Int?, _ q: LinkQuality?) -> Bool {
        (linkMbps.map { $0 < 20 } ?? false) || (q?.loss ?? 0) >= 5
    }

    /// KiteOS sessions.wifi_shaky: jitter over 100 ms or 2 % lost.
    static func wifiShaky(_ q: LinkQuality?) -> Bool {
        guard let q else { return false }
        return (q.jitter.map { $0 > 100 } ?? false) || q.loss >= 2
    }

    private static func profile(_ mode: String) -> (fps: Int, rate: String) { profiles[mode] ?? profiles["balanced"]! }

    /// KiteOS sessions.bit_rate.
    static func bitRate(_ mode: String, _ how: String = "wifi", _ linkMbps: Int? = nil, _ q: LinkQuality? = nil) -> String {
        if mode == "saving" { return profile("saving").rate }
        if how == "cable" { return cableRate }
        let most = Int(profile(mode).rate.dropLast()) ?? 4
        let link = linkMbps ?? 0
        var rate = min(most, link == 0 ? 4 : min(wifiMostMbps, max(2, link / 10)))
        if wifiShaky(q) { rate = max(2, rate - 2) }
        return "\(rate)M"
    }

    /// "16M" / "256K" -> bits per second.
    static func bitsPerSecond(_ rate: String) -> Int {
        let digits = rate.prefix { $0.isNumber }
        let n = Int(digits) ?? 0
        switch rate.last {
        case "M", "m": return n * 1_000_000
        case "K", "k": return n * 1_000
        default: return n
        }
    }

    private static let hwEncoder = Rx("--video-codec=(\\w+)\\s+--video-encoder=\\S+\\s+\\(hw\\)")

    /// `scrcpy --list-encoders` -> the codecs the phone encodes in hardware.
    static func parseEncoders(_ text: String?) -> Set<String> { Set(hwEncoder.all(text ?? "").compactMap { $0[1] ?? nil }) }

    static func bestCodec(_ hardware: Set<String>?) -> String { hardware?.contains("h265") == true ? "h265" : "h264" }

    static func videoBuffer(_ how: String = "wifi") -> Int { how == "wifi" ? wifiVideoBufferMs : 0 }

    /// KiteOS sessions.audio_settings: (audio bit rate, audio buffer ms).
    static func audioSettings(_ how: String = "wifi", _ linkMbps: Int? = nil, _ q: LinkQuality? = nil,
                              _ videoBufferMs: Int = 0, mode: String = "balanced") -> (rate: String, bufferMs: Int) {
        let rate: String
        if mode == "saving" { rate = "64K" } else if how != "wifi" { rate = cableAudio } else {
            rate = wifiPoor(linkMbps, q) ? "64K" : "128K"
        }
        return (rate, max(audioBufferMin, videoBufferMs))
    }

    /// KiteOS sessions.stream_profile: (fps, bit rate, video buffer ms).
    static func streamProfile(_ mode: String, _ how: String = "wifi", _ linkMbps: Int? = nil,
                              _ q: LinkQuality? = nil) -> (fps: Int, rate: String, bufferMs: Int) {
        let rate = bitRate(mode, how, linkMbps, q)
        var fps: Int
        if mode == "saving" {
            fps = profile("saving").fps
        } else if how != "wifi" {
            return (cableFps, rate, 0)
        } else {
            fps = profile(mode).fps
            if wifiPoor(linkMbps, q) { fps = min(fps, 20) }
        }
        if how != "wifi" { return (fps, rate, 0) }
        let buffer: Int
        if let jitter = q?.jitter {
            buffer = jitter < 10 ? 0 : min(150, pyRound(jitter / 10.0) * 10)
        } else {
            buffer = wifiVideoBufferMs
        }
        return (fps, rate, buffer)
    }

    /// What a window's stream gets (KiteOS agent.stream_settings' dict).
    struct StreamSettings: Equatable, Sendable {
        var fps: Int
        var rate: String
        var bufferMs: Int
        var audioRate: String
        var audioBufferMs: Int
    }

    /// KiteOS sessions.scrcpy_args (an app on its own display): the reference for the StreamRequest.
    static func scrcpyArgs(_ serial: String, _ package: String, _ label: String, mode: String = "balanced",
                           audio: Bool = true, restart: Bool = false, size: String? = nil, window: (w: Int, h: Int)? = nil,
                           screenOff: Bool = false, rate: String? = nil, codec: String = "h264", bufferMs: Int = 0,
                           fps: Int? = nil, audioRate: String = "128K", audioBufferMs: Int = audioBufferMin,
                           encoderOptions: Bool = true) -> [String] {
        let p = profile(mode)
        var f = fps ?? p.fps
        if mode == "saving" { f = min(f, p.fps) }
        var args = ["--serial=" + serial, "--new-display=" + (size ?? displaySize())]
        args.append(window.map { "--max-size=\(max($0.w, $0.h))" } ?? "--flex-display")
        let title = Text.cleanText(label)
        args += [
            "--no-vd-system-decorations",
            "--keyboard=sdk", "--raw-key-events", "--display-ime-policy=hide",
            "--start-app=" + (restart ? "+" : "") + package,
            "--window-title=" + (title.isEmpty ? package : title),
            "--max-fps=\(f)",
            "--video-codec=" + (codec == "h264" || codec == "h265" ? codec : "h264"),
            "--video-buffer=\(max(0, bufferMs))",
            "--video-bit-rate=" + (rate ?? p.rate),
            "--no-terminal-title",
            "--print-fps",
        ]
        if encoderOptions { args.append("--video-codec-options=" + Streaming.encoderOptions) }
        if !audio {
            args.append("--no-audio")
        } else {
            args += ["--audio-bit-rate=" + audioRate, "--audio-buffer=\(max(audioBufferMin, audioBufferMs))"]
        }
        if screenOff { args.append("--turn-screen-off") }
        return args
    }

    /// KiteOS sessions.mirror_args: the phone's own screen, no sound (the sound has its own stream).
    static func mirrorArgs(_ serial: String, _ label: String, mode: String = "balanced", window: (w: Int, h: Int)? = nil,
                           screenOff: Bool = false, rate: String? = nil, codec: String = "h264", bufferMs: Int = 0,
                           fps: Int? = nil, encoderOptions: Bool = true) -> [String] {
        let p = profile(mode)
        var f = fps ?? p.fps
        if mode == "saving" { f = min(f, p.fps) }
        var args = ["--serial=" + serial]
        if let w = window { args.append("--max-size=\(max(w.w, w.h))") }
        let title = Text.cleanText(label)
        args += [
            "--keyboard=sdk", "--raw-key-events",
            "--window-title=" + (title.isEmpty ? "Phone" : title),
            "--max-fps=\(f)",
            "--video-codec=" + (codec == "h264" || codec == "h265" ? codec : "h264"),
            "--video-buffer=\(max(0, bufferMs))",
            "--video-bit-rate=" + (rate ?? p.rate),
            "--no-audio", "--no-terminal-title", "--print-fps",
        ]
        if encoderOptions { args.append("--video-codec-options=" + Streaming.encoderOptions) }
        if screenOff { args.append("--turn-screen-off") }
        return args
    }

    /// KiteOS sessions.sound_args: the phone's sound on its own, one per phone while it is connected.
    static func soundArgs(_ serial: String, _ audioRate: String = "128K", _ audioBufferMs: Int = audioBufferMin) -> [String] {
        ["--serial=" + serial, "--no-video", "--no-window", "--no-control",
         "--audio-bit-rate=" + audioRate,
         "--audio-buffer=\(max(audioBufferMin, audioBufferMs))",
         "--audio-output-buffer=\(audioOutputBuffer)",
         "--no-terminal-title"]
    }

    private static let inet = Rx("inet (\\d+\\.\\d+\\.\\d+\\.\\d+)/")

    /// `ip -f inet addr show wlan0` -> the phone's Wi-Fi address, or nil.
    static func parseWlanIp(_ text: String?) -> String? { inet.first(text ?? "")?[1] ?? nil }

    private static let listLine = Rx("^\\s*([-*])\\s+(.*?)\\s{2,}([A-Za-z][\\w.]*)\\s*$")

    /// `scrcpy --list-apps`: " * Label   package" (system app) or " - Label   package".
    static func parseListApps(_ text: String?) -> [AppRecord] {
        var output: [AppRecord] = []
        for raw in (text ?? "").components(separatedBy: "\n") {
            let line = raw.hasSuffix("\r") ? String(raw.dropLast()) : raw
            guard let m = listLine.first(line), let pkg = m[3], Names.validPackage(pkg) else { continue }
            output.append(AppRecord(pkg, (m[2] ?? "").trimmingCharacters(in: .whitespacesAndNewlines), system: m[1] == "*"))
        }
        return output
    }

    private static let errorLine = Rx("ERROR:\\s*(.*)")

    /// KiteOS sessions.failure_reason: the words when a phone app would not open, from the stream's log.
    static func failureReason(_ log: String) -> String {
        let low = log.lowercased()
        if low.contains("device") && (low.contains("not found") || low.contains("disconnected") || low.contains("offline")
                                      || low.contains("could not find any adb device")) {
            return "The phone is not connected."
        }
        if low.contains("unauthorized") { return "The phone has not allowed this Mac yet. Check the phone's screen." }
        if low.contains("new-display") && (low.contains("not supported") || low.contains("android 10")) {
            return "This phone cannot open apps in their own window (Android 10 or newer is needed)."
        }
        if low.contains("start-app") && low.contains("android 11") {
            return "This phone cannot open apps from here (Android 11 or newer is needed)."
        }
        let errors = log.components(separatedBy: "\n").compactMap { errorLine.first($0)?[1] ?? nil }
        if let last = errors.last { return Text.cleanText(last, 160) }
        return "The app could not be opened."
    }

    private static let dropped = Rx("Dropping \\w+ event targeting \\S+ ([A-Za-z][\\w.]*)/\\S+ .*DROP_INPUT")
    private static let windowLine = Rx(
        "name=[0-9a-f]+ ([A-Za-z][\\w.]*)/\\S+, id=\\d+, displayId=(\\d+), inputConfig=([^,]*),.*?ActivityRecord\\{\\S+ u\\d+ \\S+ t(\\d+)\\}")

    /// A logcat line of InputDispatcher dropping input for a protected window -> that app's package.
    static func droppedPackage(_ line: String?) -> String? { dropped.first(line ?? "")?[1] ?? nil }

    struct AppWindow: Equatable, Sendable {
        var display: Int
        var task: Int
        var sensitive: Bool
        var drop: Bool
        init(_ display: Int, _ task: Int, _ sensitive: Bool, _ drop: Bool) {
            self.display = display; self.task = task; self.sensitive = sensitive; self.drop = drop
        }
    }

    /// `dumpsys input` -> PACKAGE's windows.
    static func appWindows(_ text: String?, _ package: String) -> [AppWindow] {
        windowLine.all(text ?? "").compactMap { m in
            guard m[1] == package, let display = Int(m[2] ?? ""), let task = Int(m[4] ?? "") else { return nil }
            let config = m[3] ?? ""
            return AppWindow(display, task, config.contains("SENSITIVE_FOR_PRIVACY"), config.contains("DROP_INPUT"))
        }
    }

    private static let fpsLine = Rx("^INFO: (\\d+) fps\\b")

    /// scrcpy --print-fps's line ("INFO: 30 fps") -> the frames shown in the last second, else nil.
    static func fpsOf(_ line: String?) -> Int? {
        fpsLine.first((line ?? "").trimmingCharacters(in: .whitespacesAndNewlines))?[1].flatMap { Int($0) }
    }

    private static let displayIdRx = Rx("\\(id=(\\d+)\\)")

    /// scrcpy's "New display: 1080x2400/420 (id=12)" -> 12.
    static func newDisplayId(_ line: String?) -> Int? {
        guard let line, line.contains("New display") else { return nil }
        return displayIdRx.first(line)?[1].flatMap { Int($0) }
    }

    /// KiteOS sessions.close_task_command: takes PACKAGE's tasks off the phone's recent apps, unless the phone's own
    /// screen shows that app (EVEN_IN_USE: it is there only because KiteOS handed it over).
    static func closeTaskCommand(_ package: String, evenInUse: Bool = false) -> String {
        let pat = package.replacingOccurrences(of: ".", with: "\\.")
        let keep = evenInUse ? "" :
            "top=$(dumpsys activity activities 2>/dev/null | grep -m1 topResumedActivity); " +
            "case \"$top\" in *' \(package)/'*) exit 0;; esac; "
        return keep + "for t in $(dumpsys activity recents 2>/dev/null | " +
            "sed -n 's/.*Task{[0-9a-f]* #\\([0-9]*\\) .*[AI]=[0-9]*:\(pat)[ }].*/\\1/p'); " +
            "do am stack remove $t; done"
    }
}
