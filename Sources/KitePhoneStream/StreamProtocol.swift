// The server-to-client side of scrcpy 5.0.1's protocol (doc/develop.md; server Streamer.java and
// DesktopConnection.java; client demuxer.c, server.c device_read_info, device_msg.c):
//
//   video socket:   dummy byte (tunnel forward only) · device name (64 bytes) · codec id (4) ·
//                   session header (12) · then packets: 12-byte header + payload, or a 12-byte session header
//   control socket: device messages (clipboard, clipboard ack, UHID output)
import Foundation

public enum StreamProtocol {
    /// DEVICE_NAME_FIELD_LENGTH
    public static let deviceNameLength = 64
    /// SC_PACKET_HEADER_SIZE
    public static let headerSize = 12

    /// Streamer.PACKET_FLAG_* / demuxer.c SC_PACKET_FLAG_*
    public static let flagSession: UInt64 = 1 << 63
    public static let flagConfig: UInt64 = 1 << 62
    public static let flagKeyFrame: UInt64 = 1 << 61
    public static let ptsMask: UInt64 = flagKeyFrame - 1

    /// Codec ids: the name in ASCII (demuxer.c SC_CODEC_ID_*).
    public static let codecH264: UInt32 = 0x6832_3634   // "h264"
    public static let codecH265: UInt32 = 0x6832_3635   // "h265"
    public static let codecAV1: UInt32 = 0x0061_7631    // "av1"

    /// The device name field: UTF-8 up to the first NUL (the server pads with zeros).
    public static func deviceName(_ field: [UInt8]) -> String {
        let bytes = field.prefix(deviceNameLength)
        let end = bytes.firstIndex(of: 0) ?? bytes.endIndex
        return String(decoding: bytes[bytes.startIndex..<end], as: UTF8.self)
    }

    public enum CodecId: Equatable, Sendable {
        /// 0: the device disabled the stream (could not capture)
        case disabled
        /// 1: a configuration error on the device: stop
        case configurationError
        case h264
        case h265
        case unsupported(UInt32)
    }

    public static func codecId(_ value: UInt32) -> CodecId {
        switch value {
        case 0: return .disabled
        case 1: return .configurationError
        case codecH264: return .h264
        case codecH265: return .h265
        default: return .unsupported(value)
        }
    }

    public enum PacketHeader: Equatable, Sendable {
        /// A new video session: the frame size (a new display size, a rotation); clientResized = the size
        /// follows a RESIZE_DISPLAY request of ours.
        case session(width: UInt32, height: UInt32, clientResized: Bool)
        /// A media packet of `size` bytes; config = codec configuration (SPS/PPS...), no picture of its own.
        case media(pts: UInt64, config: Bool, keyFrame: Bool, size: UInt32)
    }

    /// sc_demuxer_recv_header + sc_demuxer_parse_session / sc_demuxer_recv_packet.
    public static func parseHeader(_ b: [UInt8]) -> PacketHeader? {
        guard b.count >= headerSize else { return nil }
        if b[0] & 0x80 != 0 {
            return .session(width: be32(b, 4), height: be32(b, 8), clientResized: b[3] & 1 != 0)
        }
        let ptsFlags = be64(b, 0)
        let size = be32(b, 8)
        let config = ptsFlags & flagConfig != 0
        return .media(pts: config ? 0 : ptsFlags & ptsMask, config: config, keyFrame: ptsFlags & flagKeyFrame != 0,
                      size: size)
    }

    static func be32(_ b: [UInt8], _ i: Int) -> UInt32 {
        (UInt32(b[i]) << 24) | (UInt32(b[i + 1]) << 16) | (UInt32(b[i + 2]) << 8) | UInt32(b[i + 3])
    }

    static func be64(_ b: [UInt8], _ i: Int) -> UInt64 {
        (UInt64(be32(b, i)) << 32) | UInt64(be32(b, i + 4))
    }
}

/// Device messages (DeviceMessageWriter.java / device_msg.c). With clipboard_autosync=false the server only
/// sends a clipboard message when asked (GET_CLIPBOARD); they are read so the socket never fills up.
public enum DeviceMessage: Equatable, Sendable {
    case clipboard(String)
    case ackClipboard(sequence: UInt64)
    case uhidOutput(id: UInt16, data: [UInt8])

    public static let typeClipboard: UInt8 = 0
    public static let typeAckClipboard: UInt8 = 1
    public static let typeUhidOutput: UInt8 = 2

    public enum Parse: Equatable, Sendable {
        /// A message and the bytes it took.
        case message(DeviceMessage, Int)
        /// Not complete yet: read more.
        case incomplete
        /// An unknown type: the stream cannot be followed any more (scrcpy stops reading).
        case invalid
    }

    /// sc_device_msg_deserialize
    public static func parse(_ b: [UInt8]) -> Parse {
        guard let type = b.first else { return .incomplete }
        switch type {
        case typeClipboard:
            guard b.count >= 5 else { return .incomplete }
            let len = Int(StreamProtocol.be32(b, 1))
            guard len <= b.count - 5 else { return .incomplete }
            return .message(.clipboard(String(decoding: b[5..<(5 + len)], as: UTF8.self)), 5 + len)
        case typeAckClipboard:
            guard b.count >= 9 else { return .incomplete }
            return .message(.ackClipboard(sequence: StreamProtocol.be64(b, 1)), 9)
        case typeUhidOutput:
            guard b.count >= 5 else { return .incomplete }
            let id = UInt16(b[1]) << 8 | UInt16(b[2])
            let size = Int(UInt16(b[3]) << 8 | UInt16(b[4]))
            guard size <= b.count - 5 else { return .incomplete }
            return .message(.uhidOutput(id: id, data: Array(b[5..<(5 + size)])), 5 + size)
        default:
            return .invalid
        }
    }
}
