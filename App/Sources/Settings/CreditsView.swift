import SwiftUI

/// Impostazioni → Fonti e licenze (slice 7.5): who the data, the pictures, the lyrics and the font come from.
struct CreditsView: View {
    private struct Source: Identifiable {
        let name: String
        let address: String
        let text: LocalizedStringKey
        var id: String { return name }
    }

    private static let sources: [Source] = [
        Source(
            name: "MusicBrainz", address: "https://musicbrainz.org",
            text: "Riconoscimento dei brani ed elenchi degli album. Dati di pubblico dominio (CC0)."),
        Source(
            name: "Cover Art Archive", address: "https://coverartarchive.org",
            text: "Copertine degli album. I diritti restano ai loro autori."),
        Source(
            name: "iTunes Search", address: "https://www.apple.com/itunes/",
            text: "Verifica di titoli e artisti. Servizio di Apple."),
        Source(
            name: "Wikidata · Wikimedia Commons", address: "https://commons.wikimedia.org",
            text: "Foto degli artisti. Autore e licenza di ogni foto sono nella pagina dell'artista."),
        Source(
            name: "LRCLIB", address: "https://lrclib.net",
            text: "Testi dei brani. I diritti restano ai loro autori."),
        Source(
            name: "Internet Archive", address: "https://archive.org",
            text: "Dischi della sezione Scopri. Autore e licenza Creative Commons sono nella pagina di ogni disco e dell'album in libreria."),
    ]

    @Environment(\.theme) private var theme

    var body: some View {
        Form {
            Section {
                ForEach(Self.sources) { (source: Source) in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: source.name)
                            .font(.headline)
                        Text(source.text)
                            .font(.subheadline)
                            .secondaryText()
                        if let url: URL = URL(string: source.address) {
                            Link(destination: url) {
                                Text(verbatim: url.host() ?? source.address)
                                    .font(.subheadline)
                                    .foregroundStyle(theme.accent)
                                    .frame(minHeight: 44, alignment: .leading)
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
            } header: {
                Text("Dati, immagini e testi").secondaryText()
            }
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: "Fraunces")
                        .font(.headline)
                    Text(verbatim: "© 2018 The Fraunces Project Authors · SIL Open Font License 1.1")
                        .font(.subheadline)
                        .secondaryText()
                }
                .accessibilityElement(children: .combine)
            } header: {
                Text("Carattere").secondaryText()
            }
            Section {
                Text("Sonance è per uso personale. Non raccoglie dati: libreria, ascolti e playlist restano sul telefono.")
                    .font(.footnote)
                    .secondaryText()
            }
        }
        .miniVinylClearance()
        .scrollContentBackground(.hidden)
        .background(theme.background)
        .navigationTitle("Fonti e licenze")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("credits.page")
    }
}
