import Foundation
import SonanceCore
import SonanceServices

/// An invented mailbox for UI tests and screenshots: no network, no Keychain, no real file. `-mailbox.demo`:
/// - `unlinked`: no link yet. Any well-formed token links; one that starts with "0:" is refused, chat "2" is refused, chat
///   "1" finds no network.
/// - `empty`: linked, no request. An added address goes through every state in about 15 seconds and leaves; one that
///   contains "errore" fails.
/// - `states` (and any other value): importing, arriving, working, queued, waiting, computer off, two failures. The box is
///   full: one more is refused.
/// - `troubles`: an import that is paused and the other failures.
/// With the demo library and no `-mailbox.demo` the mailbox is `unlinked`.
enum MailboxDemo {
    enum Mode: String, Sendable {
        case unlinked
        case empty
        case states
        case troubles
    }

    static let key: String = "mailbox.demo"

    static let mode: Mode? = {
        if let raw: String = UserDefaults.standard.string(forKey: MailboxDemo.key) { return Mode(rawValue: raw) ?? .states }
        return LibraryDemo.mode != nil ? .unlinked : nil
    }()

    /// nil outside the demo.
    @MainActor static var environment: MailboxEnvironment? {
        guard let mode: Mode = MailboxDemo.mode else { return nil }
        return makeEnvironment(mode)
    }

    private static let importingID: String = "demo01"
    private static let waitingID: String = "demo05"
    private static let offID: String = "demo06"
    private static let pausedID: String = "demo10"

    @MainActor static func makeEnvironment(_ mode: Mode) -> MailboxEnvironment {
        let boxes: MailboxDemoBoxes = MailboxDemoBoxes(scripted(mode))
        let now: @MainActor () -> Double = { () -> Double in ProcessInfo.processInfo.systemUptime }
        return MailboxEnvironment(
            vault: MailboxDemoVault(isLinked: mode != .unlinked),
            makeService: { (credentials: MailboxCredentials) -> any MailboxService in
                MailboxDemoService(credentials: credentials, boxes: boxes)
            },
            root: URL.temporaryDirectory.appending(path: "MailboxDemo-\(UUID().uuidString)", directoryHint: .isDirectory),
            canImport: { () -> Bool in true },
            importFile: { (id: String, _: String, _: URL) async -> MailboxImportOutcome in
                if id == pausedID { return .suspended }
                while id == importingID && !Task.isCancelled { try? await Task.sleep(for: .seconds(1)) }
                try? await Task.sleep(for: .milliseconds(800))
                return .settled(isInLibrary: true)
            },
            now: now,
            sleep: { (seconds: Double) async -> Void in try? await Task.sleep(for: .seconds(seconds)) },
            addedAt: { (id: String) -> Double? in
                switch id {
                case waitingID: return now() + 1_000_000  // never fifteen seconds ago
                case offID: return now() - 60
                default: return nil
                }
            })
    }

    private static func file(_ name: String) -> MailboxAnswer {
        return .done(MailboxFile(bytes: Int64(MailboxDemoService.content.utf8.count), fileID: "demo", name: name))
    }

    private static func scripted(_ mode: Mode) -> [(request: MailboxRequest, answer: MailboxAnswer?)] {
        var answers: [(String, MailboxAnswer?)] = []
        switch mode {
        case .unlinked, .empty:
            break
        case .states:
            answers = [
                (importingID, file("Marea Alta - Il passo lento.m4a")),
                ("demo02", file("Lumen Quartet - Controvento.m4a")),
                ("demo03", .working(step: 2)),
                ("demo04", .queued),
                (waitingID, nil),
                (offID, nil),
                ("demo07", .failed(.unavailable)),
                ("demo08", .failed(.tooLarge)),
            ]
        case .troubles:
            answers = [(pausedID, file("Orsa Minore - Sabbia fine.m4a"))]
            let failures: [MailboxFailure] = [
                .live, .tooLong, .unsupported, .list, .address, .version, .space, .timeout, .failed,
            ]
            for (index, failure) in failures.enumerated() { answers.append(("demo\(11 + index)", .failed(failure))) }
        }
        return answers.enumerated().map { (index: Int, each: (String, MailboxAnswer?))
            -> (request: MailboxRequest, answer: MailboxAnswer?) in
            let address: String = index == 2
                ? "https://example.org/registrazioni/2026/una-serata-molto-lunga-sul-molo-con-tutti-gli-ospiti?parte=2"
                : "https://example.org/brano/\(index + 1)"
            return (request: MailboxRequest(id: each.0, address: address), answer: each.1)
        }
    }
}

private actor MailboxDemoVault: MailboxVault {
    private var kept: MailboxCredentials?

    init(isLinked: Bool) {
        kept = isLinked ? MailboxCredentials(token: "100:invented-for-the-demo", chat: "42") : nil
    }

    func read() async -> MailboxVaultAnswer {
        return kept.map { (credentials: MailboxCredentials) -> MailboxVaultAnswer in .found(credentials) } ?? .empty
    }

    func write(_ credentials: MailboxCredentials) async -> Bool {
        kept = credentials
        return true
    }

    func clear() async -> Bool {
        kept = nil
        return true
    }
}

/// The two boxes. A request that is not scripted moves one state on at each reading.
private actor MailboxDemoBoxes {
    private var held: [MailboxRequest]
    private var scripted: [String: MailboxAnswer] = [:]
    /// Scripted requests nothing is ever said about.
    private var silent: Set<String> = []
    private var readings: [String: Int] = [:]

    init(_ entries: [(request: MailboxRequest, answer: MailboxAnswer?)]) {
        var requests: [MailboxRequest] = []
        var answers: [String: MailboxAnswer] = [:]
        var unanswered: Set<String> = []
        for entry in entries {
            requests.append(entry.request)
            if let answer: MailboxAnswer = entry.answer {
                answers[entry.request.id] = answer
            } else {
                unanswered.insert(entry.request.id)
            }
        }
        held = requests
        scripted = answers
        silent = unanswered
    }

    func requests() -> [MailboxRequest] {
        return held
    }

    func write(_ requests: [MailboxRequest]) {
        held = requests
    }

    func results() -> [MailboxResult] {
        var found: [MailboxResult] = []
        for request: MailboxRequest in held where !silent.contains(request.id) {
            if let answer: MailboxAnswer = scripted[request.id] {
                found.append(MailboxResult(id: request.id, answer: answer))
                continue
            }
            let reading: Int = readings[request.id, default: 0]
            readings[request.id] = reading + 1
            if let answer: MailboxAnswer = next(reading, of: request) {
                found.append(MailboxResult(id: request.id, answer: answer))
            }
        }
        return found
    }

    private func next(_ reading: Int, of request: MailboxRequest) -> MailboxAnswer? {
        switch reading {
        case 0: return nil
        case 1: return .queued
        case 2: return .working(step: 1)
        case 3: return request.address.contains("errore") ? .failed(.unavailable) : .working(step: 2)
        case 4: return request.address.contains("errore") ? .failed(.unavailable) : .working(step: 3)
        default:
            if request.address.contains("errore") { return .failed(.unavailable) }
            return .done(MailboxFile(
                bytes: Int64(MailboxDemoService.content.utf8.count), fileID: "demo", name: "Velluto Blu - Lanterne.m4a"))
        }
    }
}

private struct MailboxDemoService: MailboxService {
    static let content: String = "demo"

    let credentials: MailboxCredentials
    let boxes: MailboxDemoBoxes

    func checkToken() async -> MailboxError? {
        try? await Task.sleep(for: .milliseconds(400))
        if credentials.chat == 1 { return .network }
        return credentials.token.hasPrefix("0:") ? .wrongToken : nil
    }

    func checkChat() async -> MailboxError? {
        return credentials.chat == 2 ? .wrongChat : nil
    }

    func requests() async -> Result<[MailboxRequest], MailboxError> {
        return .success(await boxes.requests())
    }

    func results() async -> Result<[MailboxResult], MailboxError> {
        return .success(await boxes.results())
    }

    func write(_ requests: [MailboxRequest]) async -> MailboxError? {
        try? await Task.sleep(for: .milliseconds(200))
        await boxes.write(requests)
        return nil
    }

    func fetch(_ file: MailboxFile, into folder: URL) async -> MailboxError? {
        let place: URL = folder.appending(path: MailboxFileName.safe(file.name), directoryHint: .notDirectory)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(MailboxDemoService.content.utf8).write(to: place)
            return nil
        } catch {
            return .storage
        }
    }
}
