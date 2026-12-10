// A Mac key to an Android key event, as a hardware keyboard's would reach the app (the Windows edition since
// 1.0.9: scrcpy --keyboard=sdk --raw-key-events, every key as a key event; scrcpy keyboard_sdk.c
// convert_keycode / convert_meta_state). The Mac's key codes are physical (kVK_*, Carbon Events.h); letters
// follow the Mac's layout (the typed letter), the rest the key's place.
import Foundation

public enum KeyMapping {
    /// kVK_* → AKEYCODE_* for every key a Mac keyboard has that Android knows.
    public static let table: [UInt16: UInt32] = {
        var t: [UInt16: UInt32] = [:]
        // letters (ANSI positions; layouts are handled by androidKeycode)
        let letters: [(UInt16, Character)] = [
            (0x00, "a"), (0x0B, "b"), (0x08, "c"), (0x02, "d"), (0x0E, "e"), (0x03, "f"), (0x05, "g"), (0x04, "h"),
            (0x22, "i"), (0x26, "j"), (0x28, "k"), (0x25, "l"), (0x2E, "m"), (0x2D, "n"), (0x1F, "o"), (0x23, "p"),
            (0x0C, "q"), (0x0F, "r"), (0x01, "s"), (0x11, "t"), (0x20, "u"), (0x09, "v"), (0x0D, "w"), (0x07, "x"),
            (0x10, "y"), (0x06, "z"),
        ]
        for (code, ch) in letters { t[code] = letterCode(ch)! }
        // digits row: kVK_ANSI_0 ... 9
        let digits: [(UInt16, UInt32)] = [(0x1D, 0), (0x12, 1), (0x13, 2), (0x14, 3), (0x15, 4), (0x17, 5), (0x16, 6),
                                          (0x1A, 7), (0x1C, 8), (0x19, 9)]
        for (code, d) in digits { t[code] = AndroidKey.digit0 + d }
        // punctuation
        t[0x18] = AndroidKey.equals          // kVK_ANSI_Equal
        t[0x1B] = AndroidKey.minus           // kVK_ANSI_Minus
        t[0x1E] = AndroidKey.rightBracket    // kVK_ANSI_RightBracket
        t[0x21] = AndroidKey.leftBracket     // kVK_ANSI_LeftBracket
        t[0x27] = AndroidKey.apostrophe      // kVK_ANSI_Quote
        t[0x29] = AndroidKey.semicolon       // kVK_ANSI_Semicolon
        t[0x2A] = AndroidKey.backslash       // kVK_ANSI_Backslash
        t[0x2B] = AndroidKey.comma           // kVK_ANSI_Comma
        t[0x2C] = AndroidKey.slash           // kVK_ANSI_Slash
        t[0x2F] = AndroidKey.period          // kVK_ANSI_Period
        t[0x32] = AndroidKey.grave           // kVK_ANSI_Grave
        t[0x0A] = AndroidKey.grave           // kVK_ISO_Section (left of 1 on ISO keyboards)
        // editing and navigation
        t[0x24] = AndroidKey.enter           // kVK_Return
        t[0x30] = AndroidKey.tab             // kVK_Tab
        t[0x31] = AndroidKey.space           // kVK_Space
        t[0x33] = AndroidKey.del             // kVK_Delete (Backspace)
        t[0x75] = AndroidKey.forwardDel      // kVK_ForwardDelete
        t[0x35] = AndroidKey.escape          // kVK_Escape
        t[0x72] = AndroidKey.insert          // kVK_Help (where Insert is on a PC keyboard)
        t[0x73] = AndroidKey.moveHome        // kVK_Home
        t[0x77] = AndroidKey.moveEnd         // kVK_End
        t[0x74] = AndroidKey.pageUp          // kVK_PageUp
        t[0x79] = AndroidKey.pageDown        // kVK_PageDown
        t[0x7B] = AndroidKey.dpadLeft        // kVK_LeftArrow
        t[0x7C] = AndroidKey.dpadRight       // kVK_RightArrow
        t[0x7D] = AndroidKey.dpadDown        // kVK_DownArrow
        t[0x7E] = AndroidKey.dpadUp          // kVK_UpArrow
        // function keys
        let fkeys: [(UInt16, UInt32)] = [(0x7A, 0), (0x78, 1), (0x63, 2), (0x76, 3), (0x60, 4), (0x61, 5), (0x62, 6),
                                         (0x64, 7), (0x65, 8), (0x6D, 9), (0x67, 10), (0x6F, 11)]
        for (code, i) in fkeys { t[code] = AndroidKey.f1 + i }
        // keypad (the Mac's keypad always types numbers: Num Lock on, see metaState)
        let pad: [(UInt16, UInt32)] = [(0x52, 0), (0x53, 1), (0x54, 2), (0x55, 3), (0x56, 4), (0x57, 5), (0x58, 6),
                                       (0x59, 7), (0x5B, 8), (0x5C, 9)]
        for (code, d) in pad { t[code] = AndroidKey.numpad0 + d }
        t[0x41] = AndroidKey.numpadDot       // kVK_ANSI_KeypadDecimal
        t[0x43] = AndroidKey.numpadMultiply  // kVK_ANSI_KeypadMultiply
        t[0x45] = AndroidKey.numpadAdd       // kVK_ANSI_KeypadPlus
        t[0x4B] = AndroidKey.numpadDivide    // kVK_ANSI_KeypadDivide
        t[0x4C] = AndroidKey.numpadEnter     // kVK_ANSI_KeypadEnter
        t[0x4E] = AndroidKey.numpadSubtract  // kVK_ANSI_KeypadMinus
        t[0x51] = AndroidKey.numpadEquals    // kVK_ANSI_KeypadEquals
        // modifiers (flagsChanged); Command and fn are the Mac's own and are not sent
        t[0x38] = AndroidKey.shiftLeft       // kVK_Shift
        t[0x3C] = AndroidKey.shiftRight      // kVK_RightShift
        t[0x3B] = AndroidKey.ctrlLeft        // kVK_Control
        t[0x3E] = AndroidKey.ctrlRight       // kVK_RightControl
        t[0x3A] = AndroidKey.altLeft         // kVK_Option
        t[0x3D] = AndroidKey.altRight        // kVK_RightOption
        t[0x39] = AndroidKey.capsLock        // kVK_CapsLock
        return t
    }()

    /// Keypad keys (Num Lock is reported on for them).
    public static let keypadCodes: Set<UInt16> = [0x52, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58, 0x59, 0x5B, 0x5C,
                                                  0x41, 0x43, 0x45, 0x4B, 0x4C, 0x4E, 0x51]
    /// Modifier keys sent as key events from flagsChanged (Shift, Control, Option). Caps Lock is a toggle on
    /// the Mac: it travels as the Caps Lock meta state on every key instead, so the phone's own toggle never
    /// gets out of step.
    public static let modifierCodes: Set<UInt16> = [0x38, 0x3C, 0x3B, 0x3E, 0x3A, 0x3D, 0x39]
    public static let sentModifierCodes: Set<UInt16> = [0x38, 0x3C, 0x3B, 0x3E, 0x3A, 0x3D]

    static func letterCode(_ ch: Character) -> UInt32? {
        guard let a = ch.asciiValue else { return nil }
        let lower = a | 0x20
        guard lower >= 0x61 && lower <= 0x7A else { return nil }
        return AndroidKey.a + UInt32(lower - 0x61)
    }

    /// The Android key code for a Mac key, or nil (not sent). charactersIgnoringModifiers: a key that types
    /// a letter in the Mac's layout sends that letter (AZERTY's A key sends A), any other key its place.
    public static func androidKeycode(keyCode: UInt16, charactersIgnoringModifiers: String?) -> UInt32? {
        if !modifierCodes.contains(keyCode) && !keypadCodes.contains(keyCode),
           let chars = charactersIgnoringModifiers, chars.count == 1, let ch = chars.first,
           let letter = letterCode(ch) {
            return letter
        }
        return table[keyCode]
    }

    // NSEvent.ModifierFlags: the device-independent bits, and the left/right bits of IOKit's NX_DEVICE*KEYMASK
    // that AppKit keeps in the low word of the raw value.
    static let flagCapsLock: UInt = 1 << 16
    static let flagShift: UInt = 1 << 17
    static let flagControl: UInt = 1 << 18
    static let flagOption: UInt = 1 << 19
    static let flagCommand: UInt = 1 << 20
    static let deviceLeftControl: UInt = 0x0001
    static let deviceLeftShift: UInt = 0x0002
    static let deviceRightShift: UInt = 0x0004
    static let deviceLeftCommand: UInt = 0x0008
    static let deviceRightCommand: UInt = 0x0010
    static let deviceLeftOption: UInt = 0x0020
    static let deviceRightOption: UInt = 0x0040
    static let deviceRightControl: UInt = 0x2000

    /// scrcpy convert_meta_state + autocomplete_metastate from the Mac's modifier flags. Command is the Mac's
    /// own and never reaches the phone, except as Control for ⌘C / ⌘V / ⌘X / ⌘A (commandAsControl).
    public static func metaState(flags: UInt, commandAsControl: Bool = false, keypad: Bool = false) -> UInt32 {
        var m: UInt32 = 0
        func side(_ generic: UInt, _ left: UInt, _ right: UInt, _ l: UInt32, _ r: UInt32) {
            guard flags & generic != 0 else { return }
            let hasLeft = flags & left != 0, hasRight = flags & right != 0
            if hasLeft || !hasRight { m |= l }
            if hasRight { m |= r }
        }
        side(flagShift, deviceLeftShift, deviceRightShift, AndroidMeta.shiftLeftOn, AndroidMeta.shiftRightOn)
        side(flagControl, deviceLeftControl, deviceRightControl, AndroidMeta.ctrlLeftOn, AndroidMeta.ctrlRightOn)
        side(flagOption, deviceLeftOption, deviceRightOption, AndroidMeta.altLeftOn, AndroidMeta.altRightOn)
        if commandAsControl {
            side(flagCommand, deviceLeftCommand, deviceRightCommand, AndroidMeta.ctrlLeftOn, AndroidMeta.ctrlRightOn)
        }
        if flags & flagCapsLock != 0 { m |= AndroidMeta.capsLockOn }
        if keypad { m |= AndroidMeta.numLockOn }
        // autocomplete_metastate
        if m & (AndroidMeta.shiftLeftOn | AndroidMeta.shiftRightOn) != 0 { m |= AndroidMeta.shiftOn }
        if m & (AndroidMeta.ctrlLeftOn | AndroidMeta.ctrlRightOn) != 0 { m |= AndroidMeta.ctrlOn }
        if m & (AndroidMeta.altLeftOn | AndroidMeta.altRightOn) != 0 { m |= AndroidMeta.altOn }
        return m
    }

    /// Whether a modifier key went down (true) or up (false) in a flagsChanged event.
    public static func modifierIsDown(keyCode: UInt16, flags: UInt) -> Bool {
        switch keyCode {
        case 0x38: return flags & deviceLeftShift != 0 || (flags & flagShift != 0 && flags & deviceRightShift == 0)
        case 0x3C: return flags & deviceRightShift != 0
        case 0x3B: return flags & deviceLeftControl != 0 || (flags & flagControl != 0 && flags & deviceRightControl == 0)
        case 0x3E: return flags & deviceRightControl != 0
        case 0x3A: return flags & deviceLeftOption != 0 || (flags & flagOption != 0 && flags & deviceRightOption == 0)
        case 0x3D: return flags & deviceRightOption != 0
        case 0x39: return flags & flagCapsLock != 0
        default: return false
        }
    }
}
