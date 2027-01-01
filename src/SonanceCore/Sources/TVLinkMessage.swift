// The messages of the link to the television (docs/design/tv-link.md, ADR 0070) and their bytes. Pure, no Foundation: the
// same vectors are checked here and by the television's app.

/// A key of the remote, as the television reports it.
public enum TVLinkKey: UInt8, Sendable, Equatable, CaseIterable {
    case playPause = 1
    case next = 2
    case previous = 3
}

/// What the television says once a second.
public struct TVLinkStats: Sendable, Equatable {
    /// The television's clock, nanoseconds.
    public var clock: UInt64
    /// The frame at the loudspeaker at `clock`; nil = the television does not know.
    public var playedFrame: UInt64?
    public var bufferedFrames: UInt32
    public var underruns: UInt32
    public var droppedFrames: UInt32
    public var insertedFrames: UInt32
    /// Frames drawn a second, times ten.
    public var drawnPerSecondTimes10: UInt16

    public init(
        clock: UInt64, playedFrame: UInt64?, bufferedFrames: UInt32, underruns: UInt32, droppedFrames: UInt32,
        insertedFrames: UInt32, drawnPerSecondTimes10: UInt16
    ) {
        self.clock = clock
        self.playedFrame = playedFrame
        self.bufferedFrames = bufferedFrames
        self.underruns = underruns
        self.droppedFrames = droppedFrames
        self.insertedFrames = insertedFrames
        self.drawnPerSecondTimes10 = drawnPerSecondTimes10
    }
}

public enum TVLinkMessage: Sendable, Equatable {
    case hello(version: UInt16, sampleRate: UInt32, channels: UInt8, format: UInt8)
    case welcome(version: UInt16, androidLevel: UInt16, bufferMilliseconds: UInt16, model: String)
    /// Interleaved stereo.
    case audio(firstFrame: UInt64, samples: [Int16])
    /// True at `frame`. Degrees, 0 up to 360; degrees a second.
    case state(frame: UInt64, angle: Float, turn: Float, isPlaying: Bool)
    /// A PNG.
    case art([UInt8])
    case ping(id: UInt32, phoneClock: UInt64)
    case pong(id: UInt32, phoneClock: UInt64, televisionClock: UInt64)
    case stats(TVLinkStats)
    case key(TVLinkKey)
}

public enum TVLinkError: Error, Sendable, Equatable {
    /// The bytes do not start as a message does.
    case badMagic
    /// The header declares more than `TVLinkCodec.maximumPayload`.
    case tooLong
    /// A known message shorter than its fields.
    case malformed(type: UInt8)
}

public enum TVLinkCodec {
    public static let version: UInt16 = 1
    /// Signed 16 bit, interleaved.
    public static let formatInt16: UInt8 = 1
    public static let port: UInt16 = 47_800
    public static let serviceType: String = "_sonance-tv._tcp"
    public static let headerBytes: Int = 8
    public static let maximumPayload: Int = 4_194_304
    public static let magic: (UInt8, UInt8) = (0x53, 0x4E)

    enum Kind: UInt8 {
        case hello = 1
        case welcome = 2
        case audio = 3
        case state = 4
        case art = 5
        case ping = 6
        case pong = 7
        case stats = 8
        case key = 9
    }

    // MARK: To bytes

    public static func encode(_ message: TVLinkMessage) -> [UInt8] {
        switch message {
        case .hello(let version, let sampleRate, let channels, let format):
            var bytes: [UInt8] = header(.hello, payload: 8)
            append(version, to: &bytes)
            append(sampleRate, to: &bytes)
            bytes.append(channels)
            bytes.append(format)
            return bytes
        case .welcome(let version, let androidLevel, let bufferMilliseconds, let model):
            let name: [UInt8] = Array(model.utf8)
            var bytes: [UInt8] = header(.welcome, payload: 8 + name.count)
            append(version, to: &bytes)
            append(androidLevel, to: &bytes)
            append(bufferMilliseconds, to: &bytes)
            append(UInt16(0), to: &bytes)
            bytes.append(contentsOf: name)
            return bytes
        case .audio(let firstFrame, let samples):
            return samples.withUnsafeBufferPointer { (buffer: UnsafeBufferPointer<Int16>) -> [UInt8] in
                audio(firstFrame: firstFrame, samples: buffer)
            }
        case .state(let frame, let angle, let turn, let isPlaying):
            var bytes: [UInt8] = header(.state, payload: 20)
            append(frame, to: &bytes)
            append(angle.bitPattern, to: &bytes)
            append(turn.bitPattern, to: &bytes)
            bytes.append(isPlaying ? 1 : 0)
            bytes.append(contentsOf: [0, 0, 0])
            return bytes
        case .art(let image):
            var bytes: [UInt8] = header(.art, payload: image.count)
            bytes.append(contentsOf: image)
            return bytes
        case .ping(let id, let phoneClock):
            var bytes: [UInt8] = header(.ping, payload: 12)
            append(id, to: &bytes)
            append(phoneClock, to: &bytes)
            return bytes
        case .pong(let id, let phoneClock, let televisionClock):
            var bytes: [UInt8] = header(.pong, payload: 20)
            append(id, to: &bytes)
            append(phoneClock, to: &bytes)
            append(televisionClock, to: &bytes)
            return bytes
        case .stats(let stats):
            var bytes: [UInt8] = header(.stats, payload: 36)
            append(stats.clock, to: &bytes)
            append(stats.playedFrame ?? UInt64.max, to: &bytes)
            append(stats.bufferedFrames, to: &bytes)
            append(stats.underruns, to: &bytes)
            append(stats.droppedFrames, to: &bytes)
            append(stats.insertedFrames, to: &bytes)
            append(stats.drawnPerSecondTimes10, to: &bytes)
            append(UInt16(0), to: &bytes)
            return bytes
        case .key(let key):
            var bytes: [UInt8] = header(.key, payload: 1)
            bytes.append(key.rawValue)
            return bytes
        }
    }

    /// The audio message straight from a buffer of interleaved samples.
    public static func audio(firstFrame: UInt64, samples: UnsafeBufferPointer<Int16>) -> [UInt8] {
        var bytes: [UInt8] = header(.audio, payload: 8 + samples.count * 2)
        append(firstFrame, to: &bytes)
        for sample: Int16 in samples {
            let bits: UInt16 = UInt16(bitPattern: sample)
            bytes.append(UInt8(truncatingIfNeeded: bits))
            bytes.append(UInt8(truncatingIfNeeded: bits >> 8))
        }
        return bytes
    }

    private static func header(_ kind: Kind, payload: Int) -> [UInt8] {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(headerBytes + payload)
        bytes.append(magic.0)
        bytes.append(magic.1)
        bytes.append(kind.rawValue)
        bytes.append(0)
        append(UInt32(truncatingIfNeeded: payload), to: &bytes)
        return bytes
    }

    private static func append<Value: FixedWidthInteger>(_ value: Value, to bytes: inout [UInt8]) {
        var rest: Value = value
        for _ in 0 ..< Value.bitWidth / 8 {
            bytes.append(UInt8(truncatingIfNeeded: rest))
            rest = rest >> 8
        }
    }

    // MARK: From bytes

    /// The message of a whole payload; nil = a type, or a key, this version does not know. A longer payload than the fields
    /// need is accepted: a later version may add some at the end.
    static func decode(type: UInt8, payload: [UInt8]) throws -> TVLinkMessage? {
        guard let kind: Kind = Kind(rawValue: type) else { return nil }
        var reader: TVLinkReader = TVLinkReader(payload)
        switch kind {
        case .hello:
            guard let version: UInt16 = reader.read(), let sampleRate: UInt32 = reader.read(),
                let channels: UInt8 = reader.read(), let format: UInt8 = reader.read()
            else { throw TVLinkError.malformed(type: type) }
            return .hello(version: version, sampleRate: sampleRate, channels: channels, format: format)
        case .welcome:
            guard let version: UInt16 = reader.read(), let level: UInt16 = reader.read(),
                let buffer: UInt16 = reader.read(), (reader.read() as UInt16?) != nil
            else { throw TVLinkError.malformed(type: type) }
            return .welcome(
                version: version, androidLevel: level, bufferMilliseconds: buffer,
                model: String(decoding: payload[reader.position...], as: UTF8.self))
        case .audio:
            guard let firstFrame: UInt64 = reader.read(), (payload.count - reader.position) % 4 == 0 else {
                throw TVLinkError.malformed(type: type)
            }
            var samples: [Int16] = []
            samples.reserveCapacity((payload.count - reader.position) / 2)
            while let sample: UInt16 = reader.read() {
                samples.append(Int16(bitPattern: sample))
            }
            return .audio(firstFrame: firstFrame, samples: samples)
        case .state:
            guard let frame: UInt64 = reader.read(), let angle: UInt32 = reader.read(),
                let turn: UInt32 = reader.read(), let flags: UInt8 = reader.read()
            else { throw TVLinkError.malformed(type: type) }
            return .state(
                frame: frame, angle: Float(bitPattern: angle), turn: Float(bitPattern: turn), isPlaying: flags & 1 == 1)
        case .art:
            return .art(payload)
        case .ping:
            guard let id: UInt32 = reader.read(), let phoneClock: UInt64 = reader.read() else {
                throw TVLinkError.malformed(type: type)
            }
            return .ping(id: id, phoneClock: phoneClock)
        case .pong:
            guard let id: UInt32 = reader.read(), let phoneClock: UInt64 = reader.read(),
                let televisionClock: UInt64 = reader.read()
            else { throw TVLinkError.malformed(type: type) }
            return .pong(id: id, phoneClock: phoneClock, televisionClock: televisionClock)
        case .stats:
            guard let clock: UInt64 = reader.read(), let played: UInt64 = reader.read(),
                let buffered: UInt32 = reader.read(), let underruns: UInt32 = reader.read(),
                let dropped: UInt32 = reader.read(), let inserted: UInt32 = reader.read(),
                let drawn: UInt16 = reader.read()
            else { throw TVLinkError.malformed(type: type) }
            return .stats(
                TVLinkStats(
                    clock: clock, playedFrame: played == UInt64.max ? nil : played, bufferedFrames: buffered,
                    underruns: underruns, droppedFrames: dropped, insertedFrames: inserted, drawnPerSecondTimes10: drawn))
        case .key:
            guard let code: UInt8 = reader.read() else { throw TVLinkError.malformed(type: type) }
            guard let key: TVLinkKey = TVLinkKey(rawValue: code) else { return nil }
            return .key(key)
        }
    }
}

/// Little-endian numbers one after the other.
private struct TVLinkReader {
    private let bytes: [UInt8]
    private(set) var position: Int = 0

    init(_ bytes: [UInt8]) {
        self.bytes = bytes
    }

    /// Nil, and no move, when fewer bytes are left than the number takes.
    mutating func read<Value: FixedWidthInteger>() -> Value? {
        let size: Int = Value.bitWidth / 8
        guard bytes.count - position >= size else { return nil }
        var value: UInt64 = 0
        for index: Int in 0 ..< size {
            value |= UInt64(bytes[position + index]) << UInt64(8 * index)
        }
        position += size
        return Value(truncatingIfNeeded: value)
    }
}

/// Turns the bytes of the connection, as they arrive, into messages: `append`, then `next` until it gives nil. After an
/// error the connection is of no more use.
public struct TVLinkDecoder: Sendable {
    private var bytes: [UInt8] = []
    /// Where the next message starts in `bytes`.
    private var start: Int = 0
    /// Bytes still to come of a message nobody here knows.
    private var skipping: Int = 0

    public init() {}

    public mutating func append(_ more: some Sequence<UInt8>) {
        if start > 0 {
            bytes.removeFirst(start)
            start = 0
        }
        bytes.append(contentsOf: more)
    }

    public mutating func next() throws -> TVLinkMessage? {
        while true {
            let available: Int = bytes.count - start
            if skipping > 0 {
                let skipped: Int = min(skipping, available)
                start += skipped
                skipping -= skipped
                if skipping > 0 { return nil }
                continue
            }
            if available >= 1, bytes[start] != TVLinkCodec.magic.0 { throw TVLinkError.badMagic }
            if available >= 2, bytes[start + 1] != TVLinkCodec.magic.1 { throw TVLinkError.badMagic }
            guard available >= TVLinkCodec.headerBytes else { return nil }
            let type: UInt8 = bytes[start + 2]
            var length: Int = 0
            for index: Int in 0 ..< 4 {
                length |= Int(bytes[start + 4 + index]) << (8 * index)
            }
            guard length <= TVLinkCodec.maximumPayload else { throw TVLinkError.tooLong }
            guard TVLinkCodec.Kind(rawValue: type) != nil else {
                start += TVLinkCodec.headerBytes
                skipping = length
                continue
            }
            guard available >= TVLinkCodec.headerBytes + length else { return nil }
            let first: Int = start + TVLinkCodec.headerBytes
            let payload: [UInt8] = Array(bytes[first ..< first + length])
            start = first + length
            if let message: TVLinkMessage = try TVLinkCodec.decode(type: type, payload: payload) { return message }
        }
    }
}
