import Foundation
import Observation
import SonanceCore
import SonanceServices

/// Invented records for UI tests and screenshots (`-discover.demo 1|offline|busy|empty|off`, and `1` with the demo
/// library). It never opens a connection; the pictures are drawn by code from `PressingFixture`.
@MainActor
@Observable
final class DiscoverDemo: DiscoverSource {
    enum Mode: String, Sendable {
        case full = "1"
        case offline
        case busy
        case empty
        case off
    }

    nonisolated static let key: String = "discover.demo"
    nonisolated static let idPrefix: String = "demo-record-"

    nonisolated static let mode: Mode? = {
        if let raw: String = UserDefaults.standard.string(forKey: DiscoverDemo.key) { return Mode(rawValue: raw) ?? .full }
        return LibraryDemo.mode != nil ? .full : nil
    }()

    static let shared: DiscoverDemo? = DiscoverDemo.mode.map { (mode: Mode) -> DiscoverDemo in DiscoverDemo(mode: mode) }

    /// The cover of a demo record, nil for any other ID or outside the demo.
    nonisolated static func fixture(id: String) -> PressingFixture? {
        guard mode != nil, id.hasPrefix(idPrefix), let number: Int = Int(id.dropFirst(idPrefix.count)) else { return nil }
        let all: [PressingFixture] = PressingFixture.allCases
        return all[max(number - 1, 0) % all.count]
    }

    @ObservationIgnored private let demoMode: Mode
    private var isOff: Bool
    @ObservationIgnored private let records: [DiscoverSummary] = DiscoverDemo.makeRecords()

    private init(mode: Mode) {
        demoMode = mode
        isOff = mode == .off
    }

    var environment: DiscoverEnvironment {
        // Its own store, emptied at each launch: the demo never touches the real history.
        let suite: String = "discover.demo.state"
        let defaults: UserDefaults = UserDefaults(suiteName: suite) ?? UserDefaults.standard
        defaults.removePersistentDomain(forName: suite)
        return DiscoverEnvironment(
            source: self,
            availability: { () -> DiscoverAvailability in
                if self.isOff { return .off(onlineToo: false) }
                return self.demoMode == .offline ? .offline : .ready
            },
            turnOn: { () -> Void in self.isOff = false },
            defaults: defaults)
    }

    func draw(
        genre: DiscoverGenre?, limit: Int, seen: Set<String>, isPreparation: Bool
    ) async -> DiscoverOutcome<[DiscoverSummary]> {
        if demoMode == .busy { return .retryLater }
        let fresh: [DiscoverSummary] = records.filter { (record: DiscoverSummary) -> Bool in !seen.contains(record.id) }
        if demoMode == .empty || fresh.isEmpty { return .notFound }
        return .found(Array(fresh.prefix(limit)))
    }

    func search(text: String, page: Int) async -> DiscoverOutcome<DiscoverResults> {
        if demoMode == .busy { return .retryLater }
        let size: Int = 10
        let start: Int = (page - 1) * size
        if demoMode == .empty || start < 0 || start >= records.count { return .notFound }
        let end: Int = min(start + size, records.count)
        return .found(DiscoverResults(records: Array(records[start..<end]), nextPage: end < records.count ? page + 1 : nil))
    }

    func record(id: String) async -> DiscoverOutcome<DiscoverRecord> {
        if demoMode == .busy { return .retryLater }
        guard demoMode != .empty,
            let index: Int = records.firstIndex(where: { (record: DiscoverSummary) -> Bool in record.id == id })
        else { return .notFound }
        let summary: DiscoverSummary = records[index]
        let count: Int = index == 4 ? 30 : 6
        let tracks: [DiscoverTrack] = (1...count).map { (number: Int) -> DiscoverTrack in
            let names: [String] = ["Alba sul molo", "Lanterne", "Il passo lento", "Sabbia fine", "Controvento", "Ritorno"]
            return DiscoverTrack(
                fileName: "\(number).mp3", title: names[(number - 1) % names.count],
                artist: number == 3 ? "Ospite del Faro" : summary.artist, number: number,
                seconds: index == 3 ? nil : Double(150 + number * 7), bytes: 6_000_000)
        }
        return .found(DiscoverRecord(summary: summary, tracks: tracks, coverFileName: nil))
    }

    private static func makeRecords() -> [DiscoverSummary] {
        guard let license: CreativeCommonsLicense = CreativeCommonsLicense(
            url: "https://creativecommons.org/licenses/by-nc-sa/3.0/") else { return [] }
        var named: [(String, String, Int?)] = [
            ("Maree di carta", "Lumen Quartet", 2011),
            ("Piccole cronache di un porto che si sveglia tardi e non ha nessuna fretta di raccontarlo, volume secondo",
             "Orchestra Stabile delle Finestre Accese sul Cortile Interno", 2008),
            ("静かな港の夜", "Тихая Гавань", 2015),
            ("Nastro senza data", "Piccolo Faro", nil),
            ("Trenta cartoline", "Marea Alta", 2013),
        ]
        let places: [String] = ["Sale", "Vetro", "Nebbia", "Rame", "Vento"]
        let things: [String] = ["e luce", "d'inverno", "in tasca", "sul tetto", "a mezzanotte"]
        let artists: [String] = ["Orsa Minore", "Velluto Blu", "Lumen Quartet", "Marea Alta", "Piccolo Faro"]
        for place: Int in places.indices {
            for thing: Int in things.indices {
                named.append(("\(places[place]) \(things[thing])", artists[(place + thing) % artists.count], 2005 + thing))
            }
        }
        return named.enumerated().map { (index: Int, each: (String, String, Int?)) -> DiscoverSummary in
            let number: String = index < 9 ? "0\(index + 1)" : "\(index + 1)"
            return DiscoverSummary(
                id: idPrefix + number, title: each.0, artist: each.1, label: nil, year: each.2, license: license)
        }
    }
}

/// The downloads of the demo: no network, an empty file (the test tone plays in its place).
/// `-discover.demoDownload slow` stops half way, `half` stops at the third track, `late` never begins, `broken` is refused; otherwise it takes a second.
struct GuestDemoFetcher: GuestFetcher {
    static let key: String = "discover.demoDownload"

    func fetch(
        _ url: URL, to destination: URL, limit: Int64,
        progress: @escaping @Sendable (_ received: Int64, _ expected: Int64?) -> Void
    ) async -> GuestFetchResult {
        var mode: String = UserDefaults.standard.string(forKey: GuestDemoFetcher.key) ?? ""
        // The third track of a record never ends.
        if mode == "half" && url.lastPathComponent == "3.mp3" { mode = "slow" }
        if mode == "broken" { return .later(after: nil) }
        let steps: Int64 = 8
        if mode != "late" {
            for step: Int64 in 1...steps {
                try? await Task.sleep(for: .milliseconds(120))
                if Task.isCancelled { return .later(after: nil) }
                progress(step, steps)
                if mode == "slow" && step == 4 { break }
            }
        }
        if mode == "late" || mode == "slow" {
            while !Task.isCancelled { try? await Task.sleep(for: .seconds(1)) }
            return .later(after: nil)
        }
        try? FileManager.default.createDirectory(
            at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        return (try? Data("demo".utf8).write(to: destination)) != nil ? .done : .later(after: nil)
    }
}
