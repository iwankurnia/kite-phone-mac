// The QR encoder against published vectors (ISO/IEC 18004 annex I, Thonky's tables) and a decoder written here from
// the standard: the code must read back to the text it was made from (Windows tests/QrTests.cs).
import Foundation
import Testing
@testable import KitePhoneAgent

@Suite struct QrTests {
    @Test func reedSolomonVectors() {
        // 1-M "HELLO WORLD" (alphanumeric, annex I)
        #expect(QrCode.reedSolomon([32, 91, 11, 120, 209, 114, 220, 77, 67, 64, 236, 17, 236, 17, 236, 17], 10)
                == [196, 35, 39, 119, 235, 215, 231, 226, 93, 23])
        // 1-Q "HELLO WORLD"
        #expect(QrCode.reedSolomon([32, 91, 11, 120, 209, 114, 220, 77, 67, 64, 236, 17, 236], 13)
                == [168, 72, 22, 82, 217, 54, 156, 0, 46, 15, 180, 122, 16])
    }

    @Test func generatorPolynomial() {
        func alpha(_ e: Int) -> UInt8 {
            var v = 1
            for _ in 0..<e { v = QrCode.multiply(v, 2) }
            return UInt8(v)
        }
        #expect(QrCode.generator(10) == [251, 67, 46, 61, 118, 70, 64, 94, 32, 45].map(alpha))
    }

    @Test func formatAndVersionBits() {
        let m = ["101010000010010", "101000100100101", "101111001111100", "101101101001011",
                 "100010111111001", "100000011001110", "100111110010111", "100101010100000"]
        for i in 0..<8 { #expect(QrCode.formatBits(i) == Int(m[i], radix: 2), "M-\(i)") }
        #expect(QrCode.versionBits(7) == Int("000111110010010100", radix: 2))
    }

    @Test func capacityAtLevelM() {
        #expect((1...10).map(QrCode.byteCapacity) == [14, 26, 42, 62, 84, 106, 122, 152, 180, 213])
        #expect(throws: QrError.self) { try QrCode.encode(String(repeating: "x", count: 214)) }
    }

    @Test func readsBackToItsText() throws {
        for text in ["", "HELLO WORLD", "WIFI:T:ADB;S:kiteos-ab12cd34;P:Xy7Pq2Rs9Tu4;;", "WIFI:T:ADB;S:a\\;b;P:c\\:\\\"d éè;;",
                     String(repeating: "k", count: 62), String(repeating: "w", count: 63), String(repeating: "z", count: 122),
                     String(repeating: "q", count: 123), String(repeating: "m", count: 213)] {
            let (modules, version, mask) = try QrCode.encodeFull(text)
            #expect(modules.count == version * 4 + 17)
            let (read, readMask) = decode(modules)
            #expect(read == text, "read back (\(text.utf8.count) bytes, version \(version))")
            #expect(readMask == mask)
        }
        #expect(try QrCode.encodeFull(String(repeating: "w", count: 63)).version == 5)
        #expect(try QrCode.encodeFull("WIFI:T:ADB;S:kiteos-ab12cd34;P:Xy7Pq2Rs9Tu4;;").version == 4)   // 46 bytes: version 3 holds 42
    }

    @Test func finderPatternsAndTiming() throws {
        let m = try QrCode.encode("HELLO")
        let size = m.count
        for (r0, c0) in [(0, 0), (0, size - 7), (size - 7, 0)] {
            for r in 0..<7 {
                for c in 0..<7 {
                    let ring = max(abs(r - 3), abs(c - 3))
                    #expect(m[r0 + r][c0 + c] == (ring != 2), "finder at \(r0),\(c0)")
                }
            }
        }
        for i in 8..<(size - 8) { #expect(m[6][i] == (i % 2 == 0) && m[i][6] == (i % 2 == 0), "timing") }
        #expect(m[size - 8][8], "the dark module")
    }

    @Test func terminalRows() {
        let rows = QrCode.toHalfBlocks([[true, false], [false, true]], quiet: 1)
        #expect(rows.count == 2)
        #expect(rows[0].count == 4)
    }

    /// Reads a level M code: format bits, mask, data modules, blocks (checked against their EC), byte mode.
    private func decode(_ modules: QrMatrix) -> (String, Int) {
        let size = modules.count
        let version = (size - 17) / 4
        var first = 0, second = 0
        // first copy round the top-left finder; second copy split between the other two (ISO 18004 figure 25)
        let one = [(8, 0), (8, 1), (8, 2), (8, 3), (8, 4), (8, 5), (8, 7), (8, 8), (7, 8), (5, 8), (4, 8), (3, 8), (2, 8), (1, 8), (0, 8)]
        for i in 0..<15 where modules[one[i].0][one[i].1] { first |= 1 << (14 - i) }
        for i in 0..<7 where modules[size - 1 - i][8] { second |= 1 << (14 - i) }
        for i in 0..<8 where modules[8][size - 8 + i] { second |= 1 << (7 - i) }
        #expect(first == second, "both format copies")
        let mask = (0..<8).first { QrCode.formatBits($0) == first } ?? -1
        let function = QrCode.functionModules(version)
        let bits = QrCode.dataOrder(function).map { modules[$0.y][$0.x] != QrCode.maskBit(mask, $0.x, $0.y) }
        let (ec, b1, d1, b2) = QrCode.layout(version)
        let count = b1 * d1 + b2 * (d1 + 1) + ec * (b1 + b2)
        var raw = [UInt8](repeating: 0, count: count)
        for i in 0..<(count * 8) where bits[i] { raw[i >> 3] |= UInt8(0x80 >> (i & 7)) }
        var data = [[UInt8]](repeating: [], count: b1 + b2)
        var k = 0
        for i in 0...d1 {
            for b in 0..<(b1 + b2) where i < (b < b1 ? d1 : d1 + 1) {
                data[b].append(raw[k])
                k += 1
            }
        }
        var ecs = [[UInt8]](repeating: [], count: b1 + b2)
        for _ in 0..<ec {
            for b in 0..<(b1 + b2) {
                ecs[b].append(raw[k])
                k += 1
            }
        }
        for b in 0..<(b1 + b2) { #expect(QrCode.reedSolomon(data[b], ec) == ecs[b], "block \(b) EC") }
        let stream = data.flatMap { $0 }
        var pos = 0
        func take(_ n: Int) -> Int {
            var v = 0
            for _ in 0..<n {
                v = (v << 1) | Int((stream[pos >> 3] >> (7 - UInt8(pos & 7))) & 1)
                pos += 1
            }
            return v
        }
        #expect(take(4) == 0b0100, "byte mode")
        let length = take(version < 10 ? 8 : 16)
        let bytes = (0..<length).map { _ in UInt8(take(8)) }
        return (String(decoding: bytes, as: UTF8.self), mask)
    }
}
