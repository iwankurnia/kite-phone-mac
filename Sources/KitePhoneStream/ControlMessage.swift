// scrcpy's control messages, client to server, byte for byte as scrcpy 5.0.1's C client writes them
// (app/src/control_msg.c sc_control_msg_serialize) and its server reads them
// (server/.../control/ControlMessageReader.java). Big-endian throughout.
import Foundation

/// Where a touch or scroll happens: a point in the video frame's pixels plus the frame's size, which the
/// server checks against the size it is streaming (it drops events meant for an older size).
public struct ControlPosition: Equatable, Sendable {
    public var x: Int32
    public var y: Int32
    public var width: UInt16
    public var height: UInt16
    public init(x: Int32, y: Int32, width: UInt16, height: UInt16) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }
}

/// sc_copy_key
public enum CopyKey: UInt8, Sendable { case none = 0, copy = 1, cut = 2 }

public enum ControlMessage: Equatable, Sendable {
    case injectKeycode(action: KeyAction, keycode: UInt32, repeatCount: UInt32, metaState: UInt32)
    case injectText(String)
    case injectTouch(action: MotionAction, pointerId: UInt64, position: ControlPosition, pressure: Float,
                     actionButton: UInt32, buttons: UInt32)
    /// hScroll / vScroll in [-16, 16] (one unit = one wheel notch).
    case injectScroll(position: ControlPosition, hScroll: Float, vScroll: Float, buttons: UInt32)
    case backOrScreenOn(action: KeyAction)
    case expandNotificationPanel
    case expandSettingsPanel
    case collapsePanels
    case getClipboard(copyKey: CopyKey)
    case setClipboard(sequence: UInt64, text: String, paste: Bool)
    case setDisplayPower(on: Bool)
    case rotateDevice
    case openHardKeyboardSettings
    /// "[+]package" ("+" = force-stop first); the server starts it on the display it streams.
    case startApp(String)
    case resetVideo
    case resizeDisplay(width: UInt16, height: UInt16)
    case scanFile(String)

    // enum sc_control_msg_type (ControlMessage.TYPE_*)
    public static let typeInjectKeycode: UInt8 = 0
    public static let typeInjectText: UInt8 = 1
    public static let typeInjectTouchEvent: UInt8 = 2
    public static let typeInjectScrollEvent: UInt8 = 3
    public static let typeBackOrScreenOn: UInt8 = 4
    public static let typeExpandNotificationPanel: UInt8 = 5
    public static let typeExpandSettingsPanel: UInt8 = 6
    public static let typeCollapsePanels: UInt8 = 7
    public static let typeGetClipboard: UInt8 = 8
    public static let typeSetClipboard: UInt8 = 9
    public static let typeSetDisplayPower: UInt8 = 10
    public static let typeRotateDevice: UInt8 = 11
    public static let typeOpenHardKeyboardSettings: UInt8 = 15
    public static let typeStartApp: UInt8 = 16
    public static let typeResetVideo: UInt8 = 17
    public static let typeResizeDisplay: UInt8 = 21
    public static let typeScanFile: UInt8 = 22

    /// SC_CONTROL_MSG_MAX_SIZE (1 << 18)
    public static let maxSize = 1 << 18
    /// SC_CONTROL_MSG_INJECT_TEXT_MAX_LENGTH
    public static let injectTextMaxLength = 300
    /// SC_CONTROL_MSG_CLIPBOARD_TEXT_MAX_LENGTH: type 1 + sequence 8 + paste 1 + length 4
    public static let clipboardTextMaxLength = maxSize - 14
    /// SC_CONTROL_MSG_SCAN_FILE_PATH_MAX_LENGTH
    public static let scanFilePathMaxLength = 256

    /// SC_POINTER_ID_MOUSE: the mouse (UINT64_C(-1)).
    public static let pointerIdMouse = UInt64.max
    /// SC_POINTER_ID_GENERIC_FINGER (UINT64_C(-2)).
    public static let pointerIdGenericFinger = UInt64.max - 1

    /// sc_control_msg_serialize
    public func serialized() -> Data {
        var w = ByteWriter()
        switch self {
        case let .injectKeycode(action, keycode, repeatCount, metaState):
            w.u8(Self.typeInjectKeycode)
            w.u8(action.rawValue)
            w.u32(keycode)
            w.u32(repeatCount)
            w.u32(metaState)
        case let .injectText(text):
            w.u8(Self.typeInjectText)
            w.string32(text, max: Self.injectTextMaxLength)
        case let .injectTouch(action, pointerId, position, pressure, actionButton, buttons):
            w.u8(Self.typeInjectTouchEvent)
            w.u8(action.rawValue)
            w.u64(pointerId)
            w.position(position)
            w.u16(Self.floatToU16FixedPoint(pressure))
            w.u32(actionButton)
            w.u32(buttons)
        case let .injectScroll(position, hScroll, vScroll, buttons):
            w.u8(Self.typeInjectScrollEvent)
            w.position(position)
            // Accept values in [-16, 16]; normalise to [-1, 1] for the i16 fixed point.
            let h = Self.floatToI16FixedPoint(min(max(hScroll / 16, -1), 1))
            let v = Self.floatToI16FixedPoint(min(max(vScroll / 16, -1), 1))
            w.u16(UInt16(bitPattern: h))
            w.u16(UInt16(bitPattern: v))
            w.u32(buttons)
        case let .backOrScreenOn(action):
            w.u8(Self.typeBackOrScreenOn)
            w.u8(action.rawValue)
        case .expandNotificationPanel:
            w.u8(Self.typeExpandNotificationPanel)
        case .expandSettingsPanel:
            w.u8(Self.typeExpandSettingsPanel)
        case .collapsePanels:
            w.u8(Self.typeCollapsePanels)
        case let .getClipboard(copyKey):
            w.u8(Self.typeGetClipboard)
            w.u8(copyKey.rawValue)
        case let .setClipboard(sequence, text, paste):
            w.u8(Self.typeSetClipboard)
            w.u64(sequence)
            w.u8(paste ? 1 : 0)
            w.string32(text, max: Self.clipboardTextMaxLength)
        case let .setDisplayPower(on):
            w.u8(Self.typeSetDisplayPower)
            w.u8(on ? 1 : 0)
        case .rotateDevice:
            w.u8(Self.typeRotateDevice)
        case .openHardKeyboardSettings:
            w.u8(Self.typeOpenHardKeyboardSettings)
        case let .startApp(name):
            w.u8(Self.typeStartApp)
            w.string8(name, max: 255)
        case .resetVideo:
            w.u8(Self.typeResetVideo)
        case let .resizeDisplay(width, height):
            w.u8(Self.typeResizeDisplay)
            w.u16(width)
            w.u16(height)
        case let .scanFile(path):
            w.u8(Self.typeScanFile)
            w.string32(path, max: Self.scanFilePathMaxLength)
        }
        return w.data
    }

    /// scrcpy's sc_control_msg_log wording, for our own log (texts are not logged: they may be private).
    public var logDescription: String {
        switch self {
        case let .injectKeycode(action, keycode, repeatCount, metaState):
            return "key \(action == .down ? "down" : "up") code=\(keycode) repeat=\(repeatCount) meta=\(String(metaState, radix: 16))"
        case let .injectText(text): return "text (\(text.utf8.count) bytes)"
        case let .injectTouch(action, _, position, _, _, _):
            return "touch \(action) position=\(position.x),\(position.y)"
        case let .injectScroll(position, h, v, _):
            return "scroll position=\(position.x),\(position.y) hscroll=\(h) vscroll=\(v)"
        case let .backOrScreenOn(action): return "back-or-screen-on \(action == .down ? "down" : "up")"
        case .expandNotificationPanel: return "expand notification panel"
        case .expandSettingsPanel: return "expand settings panel"
        case .collapsePanels: return "collapse panels"
        case let .getClipboard(copyKey): return "get clipboard copy_key=\(copyKey)"
        case let .setClipboard(sequence, text, paste):
            return "clipboard \(sequence) \(paste ? "paste" : "nopaste") (\(text.utf8.count) bytes)"
        case let .setDisplayPower(on): return "display power \(on ? "on" : "off")"
        case .rotateDevice: return "rotate device"
        case .openHardKeyboardSettings: return "open hard keyboard settings"
        case let .startApp(name): return "start app \"\(name)\""
        case .resetVideo: return "reset video"
        case let .resizeDisplay(width, height): return "resize display \(width)x\(height)"
        case let .scanFile(path): return "scan file \"\(path)\""
        }
    }

    /// Touch moves and scrolls may be dropped when the socket is busy (sc_control_msg_is_droppable: every
    /// message but UHID create/destroy; we keep key and button events too, so no key stays held down).
    public var isDroppable: Bool {
        switch self {
        case let .injectTouch(action, _, _, _, _, _): return action == .move || action == .hoverMove
        case .injectScroll: return true
        default: return false
        }
    }

    /// sc_float_to_u16fp: a float in [0, 1] as an unsigned 16-bit fixed-point value.
    public static func floatToU16FixedPoint(_ f: Float) -> UInt16 {
        let clamped = min(max(f, 0), 1)
        let u = UInt32(clamped * 65536)          // C conversion truncates towards zero
        return u >= 0xffff ? 0xffff : UInt16(u)
    }

    /// sc_float_to_i16fp: a float in [-1, 1] as a signed 16-bit fixed-point value.
    public static func floatToI16FixedPoint(_ f: Float) -> Int16 {
        let clamped = min(max(f, -1), 1)
        let i = Int32(clamped * 32768)
        return i >= 0x7fff ? 0x7fff : Int16(i)
    }

    /// sc_str_utf8_truncation_index: the byte length of the longest prefix of at most maxLength bytes that
    /// does not cut a UTF-8 character.
    public static func utf8TruncationIndex(_ bytes: [UInt8], maxLength: Int) -> Int {
        if bytes.count <= maxLength { return bytes.count }
        var len = maxLength
        // a continuation byte is 10xxxxxx: step back to the start of the character it belongs to
        while len > 0 && (bytes[len] & 0xC0) == 0x80 { len -= 1 }
        return len
    }
}

/// Big-endian writer (sc_write16be / sc_write32be / sc_write64be).
struct ByteWriter {
    var data = Data()
    mutating func u8(_ v: UInt8) { data.append(v) }
    mutating func u16(_ v: UInt16) { data.append(UInt8(v >> 8)); data.append(UInt8(v & 0xff)) }
    mutating func u32(_ v: UInt32) {
        for shift in stride(from: 24, through: 0, by: -8) { data.append(UInt8((v >> UInt32(shift)) & 0xff)) }
    }
    mutating func u64(_ v: UInt64) {
        for shift in stride(from: 56, through: 0, by: -8) { data.append(UInt8((v >> UInt64(shift)) & 0xff)) }
    }
    mutating func position(_ p: ControlPosition) {
        u32(UInt32(bitPattern: p.x)); u32(UInt32(bitPattern: p.y)); u16(p.width); u16(p.height)
    }
    /// write_string: 4-byte length + UTF-8 bytes (truncated, not NUL-terminated)
    mutating func string32(_ s: String, max: Int) {
        let bytes = Array(s.utf8)
        let len = ControlMessage.utf8TruncationIndex(bytes, maxLength: max)
        u32(UInt32(len)); data.append(contentsOf: bytes[0..<len])
    }
    /// write_string_tiny: 1-byte length + UTF-8 bytes
    mutating func string8(_ s: String, max: Int) {
        let bytes = Array(s.utf8)
        let len = ControlMessage.utf8TruncationIndex(bytes, maxLength: Swift.min(max, 255))
        u8(UInt8(len)); data.append(contentsOf: bytes[0..<len])
    }
}
