import ActivityKit
import Foundation

/// Values shared by the app and the widget extension (spike S0.1b).
enum SpikeShared {
    static let appGroupID = "group.io.github.sirio02.sonance"
    static let lastPlayedKey = "spike.lastPlayedAt"
    static let isPlayingKey = "spike.isPlaying"
    static let widgetRenderedKey = "spike.widgetRenderedAt"

    /// Non-nil even without the entitlement: only cross-process reads prove that the group really works.
    static var groupDefaults: UserDefaults? { UserDefaults(suiteName: appGroupID) }

    static var groupContainerAvailable: Bool {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) != nil
    }
}

/// Live Activity shown while the spike player runs.
struct PlaybackActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var isPlaying: Bool
        var updatedAt: Date
    }

    var title: String
}
