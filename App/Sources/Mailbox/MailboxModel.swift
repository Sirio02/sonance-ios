import Foundation
import Observation
import SonanceCore
import SonanceServices

/// What the mailbox needs from outside: live, demo and tests differ only here.
struct MailboxEnvironment {
    let vault: any MailboxVault
    let makeService: @MainActor (MailboxCredentials) -> any MailboxService
    /// Where the files wait for the import, a folder for each request; nil: no library folder now.
    let root: URL?
    /// Whether the library takes a file now.
    let canImport: @MainActor () -> Bool
    let importFile: @MainActor (_ id: String, _ name: String, _ root: URL) async -> MailboxImportOutcome
    /// Seconds from a fixed moment.
    let now: @MainActor () -> Double
    let sleep: @Sendable (Double) async -> Void
    /// When a request found in the box was added, on `now`; nil: not known, the count starts when it is found.
    var addedAt: @MainActor (String) -> Double? = { (_: String) -> Double? in nil }
}

extension MailboxEnvironment {
    @MainActor static var live: MailboxEnvironment {
        let version: String = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0"
        let userAgent: String = ProviderQueue.userAgent(version: version)
        return MailboxEnvironment(
            vault: MailboxKeychain(),
            makeService: { (credentials: MailboxCredentials) -> any MailboxService in
                MailboxClient(
                    credentials: credentials, transport: URLSessionTransport(),
                    fileTransport: URLSessionTransport(timeoutSeconds: 120), userAgent: userAgent)
            },
            root: LibraryLayout.current?.mailboxDirectory,
            canImport: { () -> Bool in ImportCoordinator.shared.takesDeliveries },
            importFile: { (id: String, name: String, root: URL) async -> MailboxImportOutcome in
                await ImportCoordinator.shared.importDelivered(id: id, name: name, root: root)
            },
            now: { () -> Double in ProcessInfo.processInfo.systemUptime },
            sleep: { (seconds: Double) async -> Void in try? await Task.sleep(for: .seconds(seconds)) })
    }
}

/// "Aggiungi da link" (slice 10.6): the user's personal Telegram bot delivers audio files. The app writes its requests in
/// one box, reads the results in the other, brings the file, gives it to the import and removes the request. There is no
/// local copy of the queue: at launch the boxes say everything. Logs carry counts and outcomes only: never an address, a
/// name, the token or the chat.
@MainActor
@Observable
final class MailboxModel {
    static let shared: MailboxModel = MailboxModel(environment: MailboxDemo.environment ?? MailboxEnvironment.live)

    enum State: Equatable, Sendable {
        /// Written, not seen by the bot yet.
        case waiting
        /// Nothing heard for 15 seconds: the home computer seems off. The request stays and is served later.
        case computerOff
        /// Seen, behind others.
        case queued
        /// 1, 2 or 3 of 3.
        case working(step: Int)
        /// The file is ready and comes to the phone (or waits its turn, or the network).
        case arriving
        case importing
        /// The import stopped (background, full disk, a restore): it goes on when the app is opened again.
        case importPaused
        /// It stays until `dismiss`.
        case failed(MailboxFailure)
    }

    struct Item: Identifiable, Equatable, Sendable {
        let id: String
        let address: String
        let state: State
    }

    enum LinkOutcome: Equatable, Sendable {
        case linked
        case wrongToken
        case wrongChat
        /// No network, or Telegram does not answer now.
        case noNetwork
        /// The Keychain refused: nothing is kept.
        case notSaved
    }

    enum AddOutcome: Equatable, Sendable {
        case added
        case invalidAddress
        /// Eight requests are open already.
        case tooMany
        case notLinked
        case noNetwork
    }

    /// How the last reading of the boxes went.
    enum Connection: Equatable, Sendable {
        case fine
        case noNetwork
        /// Telegram no longer accepts the token or the chat: nothing is asked until the app is opened again or linked anew.
        case refused
    }

    /// The last file that left the mailbox for the library.
    struct Arrival: Equatable, Sendable, Identifiable {
        let id: String
        let name: String
        /// false: the import refused it, it is in "Da rivedere" with its reason.
        let isInLibrary: Bool
    }

    private(set) var isLinked: Bool = false
    /// The Keychain was not read yet: whether the app is linked is not known.
    private(set) var isStarting: Bool = true
    /// In the order of adding.
    private(set) var requests: [Item] = []
    private(set) var connection: Connection = .fine
    private(set) var lastArrival: Arrival? = nil
    /// An `add` waits for its answer.
    private(set) var isAdding: Bool = false

    @ObservationIgnored private let environment: MailboxEnvironment
    @ObservationIgnored private var service: (any MailboxService)? = nil
    /// Grows at every link and unlink: an answer asked before is dropped.
    @ObservationIgnored private var generation: Int = 0
    @ObservationIgnored private var isInFront: Bool = false
    /// The requests box, as last read or written. The app is its only writer.
    @ObservationIgnored private var held: [MailboxRequest] = []
    /// `held` says what the box holds.
    @ObservationIgnored private var isBoxKnown: Bool = false
    @ObservationIgnored private var answers: [String: MailboxAnswer] = [:]
    @ObservationIgnored private var addedAt: [String: Double] = [:]
    /// When the results were last read.
    @ObservationIgnored private var readAt: Double? = nil
    /// Readings failed in a row.
    @ObservationIgnored private var failures: Int = 0
    @ObservationIgnored private var loop: Task<Void, Never>? = nil

    /// The request whose file is on its way: one at a time.
    @ObservationIgnored private var delivering: String? = nil
    @ObservationIgnored private var delivery: Task<Void, Never>? = nil
    @ObservationIgnored private var importing: String? = nil
    /// Imported, the request is still to be removed from the box.
    @ObservationIgnored private var settled: Set<String> = []
    @ObservationIgnored private var paused: Set<String> = []
    /// Files the app itself cannot take.
    @ObservationIgnored private var refusals: [String: MailboxFailure] = [:]
    @ObservationIgnored private var dismissing: Set<String> = []
    /// Fetches of a file Telegram said it does not have. It may be for a moment only.
    @ObservationIgnored private var missing: [String: Int] = [:]
    /// A refused fetch: the file was still missing after this many tries more.
    private static let missingRetries: Int = 3
    /// Address to ID of the requests whose writing failed: they may have arrived all the same.
    @ObservationIgnored private var unconfirmed: [String: String] = [:]
    /// Removals of judged requests failed in a row, and when to try again: they never hold up the results.
    @ObservationIgnored private var removalFailures: Int = 0
    @ObservationIgnored private var removalAt: Double = 0
    @ObservationIgnored private var isRemoving: Bool = false
    /// Fetches failed in a row and when to try again.
    @ObservationIgnored private var retries: [String: (count: Int, at: Double)] = [:]
    /// The last change of the box: each one waits for the one before.
    @ObservationIgnored private var lastChange: Task<Void, Never>? = nil

    init(environment: MailboxEnvironment) {
        self.environment = environment
    }

    // MARK: - Launch and scene

    /// Once, at launch: reads the Keychain. Nothing is asked of the network until the app is in front.
    func start() {
        Task { await readVault() }
    }

    func sceneDidBecomeActive() {
        isInFront = true
        if connection == .refused { connection = .fine }
        failures = 0
        retries = [:]
        removalFailures = 0
        removalAt = 0
        // A file that was missing gets one more try: its count stays.
        for id: String in missing.keys where refusals[id] == .failed { refusals[id] = nil }
        // The Keychain did not answer at launch.
        if !isLinked && !isStarting { start() }
        resumeDeliveries()
    }

    func sceneDidEnterBackground() {
        isInFront = false
        stopLoop()
    }

    /// What the import had left half way is handed over again.
    func resumeDeliveries() {
        paused = []
        refresh()
        step()
    }

    private func readVault() async {
        let wanted: Int = generation
        let answer: MailboxVaultAnswer = await environment.vault.read()
        guard wanted == generation, service == nil else { return }
        isStarting = false
        guard case .found(let credentials) = answer else { return }
        adopt(environment.makeService(credentials))
        step()
    }

    // MARK: - Link

    /// Checks the token, then the chat, reads the box, then keeps both in the Keychain. A link already there is replaced only when the
    /// new one works.
    func link(token: String, chat: String) async -> LinkOutcome {
        guard MailboxCredentials.cleanToken(token) != nil else { return .wrongToken }
        guard let credentials: MailboxCredentials = MailboxCredentials(token: token, chat: chat) else { return .wrongChat }
        let candidate: any MailboxService = environment.makeService(credentials)
        if let failure: MailboxError = await candidate.checkToken() { return notLinked(failure) }
        if let failure: MailboxError = await candidate.checkChat() { return notLinked(failure) }
        // A check only: a change of the box may be on its way.
        if case .failure(let failure) = await candidate.requests() { return notLinked(failure) }
        guard await environment.vault.write(credentials) else {
            DiagLog.log("mailbox: not linked (keychain)")
            return .notSaved
        }
        adopt(candidate)
        let wanted: Int = generation
        // If this fails the readings try again.
        _ = await inTurn { () async -> MailboxError? in await self.readBox(candidate, wanted) }
        DiagLog.log("mailbox: linked open=\(held.count)")
        step()
        return .linked
    }

    /// Forgets the token and the chat; the boxes stay as they are. False when the Keychain refused: still linked.
    @discardableResult
    func unlink() async -> Bool {
        guard await environment.vault.clear() else { return false }
        generation += 1
        service = nil
        isLinked = false
        isStarting = false
        forget()
        if let root: URL = environment.root { try? FileManager.default.removeItem(at: root) }
        DiagLog.log("mailbox: unlinked")
        return true
    }

    private func adopt(_ service: any MailboxService) {
        generation += 1
        forget()
        self.service = service
        isLinked = true
        isStarting = false
    }

    private func forget() {
        stopLoop()
        delivery?.cancel()
        delivery = nil
        delivering = nil
        importing = nil
        held = []
        isBoxKnown = false
        answers = [:]
        addedAt = [:]
        readAt = nil
        failures = 0
        settled = []
        paused = []
        refusals = [:]
        dismissing = []
        retries = [:]
        missing = [:]
        unconfirmed = [:]
        removalFailures = 0
        removalAt = 0
        isRemoving = false
        connection = .fine
        lastArrival = nil
        refresh()
    }

    // MARK: - What the user asks

    func add(address text: String) async -> AddOutcome {
        guard isLinked else { return .notLinked }
        guard let address: String = MailboxAddress.clean(text) else { return .invalidAddress }
        isAdding = true
        let outcome: AddOutcome = await inTurn { () async -> AddOutcome in await self.append(address) }
        isAdding = false
        // The results are read at once, whatever wait was going on.
        if outcome == .added { stopLoop() }
        DiagLog.log("mailbox: add \(outcome) open=\(held.count)")
        step()
        return outcome
    }

    /// Cancels a request that waits or runs, or closes one that failed. False when the box could not be written: the
    /// request is still there. A file that is entering the library is let through.
    @discardableResult
    func dismiss(id: String) async -> Bool {
        guard importing != id, !settled.contains(id), !dismissing.contains(id) else { return false }
        dismissing.insert(id)
        if delivering == id { delivery?.cancel() }
        let wanted: Int = generation
        let failure: MailboxError? = await inTurn { () async -> MailboxError? in await self.remove(id) }
        if wanted == generation {
            dismissing.remove(id)
            if let failure: MailboxError = failure { noteFailure(failure) }
        }
        step()
        return failure == nil
    }

    /// The page showed the last arrival and closed: the next time it is not news.
    func clearArrival() {
        if lastArrival != nil { lastArrival = nil }
    }

    // MARK: - The requests box

    /// One change of the box at a time: each sends the whole list.
    private func inTurn<Outcome: Sendable>(_ work: @escaping @MainActor () async -> Outcome) async -> Outcome {
        let before: Task<Void, Never>? = lastChange
        let mine: Task<Outcome, Never> = Task { @MainActor () async -> Outcome in
            await before?.value
            return await work()
        }
        lastChange = Task { @MainActor () async -> Void in _ = await mine.value }
        return await mine.value
    }

    private func append(_ address: String) async -> AddOutcome {
        guard let service: any MailboxService = service else { return .notLinked }
        let wanted: Int = generation
        if let failure: MailboxError = await readBox(service, wanted) {
            noteFailure(failure)
            return .noNetwork
        }
        guard wanted == generation else { return .notLinked }
        if let lost: String = unconfirmed.removeValue(forKey: address),
            held.contains(where: { (request: MailboxRequest) -> Bool in request.id == lost && request.address == address })
        {
            return .added
        }
        let taken: Set<String> = Set(held.map { (request: MailboxRequest) -> String in request.id })
        let request: MailboxRequest = MailboxRequest(id: MailboxID.make(avoiding: taken), address: address)
        let next: [MailboxRequest] = held + [request]
        guard MailboxRules.fits(next) else { return .tooMany }
        let failure: MailboxError? = await service.write(next)
        guard wanted == generation else { return .notLinked }
        if let failure: MailboxError = failure {
            // It may have arrived all the same: the box is read again before anything else.
            isBoxKnown = false
            unconfirmed[address] = request.id
            noteFailure(failure)
            return .noNetwork
        }
        addedAt[request.id] = environment.now()
        held = next
        connection = .fine
        refresh()
        return .added
    }

    /// nil when the box no longer holds the request.
    private func remove(_ id: String) async -> MailboxError? {
        guard let service: any MailboxService = service else { return .cancelled }
        let wanted: Int = generation
        if let failure: MailboxError = await readBox(service, wanted) { return failure }
        guard wanted == generation else { return .cancelled }
        let next: [MailboxRequest] = held.filter { (request: MailboxRequest) -> Bool in request.id != id }
        if next.count == held.count {
            drop(id)
            return nil
        }
        let failure: MailboxError? = await service.write(next)
        guard wanted == generation else { return .cancelled }
        if let failure: MailboxError = failure {
            isBoxKnown = false
            return failure
        }
        held = next
        drop(id)
        refresh()
        return nil
    }

    /// The requests the import has judged leave the box, unless a removal failed a moment ago.
    private func removeSettled() async {
        guard !isRemoving, removalAt <= environment.now() else { return }
        let wanted: Int = generation
        isRemoving = true
        defer { if wanted == generation { isRemoving = false } }
        for id: String in settled {
            let outcome: MailboxError? = await inTurn { () async -> MailboxError? in await self.remove(id) }
            guard wanted == generation else { return }
            guard let failure: MailboxError = outcome else {
                removalFailures = 0
                removalAt = 0
                continue
            }
            removalFailures += 1
            var pause: Double = MailboxRules.retryDelay(failures: removalFailures, limit: 60)
            if case .busy(let seconds) = failure { pause = max(pause, seconds ?? 0) }
            removalAt = environment.now() + pause
            if failure == .wrongToken || failure == .wrongChat { noteFailure(failure) }
            return
        }
    }

    /// The box as it is on Telegram. The files of requests that are no longer in it go.
    private func take(_ box: [MailboxRequest]) {
        let now: Double = environment.now()
        held = box
        isBoxKnown = true
        failures = 0
        connection = .fine
        let ids: Set<String> = Set(box.map { (request: MailboxRequest) -> String in request.id })
        for request: MailboxRequest in box where addedAt[request.id] == nil {
            addedAt[request.id] = environment.addedAt(request.id) ?? now
        }
        // Judged before the app was closed: neither fetched nor imported again.
        if let root: URL = environment.root {
            for id: String in ids {
                let mark: URL = MailboxImportSource.settledMark(of: id, in: root)
                if FileManager.default.fileExists(atPath: mark.path(percentEncoded: false)) { settled.insert(id) }
            }
        }
        let known: Set<String> = Set(addedAt.keys)
        for id: String in known.subtracting(ids) where importing != id { drop(id) }
        if let root: URL = environment.root {
            let folders: [String] = (try? FileManager.default.contentsOfDirectory(atPath: root.path(percentEncoded: false))) ?? []
            for name: String in folders where !ids.contains(name) && importing != name { removeFolder(name) }
        }
        refresh()
    }

    /// Everything the app knew about a request that is over.
    private func drop(_ id: String) {
        answers[id] = nil
        addedAt[id] = nil
        retries[id] = nil
        refusals[id] = nil
        missing[id] = nil
        settled.remove(id)
        paused.remove(id)
        removeFolder(id)
    }

    private func removeFolder(_ id: String) {
        guard let root: URL = environment.root else { return }
        try? FileManager.default.removeItem(at: MailboxImportSource.folder(of: id, in: root))
    }

    // MARK: - Reading

    /// Whether there is something to read or to finish: a request that failed only waits for the user.
    private var wantsReading: Bool {
        guard isInFront, service != nil, connection != .refused else { return false }
        return !isBoxKnown || held.contains(where: { (request: MailboxRequest) -> Bool in
            if case .failed = state(of: request.id) { return false }
            return true
        })
    }

    /// Starts what can start, stops what has no reason to go on.
    private func step() {
        guard wantsReading else {
            stopLoop()
            return
        }
        deliverNext()
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let pause: Double = await self?.turn(), !Task.isCancelled, let sleep = self?.environment.sleep
                else { break }
                await sleep(pause)
            }
        }
    }

    private func stopLoop() {
        loop?.cancel()
        loop = nil
    }

    /// One reading. Returns the seconds before the next one, nil when there is nothing more to read.
    private func turn() async -> Double? {
        guard let service: any MailboxService = service else { return nil }
        let wanted: Int = generation
        if !isBoxKnown {
            // Behind a change on its way, never across it.
            let failure: MailboxError? = await inTurn { () async -> MailboxError? in await self.readBox(service, wanted) }
            guard isCurrent(wanted) else { return nil }
            if let failure: MailboxError = failure { return pause(after: failure) }
        }
        await removeSettled()
        guard isCurrent(wanted) else { return nil }
        if connection == .refused {
            loop = nil
            return nil
        }
        // Also when a removal failed just now and the box is to be read again.
        if !held.isEmpty {
            let answer: Result<[MailboxResult], MailboxError> = await service.results()
            guard isCurrent(wanted) else { return nil }
            switch answer {
            case .success(let results): takeResults(results)
            case .failure(let failure): return pause(after: failure)
            }
        }
        guard wantsReading else {
            loop = nil
            return nil
        }
        deliverNext()
        return MailboxRules.pollSeconds
    }

    /// The seconds before the next reading; nil when the link is refused, and nothing more is read.
    private func pause(after failure: MailboxError) -> Double? {
        noteFailure(failure)
        if connection == .refused {
            loop = nil
            return nil
        }
        let own: Double = MailboxRules.retryDelay(failures: failures, limit: 16)
        if case .busy(let seconds) = failure { return max(own, seconds ?? 0) }
        return own
    }

    private func isCurrent(_ wanted: Int) -> Bool {
        return wanted == generation && !Task.isCancelled
    }

    /// nil when it went well, or the link changed meanwhile.
    private func readBox(_ service: any MailboxService, _ wanted: Int) async -> MailboxError? {
        if isBoxKnown || wanted != generation { return nil }
        let answer: Result<[MailboxRequest], MailboxError> = await service.requests()
        guard wanted == generation else { return nil }
        switch answer {
        case .success(let box):
            take(box)
            return nil
        case .failure(let failure):
            return failure
        }
    }

    private func takeResults(_ results: [MailboxResult]) {
        failures = 0
        connection = .fine
        readAt = environment.now()
        var found: [String: MailboxAnswer] = [:]
        for result: MailboxResult in results { found[result.id] = result.answer }
        for request: MailboxRequest in held { answers[request.id] = found[request.id] }
        refresh()
    }

    private func noteFailure(_ failure: MailboxError) {
        if failure == .cancelled { return }
        failures += 1
        switch failure {
        case .wrongToken, .wrongChat:
            if connection != .refused { DiagLog.log("mailbox: refused") }
            connection = .refused
        default:
            if connection != .noNetwork { DiagLog.log("mailbox: no answer") }
            connection = .noNetwork
        }
    }

    // MARK: - Delivery

    /// The first file that can come, one at a time.
    private func deliverNext() {
        guard isInFront, delivery == nil, let service: any MailboxService = service, let root: URL = environment.root
        else { return }
        let now: Double = environment.now()
        for request: MailboxRequest in held {
            let id: String = request.id
            guard case .done(let file)? = answers[id], refusals[id] == nil, !settled.contains(id), !paused.contains(id),
                !dismissing.contains(id), (retries[id]?.at ?? now) <= now
            else { continue }
            let name: String = MailboxFileName.safe(file.name)
            guard MailboxFileName.isAudio(name) else {
                refusals[id] = .unsupported
                refresh()
                continue
            }
            guard environment.canImport() else { return }
            let wanted: Int = generation
            delivering = id
            delivery = Task { [weak self] in
                await self?.deliver(id, file, name: name, root: root, service: service, generation: wanted)
                guard let self, self.generation == wanted else { return }
                self.delivery = nil
                self.delivering = nil
                self.importing = nil
                self.refresh()
                self.step()
            }
            return
        }
    }

    private func deliver(
        _ id: String, _ file: MailboxFile, name: String, root: URL, service: any MailboxService, generation wanted: Int
    ) async {
        let source: MailboxImportSource = MailboxImportSource(root: root, id: id, name: name)
        // Here already when the app was closed, or the import stopped, before the request was removed.
        let size: Int? = try? source.url.resourceValues(forKeys: [.fileSizeKey]).fileSize
        if size.map({ (value: Int) -> Int64 in Int64(value) }) != file.bytes {
            try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            LibraryLayout.excludeFromBackup(root)
            let folder: URL = MailboxImportSource.folder(of: id, in: root)
            if let failure: MailboxError = await service.fetch(file, into: folder) {
                if isWanted(id, wanted) { fetchFailed(id, failure) }
                return
            }
        }
        // Given up, or unlinked, while it came: the file goes with the request.
        guard isWanted(id, wanted) else {
            if wanted != generation || !dismissing.contains(id) { removeFolder(id) }
            return
        }
        importing = id
        refresh()
        let outcome: MailboxImportOutcome = await environment.importFile(id, name, root)
        guard wanted == generation else { return }
        switch outcome {
        case .suspended:
            paused.insert(id)
            DiagLog.log("mailbox: import paused")
        case .cancelled:
            settled.insert(id)
            DiagLog.log("mailbox: import stopped by the user")
        case .settled(let isInLibrary):
            settled.insert(id)
            lastArrival = Arrival(id: id, name: name, isInLibrary: isInLibrary)
            DiagLog.log("mailbox: delivered inLibrary=\(isInLibrary)")
        }
        if settled.contains(id) {
            importing = nil
            try? Data().write(to: MailboxImportSource.settledMark(of: id, in: root))
            // Without a network now, a later reading tries again.
            await removeSettled()
        }
    }

    /// Not given up meanwhile, by the request or by the link.
    private func isWanted(_ id: String, _ wanted: Int) -> Bool {
        return wanted == generation && !dismissing.contains(id)
            && held.contains(where: { (request: MailboxRequest) -> Bool in request.id == id })
    }

    private func fetchFailed(_ id: String, _ failure: MailboxError) {
        switch failure {
        case .tooLarge:
            refusals[id] = .tooLarge
        case .fileGone:
            let count: Int = (missing[id] ?? 0) + 1
            missing[id] = count
            if count > MailboxModel.missingRetries {
                refusals[id] = .failed
            } else {
                postpone(id, atLeast: 0)
            }
        case .storage:
            paused.insert(id)
        case .busy(let seconds):
            postpone(id, atLeast: seconds ?? 0)
        default:
            postpone(id, atLeast: 0)
        }
        DiagLog.log("mailbox: file not here (\(MailboxModel.word(failure)))")
    }

    private func postpone(_ id: String, atLeast seconds: Double) {
        let count: Int = (retries[id]?.count ?? 0) + 1
        let pause: Double = max(MailboxRules.retryDelay(failures: count, limit: 60), seconds)
        retries[id] = (count: count, at: environment.now() + pause)
    }

    // MARK: - What the page reads

    /// Written only when it changes: the page is not drawn again at every reading.
    private func refresh() {
        let items: [Item] = held.map { (request: MailboxRequest) -> Item in
            Item(id: request.id, address: request.address, state: state(of: request.id))
        }
        if items != requests { requests = items }
    }

    private func state(of id: String) -> State {
        if let refusal: MailboxFailure = refusals[id] { return .failed(refusal) }
        if importing == id || settled.contains(id) { return .importing }
        if paused.contains(id) { return .importPaused }
        var waited: Double? = nil
        if let read: Double = readAt, let added: Double = addedAt[id] { waited = read - added }
        switch MailboxRules.state(answer: answers[id], secondsWaited: waited) {
        case .waiting: return .waiting
        case .computerOff: return .computerOff
        case .queued: return .queued
        case .working(let step): return .working(step: step)
        case .ready: return .arriving
        case .failed(let failure): return .failed(failure)
        }
    }

    private func notLinked(_ failure: MailboxError) -> LinkOutcome {
        DiagLog.log("mailbox: not linked (\(MailboxModel.word(failure)))")
        switch failure {
        case .wrongToken: return .wrongToken
        case .wrongChat, .refused: return .wrongChat
        default: return .noNetwork
        }
    }

    /// For the log: the kind, nothing else.
    private static func word(_ failure: MailboxError) -> String {
        switch failure {
        case .network: return "network"
        case .busy: return "busy"
        case .wrongToken: return "token"
        case .wrongChat: return "chat"
        case .tooLarge: return "too large"
        case .fileGone: return "gone"
        case .refused: return "refused"
        case .badAnswer: return "bad answer"
        case .storage: return "storage"
        case .cancelled: return "stopped"
        }
    }
}
