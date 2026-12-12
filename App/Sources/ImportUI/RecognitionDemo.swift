import Foundation

/// What the recognition status card shows: the coordinator's values, or the invented demo ones.
struct RecognitionSnapshot: Equatable {
    let activity: RecognitionActivity
    let pendingCount: Int
    let averageSecondsPerTrack: Double?
    /// A manual retry would do something now (no provider Retry-After deadline running).
    var canRetryNow: Bool = true

    /// The card appears only while there is something to say.
    var isVisible: Bool {
        switch activity {
        case .running, .paused, .waiting: return true
        case .idle, .background, .disabled: return pendingCount > 0
        }
    }
}

/// Invented recognition state for UI tests and screenshots (`-recognition.demo running|paused|waiting`): the card ignores
/// the coordinator while it is set. Counts only, no names.
enum RecognitionDemo {
    static let key: String = "recognition.demo"

    static let snapshot: RecognitionSnapshot? = {
        guard let raw: String = UserDefaults.standard.string(forKey: RecognitionDemo.key) else { return nil }
        switch raw {
        case "running":
            return RecognitionSnapshot(
                activity: .running(done: 34, total: 91), pendingCount: 57, averageSecondsPerTrack: 6.5)
        case "paused":
            return RecognitionSnapshot(
                activity: .paused(until: Date().addingTimeInterval(300), offline: false), pendingCount: 57,
                averageSecondsPerTrack: 6.5)
        case "waiting":
            return RecognitionSnapshot(
                activity: .waiting(until: Date().addingTimeInterval(600)), pendingCount: 3, averageSecondsPerTrack: nil)
        default:
            return nil
        }
    }()
}
