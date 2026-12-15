// KiteOS Phone from the command line (KiteOS usr/bin/phonectl; Windows Agent/Cli.cs): the same binary run with
// arguments, `KitePhone.app/Contents/MacOS/KitePhone status`. A thin client of the resident app over its socket
// (SocketServer); the app is started (in the menu bar) when it is not running, for the commands that need it.
import AppKit
import Foundation
import KitePhoneCore

public enum Cli {
    static let usage = """
        KitePhone                              (no arguments) the Phone window
          state                                paired phone, its state, open apps
          pair                                 QR pairing: prints the code to scan
          pair-code ADDR CODE                  "Pair device with pairing code" (Android 11+)
          connect ADDR                         connect to ip:port (Wireless debugging)
          apps [PHONE]                         the phone's apps
          refresh [PHONE]                      read the app list again
          launch [PHONE] PKG                   open an app in a window (or bring it forward)
          close [PHONE] PKG                    close that window (PKG "screen": the phone's own screen)
          forget [PHONE]                       forget the phone and everything kept for it
          disconnect [PHONE]                   close its windows and drop the Wi-Fi connection
          reconnect [PHONE]                    try to reach a phone that is away, now
          screen [PHONE]                       the phone's own screen in a window
          status [PHONE]                       battery, Wi-Fi, mobile network and the link
          volume [PHONE] LEVEL                 the phone's media volume (status shows its range)
          ringer [PHONE] normal|vibrate|silent ring, vibrate or mute the phone
          media [PHONE] play-pause|next|previous  what the phone plays
          restart-adb                          restart the connection (adb's server) and look for the phone again
          keys                                 what the keys do in a phone app's window
          fit APP-ID                           switch an app between following its window and the phone's
                                               own size (APP-ID: phone.<phone>.<package>)
          quality APP-ID                       that window's picture quality menu (the title bar's quality
                                               button; that window only)
          set SETTING on|off                   screen-off, sound, prefer-cable, link, notifications,
                                               clipboard, vibrate, start-at-login
          set quality auto|100|90|80|70|60|50  the picture quality app windows open at
          show                                 the Phone window
          start                                start KiteOS Phone in the menu bar if a phone is paired
          quit                                 quit KiteOS Phone (its windows close, adb stops); returns
                                               when it has gone

        PHONE can be left out: the phone in use (several can be paired, one is used at a time).
        """

    static let settingNames: [(cli: String, name: String)] = [
        ("screen-off", "screen_off"), ("sound", "sound"), ("prefer-cable", "prefer_cable"), ("link", "link"),
        ("notifications", "notifications"), ("clipboard", "clipboard"), ("vibrate", "vibrate"),
        ("start-at-login", "start_at_login"),
    ]

    static let commands: Set<String> = [
        "state", "pair", "pair-code", "connect", "apps", "refresh", "launch", "close", "forget", "disconnect",
        "reconnect", "screen", "status", "volume", "ringer", "media", "restart-adb", "keys", "fit", "quality", "set", "show",
        "start", "quit", "help", "-h", "--help",
    ]

    struct CliError: Error {
        let message: String
        let code: Int32
        init(_ message: String, _ code: Int32 = 1) { self.message = message; self.code = code }
    }

    /// ARGS without the program's own path: a command for the resident app (not the app's own start, nor the
    /// arguments macOS gives an app it opens, such as -psn_ or -NSDocumentRevisionsDebugMode).
    public static func isCommand(_ args: [String]) -> Bool {
        guard let first = args.first else { return false }
        return commands.contains(first)
    }

    /// Runs one command; returns the exit code (0 done, 1 failed, 2 usage, 130 cancelled).
    public static func run(_ args: [String]) -> Int32 {
        let cmd = args.first ?? "state"
        let rest = Array(args.dropFirst())
        do {
            return try command(cmd, rest)
        } catch let e as CliError {
            FileHandle.standardError.write(Data("KitePhone: \(e.message)\n".utf8))
            return e.code
        } catch {
            FileHandle.standardError.write(Data("KitePhone: \(error.localizedDescription)\n".utf8))
            return 1
        }
    }

    static func out(_ text: String) {
        FileHandle.standardOutput.write(Data((text + "\n").utf8))
    }

    static func command(_ cmd: String, _ rest: [String]) throws -> Int32 {
        if ["-h", "--help", "help"].contains(cmd) {
            out(usage)
            return 0
        }
        if cmd == "start" {
            // at login: nothing runs for phones on a Mac that has none paired
            if paired() { _ = try connect(start: true) }
            return 0
        }
        if cmd == "quit" { return try quit() }
        let client = try connect(start: true)
        defer { client.close() }
        if cmd == "show" {
            _ = try client.call("Show")
            return 0
        }
        guard let state = try client.call("GetState").object else { throw CliError("no answer from KiteOS Phone") }
        let phones = (state["phones"]?.array ?? []).compactMap(\.object)
        switch cmd {
        case "state":
            printState(state, phones)
        case "pair":
            return try pair(client)
        case "pair-code":
            guard rest.count == 2 else { throw CliError("KitePhone pair-code IP:PORT CODE", 2) }
            _ = try client.call("PairWithCode", .string(rest[0]), .string(rest[1]))
        case "connect":
            guard rest.count == 1 else { throw CliError("KitePhone connect IP:PORT", 2) }
            _ = try client.call("ConnectAddress", .string(rest[0]))
        case "apps":
            for a in (try client.call("ListApps", .string(try pick(phones, rest).phone)).array ?? []) {
                let pkg = str(a["package"])
                out(pkg.padding(toLength: max(40, pkg.count), withPad: " ", startingAt: 0) + " " + str(a["label"]))
            }
        case "refresh":
            _ = try client.call("RefreshApps", .string(try pick(phones, rest).phone))
        case "launch", "close":
            let (phone, pkg) = try pick(phones, rest, needPackage: true)
            try told(client) {
                _ = try client.call(cmd == "launch" ? "LaunchApp" : "CloseApp", .string(phone), .string(pkg ?? ""))
            }
        case "forget":
            _ = try client.call("Forget", .string(try pick(phones, rest).phone))
        case "disconnect":
            _ = try client.call("Disconnect", .string(try pick(phones, rest).phone))
        case "reconnect":
            _ = try client.call("Reconnect", .string(try pick(phones, rest).phone))
        case "screen":
            let phone = try pick(phones, rest).phone
            try told(client) { _ = try client.call("MirrorScreen", .string(phone)) }
        case "restart-adb":
            _ = try client.call("RestartConnection")
        case "keys":
            FileHandle.standardOutput.write(Data(str(try client.call("Keys")).utf8))
        case "volume":
            guard let last = rest.last, let level = Int(last) else { throw CliError("KitePhone volume [PHONE] LEVEL", 2) }
            _ = try client.call("SetVolume", .string(try pick(phones, Array(rest.dropLast())).phone), .int(Int64(level)))
        case "ringer":
            guard let mode = rest.last else { throw CliError("KitePhone ringer [PHONE] normal|vibrate|silent", 2) }
            _ = try client.call("SetRinger", .string(try pick(phones, Array(rest.dropLast())).phone), .string(mode))
        case "media":
            guard let key = rest.last else { throw CliError("KitePhone media [PHONE] play-pause|next|previous", 2) }
            _ = try client.call("MediaKey", .string(try pick(phones, Array(rest.dropLast())).phone), .string(key))
        case "status":
            printStatus(try client.call("GetPhoneStatus", .string(try pick(phones, rest).phone)).object)
        case "fit":
            guard rest.count == 1, let (phone, pkg) = parseAppId(rest[0]) else {
                throw CliError("KitePhone fit phone.<phone>.<package>", 2)
            }
            out(str(try client.call("ToggleFit", .string(phone), .string(pkg))))
        case "quality":
            guard rest.count == 1, let (phone, pkg) = parseAppId(rest[0]) else {
                throw CliError("KitePhone quality phone.<phone>.<package>", 2)
            }
            _ = try client.call("QualityMenu", .string(phone), .string(pkg))
        case "set" where rest.first == "quality":
            guard rest.count == 2, let q = qualityChoice(rest[1]) else {
                throw CliError("KitePhone set quality auto|" + PhoneResolution.qualitySteps.map(String.init).joined(separator: "|"), 2)
            }
            _ = try client.call("SetSetting", .string("quality"), .int(Int64(q)))
        case "set":
            guard rest.count == 2, let name = settingNames.first(where: { $0.cli == rest[0] })?.name,
                  rest[1] == "on" || rest[1] == "off" else {
                throw CliError("KitePhone set " + settingNames.map(\.cli).joined(separator: "|") + " on|off", 2)
            }
            _ = try client.call("SetSetting", .string(name), .bool(rest[1] == "on"))
        default:
            FileHandle.standardError.write(Data((usage + "\n").utf8))
            return 2
        }
        return 0
    }

    /// `set quality WORD`: "auto" (0) or a step; nil for anything else.
    static func qualityChoice(_ word: String) -> Int? {
        let q = word == "auto" ? 0 : (Int(word.hasSuffix("%") ? String(word.dropLast()) : word) ?? -1)
        return PhoneResolution.isChoice(q) ? q : nil
    }

    /// KiteOS phonectl: a launch whose output nobody reads (stdout is not a terminal) is told as a notification.
    static func told(_ client: Client, _ call: () throws -> Void) throws {
        do {
            try call()
        } catch let e as CliError {
            if isatty(STDOUT_FILENO) == 0 { _ = try? client.call("Notify", .string(e.message)) }
            throw e
        }
    }

    /// "phone.<id>.<pkg>" (Paths.appIdFor, KiteOS's app id) -> (id, pkg).
    static func parseAppId(_ appId: String) -> (phone: String, package: String)? {
        guard appId.hasPrefix("phone.") else { return nil }
        let rest = appId.dropFirst(6)
        guard let dot = rest.firstIndex(of: ".") else { return nil }
        let phone = String(rest[..<dot]), pkg = String(rest[rest.index(after: dot)...])
        return Names.validId(phone) && Names.validPackage(pkg) ? (phone, pkg) : nil
    }

    /// KiteOS pick: [PHONE] [PKG] -> (phone, pkg); the phone in use when left out (the agent lists it first).
    static func pick(_ phones: [JSONObject], _ args: [String], needPackage: Bool = false) throws -> (phone: String, package: String?) {
        let ids = phones.map { str($0["id"]) }
        if needPackage {
            if args.count == 2 { return (args[0], args[1]) }
            if args.count == 1, let first = ids.first { return (first, args[0]) }
            throw CliError("say which app (and which phone)")
        }
        if let first = args.first { return (first, nil) }
        if let first = ids.first { return (first, nil) }
        throw CliError("no phone is paired")
    }

    static func str(_ v: JSONValue?) -> String {
        guard let v else { return "" }
        if let s = v.string { return s }
        return v.text()
    }

    static func printState(_ state: JSONObject, _ phones: [JSONObject]) {
        if state["installed"]?.isTrue != true {
            out("The phone tools are missing: install KitePhone.app again.")
        }
        for ph in phones {
            let android = str(ph["android"])
            out("\(str(ph["id"]))  \(str(ph["name"]))  Android \(android.isEmpty ? "?" : android)  " +
                "\(str(ph["state"]))\(ph["wifi"]?.isTrue == true ? " (Wi-Fi)" : "")")
        }
        if phones.isEmpty { out("No phone is paired: KitePhone pair") }
        for o in (state["other"]?.array ?? []).compactMap(\.object) {
            out("also connected: \(str(o["serial"])) (\(str(o["why"])))")
        }
        for s in (state["sessions"]?.array ?? []).compactMap(\.object) {
            out("open: \(str(s["label"])) (\(str(s["package"])))")
        }
        if !phones.isEmpty, let conf = state["settings"]?.object {
            out("screen-off \(conf["screen_off"]?.isTrue == true ? "on" : "off"), sound \(conf["sound"]?.isTrue == true ? "on" : "off")")
        }
    }

    static func printStatus(_ st: JSONObject?) {
        guard let st else {
            out("Reading the phone: ask again in a moment.")
            return
        }
        var parts: [String] = []
        if let b = st["battery"], b.isNumber { parts.append("Battery \(b.text()) %" + (st["charging"]?.isTrue == true ? ", charging" : "")) }
        let wifi = str(st["wifi"]), mobile = str(st["mobile"])
        parts.append(wifi.isEmpty ? "No Wi-Fi" : "Wi-Fi " + wifi)
        parts.append(mobile.isEmpty ? "No mobile network" : mobile)
        out("\(str(st["name"])): \(parts.joined(separator: " · "))")
        if let link = st["link"]?.object {
            var words = link["connected"]?.isTrue == true ? "Connected by " + (str(link["how"]) == "wifi" ? "Wi-Fi" : "cable") : "Not connected"
            if let ms = link["ms"], ms.isNumber { words += " · \(ms.text()) ms" }
            if let fps = link["fps"], fps.isNumber { words += " · \(fps.text()) fps" }
            out(words)
        }
        if let media = st["media"]?.object {
            let artist = str(media["artist"])
            out("\(media["playing"]?.isTrue == true ? "Playing" : "Paused"): \(str(media["title"]))" + (artist.isEmpty ? "" : " · " + artist))
        }
        let ringer = str(st["ringer"])
        if !ringer.isEmpty { out("Ringer: " + ringer) }
        if let vol = st["volume"], vol.isNumber, let vmax = st["volume_max"], vmax.isNumber {
            out("Media volume: \(vol.text()) of \(vmax.text())")
        }
    }

    static func pair(_ client: Client) throws -> Int32 {
        let payload = str(try client.call("StartPairing"))
        out("On the phone: Settings > Developer options > Wireless debugging > Pair device with QR code")
        do {
            for row in QrCode.toHalfBlocks(try QrCode.encode(payload)) { out(row) }
        } catch {
            out(payload)
        }
        let cancelled = Locked(false)
        signal(SIGINT, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global())
        source.setEventHandler { cancelled.value = true }
        source.resume()
        defer {
            source.cancel()
            signal(SIGINT, SIG_DFL)
        }
        var last: String?
        while true {
            if cancelled.value {
                _ = try? client.call("CancelPairing")
                return 130
            }
            let pr = try client.call("GetState")["pairing"]?.object
            let status = pr.map { str($0["status"]) } ?? "done"
            if status != last {
                switch status {
                case "waiting": out("Waiting for the phone...")
                case "pairing": out("Pairing...")
                case "connecting": out("Connecting...")
                case "done": out("Paired.")
                default: out(status)
                }
                last = status
            }
            if status == "failed" {
                out(str(pr?["error"]))
                return 1
            }
            if status == "done" { return 0 }
            for _ in 0..<10 where !cancelled.value { Thread.sleep(forTimeInterval: 0.1) }
        }
    }

    /// KiteOS paired(): phones.json lists a phone (read without starting anything).
    static func paired() -> Bool {
        (JsonFiles.load(Places.standard.phonesFile)?["phones"]?.object?.count ?? 0) > 0
    }

    // ------------------------------------------------------------------ the socket
    final class Client {
        let fd: Int32
        let reader: LineReader

        init(_ fd: Int32) {
            self.fd = fd
            reader = LineReader(fd, maxLine: 64 * 1024 * 1024)
        }

        func call(_ method: String, _ args: JSONValue...) throws -> JSONValue {
            let request = JSONValue.object(JSONObject([("method", .string(method)), ("args", .array(args))]))
            guard UnixSocket.writeAll(fd, request.text() + "\n") else { throw CliError("KiteOS Phone went away.") }
            guard let line = reader.next(timeout: 120) else { throw CliError("KiteOS Phone did not answer.") }
            guard let reply = JSONValue.parse(line), reply.object != nil else { throw CliError("KiteOS Phone went away.") }
            if reply["ok"]?.isTrue == true { return reply["result"] ?? .null }
            let message = str(reply["error"]?["message"])
            throw CliError(message.isEmpty ? "failed" : message)
        }

        func close() { Darwin.close(fd) }
    }

    static func tryConnect() -> Client? {
        UnixSocket.connect(Places.standard.socketPath).map { Client($0) }
    }

    /// Asks the resident app to quit (it is never started for this) and waits until it has gone.
    static func quit() throws -> Int32 {
        guard let client = tryConnect() else {
            out("KiteOS Phone is not running.")
            return 0
        }
        _ = try client.call("Quit")
        client.close()
        let until = Date(timeIntervalSinceNow: 20)
        while Date() < until {
            guard let c = tryConnect() else { return 0 }
            c.close()
            Thread.sleep(forTimeInterval: 0.2)
        }
        throw CliError("KiteOS Phone did not quit within 20 seconds.")
    }

    /// The arguments for `open` that start the resident app in the menu bar (Windows: KitePhone.exe --tray).
    static func openArgs() -> [String] {
        let bundle = Bundle.main.bundlePath
        if bundle.hasSuffix(".app") { return ["-g", "-a", bundle, "--args", "--menu-bar"] }
        return ["-g", "-b", Paths.bundleId, "--args", "--menu-bar"]
    }

    /// Connects to the resident app, starting it in the menu bar first when needed (up to 10 s).
    static func connect(start: Bool) throws -> Client {
        if let c = tryConnect() { return c }
        guard start else { throw CliError("KiteOS Phone is not running.") }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = openArgs()
        do {
            try p.run()
            p.waitUntilExit()
        } catch {
            throw CliError("KiteOS Phone would not start: \(error.localizedDescription)")
        }
        let until = Date(timeIntervalSinceNow: 10)
        while Date() < until {
            if let c = tryConnect() { return c }
            Thread.sleep(forTimeInterval: 0.2)
        }
        throw CliError("KiteOS Phone did not start.")
    }
}
