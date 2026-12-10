// Annex-B splitting and parameter sets, with hand-written fixture bytes.
import Foundation
import Testing
@testable import KitePhoneStream

@Suite struct NALTests {
    init() { TestHome.setUp() }

    // H.264: SPS (0x67), PPS (0x68), AUD (0x09), IDR slice (0x65), with 4- and 3-byte start codes
    let h264: [UInt8] = [0, 0, 0, 1, 0x67, 0x42, 0xC0, 0x1E, 0xDA,
                         0, 0, 0, 1, 0x68, 0xCE, 0x3C, 0x80,
                         0, 0, 1, 0x09, 0xF0,
                         0, 0, 0, 1, 0x65, 0x88, 0x84, 0x00, 0x33]

    @Test func splitH264() {
        let units = NALUnits.split(h264).map(Array.init)
        #expect(units == [[0x67, 0x42, 0xC0, 0x1E, 0xDA], [0x68, 0xCE, 0x3C, 0x80], [0x09, 0xF0],
                          [0x65, 0x88, 0x84, 0x00, 0x33]])
    }

    @Test func splitDropsTrailingZeros() {
        let data: [UInt8] = [0, 0, 1, 0x41, 0x9A, 0x00, 0x00, 0, 0, 0, 1, 0x41, 0x9B]
        #expect(NALUnits.split(data).map(Array.init) == [[0x41, 0x9A], [0x41, 0x9B]])
    }

    @Test func splitWithoutStartCode() {
        #expect(NALUnits.split([0x65, 1, 2]).map(Array.init) == [[0x65, 1, 2]])
        #expect(NALUnits.split([]).isEmpty)
    }

    @Test func parameterSetsH264() {
        let sets = NALUnits.parameterSets(NALUnits.split(h264), codec: .h264)
        #expect(sets == [[0x67, 0x42, 0xC0, 0x1E, 0xDA], [0x68, 0xCE, 0x3C, 0x80]])
        #expect(NALUnits.parameterSets(NALUnits.split([0, 0, 1, 0x67, 1]), codec: .h264) == nil)
    }

    @Test func parameterSetsH265() {
        // VPS type 32 (0x40 0x01), SPS 33 (0x42 0x01), PPS 34 (0x44 0x01), IDR_W_RADL 19 (0x26 0x01)
        let data: [UInt8] = [0, 0, 0, 1, 0x40, 0x01, 0x0C, 0x01,
                             0, 0, 0, 1, 0x42, 0x01, 0x01, 0x01,
                             0, 0, 0, 1, 0x44, 0x01, 0xC1, 0x72,
                             0, 0, 0, 1, 0x26, 0x01, 0xAF, 0x09]
        let units = NALUnits.split(data)
        #expect(NALUnits.parameterSets(units, codec: .h265) == [[0x40, 0x01, 0x0C, 0x01], [0x42, 0x01, 0x01, 0x01],
                                                               [0x44, 0x01, 0xC1, 0x72]])
        #expect(NALUnits.hasKeyPicture(units, codec: .h265))
        #expect(NALUnits.lengthPrefixed(units, codec: .h265) == [0, 0, 0, 4, 0x26, 0x01, 0xAF, 0x09])
        #expect(VideoCodec.h265.nalType(0x02) == 1)              // TRAIL_R: not a key picture
        #expect(!VideoCodec.h265.isKeyPicture(1))
    }

    @Test func lengthPrefixedLeavesOutParameterSetsAndDelimiters() {
        let out = NALUnits.lengthPrefixed(NALUnits.split(h264), codec: .h264)
        #expect(out == [0, 0, 0, 5, 0x65, 0x88, 0x84, 0x00, 0x33])
    }

    @Test func keyPictureH264() {
        #expect(NALUnits.hasKeyPicture(NALUnits.split(h264), codec: .h264))
        #expect(!NALUnits.hasKeyPicture(NALUnits.split([0, 0, 1, 0x41, 0x9A]), codec: .h264))
    }

    @Test func builderWaitsForAFormatAndAKeyPicture() {
        let b = SampleBuilder(codec: .h264)
        // a picture with no format yet: nothing
        #expect(b.picture([0, 0, 1, 0x41, 0x9A], pts: 1, keyFrame: false) == nil)
        #expect(b.formatDescription == nil)
    }
}
