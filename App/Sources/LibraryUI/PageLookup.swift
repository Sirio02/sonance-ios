import Foundation
import Network
import Observation

/// Whether the device has a network, as the system tells it. Only a hint of when to try again: a request is what
/// says if a source answers.
@MainActor
@Observable
final class Connectivity {
    static let shared: Connectivity = Connectivity(monitoring: true)

    /// True until the system says otherwise.
    var isOnline: Bool = true
    /// A cellular network, a hotspot or Low Data Mode: nothing is downloaded ahead of the user.
    /// True until the system says otherwise: at launch nothing starts on a network nobody knows yet.
    var isMetered: Bool = true
    private let monitor: NWPathMonitor?
    /// Seconds before each new try of an open page; the last one repeats.
    static let delays: [Double] = [5, 15, 30, 60]

    init(monitoring: Bool) {
        monitor = monitoring ? NWPathMonitor() : nil
        monitor?.pathUpdateHandler = { [weak self] (path: NWPath) in
            // `requiresConnection` (a VPN on demand): the first request is what brings the network up.
            let online: Bool = path.status != .unsatisfied
            let metered: Bool = path.isExpensive || path.isConstrained
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.isOnline != online { self.isOnline = online }
                if self.isMetered != metered { self.isMetered = metered }
            }
        }
        monitor?.start(queue: DispatchQueue(label: "sonance.connectivity"))
    }

    /// Waits before try number `attempt` (0-based): its delay, or less when the network comes back meanwhile; never while
    /// the device is offline. False when cancelled.
    func waitToRetry(attempt: Int, tick: Double = 1) async -> Bool {
        let delay: Double = Connectivity.delays[min(max(attempt, 0), Connectivity.delays.count - 1)]
        var waited: Double = 0
        var wasOffline: Bool = !isOnline
        while waited < delay || !isOnline {
            try? await Task.sleep(for: .seconds(tick))
            if Task.isCancelled { return false }
            waited += tick
            if !isOnline {
                wasOffline = true
            } else if wasOffline {
                return true
            }
        }
        return !Task.isCancelled
    }
}

/// How a lookup asked by an open page ended.
enum PageAnswer: Sendable, Equatable {
    /// There is an answer in the library: read the page again.
    case stored
    /// Nothing to ask, or the switches do not allow it.
    case nothing
    /// No network, or a busy source: worth another try while the page is open.
    case later
}

/// Asks again while the page is open, until there is an answer (12-22: an album opened in airplane mode asked once, and
/// stayed without its missing tracks after the network came back). Ends with the page's task.
@MainActor
enum PageLookup {
    static func run(
        waiting: (Bool) -> Void = { (_: Bool) in }, _ ask: () async -> PageAnswer
    ) async -> PageAnswer {
        var attempt: Int = 0
        while true {
            let answer: PageAnswer = await ask()
            guard answer == .later, !Task.isCancelled else { return answer }
            waiting(true)
            guard await Connectivity.shared.waitToRetry(attempt: attempt) else { return .later }
            waiting(false)
            attempt += 1
        }
    }
}
