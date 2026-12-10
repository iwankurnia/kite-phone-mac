// --video-buffer: when a picture is shown.
import Testing
@testable import KitePhoneStream

@Suite struct FrameClockTests {
    init() { TestHome.setUp() }

    @Test func noBufferShowsAtOnce() {
        var c = FrameClock(bufferMs: 0)
        #expect(c.delay(pts: 1_000_000, now: 5) == 0)
    }

    @Test func steadyPicturesWaitTheBuffer() {
        var c = FrameClock(bufferMs: 50)
        #expect(abs(c.delay(pts: 0, now: 100) - 0.05) < 1e-9)
        #expect(abs(c.delay(pts: 33_333, now: 100.033333) - 0.05) < 1e-6)
    }

    @Test func aLatePictureMovesTheClock() {
        var c = FrameClock(bufferMs: 50)
        _ = c.delay(pts: 0, now: 100)
        // 30 ms late: shown 50 ms after it came (the clock follows)
        #expect(abs(c.delay(pts: 33_333, now: 100.063333) - 0.05) < 1e-6)
        // the next one on time against the new clock waits a little less than the buffer
        let d = c.delay(pts: 66_666, now: 100.066666)
        #expect(d > 0.05 && d < 0.09)
    }

    @Test func aJumpResets() {
        var c = FrameClock(bufferMs: 40)
        _ = c.delay(pts: 0, now: 100)
        // the phone's clock jumps 10 s ahead: no 10 s wait
        #expect(abs(c.delay(pts: 10_000_000, now: 100.1) - 0.04) < 1e-6)
    }
}
