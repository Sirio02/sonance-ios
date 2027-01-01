import SwiftUI

/// Ascolti → Informazioni → Fonti e licenze (slice 7.5): who the data, the pictures, the lyrics and the fonts come from.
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
        Source(
            name: "YouTube", address: "https://www.youtube.com/t/terms",
            text: "Solo la ricerca: i risultati si aprono in YouTube. Usa i servizi API di YouTube con la tua chiave."),
    ]

    private struct BundledFont: Identifiable {
        let name: String
        let credit: String
        var id: String { return name }
    }

    private static let fonts: [BundledFont] = [
        BundledFont(name: "Fraunces", credit: "© 2018 The Fraunces Project Authors · SIL Open Font License 1.1"),
        BundledFont(
            name: "Sacramento",
            credit: "© 2012 Brian J. Bonislawsky DBA Astigmatic (AOETI) · SIL Open Font License 1.1"),
    ]

    @Environment(\.theme) private var theme

    var body: some View {
        Form {
            Group {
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
                    ForEach(Self.fonts) { (font: BundledFont) in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: font.name)
                                .font(.headline)
                            Text(verbatim: font.credit)
                                .font(.subheadline)
                                .secondaryText()
                        }
                        .accessibilityElement(children: .combine)
                    }
                } header: {
                    Text("Caratteri").secondaryText()
                }
                Section {
                    Text("Sonance è per uso personale. Non raccoglie dati: libreria, ascolti e playlist restano sul telefono.")
                        .font(.footnote)
                        .secondaryText()
                }
            }
            .cardRows()
        }
        .cardForm()
        .navigationTitle("Fonti e licenze")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("credits.page")
    }
}
