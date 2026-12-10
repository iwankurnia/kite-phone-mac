// Control messages byte for byte against scrcpy 5.0.1's own tests: app/tests/test_control_msg_serialize.c
// (what the C client writes) and server/src/test/.../ControlMessageReaderTest.java (what the server reads).
import Foundation
import Testing
@testable import KitePhoneStream

private func bytes(_ m: ControlMessage) -> [UInt8] { Array(m.serialized()) }

@Suite struct ControlMessageTests {
    init() { TestHome.setUp() }

    @Test func injectKeycode() {
        // test_serialize_inject_keycode: UP, ENTER, repeat 5, SHIFT_ON | SHIFT_LEFT_ON
        let m = ControlMessage.injectKeycode(action: .up, keycode: AndroidKey.enter, repeatCount: 5,
                                             metaState: AndroidMeta.shiftOn | AndroidMeta.shiftLeftOn)
        #expect(bytes(m) == [0x00, 0x01, 0x00, 0x00, 0x00, 0x42, 0x00, 0x00, 0x00, 0x05, 0x00, 0x00, 0x00, 0x41])
    }

    @Test func injectKeycodeCtrlAsTheServerReadsIt() {
        // ControlMessageReaderTest.testParseKeycodeEvent: UP, ENTER, repeat 5, META_CTRL_ON
        let m = ControlMessage.injectKeycode(action: .up, keycode: 66, repeatCount: 5, metaState: AndroidMeta.ctrlOn)
        #expect(bytes(m) == [0x00, 0x01, 0, 0, 0, 66, 0, 0, 0, 5, 0x00, 0x00, 0x10, 0x00])
    }

    @Test func injectText() {
        let m = ControlMessage.injectText("hello, world!")
        #expect(bytes(m) == [0x01, 0x00, 0x00, 0x00, 0x0d] + Array("hello, world!".utf8))
    }

    @Test func injectTextLongIsCutAt300() {
        let m = ControlMessage.injectText(String(repeating: "a", count: 400))
        let b = bytes(m)
        #expect(b.count == 5 + 300)
        #expect(Array(b[0..<5]) == [0x01, 0x00, 0x00, 0x01, 0x2c])
        #expect(b[5...].allSatisfy { $0 == UInt8(ascii: "a") })
    }

    @Test func injectTouch() {
        // test_serialize_inject_touch_event
        let m = ControlMessage.injectTouch(action: .down, pointerId: 0x1234_5678_8765_4321,
                                           position: ControlPosition(x: 100, y: 200, width: 1080, height: 1920),
                                           pressure: 1, actionButton: MotionButton.primary, buttons: MotionButton.primary)
        #expect(bytes(m) == [
            0x02, 0x00,
            0x12, 0x34, 0x56, 0x78, 0x87, 0x65, 0x43, 0x21,
            0x00, 0x00, 0x00, 0x64, 0x00, 0x00, 0x00, 0xc8,
            0x04, 0x38, 0x07, 0x80,
            0xff, 0xff,
            0x00, 0x00, 0x00, 0x01,
            0x00, 0x00, 0x00, 0x01,
        ])
    }

    @Test func injectTouchMousePointerAndReleasedPressure() {
        // ControlMessageReaderTest writes pointer id -42 as a Java long; SC_POINTER_ID_MOUSE is -1
        let m = ControlMessage.injectTouch(action: .up, pointerId: ControlMessage.pointerIdMouse,
                                           position: ControlPosition(x: -5, y: 7, width: 10, height: 20),
                                           pressure: 0, actionButton: MotionButton.primary, buttons: 0)
        let b = bytes(m)
        #expect(b.count == 32)
        #expect(Array(b[2..<10]) == [UInt8](repeating: 0xff, count: 8))
        #expect(Array(b[10..<14]) == [0xff, 0xff, 0xff, 0xfb])     // -5, two's complement
        #expect(Array(b[22..<24]) == [0x00, 0x00])
        #expect(UInt64(bitPattern: -42) == ControlMessage.pointerIdMouse - 41)
    }

    @Test func injectScroll() {
        // test_serialize_inject_scroll_event: 16 → 0x7FFF, -16 → 0x8000
        let m = ControlMessage.injectScroll(position: ControlPosition(x: 260, y: 1026, width: 1080, height: 1920),
                                            hScroll: 16, vScroll: -16, buttons: 1)
        #expect(bytes(m) == [
            0x03,
            0x00, 0x00, 0x01, 0x04, 0x00, 0x00, 0x04, 0x02,
            0x04, 0x38, 0x07, 0x80,
            0x7F, 0xFF,
            0x80, 0x00,
            0x00, 0x00, 0x00, 0x01,
        ])
    }

    @Test func scrollOneNotchAndClamping() {
        // one notch = 1/16 of the range: 0x0800; beyond ±16 is clamped
        let m = ControlMessage.injectScroll(position: ControlPosition(x: 0, y: 0, width: 1, height: 1),
                                            hScroll: 0, vScroll: 1, buttons: 0)
        #expect(Array(bytes(m)[13..<17]) == [0x00, 0x00, 0x08, 0x00])
        let big = ControlMessage.injectScroll(position: ControlPosition(x: 0, y: 0, width: 1, height: 1),
                                              hScroll: -100, vScroll: 100, buttons: 0)
        #expect(Array(bytes(big)[13..<17]) == [0x80, 0x00, 0x7F, 0xFF])
    }

    @Test func backOrScreenOn() {
        #expect(bytes(.backOrScreenOn(action: .up)) == [0x04, 0x01])
        #expect(bytes(.backOrScreenOn(action: .down)) == [0x04, 0x00])
    }

    @Test func emptyMessages() {
        #expect(bytes(.expandNotificationPanel) == [0x05])
        #expect(bytes(.expandSettingsPanel) == [0x06])
        #expect(bytes(.collapsePanels) == [0x07])
        #expect(bytes(.rotateDevice) == [0x0B])
        #expect(bytes(.openHardKeyboardSettings) == [0x0F])
        #expect(bytes(.resetVideo) == [0x11])
    }

    @Test func getClipboard() {
        #expect(bytes(.getClipboard(copyKey: .copy)) == [0x08, 0x01])
    }

    @Test func setClipboard() {
        let m = ControlMessage.setClipboard(sequence: 0x0102_0304_0506_0708, text: "hello, world!", paste: true)
        #expect(bytes(m) == [0x09, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 1, 0x00, 0x00, 0x00, 0x0d]
            + Array("hello, world!".utf8))
    }

    @Test func setClipboardUtf8AsTheServerReadsIt() {
        // ControlMessageReaderTest.testParseSetClipboardEvent: "testé" is 6 UTF-8 bytes
        let b = bytes(.setClipboard(sequence: 0x0102_0304_0506_0708, text: "testé", paste: true))
        #expect(Array(b[10..<14]) == [0, 0, 0, 6])
        #expect(String(decoding: b[14...], as: UTF8.self) == "testé")
    }

    @Test func setClipboardLongFillsTheMessage() {
        let text = String(repeating: "a", count: ControlMessage.clipboardTextMaxLength + 10)
        let b = bytes(.setClipboard(sequence: 1, text: text, paste: false))
        #expect(b.count == ControlMessage.maxSize)
        let len = ControlMessage.clipboardTextMaxLength
        #expect(Array(b[10..<14]) == [UInt8(len >> 24), UInt8((len >> 16) & 0xff), UInt8((len >> 8) & 0xff), UInt8(len & 0xff)])
    }

    @Test func setDisplayPower() {
        #expect(bytes(.setDisplayPower(on: true)) == [0x0A, 0x01])
        #expect(bytes(.setDisplayPower(on: false)) == [0x0A, 0x00])
    }

    @Test func startApp() {
        #expect(bytes(.startApp("firefox")) == [0x10, 7] + Array("firefox".utf8))
        #expect(bytes(.startApp("+com.example.app")) == [0x10, 16] + Array("+com.example.app".utf8))
    }

    @Test func resizeDisplay() {
        #expect(bytes(.resizeDisplay(width: 1920, height: 1080)) == [0x15, 0x07, 0x80, 0x04, 0x38])
    }

    @Test func scanFile() {
        #expect(bytes(.scanFile("/sdcard/Download")) == [0x16, 0x00, 0x00, 0x00, 0x10] + Array("/sdcard/Download".utf8))
    }

    @Test func fixedPoint() {
        #expect(ControlMessage.floatToU16FixedPoint(1) == 0xffff)
        #expect(ControlMessage.floatToU16FixedPoint(0) == 0)
        #expect(ControlMessage.floatToU16FixedPoint(0.5) == 0x8000)
        #expect(ControlMessage.floatToI16FixedPoint(1) == 0x7fff)
        #expect(ControlMessage.floatToI16FixedPoint(-1) == Int16.min)
        #expect(ControlMessage.floatToI16FixedPoint(0) == 0)
    }

    @Test func utf8TruncationKeepsWholeCharacters() {
        let b = Array("aé".utf8)           // 61 C3 A9
        #expect(ControlMessage.utf8TruncationIndex(b, maxLength: 2) == 1)
        #expect(ControlMessage.utf8TruncationIndex(b, maxLength: 3) == 3)
        #expect(ControlMessage.utf8TruncationIndex(b, maxLength: 10) == 3)
    }

    @Test func droppable() {
        let p = ControlPosition(x: 0, y: 0, width: 1, height: 1)
        #expect(ControlMessage.injectTouch(action: .move, pointerId: 0, position: p, pressure: 1, actionButton: 0, buttons: 1).isDroppable)
        #expect(!ControlMessage.injectTouch(action: .up, pointerId: 0, position: p, pressure: 0, actionButton: 1, buttons: 0).isDroppable)
        #expect(!ControlMessage.injectKeycode(action: .up, keycode: 4, repeatCount: 0, metaState: 0).isDroppable)
    }
}
