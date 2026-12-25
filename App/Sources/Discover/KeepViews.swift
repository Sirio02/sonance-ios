import SonanceCore
import SonanceServices
import SwiftUI

/// "Aggiungi alla libreria" on the page of a record (slice 8.3, ADR 0053): the button, how far it is, or that the record is
/// in the library. It reads the keeper by itself: a step of the download draws only this.
struct DiscoverKeepCard: View {
    let record: DiscoverRecord
    @State private var asksMetered: Bool = false
    @Environment(\.theme) private var theme

    private var keeper: DiscoverKeeper { return DiscoverKeeper.shared }

    var body: some View {
        VStack(spacing: 10) {
            if let job: DiscoverKeeper.Job = keeper.job(of: record.summary.id) {
                working(job)
            } else if keeper.isKnown(record) {
                let missing: [Int] = keeper.missingPlaces(of: record)
                let rows: [TrackRow] = keeper.libraryRows(of: record).compactMap { (row: TrackRow?) -> TrackRow? in row }
                if missing.isEmpty && !rows.isEmpty { inLibrary }
                if !missing.isEmpty { addButton(missing, isPart: !rows.isEmpty) }
                if let albumID: Int64 = rows.compactMap(\.albumID).first {
                    CardButton(title: "Vai all'album") { DiscoverRouter.shared.openAlbum(albumID) }
                        .accessibilityIdentifier("discover.keep.album")
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var inLibrary: some View {
        Label("In libreria", systemImage: "checkmark.circle.fill")
            .font(.headline)
            .foregroundStyle(theme.textPrimary)
            .accessibilityIdentifier("discover.keep.done")
    }

    private func addButton(_ missing: [Int], isPart: Bool) -> some View {
        Button {
            if keeper.isOnMeteredNetwork {
                asksMetered = true
            } else {
                keeper.add(record, allowsMetered: false)
            }
        } label: {
            Label(isPart ? "Aggiungi i brani mancanti" : "Aggiungi alla libreria", systemImage: "plus")
                .fontWeight(.semibold)
                .foregroundStyle(theme.textPrimary)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .tint(theme.accent)
        .accessibilityIdentifier("discover.keep")
        .alert("Non sei sul Wi-Fi", isPresented: $asksMetered) {
            Button("Scarica adesso") { keeper.add(record, allowsMetered: true) }
            Button("Aspetta il Wi-Fi") { keeper.add(record, allowsMetered: false) }
            Button("Annulla", role: .cancel) {}
        } message: {
            Text("Da scaricare: \(size(missing)).")
        }
    }

    private func size(_ places: [Int]) -> String {
        let bytes: Int64 = places.reduce(0) { (sum: Int64, place: Int) -> Int64 in sum + record.tracks[place].bytes }
        return bytes.formatted(.byteCount(style: .file))
    }

    private func working(_ job: DiscoverKeeper.Job) -> some View {
        VStack(spacing: 8) {
            ProgressView(value: keeper.fraction(of: job))
                .tint(theme.accent)
                .accessibilityHidden(true)
            Text(verbatim: status(job))
                .font(.subheadline)
                .foregroundStyle(theme.textSecondary)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("discover.keep.status")
            switch job.phase {
            case .waitingForWiFi:
                CardButton(title: "Scarica adesso") { keeper.allowMetered(job.id) }
                    .accessibilityIdentifier("discover.keep.metered")
            case .refused, .noSpace:
                CardButton(title: "Riprova") { keeper.retry(job.id) }
                    .accessibilityIdentifier("discover.keep.retry")
            case .waiting, .downloading, .picture, .importing, .suspended:
                EmptyView()
            }
            if job.phase != .importing {
                CardButton(title: "Annulla") { keeper.cancel(job.id) }
                    .accessibilityLabel(Text("Annulla: non aggiungere il disco"))
                    .accessibilityIdentifier("discover.keep.cancel")
            }
        }
    }

    private func status(_ job: DiscoverKeeper.Job) -> String {
        switch job.phase {
        case .waiting: return String(localized: "In coda: \(job.total) brani")
        case .downloading:
            if !Connectivity.shared.isOnline { return String(localized: "Sei offline: riprende quando torna la rete.") }
            if keeper.isLate { return String(localized: "L'archivio è lento: brano \(job.current) di \(job.total)") }
            return String(localized: "Scarico il brano \(job.current) di \(job.total)")
        case .waitingForWiFi: return String(localized: "Aspetto il Wi-Fi: \(job.done) di \(job.total) scaricati")
        case .refused:
            if !Connectivity.shared.isOnline { return String(localized: "Sei offline: riprende quando torna la rete.") }
            return String(localized: "L'archivio non risponde.")
        case .noSpace: return String(localized: "Non c'è abbastanza spazio sull'iPhone per questo disco.")
        case .picture: return String(localized: "Cerco la copertina…")
        case .importing: return String(localized: "Metto il disco in libreria…")
        case .suspended: return String(localized: "Non sono riuscito a finire: riprovo quando riapri Sonance.")
        }
    }
}

/// Author, licence and link of music that comes from "Scopri": on the album's page and in the track's info.
struct OriginCredit: Identifiable, Sendable, Equatable {
    let itemID: String
    let author: String
    let licenseURL: String

    var id: String { return itemID + licenseURL }
    var license: CreativeCommonsLicense? { return CreativeCommonsLicense(url: licenseURL) }
}

struct OriginCreditView: View {
    let origin: OriginCredit
    let identifier: String
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Musica di \(origin.author)")
                .font(.subheadline)
                .foregroundStyle(theme.textSecondary)
            if let license: CreativeCommonsLicense = origin.license, let url: URL = URL(string: license.url) {
                Link(destination: url) { row(Text(verbatim: license.name)) }
                    .accessibilityIdentifier("\(identifier).license")
            }
            if let url: URL = DiscoverProvider.pageURL(id: origin.itemID) {
                Link(destination: url) { row(Text("Apri su Internet Archive")) }
                    .accessibilityIdentifier("\(identifier).source")
            }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        // Two links in one row of a list: each keeps its own tap.
        .buttonStyle(.borderless)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier)
    }

    private func row(_ text: Text) -> some View {
        text
            .font(.subheadline)
            .foregroundStyle(theme.accent)
            .frame(minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
    }
}
