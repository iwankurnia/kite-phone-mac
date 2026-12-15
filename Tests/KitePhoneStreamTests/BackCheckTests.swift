// Back at an app's first screen must not leave its window empty (KiteOS tests/shell/test_phone_client.py
// test_app_shown_on_its_own_display, test_started_again_as_it_is_never_stopped_first; owner, 2026-12-15). The lines
// as Android 17 (AQUOS sense10) lists them.
import Foundation
import KitePhoneCore
import Testing
@testable import KitePhoneStream

private let shown = """
    Display #62 (activities from top to bottom):
      * Task{2a5ca40 #546 type=standard A=10378:jp.naver.line.android U=0 visible=true visibleRequested=true mode=fullscreen translucent=false sz=1}
    Display #0 (activities from top to bottom):
      * Task{b296143 #1 type=home U=0 visible=true visibleRequested=false mode=fullscreen translucent=false sz=1}
        * Task{3344528 #403 type=home I=jp.co.sharp.android.launcher3/.uioverrides.QuickstepLauncher U=0 rootTaskId=1 visible=true visibleRequested=false mode=fullscreen translucent=false sz=1}
      * Task{aa4e14a #530 type=standard A=10361:com.microsoft.teams U=0 visible=false visibleRequested=false mode=fullscreen translucent=true sz=1}

    """

@Suite struct BackCheckTests {
    init() { TestHome.setUp() }

    @Test func displayIdFromTheServer() {
        #expect(BackCheck.displayId(of: "[server] INFO: New display: 1080x2400/420 (id=62)") == 62)
        #expect(BackCheck.displayId(of: "INFO: 30 fps") == nil)
        #expect(BackCheck.displayId(of: nil) == nil)
    }

    @Test func appShownOnItsOwnDisplay() {
        let line = "jp.naver.line.android"
        #expect(BackCheck.appShown(shown, displayId: 62, package: line))
        // put behind (Android 12+ at a launcher task's root): listed, not visible
        let behind = shown.replacingOccurrences(of: "visible=true visibleRequested=true", with: "visible=false visibleRequested=false")
        #expect(!BackCheck.appShown(behind, displayId: 62, package: line))
        // visible only as requested does not count
        let requested = shown.replacingOccurrences(of: "visible=true visibleRequested=true", with: "visible=false visibleRequested=true")
        #expect(!BackCheck.appShown(requested, displayId: 62, package: line))
        // closed: the display lists no task
        let lines = shown.components(separatedBy: "\n")
        let closed = ([lines[0]] + lines.dropFirst(2)).joined(separator: "\n")
        #expect(!BackCheck.appShown(closed, displayId: 62, package: line))
        // another display's tasks, or another app's, do not count
        #expect(!BackCheck.appShown(shown, displayId: 0, package: line))
        #expect(!BackCheck.appShown(shown, displayId: 62, package: "jp.naver.line"))
        #expect(!BackCheck.appShown(shown, displayId: 6, package: line))          // "Display #62" is not #6
        // an activity-named task (I=package/activity)
        #expect(BackCheck.appShown(shown, displayId: 0, package: "jp.co.sharp.android.launcher3"))
        #expect(!BackCheck.appShown("", displayId: 62, package: line))
    }

    @Test func askedOnceWithOneShellCommand() {
        #expect(BackCheck.shellArgs(serial: "s1") == ["-s", "s1", "shell", BackCheck.command])
        #expect(BackCheck.command == #"dumpsys activity activities | grep -E '^Display #|\* Task\{'"#)
        #expect(BackCheck.delay == 0.7)
        // adb failed, or said nothing about displays: nothing is done
        #expect(BackCheck.readable(status: 0, output: shown))
        #expect(!BackCheck.readable(status: 1, output: shown))
        #expect(!BackCheck.readable(status: 0, output: "error: device offline"))
    }

    @Test func startedAgainAsItIsNeverStoppedFirst() {
        var r = makeRequest(package: "jp.naver.line.android", startApp: "+jp.naver.line.android")
        #expect(BackCheck.startAgainMessage(r) == .startApp("jp.naver.line.android"))
        #expect(Array(BackCheck.startAgainMessage(r)!.serialized()) == [0x10, 21] + Array("jp.naver.line.android".utf8))
        r.package = nil                                                             // the phone's own screen
        #expect(BackCheck.startAgainMessage(r) == nil)
        r.package = "../x"
        #expect(BackCheck.startAgainMessage(r) == nil)
    }
}
