// The picture: scrcpy's H.264 / H.265 packets as CMSampleBuffers for an AVSampleBufferDisplayLayer, which
// decodes them in hardware (VideoToolbox) and shows them: no copies through the CPU, kind to the battery.
//
// - SampleBuilder: scrcpy's packet_merger (a config packet goes in front of the next picture), Annex-B to
//   length-prefixed units, a CMVideoFormatDescription from the parameter sets (a new one whenever they
//   change: a new size, the flex display resized, a rotation).
// - FrameClock: --video-buffer, scrcpy's delay buffer: each picture is shown `buffer` ms after its place on
//   the phone's clock, so uneven Wi-Fi does not make the picture stutter. 0 = shown at once.
// - VideoOutput: the layer's renderer, the fps count (scrcpy --print-fps, once a second) and recovery when
//   the decoder fails (flush, ask the server for a new key frame with RESET_VIDEO).
import AVFoundation
import CoreMedia
import Foundation
import KitePhoneCore

public final class SampleBuilder {
    public let codec: VideoCodec
    public private(set) var formatDescription: CMVideoFormatDescription?
    private var parameterSets: [[UInt8]] = []
    private var pendingConfig: [UInt8]?
    /// After a new format or a decoder failure, pictures are dropped until a key picture comes.
    public var waitingForKey = true

    public init(codec: VideoCodec) { self.codec = codec }

    /// A config packet: kept for the next picture (sc_packet_merger_merge).
    public func config(_ data: [UInt8]) {
        pendingConfig = data
    }

    /// A picture packet: the sample to show, or nil (no format yet, waiting for a key picture, empty).
    public func picture(_ data: [UInt8], pts: UInt64, keyFrame: Bool) -> CMSampleBuffer? {
        var bytes = data
        if let config = pendingConfig {
            bytes = config + data
            pendingConfig = nil
        }
        let units = NALUnits.split(bytes)
        if let sets = NALUnits.parameterSets(units, codec: codec), sets != parameterSets {
            if let fd = Self.makeFormat(sets, codec: codec) {
                formatDescription = fd
                parameterSets = sets
                waitingForKey = true
                let d = CMVideoFormatDescriptionGetDimensions(fd)
                Log.write("stream", "video format \(codec.rawValue) \(d.width)x\(d.height)")
            } else {
                Log.write("stream", "could not make a video format from the \(codec.rawValue) parameter sets")
            }
        }
        guard let fd = formatDescription else { return nil }
        let key = keyFrame || NALUnits.hasKeyPicture(units, codec: codec)
        if waitingForKey {
            guard key else { return nil }
            waitingForKey = false
        }
        let payload = NALUnits.lengthPrefixed(units, codec: codec)
        guard !payload.isEmpty else { return nil }
        return Self.makeSample(payload, format: fd, pts: pts, key: key)
    }

    /// CMVideoFormatDescriptionCreateFrom{H264,HEVC}ParameterSets with 4-byte lengths.
    public static func makeFormat(_ sets: [[UInt8]], codec: VideoCodec) -> CMVideoFormatDescription? {
        guard !sets.isEmpty, sets.allSatisfy({ !$0.isEmpty }) else { return nil }
        // copy each set into memory that lives for the call
        let buffers = sets.map { set -> UnsafeMutablePointer<UInt8> in
            let p = UnsafeMutablePointer<UInt8>.allocate(capacity: set.count)
            p.initialize(from: set, count: set.count)
            return p
        }
        defer { for (b, s) in zip(buffers, sets) { b.deinitialize(count: s.count); b.deallocate() } }
        let pointers = buffers.map { UnsafePointer($0) }
        let sizes = sets.map { $0.count }
        var fd: CMFormatDescription?
        let status: OSStatus = pointers.withUnsafeBufferPointer { pp in
            sizes.withUnsafeBufferPointer { sp in
                switch codec {
                case .h264:
                    return CMVideoFormatDescriptionCreateFromH264ParameterSets(
                        allocator: kCFAllocatorDefault, parameterSetCount: sets.count,
                        parameterSetPointers: pp.baseAddress!, parameterSetSizes: sp.baseAddress!,
                        nalUnitHeaderLength: 4, formatDescriptionOut: &fd)
                case .h265:
                    return CMVideoFormatDescriptionCreateFromHEVCParameterSets(
                        allocator: kCFAllocatorDefault, parameterSetCount: sets.count,
                        parameterSetPointers: pp.baseAddress!, parameterSetSizes: sp.baseAddress!,
                        nalUnitHeaderLength: 4, extensions: nil, formatDescriptionOut: &fd)
                }
            }
        }
        return status == noErr ? fd : nil
    }

    /// A ready sample buffer of one picture: PTS in µs (the server's clock), shown as soon as it is enqueued.
    public static func makeSample(_ payload: [UInt8], format: CMVideoFormatDescription, pts: UInt64,
                                  key: Bool) -> CMSampleBuffer? {
        var block: CMBlockBuffer?
        var status = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: payload.count,
            blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0,
            dataLength: payload.count, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
        guard status == kCMBlockBufferNoErr, let block else { return nil }
        status = payload.withUnsafeBytes { raw in
            CMBlockBufferReplaceDataBytes(with: raw.baseAddress!, blockBuffer: block, offsetIntoDestination: 0,
                                          dataLength: payload.count)
        }
        guard status == kCMBlockBufferNoErr else { return nil }
        var timing = CMSampleTimingInfo(duration: .invalid,
                                        presentationTimeStamp: CMTime(value: CMTimeValue(pts), timescale: 1_000_000),
                                        decodeTimeStamp: .invalid)
        var size = payload.count
        var sample: CMSampleBuffer?
        status = CMSampleBufferCreateReady(allocator: kCFAllocatorDefault, dataBuffer: block,
                                           formatDescription: format, sampleCount: 1, sampleTimingEntryCount: 1,
                                           sampleTimingArray: &timing, sampleSizeEntryCount: 1,
                                           sampleSizeArray: &size, sampleBufferOut: &sample)
        guard status == noErr, let sample else { return nil }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(dict, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
            if !key {
                CFDictionarySetValue(dict, Unmanaged.passUnretained(kCMSampleAttachmentKey_NotSync).toOpaque(),
                                     Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
            }
        }
        return sample
    }
}

/// scrcpy's --video-buffer: when a picture is shown, from the phone's clock (PTS, µs) and this Mac's.
public struct FrameClock {
    public let bufferMs: Int
    /// local time − picture time, seconds: the latest a picture has come so far, eased back slowly.
    private var offset: Double?

    public init(bufferMs: Int) { self.bufferMs = max(0, bufferMs) }

    /// A new session (new size): the phone's clock may jump.
    public mutating func reset() { offset = nil }

    /// Seconds to wait before showing a picture with this PTS that came at `now` (seconds).
    public mutating func delay(pts: UInt64, now: Double) -> Double {
        guard bufferMs > 0 else { return 0 }
        let o = now - Double(pts) / 1_000_000
        if let current = offset {
            if o > current || o < current - 1 {
                offset = o                       // late (or the clock jumped): follow at once
            } else {
                offset = current * 0.98 + o * 0.02   // early: ease the latency back
            }
        } else {
            offset = o
        }
        let target = Double(pts) / 1_000_000 + (offset ?? o) + Double(bufferMs) / 1000
        return max(0, target - now)
    }
}

/// The renderer side: owns the order of pictures on their way to the layer and counts them.
final class VideoOutput: @unchecked Sendable {
    let layer: AVSampleBufferDisplayLayer
    private let queue = DispatchQueue(label: "org.kiteos.Phone.stream.render", qos: .userInteractive)
    private var frames = 0
    private var fpsTimer: DispatchSourceTimer?
    private var stopped = false
    private var shownFirst = false

    /// Raised on the render queue.
    var onFirstPicture: (() -> Void)?
    var onFps: ((Int) -> Void)?
    /// The decoder failed: the stream should ask for a new key frame (RESET_VIDEO).
    var onDecoderFailed: (() -> Void)?

    init(layer: AVSampleBufferDisplayLayer) { self.layer = layer }

    /// Shows a sample after `delay` seconds (0 = now), in order.
    func show(_ sample: CMSampleBuffer, after delay: Double) {
        if delay <= 0 {
            queue.async { [weak self] in self?.enqueue(sample) }
        } else {
            queue.asyncAfter(deadline: .now() + delay) { [weak self] in self?.enqueue(sample) }
        }
    }

    private func enqueue(_ sample: CMSampleBuffer) {
        guard !stopped else { return }
        let renderer = layer.sampleBufferRenderer
        if renderer.status == .failed || renderer.requiresFlushToResumeDecoding {
            Log.write("stream", "decoder failed (\(renderer.error.map { "\($0)" } ?? "no error")): flushed, new key frame asked")
            renderer.flush()
            onDecoderFailed?()
            return
        }
        renderer.enqueue(sample)
        frames += 1
        if !shownFirst {
            shownFirst = true
            startFpsTimer()
            onFirstPicture?()
        }
    }

    /// scrcpy --print-fps: the pictures of the last second, once a second while streaming.
    private func startFpsTimer() {
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(100))
        t.setEventHandler { [weak self] in
            guard let self, !self.stopped else { return }
            let n = self.frames
            self.frames = 0
            self.onFps?(n)
        }
        fpsTimer = t
        t.resume()
    }

    /// Stops counting and drops what is waiting; the layer keeps its last picture until flushed.
    func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.stopped = true
            self.fpsTimer?.cancel()
            self.fpsTimer = nil
        }
    }
}
