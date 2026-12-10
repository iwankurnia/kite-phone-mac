// KiteOS kite-phone-keymap.hpp on the Mac: what a key does in a phone app's window. Every key reaches the app
// as typed (as the Windows edition since 1.0.9: detecting typing, videos and pagers on the phone was too
// unreliable), except
//
//   ↑ / ↓     one mouse-wheel step (up / down), held: again after 400 ms, then every 120 ms (owner, 2026-12-11:
//             the arrows scroll feeds and step through videos, as a wheel does)
//   ⌥↑ / ⌥↓   the arrow keys themselves, without Option (a cursor in a text field, lists that move with arrows)
//   ⌘[         Android Back (the Mac's own Back shortcut; the title bar has a Back button too)
//   ⌘W         closes the window (the Mac's own; handled by the window, not passed on)
//
// Windows and KiteOS use Ctrl+↑/↓ for the wheel; on the Mac those belong to Mission Control and App Exposé, and
// the owner wanted the plain arrows anyway. Shift+↑/↓ and the other combinations pass as typed. Any other ⌘ shortcut is the Mac's (⌘Q, ⌘H, ⌘M, ⌘`) and is not passed to the phone; ⌘C / ⌘V / ⌘X / ⌘A
// are passed as the phone's Ctrl+C / V / X / A (scrcpy's own mapping on macOS).
public enum PhoneKeyAction: Equatable, Sendable { case pass, wheelUp, wheelDown, arrowWithoutOption, back, mac }

public enum PhoneKeymap {
    public static let keyUp: UInt16 = 126      // kVK_UpArrow
    public static let keyDown: UInt16 = 125    // kVK_DownArrow
    public static let keyLeftBracket: UInt16 = 33  // kVK_ANSI_LeftBracket

    public static let firstRepeatMs = 400
    public static let wheelRepeatMs = 120

    /// keyCode pressed with these modifiers in a phone app's window.
    public static func decide(keyCode: UInt16, command: Bool, option: Bool, control: Bool, shift: Bool,
                              characters: String) -> PhoneKeyAction {
        if keyCode == keyUp || keyCode == keyDown, !command, !control, !shift {
            if option { return .arrowWithoutOption }
            return keyCode == keyUp ? .wheelUp : .wheelDown
        }
        if command {
            if keyCode == keyLeftBracket && !option && !control && !shift { return .back }
            if !option && !control, ["c", "v", "x", "a"].contains(characters.lowercased()) { return .pass }
            return .mac
        }
        return .pass
    }
}

/// How sharp the phone draws its windows. A Retina Mac has about twice the pixels of the points it shows, and
/// asking the phone for all of them makes its encoder work hard (and fail at full screen); the phone draws at 70 %
/// of the Mac's real resolution and the Mac scales the picture up (owner, 2026-12-11). One dp stays one point:
/// the dpi falls with the pixels. Never under one pixel a point.
public enum PhoneResolution {
    public static let share: Double = 0.7

    /// The longest side a resized phone window's display may have, in pixels. scrcpy's own advice when an encoder
    /// refuses a size (doc/video.md, "-m1920"). We scale BOTH sides down to it ourselves: scrcpy-server's resize only
    /// clips the long side (Size.constrain(..., false)), so 2058×1292 became 1920×1292, another shape than the
    /// screen, and a full-screen window showed bars at its sides (owner, 2026-12-11).
    public static let maxSide = 1920

    /// The pixels a point the phone is asked for, on a screen of BACKING pixels a point.
    public static func scale(_ backing: Double) -> Double { max(1, backing * share) }
}
