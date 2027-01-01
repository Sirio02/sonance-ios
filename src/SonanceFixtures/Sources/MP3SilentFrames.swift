// Valid MPEG-1 Layer III frames that decode as silence (spike S0.5). Pure, no Foundation.
//
// 44.1 kHz, 128 kbps, mono, no CRC, no padding: header FF FB 90 C0, frame length
// floor(144 * 128000 / 44100) = 417 bytes (4 header + 17 side info + 396 main data), 1152 samples per
// frame. Side information and main data are all zero: main_data_begin 0 and part2_3_length 0 for both
// granules, so there is nothing to decode and the output is digital silence.

public enum MP3SilentFrames {
    public static let frameLength = 417
    public static let samplesPerFrame = 1152
    public static let sampleRate = 44100
    public static let header: [UInt8] = [0xFF, 0xFB, 0x90, 0xC0]

    /// `count` consecutive frames (about 26.1 ms each).
    public static func frames(count: Int) -> [UInt8] {
        guard count > 0 else { return [] }
        var frame: [UInt8] = header
        frame.append(contentsOf: [UInt8](repeating: 0, count: frameLength - header.count))
        var out: [UInt8] = []
        out.reserveCapacity(frame.count * count)
        for _ in 0 ..< count { out.append(contentsOf: frame) }
        return out
    }

    /// Optional ID3v2 tag followed by `frameCount` silent frames (39 frames is about 1.02 s).
    public static func file(frameCount: Int = 39, id3: [UInt8]? = nil) -> [UInt8] {
        var out: [UInt8] = id3 ?? []
        out.append(contentsOf: frames(count: frameCount))
        return out
    }
}
