import Dispatch
import Foundation
import Network
import SonanceAudio
import SonanceCore

/// Where the television is: found by its service, or typed by the user.
enum TVTarget: Hashable, Sendable {
    case service(name: String, type: String, domain: String)
    case address(host: String, port: UInt16)

    var endpoint: NWEndpoint {
        switch self {
        case .service(let name, let type, let domain):
            return NWEndpoint.service(name: name, type: type, domain: domain, interface: nil)
        case .address(let host, let port):
            return NWEndpoint.hostPort(host: NWEndpoint.Host(host), port: NWEndpoint.Port(integerLiteral: port))
        }
    }
}

/// Why a link ended.
enum TVLinkEnd: Equatable, Sendable {
    /// The user, or the page that closed.
    case asked
    /// The television closed it.
    case closed
    /// No welcome in time; the last problem of the network, if there was one.
    case noAnswer(String?)
    /// Linked, then nothing more from the television.
    case silent
    /// What arrived is not our protocol.
    case wrongBytes
    case network(String)
}

/// The numbers of a link, once a second.
struct TVLinkNumbers: Equatable, Sendable {
    var sampleRate: Double = 0
    /// Frames in the engine's latest callback.
    var callbackFrames: Int = 0
    /// Milliseconds.
    var delay: TVLinkSpread = TVLinkSpread()
    /// The last second was good enough to measure the delay.
    var isDelayFresh: Bool = false
    var bufferMilliseconds: Double?
    var bufferLeast: Double?
    var underruns: UInt64 = 0
    var televisionDropped: UInt64 = 0
    var televisionInserted: UInt64 = 0
    var drawnPerSecond: Double?
    var drawnLeast: Double?
    var roundTrip: Double?
    /// Sound sent in the last second.
    var sentFramesPerSecond: Double = 0
    var sentKilobytesPerSecond: Double = 0
    /// Frames the capture lost before they could be read.
    var captureLost: UInt64 = 0
    /// Frames the sender threw away because the network did not take them.
    var senderDropped: UInt64 = 0
}

/// One connection to the television (docs/design/tv-link.md): hello and welcome, the sound, the record's state, the pings,
/// and what the television answers.
///
/// `@unchecked Sendable`: every stored `var` is read and written on `queue` only; the network's callbacks and the timer run
/// there too, and the methods for the other threads hop onto it. Used once: after `.ended` it does nothing more.
final class TVLinkSession: @unchecked Sendable {
    enum Event: Sendable {
        case welcomed(model: String, androidLevel: Int, bufferMilliseconds: Int)
        /// The record's state at `frame` is wanted. `clock`: when the phone's own output reaches it (the host clock,
        /// seconds); nil = not known. `isFlowing`: sound was captured a moment ago.
        case wantsState(stream: Int, frame: UInt64, clock: Double?, isFlowing: Bool)
        case numbers(TVLinkNumbers)
        case key(TVLinkKey)
        case ended(TVLinkEnd)
    }

    /// 10 ms at 48 kHz.
    private static let messageFrames: Int = 480
    /// In one turn of the timer: two seconds of sound, so a late timer catches up and never stays in here.
    private static let maximumReads: Int = 200
    private static let second: UInt64 = 1_000_000_000
    private static let stateEvery: UInt64 = 50_000_000
    private static let welcomeWithin: UInt64 = 10 * second
    private static let silenceAfter: UInt64 = 5 * second
    private static let flowingFor: UInt64 = 300_000_000

    private let queue: DispatchQueue = DispatchQueue(label: "sonance.tv", qos: .userInteractive)
    private let connection: NWConnection
    private let onEvent: @Sendable (Event) -> Void
    private let samples: UnsafeMutablePointer<Int16>
    private let tickRatio: mach_timebase_info_data_t

    private var timer: (any DispatchSourceTimer)?
    private var decoder: TVLinkDecoder = TVLinkDecoder()
    private var isReady = false
    private var isWelcomed = false
    private var isFinished = false
    private var startedAt: UInt64 = 0
    private var heardAt: UInt64 = 0
    private var networkProblem: String?

    private var capture: OutputCapture?
    private var generation: UInt32 = 0
    private var isStreamOpen = false
    /// Counts the streams of this link: a state asked for an older one is not sent.
    private var stream = 0
    private var sampleRate: Double
    /// The rate of the last `hello` that no sound has followed yet; nil = the next stream needs its own.
    private var freshHello: UInt32?
    private var nextFrame: UInt64 = 0
    private var capturedAt: UInt64?
    /// Frames handed to the network and not taken by it yet.
    private var waitingFrames = 0

    private var anchors: TVLinkAnchorHistory = TVLinkAnchorHistory()
    private var clock: TVLinkClock = TVLinkClock()
    private var lastStats: TVLinkStats?
    private var underruns: TVLinkCounter = TVLinkCounter()
    private var dropped: TVLinkCounter = TVLinkCounter()
    private var inserted: TVLinkCounter = TVLinkCounter()
    private var numbers: TVLinkNumbers = TVLinkNumbers()
    private var sentFrames = 0
    private var sentBytes = 0
    private var pingID: UInt32 = 0
    private var stateAskedAt: UInt64 = 0
    private var countedAt: UInt64 = 0

    /// `sampleRate`: the engine's now, for the first `hello`. `onEvent` is called on the link's own queue.
    init(target: TVTarget, sampleRate: Double, onEvent: @escaping @Sendable (Event) -> Void) {
        let tcp: NWProtocolTCP.Options = NWProtocolTCP.Options()
        tcp.noDelay = true
        let parameters: NWParameters = NWParameters(tls: nil, tcp: tcp)
        parameters.serviceClass = .interactiveVideo
        parameters.prohibitedInterfaceTypes = [.cellular]
        connection = NWConnection(to: target.endpoint, using: parameters)
        self.sampleRate = sampleRate > 0 ? sampleRate : 48_000
        self.onEvent = onEvent
        let room: UnsafeMutablePointer<Int16> = UnsafeMutablePointer<Int16>.allocate(
            capacity: TVLinkSession.messageFrames * 2)
        room.initialize(repeating: 0, count: TVLinkSession.messageFrames * 2)
        samples = room
        var ratio: mach_timebase_info_data_t = mach_timebase_info_data_t()
        mach_timebase_info(&ratio)
        tickRatio = ratio
    }

    deinit {
        samples.deallocate()
    }

    // MARK: From the other threads

    func start() {
        queue.async { [self] in begin() }
    }

    /// The sound to send from now on; nil = none. The capture is read on the link's queue only.
    func setCapture(_ capture: OutputCapture?) {
        queue.async { [self] in
            guard !isFinished else { return }
            self.capture = capture
            isStreamOpen = false
            capturedAt = nil
        }
    }

    func sendState(stream: Int, frame: UInt64, angle: Float, turn: Float, isPlaying: Bool) {
        queue.async { [self] in
            guard isWelcomed, stream == self.stream else { return }
            send(.state(frame: frame, angle: angle, turn: turn, isPlaying: isPlaying))
        }
    }

    func sendArt(_ image: [UInt8]) {
        queue.async { [self] in
            guard isWelcomed else { return }
            send(.art(image))
        }
    }

    /// Ends the link; `.ended(.asked)` follows unless it had already ended.
    func stop() {
        queue.async { [self] in finish(.asked) }
    }

    // MARK: The connection (on `queue` from here on)

    private static func now() -> UInt64 { DispatchTime.now().uptimeNanoseconds }

    private func begin() {
        guard !isFinished, timer == nil else { return }
        startedAt = Self.now()
        connection.stateUpdateHandler = { [weak self] (state: NWConnection.State) in
            self?.connectionChanged(state)
        }
        connection.start(queue: queue)
        let timer: any DispatchSourceTimer = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        timer.schedule(deadline: .now() + .milliseconds(5), repeating: .milliseconds(5), leeway: .milliseconds(1))
        timer.setEventHandler { [weak self] in self?.tick() }
        self.timer = timer
        timer.resume()
    }

    private func connectionChanged(_ state: NWConnection.State) {
        guard !isFinished else { return }
        switch state {
        case .ready:
            guard !isReady else { return }
            isReady = true
            sendHello()
            receive()
        case .waiting(let error):
            // Refused, no route, no permission yet: the system tries again until the deadline of the welcome.
            networkProblem = Self.code(error)
        case .failed(let error):
            finish(.network(Self.code(error)))
        case .cancelled:
            finish(.closed)
        default:
            break
        }
    }

    /// The error's family and number: its text could name an address.
    static func code(_ error: NWError) -> String {
        switch error {
        case .posix(let code): return "posix \(code.rawValue)"
        case .dns(let code): return "dns \(code)"
        case .tls(let status): return "tls \(status)"
        default: return "rete"
        }
    }

    private func finish(_ end: TVLinkEnd) {
        guard !isFinished else { return }
        isFinished = true
        timer?.cancel()
        timer = nil
        connection.stateUpdateHandler = nil
        connection.cancel()
        capture = nil
        onEvent(.ended(end))
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) {
            [weak self] (data: Data?, _: NWConnection.ContentContext?, isComplete: Bool, error: NWError?) in
            guard let self, !self.isFinished else { return }
            if let data: Data = data, !data.isEmpty { self.take(data) }
            guard !self.isFinished else { return }
            if let error: NWError = error {
                self.finish(.network(Self.code(error)))
            } else if isComplete {
                self.finish(.closed)
            } else {
                self.receive()
            }
        }
    }

    private func take(_ data: Data) {
        heardAt = Self.now()
        decoder.append(data)
        do {
            while let message: TVLinkMessage = try decoder.next() { handle(message) }
        } catch {
            finish(.wrongBytes)
        }
    }

    private func handle(_ message: TVLinkMessage) {
        switch message {
        case .welcome(_, let androidLevel, let bufferMilliseconds, let model):
            guard !isWelcomed else { return }  // the answer to the hello of a later stream
            isWelcomed = true
            onEvent(
                .welcomed(
                    model: Self.plain(model), androidLevel: Int(androidLevel), bufferMilliseconds: Int(bufferMilliseconds)))
        case .pong(_, let phoneClock, let televisionClock):
            clock.add(sent: phoneClock, received: heardAt, television: televisionClock)
            numbers.roundTrip = clock.roundTripMilliseconds
        case .stats(let stats):
            measure(stats)
        case .key(let key):
            onEvent(.key(key))
        case .hello, .audio, .state, .art, .ping:
            break  // the phone's own messages
        }
    }

    /// The model's name goes into the log: letters, digits and few signs, not too many.
    private static func plain(_ text: String) -> String {
        var kept: String = ""
        for character: Character in text.prefix(32) where character.isASCII {
            if character.isLetter || character.isNumber || character == " " || character == "-" || character == "_" {
                kept.append(character)
            }
        }
        return kept.isEmpty ? "?" : kept
    }

    // MARK: Sending

    /// `frames`: the sound in the message, for the backpressure.
    private func send(_ bytes: [UInt8], frames: Int = 0) {
        guard isReady, !isFinished else { return }
        waitingFrames += frames
        connection.send(
            content: Data(bytes),
            completion: .contentProcessed { [weak self] (error: NWError?) in
                guard let self else { return }
                self.waitingFrames -= frames
                if let error: NWError = error { self.finish(.network(Self.code(error))) }
            })
    }

    private func send(_ message: TVLinkMessage) {
        send(TVLinkCodec.encode(message))
    }

    private func sendHello() {
        let rate: UInt32 = UInt32(sampleRate.rounded())
        send(.hello(version: TVLinkCodec.version, sampleRate: rate, channels: 2, format: TVLinkCodec.formatInt16))
        freshHello = rate
    }

    private func tick() {
        guard !isFinished else { return }
        let now: UInt64 = Self.now()
        guard isWelcomed else {
            if now - startedAt > Self.welcomeWithin { finish(.noAnswer(networkProblem)) }
            return
        }
        if now > heardAt, now - heardAt > Self.silenceAfter {
            finish(.silent)
            return
        }
        drain(now: now)
        if now - stateAskedAt >= Self.stateEvery {
            stateAskedAt = now
            askForState(now: now)
        }
        if now - countedAt >= Self.second {
            count(now: now)
            pingID &+= 1
            send(.ping(id: pingID, phoneClock: Self.now()))
        }
    }

    /// Everything captured since the last turn, a few milliseconds of sound a message.
    private func drain(now: UInt64) {
        guard let capture else { return }
        if !isStreamOpen || capture.generation != generation {
            guard openStream(capture) else { return }
        }
        for _ in 0 ..< Self.maximumReads {
            let chunk: OutputCaptureChunk = capture.read(into: samples, capacityFrames: Self.messageFrames)
            // Also how a new stream begins: a read that gives nothing, after which `generation` is another.
            guard chunk.frames > 0 else { break }
            nextFrame = chunk.firstFrame + UInt64(chunk.frames)
            capturedAt = now
            sendSound(chunk)
            guard !isFinished else { return }
        }
        if let anchor: OutputCaptureAnchor = capture.anchor {
            let time: UInt64 = TVLinkDelay.nanoseconds(
                ticks: anchor.hostTime, numerator: tickRatio.numer, denominator: tickRatio.denom)
            anchors.add(TVLinkAnchor(frame: anchor.frame, clock: time))
        }
    }

    private func openStream(_ capture: OutputCapture) -> Bool {
        let rate: Double = capture.sampleRate
        guard rate > 0 else { return false }
        generation = capture.generation
        sampleRate = rate
        if freshHello != UInt32(rate.rounded()) { sendHello() }
        freshHello = nil
        isStreamOpen = true
        stream += 1
        nextFrame = 0
        anchors.reset()
        lastStats = nil
        return true
    }

    private func sendSound(_ chunk: OutputCaptureChunk) {
        // Half a second at most waits for the network: more would be heard later and later.
        guard waitingFrames + chunk.frames <= Int(sampleRate / 2) else {
            numbers.senderDropped += UInt64(chunk.frames)
            return
        }
        let bytes: [UInt8] = TVLinkCodec.audio(
            firstFrame: chunk.firstFrame, samples: UnsafeBufferPointer<Int16>(start: samples, count: chunk.frames * 2))
        sentFrames += chunk.frames
        sentBytes += bytes.count
        send(bytes, frames: chunk.frames)
    }

    private func askForState(now: UInt64) {
        var time: Double?
        if let anchor: TVLinkAnchor = anchors.latest {
            time = Double(TVLinkDelay.phoneTime(of: nextFrame, anchor: anchor, sampleRate: sampleRate)) / 1_000_000_000
        }
        let isFlowing: Bool = capturedAt.map { (at: UInt64) -> Bool in now - at < Self.flowingFor } ?? false
        onEvent(.wantsState(stream: stream, frame: nextFrame, clock: time, isFlowing: isFlowing))
    }

    // MARK: Measures

    private func measure(_ stats: TVLinkStats) {
        underruns.read(stats.underruns)
        dropped.read(stats.droppedFrames)
        inserted.read(stats.insertedFrames)
        numbers.underruns = underruns.total
        numbers.televisionDropped = dropped.total
        numbers.televisionInserted = inserted.total
        let buffer: Double = Double(stats.bufferedFrames) / sampleRate * 1_000
        let drawn: Double = Double(stats.drawnPerSecondTimes10) / 10
        numbers.bufferMilliseconds = buffer
        numbers.drawnPerSecond = drawn
        numbers.isDelayFresh = false
        // In a pause, or just after one, the numbers say nothing about the sound.
        if let earlier: TVLinkStats = lastStats, let played: UInt64 = stats.playedFrame, played <= nextFrame,
            TVLinkDelay.isSteady(from: earlier, to: stats, sampleRate: sampleRate)
        {
            numbers.bufferLeast = min(numbers.bufferLeast ?? buffer, buffer)
            numbers.drawnLeast = min(numbers.drawnLeast ?? drawn, drawn)
            if let offset: Int64 = clock.offset, let anchor: TVLinkAnchor = anchors.anchor(for: played) {
                numbers.delay.add(
                    TVLinkDelay.milliseconds(
                        playedFrame: played, televisionClock: stats.clock, clockOffset: offset, anchor: anchor,
                        sampleRate: sampleRate))
                numbers.isDelayFresh = true
            }
        }
        lastStats = stats
    }

    private func count(now: UInt64) {
        let seconds: Double = countedAt == 0 ? 1 : Double(now - countedAt) / 1_000_000_000
        countedAt = now
        numbers.sentFramesPerSecond = Double(sentFrames) / seconds
        numbers.sentKilobytesPerSecond = Double(sentBytes) / seconds / 1_000
        sentFrames = 0
        sentBytes = 0
        numbers.sampleRate = sampleRate
        if let capture {
            numbers.captureLost = capture.lostFrames
            numbers.callbackFrames = capture.lastChunkFrames
        }
        onEvent(.numbers(numbers))
    }
}
