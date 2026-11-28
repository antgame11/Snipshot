// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// A streaming GIF writer made for screen recordings: each frame stores only the rectangle that
// changed, unchanged pixels inside it are transparent, and frames with few colors are kept exact.

import Foundation

public final class GIFEncoder {
    public let width: Int
    public let height: Int
    private let handle: FileHandle
    /// The last accepted frame as 0x00RRGGBB.
    private var previous: [UInt32] = []
    /// The newest changed frame, written once it is known how long it stays on screen.
    private var pending: (descriptor: Data, image: Data, time: Double)?
    private var startTime = 0.0
    /// Hundredths of a second written so far; delays are taken from this so rounding does not add up.
    private var written = 0
    private var finished = false
    public private(set) var frameCount = 0

    private static let transparent = 255

    public init(url: URL, width: Int, height: Int) throws {
        guard (1...65535).contains(width), (1...65535).contains(height) else {
            throw UploadError("This area is too large or too small for a GIF.")
        }
        self.width = width
        self.height = height
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
            throw UploadError("Could not create \(url.lastPathComponent).")
        }
        handle = try FileHandle(forWritingTo: url)
        var header = Data("GIF89a".utf8)
        header.appendWord(width)
        header.appendWord(height)
        header.append(contentsOf: [0, 0, 0])
        // Loop forever.
        header.append(contentsOf: [0x21, 0xFF, 0x0B])
        header.append(contentsOf: Array("NETSCAPE2.0".utf8))
        header.append(contentsOf: [0x03, 0x01, 0x00, 0x00, 0x00])
        try handle.write(contentsOf: header)
    }

    /// Adds a frame of 32 bit BGRA pixels shown from `time` (seconds). Identical frames are merged.
    public func add(bgra: UnsafeRawBufferPointer, bytesPerRow: Int, time: Double) throws {
        guard !finished, bytesPerRow >= width * 4, bgra.count >= bytesPerRow * (height - 1) + width * 4,
              let base = bgra.baseAddress else { return }
        var frame = [UInt32](repeating: 0, count: width * height)
        frame.withUnsafeMutableBytes { target in
            for row in 0..<height {
                memcpy(target.baseAddress! + row * width * 4, base + row * bytesPerRow, width * 4)
            }
        }
        // Little endian BGRA reads as 0xAARRGGBB; alpha is ignored.
        for index in frame.indices { frame[index] &= 0x00FF_FFFF }

        var left = 0, top = 0, right = width - 1, bottom = height - 1
        let first = previous.isEmpty
        if !first {
            left = width
            top = height
            right = -1
            bottom = -1
            frame.withUnsafeBufferPointer { new in
                previous.withUnsafeBufferPointer { old in
                    for y in 0..<height {
                        let start = y * width
                        if memcmp(new.baseAddress! + start, old.baseAddress! + start, width * 4) == 0 { continue }
                        var x0 = 0
                        while new[start + x0] == old[start + x0] { x0 += 1 }
                        var x1 = width - 1
                        while new[start + x1] == old[start + x1] { x1 -= 1 }
                        left = min(left, x0)
                        right = max(right, x1)
                        top = min(top, y)
                        bottom = y
                    }
                }
            }
            if right < 0 { return }
        } else {
            startTime = time
        }

        try writePending(until: time)

        let boxWidth = right - left + 1, boxHeight = bottom - top + 1
        var colors = [UInt32](repeating: 0, count: boxWidth * boxHeight)
        var changed = [Bool](repeating: true, count: boxWidth * boxHeight)
        for y in 0..<boxHeight {
            for x in 0..<boxWidth {
                let source = (top + y) * width + left + x
                colors[y * boxWidth + x] = frame[source]
                if !first { changed[y * boxWidth + x] = frame[source] != previous[source] }
            }
        }
        let (palette, indices) = Self.quantize(colors, changed: changed)

        var descriptor = Data([0x2C])
        descriptor.appendWord(left)
        descriptor.appendWord(top)
        descriptor.appendWord(boxWidth)
        descriptor.appendWord(boxHeight)
        // A local table of 256 colors.
        descriptor.append(0x87)
        for index in 0..<256 {
            let color = index < palette.count ? palette[index] : 0
            descriptor.append(contentsOf: [UInt8(color >> 16 & 255), UInt8(color >> 8 & 255), UInt8(color & 255)])
        }
        pending = (descriptor, Self.compress(indices), time)
        previous = frame
    }

    private func writePending(until time: Double) throws {
        guard let frame = pending else { return }
        let end = Int(((time - startTime) * 100).rounded())
        // Viewers slow down delays under 2 hundredths.
        let delay = min(max(end - written, 2), 65535)
        written += delay
        // Keep the earlier picture under the next one; index 255 is transparent.
        var data = Data([0x21, 0xF9, 0x04, 0x05])
        data.appendWord(delay)
        data.append(contentsOf: [UInt8(Self.transparent), 0x00])
        data.append(frame.descriptor)
        data.append(frame.image)
        try handle.write(contentsOf: data)
        frameCount += 1
        pending = nil
    }

    /// Writes the last frame, shown until `time`, and closes the file.
    public func finish(time: Double) throws {
        guard !finished else { return }
        finished = true
        defer { try? handle.close() }
        try writePending(until: time)
        try handle.write(contentsOf: Data([0x3B]))
    }

    // MARK: Colors

    /// At most 255 colors and the index of each pixel; unchanged pixels get the transparent index.
    static func quantize(_ colors: [UInt32], changed: [Bool]) -> (palette: [UInt32], indices: [UInt8]) {
        var indices = [UInt8](repeating: UInt8(transparent), count: colors.count)

        // Exact colors, when there are few enough.
        var exact: [UInt32: UInt8] = [:]
        var palette: [UInt32] = []
        var fits = true
        var lastColor: UInt32 = .max
        var lastIndex: UInt8 = 0
        for i in colors.indices where changed[i] {
            let color = colors[i]
            if color != lastColor {
                if let found = exact[color] {
                    lastIndex = found
                } else if palette.count < transparent {
                    lastIndex = UInt8(palette.count)
                    exact[color] = lastIndex
                    palette.append(color)
                } else {
                    fits = false
                    break
                }
                lastColor = color
            }
            indices[i] = lastIndex
        }
        if fits { return (palette, indices) }

        // Median cut over colors grouped by their top five bits per channel.
        var counts = [Int](repeating: 0, count: 32768)
        var sums = [(Int, Int, Int)](repeating: (0, 0, 0), count: 32768)
        func bin(_ c: UInt32) -> Int { Int((c >> 19 & 31) << 10 | (c >> 11 & 31) << 5 | (c >> 3 & 31)) }
        for i in colors.indices where changed[i] {
            let c = colors[i], b = bin(c)
            counts[b] += 1
            sums[b].0 += Int(c >> 16 & 255)
            sums[b].1 += Int(c >> 8 & 255)
            sums[b].2 += Int(c & 255)
        }
        var bins = (0..<32768).filter { counts[$0] > 0 }

        struct Box {
            var start: Int
            var end: Int
            var shift: Int
            var score: Int
        }
        func box(_ start: Int, _ end: Int) -> Box {
            var low = [31, 31, 31], high = [0, 0, 0], total = 0
            for i in start..<end {
                let b = bins[i]
                total += counts[b]
                for (channel, shift) in [10, 5, 0].enumerated() {
                    let v = b >> shift & 31
                    low[channel] = min(low[channel], v)
                    high[channel] = max(high[channel], v)
                }
            }
            // The widest channel, favoring green and then red, which the eye notices more.
            let spans = [(high[0] - low[0]) * 3, (high[1] - low[1]) * 4, (high[2] - low[2]) * 2]
            let widest = spans.indices.max { spans[$0] < spans[$1] }!
            return Box(start: start, end: end, shift: [10, 5, 0][widest], score: end - start > 1 ? (spans[widest] + 1) * total : 0)
        }
        var boxes = [box(0, bins.count)]
        while boxes.count < transparent {
            var best = 0
            for i in boxes.indices where boxes[i].score > boxes[best].score { best = i }
            let chosen = boxes[best]
            if chosen.score == 0 { break }
            bins[chosen.start..<chosen.end].sort { $0 >> chosen.shift & 31 < $1 >> chosen.shift & 31 }
            var total = 0
            for i in chosen.start..<chosen.end { total += counts[bins[i]] }
            var running = 0
            var split = chosen.start + 1
            for i in chosen.start..<chosen.end - 1 {
                running += counts[bins[i]]
                split = i + 1
                if running * 2 >= total { break }
            }
            boxes[best] = box(chosen.start, split)
            boxes.append(box(split, chosen.end))
        }

        var table = [UInt8](repeating: 0, count: 32768)
        palette = []
        for (number, item) in boxes.enumerated() {
            var count = 0, r = 0, g = 0, b = 0
            for i in item.start..<item.end {
                let entry = bins[i]
                count += counts[entry]
                r += sums[entry].0
                g += sums[entry].1
                b += sums[entry].2
                table[entry] = UInt8(number)
            }
            count = max(count, 1)
            palette.append(UInt32((r + count / 2) / count) << 16 | UInt32((g + count / 2) / count) << 8 | UInt32((b + count / 2) / count))
        }
        for i in colors.indices where changed[i] { indices[i] = table[bin(colors[i])] }
        return (palette, indices)
    }

    // MARK: Compression

    /// GIF's variable width LZW with 8 bit symbols, including the minimum code size byte and
    /// the data sub blocks.
    static func compress(_ indices: [UInt8]) -> Data {
        let clear = 256, endCode = 257
        var bytes = Data()
        bytes.reserveCapacity(indices.count / 3 + 64)
        var accumulator: UInt32 = 0
        var bits = 0
        var codeSize = 9
        var next = 258

        func emit(_ code: Int) {
            accumulator |= UInt32(code) << bits
            bits += codeSize
            while bits >= 8 {
                bytes.append(UInt8(truncatingIfNeeded: accumulator))
                accumulator >>= 8
                bits -= 8
            }
        }

        // An open addressed table from (prefix, symbol) to code.
        let size = 8192
        var keys = [Int32](repeating: -1, count: size)
        var values = [Int16](repeating: 0, count: size)

        emit(clear)
        if var prefix = indices.first.map(Int.init) {
            for position in 1..<indices.count {
                let symbol = Int(indices[position])
                let key = Int32(prefix << 8 | symbol)
                var slot = (symbol << 5 ^ prefix) & (size - 1)
                var found = false
                while keys[slot] != -1 {
                    if keys[slot] == key {
                        prefix = Int(values[slot])
                        found = true
                        break
                    }
                    slot = (slot + 1) & (size - 1)
                }
                if found { continue }
                emit(prefix)
                if next < 4096 {
                    // The reader widens its codes one entry behind the writer.
                    if next >= 1 << codeSize { codeSize += 1 }
                    keys[slot] = key
                    values[slot] = Int16(next)
                    next += 1
                } else {
                    emit(clear)
                    for i in 0..<size { keys[i] = -1 }
                    codeSize = 9
                    next = 258
                }
                prefix = symbol
            }
            emit(prefix)
            if next >= 1 << codeSize, codeSize < 12 { codeSize += 1 }
        }
        emit(endCode)
        if bits > 0 { bytes.append(UInt8(truncatingIfNeeded: accumulator)) }

        var blocks = Data([8])
        blocks.reserveCapacity(bytes.count + bytes.count / 255 + 3)
        var offset = 0
        while offset < bytes.count {
            let length = min(255, bytes.count - offset)
            blocks.append(UInt8(length))
            blocks.append(bytes[offset..<offset + length])
            offset += length
        }
        blocks.append(0)
        return blocks
    }
}

private extension Data {
    mutating func appendWord(_ value: Int) {
        append(UInt8(value & 255))
        append(UInt8(value >> 8 & 255))
    }
}
