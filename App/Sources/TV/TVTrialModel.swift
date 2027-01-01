import CoreGraphics
import Foundation
import ImageIO
import Network
import Observation
import QuartzCore
import SonanceAudio
import SonanceCore

/// A television that announced itself.
struct TVFound: Identifiable, Hashable, Sendable {
    let name: String
    let type: String
    let domain: String

    var id: String { "\(name)|\(domain)" }
    var target: TVTarget { TVTarget.service(name: name, type: type, domain: domain) }
}

/// The trial of the television (slice 11.2, ADR 0070 #9), hidden in Officina: it finds the television, sends it the engine's
/// finished sound and the record's angle, and keeps the numbers that decide whether the idea works. It lives as long as its
/// page: with the page closed the link and the capture are gone, and the phone sounds again.
///
/// The link works on its own queue (`TVLinkSession`); here, on the main actor, are the engine, the disc and the page.
@MainActor
@Observable
final class TVTrialModel {
    static let shared: TVTrialModel = TVTrialModel()

    enum Phase: Equatable {
        case idle
        case connecting
        case linked(model: String, androidLevel: Int)
        case ended(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var found: [TVFound] = []
    /// Why the search finds nothing, when the system says so.
    private(set) var searchProblem: String?
    private(set) var numbers: TVLinkNumbers?
    /// What the user typed, kept on the phone only.
    var address: String {
        didSet { UserDefaults.standard.set(address, forKey: Self.addressKey) }
    }
    /// Chosen before the link: each link measures one source.
    var source: OutputCaptureSource = .renderRing
    var silencesPhone: Bool = true
    var sendsArt: Bool = true

    @ObservationIgnored private weak var player: PlayerModel?
    @ObservationIgnored private weak var disc: DiscModel?
    @ObservationIgnored private var browser: NWBrowser?
    @ObservationIgnored private var link: TVLinkSession?
    /// Counts the links: what an older one still says is dropped.
    @ObservationIgnored private var ticket: Int = 0
    /// The engine whose sound is being captured.
    @ObservationIgnored private var capturedEngine: PlaybackEngine?
    @ObservationIgnored private var linkedAt: Date?
    @ObservationIgnored private var seconds: Int = 0
    @ObservationIgnored private var sentImage: CGImage?
    @ObservationIgnored private var sentState: SentState?

    private struct SentState: Equatable {
        let stream: Int
        let angle: Float
        let turn: Float
        let isPlaying: Bool
    }

    private static let addressKey: String = "tv.trial.address"
    private static let sessionsKey: String = "tv.trial.sessions"
    /// Links kept for the report: enough to compare the two sources.
    private static let keptSessions: Int = 4
    private static let logEverySeconds: Int = 10

    private init() {
        address = UserDefaults.standard.string(forKey: TVTrialModel.addressKey) ?? ""
    }

    /// `link` is not observed: the phase is, and the two change together.
    var isBusy: Bool {
        switch phase {
        case .connecting, .linked: return true
        case .idle, .ended: return false
        }
    }

    /// The tap is the last place before the output: with it the phone cannot be silenced (`startOutputCapture`).
    private var isPhoneSilent: Bool { silencesPhone && source == .renderRing }

    // MARK: The page

    func open(shell: ShellModel) {
        player = shell.player
        disc = shell.disc
        if browser == nil { search() }
    }

    func close() {
        browser?.cancel()
        browser = nil
        found = []
        disconnect()
    }

    // MARK: Finding

    /// Starts the search, or starts it again.
    func search() {
        browser?.cancel()
        found = []
        searchProblem = nil
        let browser: NWBrowser = NWBrowser(
            for: .bonjour(type: TVLinkCodec.serviceType, domain: nil), using: NWParameters())
        // Both handlers run on the main queue (`start` below); only plain values cross into the main actor.
        browser.stateUpdateHandler = { @Sendable [weak self] (state: NWBrowser.State) in
            var problem: String?
            switch state {
            case .waiting(let error), .failed(let error): problem = TVLinkSession.code(error)
            default: break
            }
            let code: String? = problem
            MainActor.assumeIsolated { self?.searchChanged(problem: code) }
        }
        browser.browseResultsChangedHandler = {
            @Sendable [weak self] (results: Set<NWBrowser.Result>, _: Set<NWBrowser.Result.Change>) in
            var televisions: [TVFound] = []
            for result: NWBrowser.Result in results {
                if case .service(let name, let type, let domain, _) = result.endpoint {
                    televisions.append(TVFound(name: name, type: type, domain: domain))
                }
            }
            let all: [TVFound] = televisions
            MainActor.assumeIsolated { self?.televisionsChanged(all) }
        }
        self.browser = browser
        browser.start(queue: .main)
        DiagLog.log("tv: search")
    }

    private func searchChanged(problem: String?) {
        guard problem != searchProblem else { return }
        searchProblem = problem
        if let problem { DiagLog.log("tv: search problem \(problem)") }
    }

    private func televisionsChanged(_ televisions: [TVFound]) {
        guard browser != nil else { return }
        found = Array(Set(televisions)).sorted { (a: TVFound, b: TVFound) -> Bool in a.id < b.id }
        DiagLog.log("tv: found \(found.count)")
    }

    // MARK: The link

    /// The address typed by the user; false = it cannot be one.
    func connectToAddress() -> Bool {
        guard let typed: TVLinkAddress = TVLinkAddress(address) else { return false }
        connect(to: .address(host: typed.host, port: typed.port))
        return true
    }

    func connect(to target: TVTarget) {
        guard link == nil else { return }
        ticket += 1
        let ticket: Int = self.ticket
        phase = .connecting
        numbers = nil
        linkedAt = nil
        seconds = 0
        sentImage = nil
        sentState = nil
        let link: TVLinkSession = TVLinkSession(target: target, sampleRate: player?.engine?.sampleRate ?? 48_000) {
            [weak self] (event: TVLinkSession.Event) in
            // The main queue keeps the order of the events.
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated { self?.take(event, ticket: ticket) }
            }
        }
        self.link = link
        link.start()
        DiagLog.log("tv: connect source=\(sourceName) silent=\(isPhoneSilent) art=\(sendsArt)")
    }

    func disconnect() {
        guard let link else { return }
        link.stop()
        ended(.asked)
    }

    private func take(_ event: TVLinkSession.Event, ticket: Int) {
        guard ticket == self.ticket, link != nil else { return }
        switch event {
        case .welcomed(let model, let androidLevel, let bufferMilliseconds):
            phase = .linked(model: model, androidLevel: androidLevel)
            linkedAt = .now
            DiagLog.log("tv: linked model=\(model) api=\(androidLevel) target=\(bufferMilliseconds) ms")
            offerArt()
            followEngine()
        case .wantsState(let stream, let frame, let clock, let isFlowing):
            followEngine()
            offerArt()
            sendState(stream: stream, frame: frame, clock: clock, isFlowing: isFlowing)
        case .numbers(let latest):
            numbers = latest
            seconds += 1
            if seconds % Self.logEverySeconds == 0 { DiagLog.log("tv: \(duration) s \(Self.line(latest))") }
        case .key(let key):
            DiagLog.log("tv: key \(key)")
        case .ended(let end):
            ended(end)
        }
    }

    /// The phone sounds again in every case: the link ends here only.
    private func ended(_ end: TVLinkEnd) {
        link = nil
        ticket += 1
        stopCapture()
        let text: String = Self.text(end)
        if case .linked = phase { keepSession(end: text) }
        let measured: String = numbers.map { (n: TVLinkNumbers) -> String in Self.line(n) } ?? "no numbers"
        DiagLog.log("tv: disconnect (\(Self.code(end))) \(duration) s \(measured)")
        phase = end == .asked ? .idle : .ended(text)
        sentImage = nil
        sentState = nil
    }

    // MARK: The sound

    /// The capture starts with the link, or later with the engine (none before the first play).
    private func followEngine() {
        guard let engine: PlaybackEngine = player?.engine, engine !== capturedEngine else { return }
        stopCapture()
        capturedEngine = engine
        let capture: OutputCapture = engine.startOutputCapture(source, silencesLocalOutput: isPhoneSilent)
        link?.setCapture(capture)
        DiagLog.log("tv: capture \(sourceName) \(Int(capture.sampleRate)) Hz")
    }

    private func stopCapture() {
        guard let engine: PlaybackEngine = capturedEngine else { return }
        capturedEngine = nil
        link?.setCapture(nil)
        engine.stopOutputCapture()
    }

    // MARK: The record

    /// The record at `frame`, which the phone's own output reaches at `clock`.
    private func sendState(stream: Int, frame: UInt64, clock: Double?, isFlowing: Bool) {
        guard let link, let disc, let engine: PlaybackEngine = capturedEngine else { return }
        let now: Double = CACurrentMediaTime()
        // The disc's angle is the one heard, the route's latency included; the capture's clock stops at the output. Asked for
        // now, as the views do, then carried to the frame's own time at the speed of the platter.
        guard let angle: Double = disc.audioAngle(engine: engine, at: now + disc.outputLatency()) else { return }
        let rate: Double = engine.isEngineRunning ? engine.platterState.platter.rate : 0
        let turn: Double = rate * PlatterMath.rpm33 * 6
        let distance: Double = min(max((clock ?? now) - now, -0.5), 0.5)
        let degrees: Double = angle * 180 / Double.pi + turn * distance
        let isPlaying: Bool = (player?.isPlaying ?? false) && isFlowing
        let state: SentState = SentState(
            stream: stream, angle: TVLinkDelay.wrappedDegrees(degrees), turn: Float(turn), isPlaying: isPlaying)
        guard state != sentState else { return }  // a record that stands still is said once
        sentState = state
        link.sendState(stream: stream, frame: frame, angle: state.angle, turn: state.turn, isPlaying: isPlaying)
    }

    /// The record as the phone drew it, once per texture (a track, or its groove read later), made smaller: a big picture on
    /// the same connection would hold the sound back.
    private func offerArt() {
        guard sendsArt, link != nil, let image: CGImage = disc?.image, image !== sentImage else { return }
        sentImage = image
        let ticket: Int = self.ticket
        let box: TVArt = TVArt(image: image)
        Task { [weak self] in
            let png: [UInt8]? = await Task.detached(priority: .utility) { box.png(pixels: TVArt.pixels) }.value
            guard let self, self.ticket == ticket, self.sentImage === image, let link = self.link else { return }
            guard let png, png.count <= TVLinkCodec.maximumPayload else {
                DiagLog.log("tv: art not sent")
                return
            }
            link.sendArt(png)
            DiagLog.log("tv: art \(png.count / 1_024) kB")
        }
    }

    // MARK: Words

    private var duration: Int { linkedAt.map { (date: Date) -> Int in Int(Date.now.timeIntervalSince(date)) } ?? 0 }

    private var sourceName: String { source == .renderRing ? "ring" : "tap" }

    private static func text(_ end: TVLinkEnd) -> String {
        switch end {
        case .asked: return "Scollegato"
        case .closed: return "Il televisore ha chiuso il collegamento"
        case .noAnswer(let problem):
            guard let problem else { return "Il televisore non risponde" }
            return "Il televisore non risponde (\(problem))"
        case .silent: return "Il televisore non dà più segni"
        case .wrongBytes: return "Il televisore ha mandato dati che non capisco"
        case .network(let problem): return "Errore di rete (\(problem))"
        }
    }

    private static func code(_ end: TVLinkEnd) -> String {
        switch end {
        case .asked: return "asked"
        case .closed: return "closed"
        case .noAnswer(let problem): return "no answer, \(problem ?? "no error")"
        case .silent: return "silent"
        case .wrongBytes: return "wrong bytes"
        case .network(let problem): return problem
        }
    }

    /// One line of the log. Delay: latest, then least / mean / most.
    private static func line(_ n: TVLinkNumbers) -> String {
        let parts: [String] = [
            "\(Int(n.sampleRate)) Hz cb=\(n.callbackFrames)",
            "delay=\(delayText(n))\(n.isDelayFresh ? "" : " (old)")",
            "buffer=\(number(n.bufferMilliseconds)) (least \(number(n.bufferLeast)))",
            "under=\(n.underruns) tvdrop=\(n.televisionDropped) tvins=\(n.televisionInserted)",
            "fps=\(number(n.drawnPerSecond, digits: 1)) (least \(number(n.drawnLeast, digits: 1)))",
            "rtt=\(number(n.roundTrip, digits: 1))",
            "out=\(Int(n.sentFramesPerSecond)) f/s \(Int(n.sentKilobytesPerSecond)) kB/s",
            "lost=\(n.captureLost) drop=\(n.senderDropped)",
        ]
        return parts.joined(separator: " ")
    }

    private static func delayText(_ n: TVLinkNumbers) -> String {
        guard n.delay.count > 0 else { return "-" }
        return "\(number(n.delay.latest)) [\(number(n.delay.least))/\(number(n.delay.mean))/\(number(n.delay.most))]"
    }

    static func number(_ value: Double?, digits: Int = 0) -> String {
        guard let value, value.isFinite else { return "-" }
        return String(format: "%.\(digits)f", value)
    }

    // MARK: Report

    private func summary(end: String) -> String {
        var television: String = "?"
        if case .linked(let model, let androidLevel) = phase { television = "\(model) API \(androidLevel)" }
        let n: TVLinkNumbers = numbers ?? TVLinkNumbers()
        var delay: String = "non misurato"
        if n.delay.count > 0 {
            let least: String = Self.number(n.delay.least)
            let mean: String = Self.number(n.delay.mean)
            let most: String = Self.number(n.delay.most)
            delay = "min \(least) / media \(mean) / max \(most) ms (\(n.delay.count) misure)"
        }
        let place: String = source == .renderRing ? "anello" : "tap"
        let phone: String = isPhoneSilent ? "zitto" : "acceso"
        let started: String = (linkedAt ?? .now).formatted(date: .abbreviated, time: .shortened)
        let parts: [String] = [
            "\(started) · \(television) · \(place) · telefono \(phone)",
            "durata \(duration / 60) min \(duration % 60) s",
            "ritardo \(delay)",
            "scorta minima \(Self.number(n.bufferLeast)) ms",
            "vuoti \(n.underruns)",
            "televisore: scartati \(n.televisionDropped), inseriti \(n.televisionInserted)",
            "fotogrammi al secondo minimo \(Self.number(n.drawnLeast, digits: 1))",
            "telefono: persi \(n.captureLost), scartati \(n.senderDropped)",
            "callback \(n.callbackFrames) a \(Int(n.sampleRate)) Hz",
            end,
        ]
        return parts.joined(separator: " · ")
    }

    private static var sessions: [String] { UserDefaults.standard.stringArray(forKey: sessionsKey) ?? [] }

    private func keepSession(end: String) {
        let kept: [String] = Array((Self.sessions + [summary(end: end)]).suffix(Self.keptSessions))
        UserDefaults.standard.set(kept, forKey: Self.sessionsKey)
    }

    /// For `DiagnosticsReport`: the latest links, the one in progress last. Numbers and the television's model, no address.
    var reportLines: [String] {
        var all: [String] = Self.sessions
        if case .linked = phase { all.append(summary(end: "in corso")) }
        guard !all.isEmpty else { return ["Televisore (prova): mai collegato"] }
        return ["Televisore (prova):"] + all.map { (line: String) -> String in "  " + line }
    }
}

/// The disc's texture on its way to a PNG, off the main actor.
///
/// `@unchecked Sendable`: a `CGImage` never changes once made (as `RenderedArtwork`).
private struct TVArt: @unchecked Sendable {
    /// Side of what is sent: a few hundred kilobytes.
    static let pixels: Int = 512

    let image: CGImage

    func png(pixels: Int) -> [UInt8]? {
        guard let space: CGColorSpace = CGColorSpace(name: CGColorSpace.sRGB),
            let context: CGContext = CGContext(
                data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
        let data: NSMutableData = NSMutableData()
        guard let small: CGImage = context.makeImage(),
            let destination: CGImageDestination = CGImageDestinationCreateWithData(
                data as CFMutableData, "public.png" as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, small, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return [UInt8](data as Data)
    }
}
