// A QR code encoder for the pairing code in the terminal (KiteOS draws it with python3-qrcode; Windows
// Agent/QrCode.cs, ported as it is so its tests port too). Byte mode, error correction level M, versions 1 to 10 (up
// to 213 bytes: the pairing payload is about 50), the mask with the lowest penalty (ISO/IEC 18004 section 7.8.3).
// The module placement is laid out as in Project Nayuki's reference encoder.
import Foundation

struct QrError: Error, Equatable {
    let message: String
}

/// Modules, [row][column]; true = dark.
typealias QrMatrix = [[Bool]]

enum QrCode {
    // per version 1...10, level M: (EC codewords per block, blocks in group 1, data codewords there, blocks in group 2)
    static let blocks: [(ec: Int, b1: Int, d1: Int, b2: Int)] = [
        (10, 1, 16, 0), (16, 1, 28, 0), (26, 1, 44, 0), (18, 2, 32, 0), (24, 2, 43, 0),
        (16, 4, 27, 0), (18, 4, 31, 0), (22, 2, 38, 2), (22, 3, 36, 2), (26, 4, 43, 1),
    ]

    static let alignment: [[Int]] = [
        [], [6, 18], [6, 22], [6, 26], [6, 30], [6, 34], [6, 22, 38], [6, 24, 42], [6, 26, 46], [6, 28, 50],
    ]

    /// The modules, without a quiet zone (leave four modules round it).
    static func encode(_ text: String) throws -> QrMatrix { try encodeFull(text).modules }

    static func encodeFull(_ text: String) throws -> (modules: QrMatrix, version: Int, mask: Int) {
        let (codewords, version) = try codewords([UInt8](text.utf8))
        let size = version * 4 + 17
        var m = QrMatrix(repeating: [Bool](repeating: false, count: size), count: size)
        var f = m
        drawFunctionPatterns(&m, &f, version)
        drawCodewords(&m, f, codewords)
        var best = -1
        var bestPenalty = Int.max
        for mask in 0..<8 {
            applyMask(&m, f, mask)
            drawFormatBits(&m, &f, mask)
            let p = penalty(m)
            if p < bestPenalty {
                best = mask
                bestPenalty = p
            }
            applyMask(&m, f, mask)    // undo (XOR)
        }
        applyMask(&m, f, best)
        drawFormatBits(&m, &f, best)
        return (m, version, best)
    }

    static func layout(_ version: Int) -> (ec: Int, b1: Int, d1: Int, b2: Int) { blocks[version - 1] }

    /// Which modules are function patterns (finders, timing, alignment, format and version areas).
    static func functionModules(_ version: Int) -> QrMatrix {
        let size = version * 4 + 17
        var m = QrMatrix(repeating: [Bool](repeating: false, count: size), count: size)
        var f = m
        drawFunctionPatterns(&m, &f, version)
        return f
    }

    static func dataCodewords(_ version: Int) -> Int {
        let b = blocks[version - 1]
        return b.b1 * b.d1 + b.b2 * (b.d1 + 1)
    }

    /// The largest number of bytes VERSION holds in byte mode at level M.
    static func byteCapacity(_ version: Int) -> Int { (dataCodewords(version) * 8 - 4 - (version < 10 ? 8 : 16)) / 8 }

    /// The data codewords (mode, count, data, terminator, padding) for the smallest version, without EC.
    static func dataBits(_ data: [UInt8]) throws -> (bytes: [UInt8], version: Int) {
        guard let version = (1...10).first(where: { data.count <= byteCapacity($0) }) else {
            throw QrError(message: "The text is too long for a QR code here (213 bytes at most).")
        }
        let capacity = dataCodewords(version) * 8
        var bits: [Bool] = []
        func put(_ value: Int, _ count: Int) {
            for i in stride(from: count - 1, through: 0, by: -1) { bits.append((value >> i) & 1 != 0) }
        }
        put(0b0100, 4)
        put(data.count, version < 10 ? 8 : 16)
        for b in data { put(Int(b), 8) }
        put(0, min(4, capacity - bits.count))
        put(0, (8 - bits.count % 8) % 8)
        var pad = 0xEC
        while bits.count < capacity {
            put(pad, 8)
            pad ^= 0xEC ^ 0x11
        }
        var output = [UInt8](repeating: 0, count: bits.count / 8)
        for (i, bit) in bits.enumerated() where bit { output[i >> 3] |= UInt8(0x80 >> (i & 7)) }
        return (output, version)
    }

    /// The final sequence: data and EC codewords of each block, interleaved.
    static func codewords(_ data: [UInt8]) throws -> (codewords: [UInt8], version: Int) {
        let (bytes, version) = try dataBits(data)
        let (ec, b1, d1, b2) = blocks[version - 1]
        var dataBlocks: [[UInt8]] = []
        var ecBlocks: [[UInt8]] = []
        var k = 0
        for i in 0..<(b1 + b2) {
            let len = i < b1 ? d1 : d1 + 1
            let block = Array(bytes[k..<(k + len)])
            k += len
            dataBlocks.append(block)
            ecBlocks.append(reedSolomon(block, ec))
        }
        var output: [UInt8] = []
        for i in 0...d1 {
            for block in dataBlocks where i < block.count { output.append(block[i]) }
        }
        for i in 0..<ec {
            for e in ecBlocks { output.append(e[i]) }
        }
        return (output, version)
    }

    // ---- Reed-Solomon over GF(256), x^8 + x^4 + x^3 + x^2 + 1 ----
    static func multiply(_ x: Int, _ y: Int) -> Int {
        var z = 0
        for i in stride(from: 7, through: 0, by: -1) {
            z = (z << 1) ^ ((z >> 7) * 0x11D)
            z ^= ((y >> i) & 1) * x
        }
        return z
    }

    /// The generator polynomial of DEGREE, highest power first, without its leading 1.
    static func generator(_ degree: Int) -> [UInt8] {
        var result = [UInt8](repeating: 0, count: degree)
        result[degree - 1] = 1
        var root = 1
        for _ in 0..<degree {
            for j in 0..<degree {
                result[j] = UInt8(multiply(Int(result[j]), root))
                if j + 1 < degree { result[j] ^= result[j + 1] }
            }
            root = multiply(root, 2)
        }
        return result
    }

    /// The DEGREE error correction codewords of DATA.
    static func reedSolomon(_ data: [UInt8], _ degree: Int) -> [UInt8] {
        let divisor = generator(degree)
        var result = [UInt8](repeating: 0, count: degree)
        for b in data {
            let factor = Int(b ^ result[0])
            result.removeFirst()
            result.append(0)
            for i in 0..<degree { result[i] ^= UInt8(multiply(Int(divisor[i]), factor)) }
        }
        return result
    }

    /// The 15 format bits for level M and MASK (BCH, XOR 101010000010010).
    static func formatBits(_ mask: Int) -> Int {
        let data = (0 << 3) | mask     // level M: 00
        var rem = data
        for _ in 0..<10 { rem = (rem << 1) ^ ((rem >> 9) * 0x537) }
        return ((data << 10) | rem) ^ 0x5412
    }

    /// The 18 version bits (BCH (18,6)), for versions 7 and up.
    static func versionBits(_ version: Int) -> Int {
        var rem = version
        for _ in 0..<12 { rem = (rem << 1) ^ ((rem >> 11) * 0x1F25) }
        return (version << 12) | rem
    }

    private static func bit(_ x: Int, _ i: Int) -> Bool { (x >> i) & 1 != 0 }

    private static func set(_ m: inout QrMatrix, _ f: inout QrMatrix, _ x: Int, _ y: Int, _ dark: Bool) {
        m[y][x] = dark
        f[y][x] = true
    }

    private static func drawFunctionPatterns(_ m: inout QrMatrix, _ f: inout QrMatrix, _ version: Int) {
        let size = m.count
        for i in 0..<size {
            set(&m, &f, 6, i, i % 2 == 0)
            set(&m, &f, i, 6, i % 2 == 0)
        }
        for (cx, cy) in [(3, 3), (size - 4, 3), (3, size - 4)] {
            for dy in -4...4 {
                for dx in -4...4 {
                    let x = cx + dx, y = cy + dy
                    let dist = max(abs(dx), abs(dy))
                    if x >= 0 && x < size && y >= 0 && y < size { set(&m, &f, x, y, dist != 2 && dist != 4) }
                }
            }
        }
        let pos = alignment[version - 1]
        for i in 0..<pos.count {
            for j in 0..<pos.count {
                if (i == 0 && j == 0) || (i == 0 && j == pos.count - 1) || (i == pos.count - 1 && j == 0) { continue }
                for dy in -2...2 {
                    for dx in -2...2 { set(&m, &f, pos[i] + dx, pos[j] + dy, max(abs(dx), abs(dy)) != 1) }
                }
            }
        }
        drawFormatBits(&m, &f, 0)      // reserves the area; drawn again with the mask chosen
        if version >= 7 {
            let bits = versionBits(version)
            for i in 0..<18 {
                let a = size - 11 + i % 3, b = i / 3
                set(&m, &f, a, b, bit(bits, i))
                set(&m, &f, b, a, bit(bits, i))
            }
        }
    }

    private static func drawFormatBits(_ m: inout QrMatrix, _ f: inout QrMatrix, _ mask: Int) {
        let size = m.count
        let bits = formatBits(mask)
        for i in 0...5 { set(&m, &f, 8, i, bit(bits, i)) }
        set(&m, &f, 8, 7, bit(bits, 6))
        set(&m, &f, 8, 8, bit(bits, 7))
        set(&m, &f, 7, 8, bit(bits, 8))
        for i in 9..<15 { set(&m, &f, 14 - i, 8, bit(bits, i)) }
        for i in 0..<8 { set(&m, &f, size - 1 - i, 8, bit(bits, i)) }
        for i in 8..<15 { set(&m, &f, 8, size - 15 + i, bit(bits, i)) }
        set(&m, &f, 8, size - 8, true)     // the dark module
    }

    /// The data modules in order (two columns at a time, up and down, skipping the timing column).
    static func dataOrder(_ function: QrMatrix) -> [(x: Int, y: Int)] {
        let size = function.count
        var out: [(x: Int, y: Int)] = []
        var right = size - 1
        while right >= 1 {
            if right == 6 { right = 5 }
            for vert in 0..<size {
                for j in 0..<2 {
                    let x = right - j
                    let upward = ((right + 1) & 2) == 0
                    let y = upward ? size - 1 - vert : vert
                    if !function[y][x] { out.append((x, y)) }
                }
            }
            right -= 2
        }
        return out
    }

    private static func drawCodewords(_ m: inout QrMatrix, _ f: QrMatrix, _ data: [UInt8]) {
        for (i, p) in dataOrder(f).enumerated() where i < data.count * 8 {
            m[p.y][p.x] = (data[i >> 3] >> (7 - (i & 7))) & 1 != 0    // the remainder bits stay light
        }
    }

    static func maskBit(_ mask: Int, _ x: Int, _ y: Int) -> Bool {
        switch mask {
        case 0: return (x + y) % 2 == 0
        case 1: return y % 2 == 0
        case 2: return x % 3 == 0
        case 3: return (x + y) % 3 == 0
        case 4: return (x / 3 + y / 2) % 2 == 0
        case 5: return x * y % 2 + x * y % 3 == 0
        case 6: return (x * y % 2 + x * y % 3) % 2 == 0
        default: return ((x + y) % 2 + x * y % 3) % 2 == 0
        }
    }

    private static func applyMask(_ m: inout QrMatrix, _ f: QrMatrix, _ mask: Int) {
        let size = m.count
        for y in 0..<size {
            for x in 0..<size where !f[y][x] && maskBit(mask, x, y) { m[y][x].toggle() }
        }
    }

    private static let patternA = [false, false, false, false, true, false, true, true, true, false, true]
    private static let patternB = [true, false, true, true, true, false, true, false, false, false, false]

    /// The penalty score (N1 runs, N2 blocks, N3 finder-like patterns, N4 balance).
    static func penalty(_ m: QrMatrix) -> Int {
        let size = m.count
        var score = 0
        for pass in 0..<2 {
            func at(_ row: Int, _ col: Int) -> Bool { pass == 0 ? m[row][col] : m[col][row] }
            for a in 0..<size {
                var run = 1
                for b in 1...size {
                    if b < size && at(a, b) == at(a, b - 1) {
                        run += 1
                        continue
                    }
                    if run >= 5 { score += 3 + (run - 5) }
                    run = 1
                }
                // 1:1:3:1:1 with four light modules on one side (outside the symbol counts as light)
                func pattern(_ start: Int, _ want: [Bool]) -> Bool {
                    for k in 0..<want.count {
                        let col = start + k
                        let v = col >= 0 && col < size && at(a, col)
                        if v != want[k] { return false }
                    }
                    return true
                }
                for b in -4..<size where pattern(b, patternA) || pattern(b, patternB) { score += 40 }
            }
        }
        for y in 0..<(size - 1) {
            for x in 0..<(size - 1) {
                let c = m[y][x]
                if c == m[y][x + 1] && c == m[y + 1][x] && c == m[y + 1][x + 1] { score += 3 }
            }
        }
        let dark = m.reduce(0) { $0 + $1.filter { $0 }.count }
        let total = size * size
        let k5 = (abs(dark * 20 - total * 10) + total - 1) / total - 1
        return score + max(0, k5) * 10
    }

    /// Text rows for a terminal: two modules a character (upper and lower half blocks), with a quiet zone. LIGHT is
    /// drawn as the block, so a dark terminal shows dark modules on light.
    static func toHalfBlocks(_ modules: QrMatrix, quiet: Int = 2, invert: Bool = true) -> [String] {
        let size = modules.count
        let full = size + quiet * 2
        func dark(_ x: Int, _ y: Int) -> Bool {
            let mx = x - quiet, my = y - quiet
            let d = mx >= 0 && my >= 0 && mx < size && my < size && modules[my][mx]
            return invert ? !d : d
        }
        var rows: [String] = []
        for y in stride(from: 0, to: full, by: 2) {
            var line = ""
            for x in 0..<full {
                let top = dark(x, y)
                let bottom = y + 1 < full ? dark(x, y + 1) : invert
                switch (top, bottom) {
                case (true, true): line += "█"
                case (true, false): line += "▀"
                case (false, true): line += "▄"
                default: line += " "
                }
            }
            rows.append(line)
        }
        return rows
    }
}
