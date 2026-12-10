// The decode path without a phone: VideoToolbox encodes a few pictures, they are written out as scrcpy-server
// sends them (a config packet in Annex-B, then each picture in Annex-B), and our SampleBuilder must turn them
// back into samples VideoToolbox decodes, at the right size, for H.264 and H.265.
import CoreMedia
import CoreVideo
import Foundation
import Testing
import VideoToolbox
@testable import KitePhoneStream

private final class Box: @unchecked Sendable {
    var samples: [CMSampleBuffer] = []
    var decoded: [(OSStatus, Int, Int)] = []
}

func annexB(_ units: [[UInt8]]) -> [UInt8] {
    units.flatMap { [0, 0, 0, 1] + $0 }
}

/// AVCC/HVCC sample data → its units.
func units(_ sample: CMSampleBuffer) -> [[UInt8]] {
    guard let block = CMSampleBufferGetDataBuffer(sample) else { return [] }
    let len = CMBlockBufferGetDataLength(block)
    var data = [UInt8](repeating: 0, count: len)
    _ = data.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: len, destination: $0.baseAddress!) }
    var out: [[UInt8]] = []
    var i = 0
    while i + 4 <= len {
        let n = Int(data[i]) << 24 | Int(data[i + 1]) << 16 | Int(data[i + 2]) << 8 | Int(data[i + 3])
        i += 4
        guard i + n <= len else { break }
        out.append(Array(data[i..<(i + n)]))
        i += n
    }
    return out
}

func parameterSets(_ fd: CMFormatDescription, codec: VideoCodec) -> [[UInt8]] {
    var sets: [[UInt8]] = []
    var count = 0
    var index = 0
    repeat {
        var ptr: UnsafePointer<UInt8>?
        var size = 0
        let status: OSStatus
        switch codec {
        case .h264:
            status = CMVideoFormatDescriptionGetH264ParameterSetAtIndex(fd, parameterSetIndex: index, parameterSetPointerOut: &ptr,
                                                                        parameterSetSizeOut: &size, parameterSetCountOut: &count,
                                                                        nalUnitHeaderLengthOut: nil)
        case .h265:
            status = CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(fd, parameterSetIndex: index, parameterSetPointerOut: &ptr,
                                                                        parameterSetSizeOut: &size, parameterSetCountOut: &count,
                                                                        nalUnitHeaderLengthOut: nil)
        }
        guard status == noErr, let ptr else { break }
        sets.append(Array(UnsafeBufferPointer(start: ptr, count: size)))
        index += 1
    } while index < count
    return sets
}

func encode(codec: VideoCodec, width: Int, height: Int, frames: Int) -> [CMSampleBuffer]? {
    var session: VTCompressionSession?
    let type = codec == .h264 ? kCMVideoCodecType_H264 : kCMVideoCodecType_HEVC
    guard VTCompressionSessionCreate(allocator: nil, width: Int32(width), height: Int32(height), codecType: type,
                                     encoderSpecification: nil, imageBufferAttributes: nil, compressedDataAllocator: nil,
                                     outputCallback: nil, refcon: nil, compressionSessionOut: &session) == noErr,
          let session else { return nil }
    VTSessionSetProperty(session, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
    VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
    let box = Box()
    for i in 0..<frames {
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &pb)
        guard let pb else { return nil }
        CVPixelBufferLockBaseAddress(pb, [])
        if let base = CVPixelBufferGetBaseAddress(pb) {
            memset(base, Int32(40 + i * 20), CVPixelBufferGetDataSize(pb))
        }
        CVPixelBufferUnlockBaseAddress(pb, [])
        VTCompressionSessionEncodeFrame(session, imageBuffer: pb, presentationTimeStamp: CMTime(value: CMTimeValue(i), timescale: 30),
                                        duration: .invalid, frameProperties: nil, infoFlagsOut: nil) { status, _, sample in
            if status == noErr, let sample { box.samples.append(sample) }
        }
    }
    VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
    VTCompressionSessionInvalidate(session)
    return box.samples
}

private func roundTrip(_ codec: VideoCodec, encoderRequired: Bool) throws {
    guard let encoded = encode(codec: codec, width: 320, height: 640, frames: 5), !encoded.isEmpty else {
        // every Mac encodes H.264; an H.265 encoder may be missing on older ones: nothing to check against
        #expect(!encoderRequired, "no \(codec.rawValue) encoder")
        return
    }
    #expect(encoded.count == 5)
    let builder = SampleBuilder(codec: codec)
    var built: [CMSampleBuffer] = []
    for (i, sample) in encoded.enumerated() {
        let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]]
        let key = !(attachments?.first?[kCMSampleAttachmentKey_NotSync] as? Bool ?? false)
        if key, let fd = CMSampleBufferGetFormatDescription(sample) {
            builder.config(annexB(parameterSets(fd, codec: codec)))       // the server's config packet
        }
        let pts = UInt64(i) * 33_333
        if let s = builder.picture(annexB(units(sample)), pts: pts, keyFrame: key) { built.append(s) }
    }
    #expect(built.count == encoded.count)
    let fd = try #require(builder.formatDescription)
    let dims = CMVideoFormatDescriptionGetDimensions(fd)
    #expect(dims.width == 320 && dims.height == 640)

    var decoder: VTDecompressionSession?
    #expect(VTDecompressionSessionCreate(allocator: nil, formatDescription: fd, decoderSpecification: nil,
                                         imageBufferAttributes: nil, outputCallback: nil,
                                         decompressionSessionOut: &decoder) == noErr)
    let d = try #require(decoder)
    let box = Box()
    for s in built {
        VTDecompressionSessionDecodeFrame(d, sampleBuffer: s, flags: [], infoFlagsOut: nil) { status, _, image, _, _ in
            box.decoded.append((status, image.map(CVPixelBufferGetWidth) ?? 0, image.map(CVPixelBufferGetHeight) ?? 0))
        }
    }
    VTDecompressionSessionWaitForAsynchronousFrames(d)
    VTDecompressionSessionInvalidate(d)
    #expect(box.decoded.count == built.count)
    for (status, w, h) in box.decoded {
        #expect(status == noErr)
        #expect(w == 320 && h == 640)
    }
}

@Suite struct DecodeRoundTripTests {
    init() { TestHome.setUp() }

    @Test func h264() throws { try roundTrip(.h264, encoderRequired: true) }
    @Test func h265() throws { try roundTrip(.h265, encoderRequired: false) }
}
