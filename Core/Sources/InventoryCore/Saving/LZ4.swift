/// Makes data smaller, in the format of an LZ4 block. That's a simple format that many other programs know, too.
///
/// Apple's own library would do the same, but it isn't there on Linux, where the command line tool should be able to save
/// scans as well.
enum LZ4 {
    private static let minimumMatch = 4
    /// A match can't start in the last few bytes, and can't reach into the very last ones.
    private static let (lastMatchStart, lastLiterals) = (12, 5)
    /// How far back a match can be.
    private static let window = 65_535

    static func compressed(_ input: [UInt8]) -> [UInt8] {
        var output: [UInt8] = []
        output.reserveCapacity(input.count / 2 + 16)
        input.withUnsafeBufferPointer { input in
            // Where four bytes were last seen, plus one. Different ones can share a place, so it's only a hint.
            var places = [UInt32](repeating: 0, count: 1 << 16)
            var (position, start) = (0, 0)
            let end = input.count - lastMatchStart
            while position < end {
                let word = load(input, position)
                let slot = Int((word &* 2_654_435_761) >> 16)
                let candidate = Int(places[slot]) - 1
                places[slot] = UInt32(position + 1)
                guard candidate >= 0, position - candidate <= window, load(input, candidate) == word else {
                    // The longer nothing is found, the larger the steps get.
                    position += 1 + (position - start) >> 6
                    continue
                }
                var from = candidate
                while position > start, from > 0, input[position - 1] == input[from - 1] {
                    position -= 1
                    from -= 1
                }
                var length = minimumMatch
                let limit = input.count - lastLiterals
                while position + length < limit, input[position + length] == input[from + length] { length += 1 }
                append(input[start..<position], distance: position - from, length: length, to: &output)
                position += length
                start = position
            }
            append(input[start...], distance: 0, length: 0, to: &output)
        }
        return output
    }

    /// Returns nil if the data is damaged, or if the result doesn't have exactly this many bytes.
    static func decompressed(_ input: ArraySlice<UInt8>, count: Int) -> [UInt8]? {
        // Nothing gets more than 255 times smaller. Without this check, a few bytes could ask for any amount of memory.
        guard count >= 0, count / 255 <= input.count else { return nil }
        var isComplete = false
        let output = [UInt8](unsafeUninitializedCapacity: count) { output, written in
            input.withUnsafeBufferPointer { input in
                var position = 0
                func length(_ start: Int) -> Int? {
                    var length = start
                    guard start == 15 else { return length }
                    while position < input.count {
                        let byte = input[position]
                        position += 1
                        length += Int(byte)
                        if byte < 255 { return length }
                    }
                    return nil
                }
                while position < input.count {
                    let token = input[position]
                    position += 1
                    guard let literals = length(Int(token >> 4)),
                        literals <= input.count - position, literals <= count - written
                    else { return }
                    for index in 0..<literals { output.initializeElement(at: written + index, to: input[position + index]) }
                    position += literals
                    written += literals
                    if position == input.count {
                        isComplete = written == count
                        return
                    }

                    guard input.count - position >= 2 else { return }
                    let distance = Int(input[position]) | Int(input[position + 1]) << 8
                    position += 2
                    guard distance > 0, distance <= written, let rest = length(Int(token & 15)),
                        rest + minimumMatch <= count - written
                    else { return }
                    // Byte by byte, because a match can overlap with what it makes: that's how repetitions are stored.
                    for _ in 0..<rest + minimumMatch {
                        output.initializeElement(at: written, to: output[written - distance])
                        written += 1
                    }
                }
            }
        }
        return isComplete ? output : nil
    }

    /// Adds some bytes as they are, and then a repetition of what was there some distance before. At the end, there's no
    /// repetition.
    private static func append(
        _ literals: Slice<UnsafeBufferPointer<UInt8>>, distance: Int, length: Int, to output: inout [UInt8]
    ) {
        func appendRest(_ length: Int) {
            guard length >= 15 else { return }
            var rest = length - 15
            while rest >= 255 {
                output.append(255)
                rest -= 255
            }
            output.append(UInt8(rest))
        }
        let match = max(length - minimumMatch, 0)
        output.append(UInt8(min(literals.count, 15)) << 4 | UInt8(min(match, 15)))
        appendRest(literals.count)
        output.append(contentsOf: literals)
        guard distance > 0 else { return }
        output.append(UInt8(distance & 0xFF))
        output.append(UInt8(distance >> 8))
        appendRest(match)
    }

    @inline(__always)
    private static func load(_ bytes: UnsafeBufferPointer<UInt8>, _ position: Int) -> UInt32 {
        UnsafeRawPointer(bytes.baseAddress! + position).loadUnaligned(as: UInt32.self)
    }
}
