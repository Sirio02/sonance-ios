# Sonance

*Let it spin.*

Un lettore musicale per iPhone il cui cuore è un vinile che si può scratchare come fa un DJ. Progetto personale, per un solo
utente: suona la musica che è già sul telefono, senza account e senza server.

**Versione 1.0.0** · iOS 26 · Swift 6 / SwiftUI · solo iPhone · interfaccia in italiano

## Che cosa fa
- **Il disco.** Ogni brano ha il suo vinile, con i colori presi dalla copertina e il solco disegnato sulla sua musica. Si
  tocca, si ferma, si trascina avanti e indietro, e il suono segue la mano.
- **Il player.** Coda, riproduzione senza pause tra i brani, dissolvenza, equalizzatore a dieci bande, volume uniforme,
  «Analogico», timer di spegnimento, testi sincronizzati e karaoke, comandi dalla schermata di blocco.
- **La libreria.** Importazione da cavo, da File e da «Apri con»; riconoscimento dei brani dal nome del file, copertine,
  foto degli artisti, brani mancanti di un album, playlist manuali e automatiche, ricerca, modifica dei dati, taglio di un brano.
- **Ascolti.** Statistiche, il disco dell'anno, backup e ripristino, spazio occupato.
- **Scopri.** Musica libera con licenza Creative Commons dall'Internet Archive.

## Come si compila
Il progetto nasce su Windows, senza un Mac. Tutto ciò che richiede Xcode gira in GitHub Actions:

| Flusso | Quando | Che cosa fa |
|---|---|---|
| `ci.yml` | a ogni push | build Release per iOS, controllo del percorso audio in tempo reale, test dell'app, test dei pacchetti su Linux e macOS, controllo dei dati personali; a richiesta anche i test dell'interfaccia con le schermate |
| `build-ipa.yml` | a richiesta | un IPA **non firmato**; il numero della build è il numero della run |

L'IPA si firma e si installa dal PC con un Apple ID gratuito: la procedura è in [`docs/SIDELOAD_WINDOWS.md`](docs/SIDELOAD_WINDOWS.md).
Il file `.xcodeproj` non è nel repository: lo genera [XcodeGen](https://github.com/yonaskolb/XcodeGen) da `project.yml`.

## Com'è fatto
| Cartella | Contenuto |
|---|---|
| `App/` | l'app: SwiftUI, il vinile, il player, la libreria, ogni pagina; test unitari e dell'interfaccia |
| `src/` | il pacchetto locale **SonanceKit**, senza dipendenze esterne: `SonanceCore` (fisica del piatto, gesti, riconoscimento, regole), `SonanceDSP` (il nucleo audio in tempo reale), `SonanceAudio` (motore su `AVAudioEngine`), `SonanceData` (SQLite), `SonanceServices` (rete), `SonanceDiagnostics`, `SonanceFixtures` |
| `assets/` | marchio e font |
| `tools/` | script PowerShell: controlli della CI, risorse del marchio, sonde delle API |
| `tests/` | dati di prova condivisi |
| `docs/` | la documentazione |

I moduli puri (`Core`, `DSP`, `Data`, `Services`, `Diagnostics`) si compilano e si provano anche su Linux.

## Documentazione
- [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md): la mappa del codice, area per area.
- [`docs/adr/`](docs/adr): le decisioni, una per file, in ordine di tempo. Quando un documento e una decisione non vanno
  d'accordo, vale la decisione più recente.
- [`docs/DESIGN.md`](docs/DESIGN.md): identità, colori, tipografia, movimento.
- [`docs/design/`](docs/design): le note di progetto, tra cui il modello del piatto e le
  [regole del percorso audio](docs/design/render-path.md).
- [`docs/API_NOTES.md`](docs/API_NOTES.md) e [`docs/DATA_SOURCES.md`](docs/DATA_SOURCES.md): le API di Apple usate e i
  servizi esterni, con i loro limiti e le loro condizioni.
- [`docs/BACKLOG.md`](docs/BACKLOG.md): i limiti noti della 1.0.0 e ciò che resta aperto.
- [`docs/archive/`](docs/archive): la guida all'uso e le liste di prova delle versioni passate.

Nei commenti e nelle decisioni compaiono sigle come «SPEC 7.3» e rimandi a `reports/`: sono la specifica del progetto e i
rapporti delle prove sul telefono, che restano privati.

## Note
- Nel repository non ci sono musica, copertine né dati personali: i test usano file sintetici generati dal codice.
- I font [Fraunces](assets/fonts/OFL.txt) e [Sacramento](assets/fonts/OFL-Sacramento.txt) sono distribuiti con la licenza SIL Open Font License.
- Il codice è pubblicato per essere letto. Non ha una licenza d'uso: tutti i diritti sono riservati.
