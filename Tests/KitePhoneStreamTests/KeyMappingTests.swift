// Mac key codes (kVK_*) to Android key codes, and the meta state.
import Testing
@testable import KitePhoneStream
import KitePhoneCore

@Suite struct KeyMappingTests {
    init() { TestHome.setUp() }

    @Test func tableEntries() {
        #expect(KeyMapping.table[0x00] == 29)          // A
        #expect(KeyMapping.table[0x06] == 54)          // Z
        #expect(KeyMapping.table[0x1D] == 7)           // 0
        #expect(KeyMapping.table[0x19] == 16)          // 9
        #expect(KeyMapping.table[0x24] == 66)          // Return → ENTER
        #expect(KeyMapping.table[0x33] == 67)          // Delete → DEL
        #expect(KeyMapping.table[0x75] == 112)         // Forward delete
        #expect(KeyMapping.table[0x35] == 111)         // Escape
        #expect(KeyMapping.table[0x30] == 61)          // Tab
        #expect(KeyMapping.table[0x31] == 62)          // Space
        #expect(KeyMapping.table[0x7E] == 19)          // ↑ DPAD_UP
        #expect(KeyMapping.table[0x7B] == 21)          // ← DPAD_LEFT
        #expect(KeyMapping.table[0x7A] == 131)         // F1
        #expect(KeyMapping.table[0x6F] == 142)         // F12
        #expect(KeyMapping.table[0x52] == 144)         // keypad 0
        #expect(KeyMapping.table[0x4C] == 160)         // keypad Enter
        #expect(KeyMapping.table[0x32] == 68)          // ` GRAVE
        #expect(KeyMapping.table[0x27] == 75)          // ' APOSTROPHE
        #expect(KeyMapping.table[0x38] == 59)          // Shift
        #expect(KeyMapping.table[0x3A] == 57)          // Option → ALT_LEFT
        #expect(KeyMapping.table[0x37] == nil)         // Command is the Mac's own
    }

    @Test func lettersFollowTheLayout() {
        // AZERTY: the ANSI Q key types "a"
        #expect(KeyMapping.androidKeycode(keyCode: 0x0C, charactersIgnoringModifiers: "a") == 29)
        // AZERTY: M sits where ";" is on ANSI
        #expect(KeyMapping.androidKeycode(keyCode: 0x29, charactersIgnoringModifiers: "m") == 41)
        // a digit key typing "&" keeps its place
        #expect(KeyMapping.androidKeycode(keyCode: 0x12, charactersIgnoringModifiers: "&") == 8)
        // shifted letters are still the letter
        #expect(KeyMapping.androidKeycode(keyCode: 0x00, charactersIgnoringModifiers: "A") == 29)
        // keypad keys never become letters
        #expect(KeyMapping.androidKeycode(keyCode: 0x53, charactersIgnoringModifiers: "1") == 145)
    }

    @Test func metaState() {
        let shift: UInt = (1 << 17) | 0x02
        #expect(KeyMapping.metaState(flags: shift) == AndroidMeta.shiftOn | AndroidMeta.shiftLeftOn)
        let rightShift: UInt = (1 << 17) | 0x04
        #expect(KeyMapping.metaState(flags: rightShift) == AndroidMeta.shiftOn | AndroidMeta.shiftRightOn)
        // a generic flag with no side: left
        #expect(KeyMapping.metaState(flags: 1 << 18) == AndroidMeta.ctrlOn | AndroidMeta.ctrlLeftOn)
        let option: UInt = (1 << 19) | 0x40
        #expect(KeyMapping.metaState(flags: option) == AndroidMeta.altOn | AndroidMeta.altRightOn)
        // Command: nothing, unless it stands for Control (⌘C → Ctrl+C)
        let command: UInt = (1 << 20) | 0x08
        #expect(KeyMapping.metaState(flags: command) == 0)
        #expect(KeyMapping.metaState(flags: command, commandAsControl: true) == AndroidMeta.ctrlOn | AndroidMeta.ctrlLeftOn)
        #expect(KeyMapping.metaState(flags: 1 << 16) == AndroidMeta.capsLockOn)
        #expect(KeyMapping.metaState(flags: 0, keypad: true) == AndroidMeta.numLockOn)
    }

    @Test func modifierDown() {
        #expect(KeyMapping.modifierIsDown(keyCode: 0x38, flags: (1 << 17) | 0x02))
        #expect(!KeyMapping.modifierIsDown(keyCode: 0x38, flags: 0))
        #expect(!KeyMapping.modifierIsDown(keyCode: 0x38, flags: (1 << 17) | 0x04))   // only the right one is down
        #expect(KeyMapping.modifierIsDown(keyCode: 0x3C, flags: (1 << 17) | 0x04))
        #expect(KeyMapping.modifierIsDown(keyCode: 0x3A, flags: (1 << 19) | 0x20))
    }

    @Test func arrowsAreTheWheel() {
        func d(_ code: UInt16, option: Bool = false, shift: Bool = false) -> PhoneKeyAction {
            PhoneKeymap.decide(keyCode: code, command: false, option: option, control: false, shift: shift, characters: "")
        }
        #expect(d(PhoneKeymap.keyUp) == .wheelUp && d(PhoneKeymap.keyDown) == .wheelDown)
        #expect(d(PhoneKeymap.keyUp, option: true) == .arrowWithoutOption)
        #expect(d(PhoneKeymap.keyDown, shift: true) == .pass)      // selecting text
        #expect(d(123) == .pass)                                   // ← stays an arrow
    }
}
