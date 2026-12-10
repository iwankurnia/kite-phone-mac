// H.264 / H.265 Annex-B handling for VideoToolbox. MediaCodec on the phone writes Annex-B (start codes
// 00 00 01 / 00 00 00 01); VideoToolbox wants the parameter sets on their own (for the format description)
// and every other NAL unit with a 4-byte big-endian length in front (AVCC / HVCC).
import Foundation

public enum VideoCodec: String, Equatable, Sendable {
    case h264, h265

    /// The NAL unit type of a unit's first header byte.
    public func nalType(_ first: UInt8) -> UInt8 {
        switch self {
        case .h264: return first & 0x1F
        case .h265: return (first >> 1) & 0x3F
        }
    }

    /// Parameter sets (H.264 SPS 7, PPS 8; H.265 VPS 32, SPS 33, PPS 34).
    public func isParameterSet(_ type: UInt8) -> Bool {
        switch self {
        case .h264: return type == 7 || type == 8
        case .h265: return type == 32 || type == 33 || type == 34
        }
    }

    /// Access unit delimiters are dropped (H.264 9, H.265 35).
    public func isDelimiter(_ type: UInt8) -> Bool {
        switch self {
        case .h264: return type == 9
        case .h265: return type == 35
        }
    }

    /// A picture that can be decoded on its own (H.264 IDR 5; H.265 IRAP 16...21).
    public func isKeyPicture(_ type: UInt8) -> Bool {
        switch self {
        case .h264: return type == 5
        case .h265: return (16...21).contains(type)
        }
    }
}

public enum NALUnits {
    /// The NAL units of an Annex-B buffer, without their start codes (a trailing zero byte belonging to
    /// the next 4-byte start code is not part of the unit).
    public static func split(_ data: [UInt8]) -> [ArraySlice<UInt8>] {
        var units: [ArraySlice<UInt8>] = []
        let n = data.count
        var i = 0
        var start = -1
        while i + 2 < n {
            if data[i] == 0 && data[i + 1] == 0 && data[i + 2] == 1 {
                if start >= 0 {
                    var end = i
                    while end > start && data[end - 1] == 0 { end -= 1 }   // zero_byte / trailing zeros
                    if end > start { units.append(data[start..<end]) }
                }
                i += 3
                start = i
                continue
            }
            i += 1
        }
        if start >= 0 && start < n {
            units.append(data[start..<n])
        } else if start < 0 && n > 0 {
            // no start code at all: the whole buffer is one unit (some encoders, raw tests)
            units.append(data[0..<n])
        }
        return units
    }

    /// The parameter sets in the order VideoToolbox wants them (VPS, SPS, PPS; H.264: SPS, PPS). nil when
    /// one is missing.
    public static func parameterSets(_ units: [ArraySlice<UInt8>], codec: VideoCodec) -> [[UInt8]]? {
        func first(_ type: UInt8) -> [UInt8]? {
            units.first(where: { !$0.isEmpty && codec.nalType($0[$0.startIndex]) == type }).map(Array.init)
        }
        switch codec {
        case .h264:
            guard let sps = first(7), let pps = first(8) else { return nil }
            return [sps, pps]
        case .h265:
            guard let vps = first(32), let sps = first(33), let pps = first(34) else { return nil }
            return [vps, sps, pps]
        }
    }

    /// The picture's units, each with a 4-byte big-endian length (parameter sets and delimiters left out:
    /// they travel in the format description).
    public static func lengthPrefixed(_ units: [ArraySlice<UInt8>], codec: VideoCodec) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(units.reduce(0) { $0 + $1.count + 4 })
        for u in units where !u.isEmpty {
            let type = codec.nalType(u[u.startIndex])
            if codec.isParameterSet(type) || codec.isDelimiter(type) { continue }
            let len = UInt32(u.count)
            out.append(UInt8(len >> 24)); out.append(UInt8((len >> 16) & 0xff))
            out.append(UInt8((len >> 8) & 0xff)); out.append(UInt8(len & 0xff))
            out.append(contentsOf: u)
        }
        return out
    }

    /// Whether the units hold a key picture.
    public static func hasKeyPicture(_ units: [ArraySlice<UInt8>], codec: VideoCodec) -> Bool {
        units.contains { !$0.isEmpty && codec.isKeyPicture(codec.nalType($0[$0.startIndex])) }
    }
}
