import AVKit
import SonanceCore
import SonanceData
import SwiftUI

/// What the info sheet shows about a track (SPEC 7.3): light values, built from the stored record or the demo library.
struct TrackInfo: Sendable, Equatable {
    var title: String
    var artists: String?
    var album: String?
    var year: Int?
    var genre: String?
    var trackNumber: Int?
    var discNumber: Int?
    var seconds: Double?
    var format: String?
    var sampleRate: Int?
    var channels: Int?
    var bytes: Int64?
    var added: Date?
    var recognition: RecognitionState
    /// Set for a track added from "Scopri" (ADR 0053).
    var origin: OriginCredit? = nil

    init(_ record: TrackRecord) {
        let row: TrackRow = TrackRow(record)
        title = record.version.map { (version: String) -> String in "\(record.title) (\(version))" } ?? record.title
        artists = row.artist
        album = record.albumTitle
        year = record.year
        genre = record.genre.flatMap { (text: String) -> String? in text.isEmpty ? nil : text }
        trackNumber = record.trackNumber
        discNumber = record.discNumber
        seconds = record.durationMs.map { (ms: Int) -> Double in Double(ms) / 1_000 }
        format = TrackFileText.format(codec: record.codec, fileExtension: record.fileExtension)
        sampleRate = record.sampleRate
        channels = record.channels
        bytes = record.byteSize
        added = Date(timeIntervalSince1970: Double(record.addedAt) / 1_000)
        recognition = record.recognition
    }

    /// The demo library has no files: invented, fixed values.
    init(demo row: TrackRow) {
        title = row.title
        artists = row.artist
        album = row.albumTitle
        year = 1998
        genre = "Demo"
        trackNumber = row.trackNumber
        discNumber = row.discNumber
        seconds = row.durationMs.map { (ms: Int) -> Double in Double(ms) / 1_000 }
        format = TrackFileText.format(codec: "alac", fileExtension: "m4a")
        sampleRate = 44_100
        channels = 2
        bytes = 24_300_000
        added = Date(timeIntervalSince1970: 1_796_000_000)
        recognition = .tagged
        origin = row.albumID == 1 ? LibraryDemo.origin : nil
    }
}

/// "Info sul brano": the track, then its file. A missing value leaves its row out.
struct TrackInfoSheet: View {
    let row: TrackRow
    @State private var info: TrackInfo?
    @State private var failed: Bool = false
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    var body: some View {
        NavigationStack {
            List {
                if let info {
                    trackSection(info)
                    if let origin: OriginCredit = info.origin {
                        Section {
                            OriginCreditView(origin: origin, identifier: "track.info.origin")
                        } header: {
                            Text("Da Scopri").secondaryText()
                        }
                        .listRowBackground(theme.surface)
                    }
                    fileSection(info)
                } else if failed {
                    Text("Il brano o il suo file non è disponibile adesso. Riprova.")
                        .foregroundStyle(theme.textPrimary)
                        .listRowBackground(theme.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .background(theme.background)
            .navigationTitle("Info sul brano")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fine") { dismiss() }
                        .accessibilityIdentifier("track.info.done")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .accessibilityIdentifier("track.info")
        .task {
            info = try? await LibraryData.info(of: row)
            failed = info == nil
        }
    }

    private func trackSection(_ info: TrackInfo) -> some View {
        Section {
            line("Titolo", info.title)
            line("Artista", info.artists)
            line("Dall'album", info.album)
            line("Anno", info.year.map(String.init))
            line("Genere", info.genre)
            line("Traccia", info.trackNumber.map(String.init))
            line("Disco", info.discNumber.map(String.init))
        }
        .listRowBackground(theme.surface)
    }

    private func fileSection(_ info: TrackInfo) -> some View {
        Section {
            if let seconds: Double = info.seconds {
                line("Durata", PlayerTime.text(seconds), spoken: PlayerTime.spoken(seconds))
            }
            line("Formato", info.format)
            line("Frequenza", info.sampleRate.flatMap { (hertz: Int) -> String? in
                TrackFileText.sampleRate(hertz, decimalSeparator: locale.decimalSeparator ?? ",")
            })
            line("Canali", info.channels.map(Self.channels))
            line("Dimensione", info.bytes.map { (bytes: Int64) -> String in
                bytes.formatted(.byteCount(style: .file).locale(locale))
            })
            line("Aggiunto", info.added.map { (date: Date) -> String in
                date.formatted(Date.FormatStyle(date: .long, time: .omitted, locale: locale))
            })
            line("Dati del brano", Self.recognition(info.recognition))
        } header: {
            Text("File").secondaryText()
        } footer: {
            Text("Con AirPlay e Bluetooth il suono arriva in ritardo: per lo scratch usa l'altoparlante o le cuffie con il filo.")
                .secondaryText()
        }
        .listRowBackground(theme.surface)
    }

    @ViewBuilder
    private func line(_ title: LocalizedStringKey, _ value: String?, spoken: String? = nil) -> some View {
        if let value {
            LabeledContent {
                Text(verbatim: value)
                    .foregroundStyle(theme.textSecondary)
                    .accessibilityLabel(Text(verbatim: spoken ?? value))
            } label: {
                Text(title).foregroundStyle(theme.textPrimary)
            }
        }
    }

    static func channels(_ count: Int) -> String {
        switch count {
        case 1: return String(localized: "Mono")
        case 2: return String(localized: "Stereo")
        default: return String(count)
        }
    }

    static func recognition(_ state: RecognitionState) -> String {
        switch state {
        case .pending: return String(localized: "Non ancora riconosciuti")
        case .tagged: return String(localized: "Letti dal file")
        case .autoAccepted: return String(localized: "Riconosciuti in automatico")
        case .toVerify: return String(localized: "Da verificare")
        case .inbox: return String(localized: "Da rivedere")
        case .userConfirmed: return String(localized: "Confermati da te")
        }
    }
}

/// The system's output picker (AirPlay, Bluetooth, headphones): `AVRoutePickerView` opens the list by itself and brings its
/// own localized VoiceOver label.
struct RoutePickerButton: UIViewRepresentable {
    let active: Color

    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.prioritizesVideoDevices = false
        view.tintColor = .white
        view.backgroundColor = .clear
        view.accessibilityIdentifier = "player.airplay"
        return view
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) {
        view.activeTintColor = UIColor(active)
    }
}
