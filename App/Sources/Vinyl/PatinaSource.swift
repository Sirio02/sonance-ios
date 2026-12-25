import Foundation
import SonanceCore
import SonanceData

/// Where the disc reads how often a track was listened to (I-05), and the switch of the patina.
enum PatinaSource {
    /// `UserDefaults` key (Impostazioni → Giradischi), on unless switched off.
    static let key: String = "disc.patina"
    /// UI tests and screenshots: the listens every invented track is given.
    static let demoListensKey: String = "disc.patinaDemoListens"

    static func isOn(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: key) == nil || defaults.bool(forKey: key)
    }

    /// Nil when the library cannot tell. It may take long at launch (the database opens off the main actor) and behind an
    /// import: `DiscModel` does not wait for it.
    @MainActor
    static func listens(of trackID: Int64) async -> Int? {
        if GuestTrack.isGuest(trackID) { return 0 }  // a guest is always new
        if LibraryDemo.mode != nil { return UserDefaults.standard.integer(forKey: demoListensKey) }
        var waited: Int = 0
        while LibraryHost.shared.store == nil && waited < 40 {
            try? await Task.sleep(for: .milliseconds(250))
            waited += 1
        }
        guard let store: LibraryStore = LibraryHost.shared.store else { return nil }
        return try? await store.listenCount(trackID: trackID)
    }
}
