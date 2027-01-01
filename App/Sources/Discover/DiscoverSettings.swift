import Foundation
import SonanceCore
import SwiftUI

/// Whether "Scopri" may ask the archive now.
enum DiscoverAvailability: Equatable, Sendable {
    case ready
    case offline
}

/// What the models and pages of "Scopri" work with: the app's own, or the demo's (no network).
@MainActor
struct DiscoverEnvironment {
    let source: any DiscoverSource
    let availability: @MainActor () -> DiscoverAvailability
    /// Where the genre and the records already seen are kept.
    let defaults: UserDefaults

    static let app: DiscoverEnvironment = DiscoverDemo.shared?.environment ?? DiscoverEnvironment.live

    private static var live: DiscoverEnvironment {
        return DiscoverEnvironment(
            source: DiscoverCatalog.shared,
            availability: { () -> DiscoverAvailability in
                return Connectivity.shared.isOnline ? .ready : .offline
            },
            defaults: UserDefaults.standard)
    }
}

/// The availability as a view follows it: what it reads is observable, so SwiftUI draws the view again when it changes.
struct DiscoverState {
    @MainActor var availability: DiscoverAvailability { return DiscoverEnvironment.app.availability() }
}
