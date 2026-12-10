// Android's input constants as scrcpy uses them (scrcpy app/src/android/input.h and keycodes.h, from the NDK).
// Only the values our client sends are here.
import Foundation

/// AKEY_EVENT_ACTION_*
public enum KeyAction: UInt8, Sendable {
    case down = 0
    case up = 1
}

/// AMOTION_EVENT_ACTION_*
public enum MotionAction: UInt8, Sendable {
    case down = 0
    case up = 1
    case move = 2
    case cancel = 3
    case hoverMove = 7
}

/// AMOTION_EVENT_BUTTON_*
public enum MotionButton {
    public static let primary: UInt32 = 1 << 0
    public static let secondary: UInt32 = 1 << 1
    public static let tertiary: UInt32 = 1 << 2
    public static let back: UInt32 = 1 << 3
    public static let forward: UInt32 = 1 << 4
}

/// AMETA_* (KeyEvent.META_*)
public enum AndroidMeta {
    public static let none: UInt32 = 0
    public static let shiftOn: UInt32 = 0x01
    public static let altOn: UInt32 = 0x02
    public static let altLeftOn: UInt32 = 0x10
    public static let altRightOn: UInt32 = 0x20
    public static let shiftLeftOn: UInt32 = 0x40
    public static let shiftRightOn: UInt32 = 0x80
    public static let ctrlOn: UInt32 = 0x1000
    public static let ctrlLeftOn: UInt32 = 0x2000
    public static let ctrlRightOn: UInt32 = 0x4000
    public static let metaOn: UInt32 = 0x10000
    public static let metaLeftOn: UInt32 = 0x20000
    public static let metaRightOn: UInt32 = 0x40000
    public static let capsLockOn: UInt32 = 0x100000
    public static let numLockOn: UInt32 = 0x200000
}

/// AKEYCODE_* (the ones a Mac keyboard can type, plus Home/Back/App switch for the mouse bindings).
public enum AndroidKey {
    public static let unknown: UInt32 = 0
    public static let home: UInt32 = 3
    public static let back: UInt32 = 4
    public static let digit0: UInt32 = 7          // AKEYCODE_0 .. AKEYCODE_9 = 7 ... 16
    public static let dpadUp: UInt32 = 19
    public static let dpadDown: UInt32 = 20
    public static let dpadLeft: UInt32 = 21
    public static let dpadRight: UInt32 = 22
    public static let volumeUp: UInt32 = 24
    public static let volumeDown: UInt32 = 25
    public static let a: UInt32 = 29              // AKEYCODE_A .. AKEYCODE_Z = 29 ... 54
    public static let c: UInt32 = 31
    public static let v: UInt32 = 50
    public static let x: UInt32 = 52
    public static let comma: UInt32 = 55
    public static let period: UInt32 = 56
    public static let altLeft: UInt32 = 57
    public static let altRight: UInt32 = 58
    public static let shiftLeft: UInt32 = 59
    public static let shiftRight: UInt32 = 60
    public static let tab: UInt32 = 61
    public static let space: UInt32 = 62
    public static let enter: UInt32 = 66
    public static let del: UInt32 = 67            // Backspace
    public static let grave: UInt32 = 68
    public static let minus: UInt32 = 69
    public static let equals: UInt32 = 70
    public static let leftBracket: UInt32 = 71
    public static let rightBracket: UInt32 = 72
    public static let backslash: UInt32 = 73
    public static let semicolon: UInt32 = 74
    public static let apostrophe: UInt32 = 75
    public static let slash: UInt32 = 76
    public static let mute: UInt32 = 91
    public static let pageUp: UInt32 = 92
    public static let pageDown: UInt32 = 93
    public static let escape: UInt32 = 111
    public static let forwardDel: UInt32 = 112
    public static let ctrlLeft: UInt32 = 113
    public static let ctrlRight: UInt32 = 114
    public static let capsLock: UInt32 = 115
    public static let metaLeft: UInt32 = 117
    public static let metaRight: UInt32 = 118
    public static let function: UInt32 = 119
    public static let moveHome: UInt32 = 122
    public static let moveEnd: UInt32 = 123
    public static let insert: UInt32 = 124
    public static let f1: UInt32 = 131            // AKEYCODE_F1 .. AKEYCODE_F12 = 131 ... 142
    public static let numLock: UInt32 = 143
    public static let numpad0: UInt32 = 144       // AKEYCODE_NUMPAD_0 .. 9 = 144 ... 153
    public static let numpadDivide: UInt32 = 154
    public static let numpadMultiply: UInt32 = 155
    public static let numpadSubtract: UInt32 = 156
    public static let numpadAdd: UInt32 = 157
    public static let numpadDot: UInt32 = 158
    public static let numpadEnter: UInt32 = 160
    public static let numpadEquals: UInt32 = 161
    public static let volumeMute: UInt32 = 164
    public static let appSwitch: UInt32 = 187
}
