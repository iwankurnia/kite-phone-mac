// The window apps' wire (the resident app <-> one KitePhoneWindow helper per phone app). Every phone app window
// lives in a small helper app of its own (~/Applications/Apps on <phone>/<App>.app), so that it has its own Dock
// icon, name and ⌘-Tab entry; the agent stays in the resident app and drives the window over its Unix socket
// (Paths.socketPath). One JSON object a line each way, after the helper's hello:
//
//   helper -> app   {"method":"FrameHello","args":["<appId>","<phoneId>","<package>"]}
//   app -> helper   {"ok":true,"result":"frame"}                     (then the line stays open both ways)
//   app -> helper   {"frame":"open","request":{...}}   {"frame":"restart","request":{...}}   {"frame":"activate"}
//                   {"frame":"close"}   {"frame":"setFit","fit":true}   {"frame":"qualityMenu"}   {"frame":"quit"}
//                   {"frame":"badge","text":"3"}   (the Dock icon's notification badge; "" for none)
//   helper -> app   {"frame":"started"}   {"frame":"fps","n":30}   {"frame":"fitPressed"}   {"frame":"displayId","n":3}
//                   {"frame":"quality","n":60}
//                   {"frame":"ended","closedByUser":true}   {"frame":"ended","log":"...","pictureShown":false}
import Foundation

public enum FrameWire {
    /// The socket method a helper says first.
    public static let hello = "FrameHello"

    /// What the resident app tells a window app.
    public enum Command: Equatable, Sendable {
        case open(StreamRequest)
        case restart(StreamRequest)
        case activate
        case close
        case setFit(Bool)
        /// Opens the title bar's picture quality menu (KitePhone quality).
        case qualityMenu
        /// The app's notification badge on the window app's Dock icon (NoteBadge.text; "" for none).
        case badge(String)
        /// Nothing for this window app to show (the phone is not connected, a second copy): it quits.
        case quit
    }

    /// What a window app tells the resident app (AppFrame's callbacks).
    public enum Event: Equatable, Sendable {
        case started
        case fps(Int)
        case fitPressed
        /// A picture quality step chosen in the window's menu (per cent).
        case quality(Int)
        case displayId(Int)
        case ended(StreamEnd)
    }

    private struct Line: Codable {
        var frame: String
        var request: StreamRequest?
        var fit: Bool?
        var n: Int?
        var closedByUser: Bool?
        var log: String?
        var pictureShown: Bool?
        var text: String?
    }

    private static func text(_ line: Line) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(line), let s = String(data: data, encoding: .utf8) else { return "{}" }
        return s       // JSONEncoder escapes line breaks inside strings: always one line
    }

    private static func line(_ text: String) -> Line? {
        guard let data = text.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(Line.self, from: data)
    }

    public static func encode(_ c: Command) -> String {
        switch c {
        case .open(let r): return text(Line(frame: "open", request: r))
        case .restart(let r): return text(Line(frame: "restart", request: r))
        case .activate: return text(Line(frame: "activate"))
        case .close: return text(Line(frame: "close"))
        case .setFit(let b): return text(Line(frame: "setFit", fit: b))
        case .qualityMenu: return text(Line(frame: "qualityMenu"))
        case .badge(let t): return text(Line(frame: "badge", text: t))
        case .quit: return text(Line(frame: "quit"))
        }
    }

    public static func decodeCommand(_ s: String) -> Command? {
        guard let l = line(s) else { return nil }
        switch l.frame {
        case "open": return l.request.map { .open($0) }
        case "restart": return l.request.map { .restart($0) }
        case "activate": return .activate
        case "close": return .close
        case "setFit": return l.fit.map { .setFit($0) }
        case "qualityMenu": return .qualityMenu
        case "badge": return .badge(String((l.text ?? "").prefix(4)))
        case "quit": return .quit
        default: return nil
        }
    }

    public static func encode(_ e: Event) -> String {
        switch e {
        case .started: return text(Line(frame: "started"))
        case .fps(let n): return text(Line(frame: "fps", n: n))
        case .fitPressed: return text(Line(frame: "fitPressed"))
        case .quality(let n): return text(Line(frame: "quality", n: n))
        case .displayId(let n): return text(Line(frame: "displayId", n: n))
        case .ended(.closedByUser): return text(Line(frame: "ended", closedByUser: true))
        case .ended(.ended(let log, let shown)):
            return text(Line(frame: "ended", closedByUser: false, log: log, pictureShown: shown))
        }
    }

    public static func decodeEvent(_ s: String) -> Event? {
        guard let l = line(s) else { return nil }
        switch l.frame {
        case "started": return .started
        case "fps": return l.n.map { .fps($0) }
        case "fitPressed": return .fitPressed
        case "quality": return l.n.map { .quality($0) }
        case "displayId": return l.n.map { .displayId($0) }
        case "ended":
            if l.closedByUser == true { return .ended(.closedByUser) }
            return .ended(.ended(log: l.log ?? "", started: l.pictureShown ?? false))
        default: return nil
        }
    }

    /// The hello line a window app sends.
    public static func helloLine(appId: String, phoneId: String, package: String) -> String {
        struct Hello: Codable { var method: String; var args: [String] }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = (try? encoder.encode(Hello(method: hello, args: [appId, phoneId, package]))) ?? Data()
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    /// The resident app's answer to a hello: from here on the line carries frame messages.
    public static let helloAccepted = "{\"ok\":true,\"result\":\"frame\"}"
}
