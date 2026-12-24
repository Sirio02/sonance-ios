import Foundation
import SonanceCore
import SwiftUI

/// Whether "Scopri" may ask the archive now.
enum DiscoverAvailability: Equatable, Sendable {
    case ready
    /// Switched off in the settings. `onlineToo`: "Cerca online" is off as well.
    case off(onlineToo: Bool)
    case offline
}

/// What the models and pages of "Scopri" work with: the app's own, or the demo's (no network).
@MainActor
struct DiscoverEnvironment {
    let source: any DiscoverSource
    let availability: @MainActor () -> DiscoverAvailability
    /// Turns the source on ("Cerca online" too when needed).
    let turnOn: @MainActor () -> Void
    /// Where the genre and the records already seen are kept.
    let defaults: UserDefaults

    static let app: DiscoverEnvironment = DiscoverDemo.shared?.environment ?? DiscoverEnvironment.live

    private static var live: DiscoverEnvironment {
        return DiscoverEnvironment(
            source: DiscoverCatalog.shared,
            availability: { () -> DiscoverAvailability in
                let settings: RecognitionSettings.Snapshot = RecognitionSettings.current()
                if !settings.useDiscover { return .off(onlineToo: !settings.online) }
                return Connectivity.shared.isOnline ? .ready : .offline
            },
            turnOn: { () -> Void in
                let wasOnline: Bool = RecognitionSettings.current().online
                UserDefaults.standard.set(true, forKey: RecognitionSettings.archiveKey)
                if !wasOnline {
                    UserDefaults.standard.set(true, forKey: RecognitionSettings.onlineKey)
                    RecognitionCoordinator.shared.kick()
                }
            },
            defaults: UserDefaults.standard)
    }
}

/// The availability as a view follows it: reading the two switches makes SwiftUI draw the view again when they change.
struct DiscoverState: DynamicProperty {
    @AppStorage(RecognitionSettings.onlineKey) private var online: Bool = true
    @AppStorage(RecognitionSettings.archiveKey) private var archive: Bool = true

    @MainActor var availability: DiscoverAvailability {
        _ = (online, archive)
        return DiscoverEnvironment.app.availability()
    }
}
