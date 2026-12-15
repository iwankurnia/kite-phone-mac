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
/// asking the phone for all of them makes its encoder work hard (and fail at full screen); the phone draws a share
/// of the Mac's real resolution and the Mac scales the picture up (owner, 2026-12-11). One dp stays one point:
/// the dpi falls with the pixels.
///
/// The share is the window's picture quality, chosen from its title bar's quality button (KiteOS QUALITY_STEPS,
/// owner 2026-12-14: "the % quality like in the kiteos"), for that window only: every window opens at
/// defaultQuality again (70 % until 1.0.2, 80 % since, as KiteOS).
public enum PhoneResolution {
    public static let qualitySteps = [100, 90, 80, 70, 60, 50]
    public static let defaultQuality = 80
    /// KiteOS MIN_DRAW: the fewest pixels a point a phone display is drawn at (50 % on a screen at 1x).
    public static let minDraw = 0.5

    /// The longest side a resized phone window's display may have, in pixels. scrcpy's own advice when an encoder
    /// refuses a size (doc/video.md, "-m1920"). We scale BOTH sides down to it ourselves: scrcpy-server's resize only
    /// clips the long side (Size.constrain(..., false)), so 2058×1292 became 1920×1292, another shape than the
    /// screen, and a full-screen window showed bars at its sides (owner, 2026-12-11).
    public static let maxSide = 1920

    /// KiteOS own_draw_scale: the pixels a point the phone is asked for, on a screen of BACKING pixels a point, at
    /// QUALITY per cent (quality(for:) when not given), never under minDraw.
    public static func scale(_ backing: Double, quality: Int? = nil) -> Double {
        let b = min(max(backing <= 0 ? 1.0 : backing, 1.0), 4.0)
        return max(minDraw, b * Double(quality ?? self.quality(for: b)) / 100)
    }

    /// KiteOS default_quality: a window's quality when it opens on a screen of BACKING pixels a point:
    /// defaultQuality, or the next step up that still draws one pixel a point (100 on a screen at 1x).
    public static func quality(for backing: Double) -> Int {
        let b = min(max(backing <= 0 ? 1.0 : backing, 1.0), 4.0)
        for q in qualitySteps.filter({ $0 >= defaultQuality }).sorted() where b * Double(q) / 100 >= 1.0 - 1e-9 {
            return q
        }
        return 100
    }

    public static func isStep(_ quality: Int) -> Bool { qualitySteps.contains(quality) }

    /// Settings' "Picture quality" (KiteOS QUALITY_CHOICES; owner, 2026-12-15): 0 is Automatic, else a step.
    public static let qualityChoices = [0] + qualitySteps

    public static func isChoice(_ quality: Int) -> Bool { qualityChoices.contains(quality) }

    /// KiteOS default_quality(scale, chosen): a window's quality when it opens: CHOSEN (Settings' step), or when that
    /// is 0 (Automatic) or not a step, quality(for:) the screen.
    public static func quality(for backing: Double, chosen: Int) -> Int {
        isStep(chosen) ? chosen : quality(for: backing)
    }
}
