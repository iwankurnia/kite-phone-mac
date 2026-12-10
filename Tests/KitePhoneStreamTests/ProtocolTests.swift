// The server-to-client side: packet headers (demuxer.c), codec ids, the device name, device messages
// (app/tests/test_device_msg_deserialize.c).
import Foundation
import Testing
@testable import KitePhoneStream

@Suite struct ProtocolTests {
    init() { TestHome.setUp() }

    @Test func sessionHeader() {
        let h: [UInt8] = [0x80, 0, 0, 0x01, 0, 0, 0x04, 0x38, 0, 0, 0x09, 0x60]
        #expect(StreamProtocol.parseHeader(h) == .session(width: 1080, height: 2400, clientResized: true))
        let h2: [UInt8] = [0x80, 0, 0, 0x00, 0, 0, 0x02, 0xD0, 0, 0, 0x05, 0x00]
        #expect(StreamProtocol.parseHeader(h2) == .session(width: 720, height: 1280, clientResized: false))
    }

    @Test func configPacketHeader() {
        // PACKET_FLAG_CONFIG, size 27
        let h: [UInt8] = [0x40, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 27]
        #expect(StreamProtocol.parseHeader(h) == .media(pts: 0, config: true, keyFrame: false, size: 27))
    }

    @Test func keyFramePacketHeader() {
        // key frame flag | pts 0x0102030405, size 0x00010203
        let h: [UInt8] = [0x20, 0, 0, 0x01, 0x02, 0x03, 0x04, 0x05, 0x00, 0x01, 0x02, 0x03]
        #expect(StreamProtocol.parseHeader(h) == .media(pts: 0x01_0203_0405, config: false, keyFrame: true, size: 0x10203))
    }

    @Test func plainPacketHeaderAndShortHeader() {
        let h: [UInt8] = [0, 0, 0, 0, 0, 0, 0x03, 0xE8, 0, 0, 0x10, 0]
        #expect(StreamProtocol.parseHeader(h) == .media(pts: 1000, config: false, keyFrame: false, size: 4096))
        #expect(StreamProtocol.parseHeader([0, 1, 2]) == nil)
    }

    @Test func codecIds() {
        #expect(StreamProtocol.codecId(0x6832_3634) == .h264)
        #expect(StreamProtocol.codecId(0x6832_3635) == .h265)
        #expect(StreamProtocol.codecId(0) == .disabled)
        #expect(StreamProtocol.codecId(1) == .configurationError)
        #expect(StreamProtocol.codecId(0x0061_7631) == .unsupported(0x0061_7631))
        #expect(StreamProtocol.be32(Array("h264".utf8), 0) == StreamProtocol.codecH264)
    }

    @Test func deviceName() {
        var field = [UInt8](repeating: 0, count: 64)
        let name = Array("Pixel 9 Pro".utf8)
        field.replaceSubrange(0..<name.count, with: name)
        #expect(StreamProtocol.deviceName(field) == "Pixel 9 Pro")
        let full = [UInt8](repeating: UInt8(ascii: "x"), count: 64)
        #expect(StreamProtocol.deviceName(full).count == 64)
    }

    @Test func deviceMessageClipboard() {
        let input: [UInt8] = [0x00, 0x00, 0x00, 0x00, 0x03, 0x41, 0x42, 0x43]
        #expect(DeviceMessage.parse(input) == .message(.clipboard("ABC"), 8))
        #expect(DeviceMessage.parse(Array(input[0..<6])) == .incomplete)
    }

    @Test func deviceMessageAck() {
        let input: [UInt8] = [0x01, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08]
        #expect(DeviceMessage.parse(input) == .message(.ackClipboard(sequence: 0x0102_0304_0506_0708), 9))
    }

    @Test func deviceMessageUhid() {
        let input: [UInt8] = [0x02, 0, 42, 0, 5, 1, 2, 3, 4, 5, 0xAA]
        #expect(DeviceMessage.parse(input) == .message(.uhidOutput(id: 42, data: [1, 2, 3, 4, 5]), 10))
    }

    @Test func deviceMessageUnknown() {
        #expect(DeviceMessage.parse([0x09, 0]) == .invalid)
        #expect(DeviceMessage.parse([]) == .incomplete)
    }
}
