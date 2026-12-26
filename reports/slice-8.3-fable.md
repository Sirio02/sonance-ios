# Slice 8.3 — revisione Fable

Data: 2026-12-25 (s36). Modello: Fable 5.2, sola lettura, nessun subagente, nessuna modifica al codice.
Letto: `git diff dc2fae7..HEAD -- App/Sources src` (4.464 righe di diff, test compresi) con ADR 0052 e 0053, più il
codice intorno dove serviva (`Importer`, `Importer+Drain`, `Importer+Item`, `PlayerModel`, `ImportCoordinator`,
`LibraryHost`, `Connectivity`).

## Esito in breve

Nessun difetto che blocchi la slice. **8 difetti**: 2 medio-bassi, 6 bassi; in più 5 note minori e 1 punto da decidere.
Le corse tra ascolto, aggiunta e import reggono nei casi normali: i punti deboli sono ai bordi (annullo dopo un
import interrotto, coda già in ascolto quando il disco entra in libreria).

| # | Gravità | Titolo |
|---|---|---|
| F1 | medio-bassa | «Annulla» su un disco il cui import è rimasto a metà lascia vivo il batch: file «illeggibili» nell'Inbox, e la cartella di un nuovo tentativo può sparire |
| F2 | medio-bassa | Dopo l'aggiunta, la coda già in ascolto resta fatta di ospiti: niente ascolti né cuore per il resto del disco (ADR 0053 #9 vale solo al tocco) |
| F3 | bassa, da misurare | Spazio libero e file letti sull'attore principale a ogni passo del keeper |
| F4 | bassa, da misurare | Tempo massimo di 600 s per un file intero, senza ripresa: un brano lungo su un sito lento riparte da zero tre volte |
| F5 | bassa | L'attesa della copertina avviene dentro «Metto il disco in libreria…», senza «Annulla», fino a ~2 minuti; e la copertina è chiesta più volte in parallelo |
| F6 | bassa | `Connectivity.isMetered` parte da `false`: all'avvio su rete cellulare un download può partire prima che la rete sia nota |
| F7 | bassa | «Svuota» / pulizia della cartella temporanea contro un brano pronto che sta per essere aperto |
| F8 | bassa | Un file che l'import rifiuta resta «pronto» nella cartella temporanea: «Aggiungi i brani mancanti» lo ricopia e fallisce di nuovo |

## Che cosa ne è stato fatto (26/12, Opus)

| # | Esito |
|---|---|
| F1 | Corretto: una cartella per ogni tentativo; un batch con la cartella sparita è lasciato cadere, niente nell'Inbox |
| F2 | Corretto (scelta dell'utente): la coda passa alla libreria da sola, tranne il brano sul piatto |
| F3 | Da misurare sull'iPhone: riga di log `free space read in` sopra 8 ms |
| F4 | Corretto: 2.400 s per file. La ripresa a metà file non c'è |
| F5 | Corretto: fase «Cerco la copertina…» con «Annulla», una ricerca alla volta |
| F6 | Corretto: una rete non ancora nota vale come rete a consumo |
| F7 | Corretto: il brano sparito viene richiesto. **Senza test**: servirebbe creare il motore audio, che questi test evitano |
| F8 | Non corretto: riscaricare darebbe gli stessi byte e costerebbe traffico. Nel backlog |
| N4 | Corretto: conta se almeno metà dell'album viene da Scopri |
| N1, N2, N3, N5 | Nel backlog |
| O1 | Al gate 8 |

La `/code-review` sulle correzioni ha trovato 2 difetti, corretti: titolo vecchio nel player per un brano modificato dopo l'aggiunta, e
la prima versione di N4, che bastava un brano dell'utente a disattivare.

## Difetti

### F1 — «Annulla» dopo un import interrotto lascia il batch (medio-bassa)

**Dove:** `DiscoverKeeper.cancel` (`App/Sources/Discover/DiscoverKeeper.swift:179`), `Importer.source(of:)` e `run`
(`App/Sources/Import/Importer+Drain.swift:94`, `:287`), bottone in `KeepViews.swift:89` (mostrato in ogni fase
tranne `.importing`).

**Scenario:** tutti i brani sono scaricati, il batch `.discover` è in coda, l'import si ferma senza finire (errore
di disco o database → batch saltato fino al prossimo primo piano; oppure fonte spenta / restore in attesa mentre
il lavoro era sospeso). La pagina mostra «Non sono riuscito a finire…» o «In coda», con «Annulla». L'utente
annulla: `remove(job)` cancella la cartella, ma **l'importer non viene avvisato**.

**Effetto:** il batch resta «non finito» e `sources[batch.id]` tiene in memoria la sorgente di prima, quindi il
ramo «cartella sparita → `drop`» non scatta (scatta solo dopo un riavvio). Al prossimo ritorno in primo piano il
batch riparte: ogni file ancora in coda fallisce come `unreadable` (`ImportIO.partialKey` → `FileHandle` non si
apre) e finisce **nell'Inbox** — il contrario di ADR 0053 («nothing goes to the Inbox»). Poi `source.finish()`
cancella la cartella: se nel frattempo l'utente ha toccato di nuovo «Aggiungi», è la cartella del nuovo
tentativo, e quel lavoro resta su «Non c'è abbastanza spazio» (`take` → `.failed` → `.noSpace`,
`DiscoverKeeper.swift:351`) senza via d'uscita fino al riavvio, dove sparisce in silenzio.

**Variante rara:** backup fatto mentre un batch `.discover` era aperto, ripristinato su un telefono dove lo stesso
disco è di nuovo in scaricamento: stessa cartella (hash dell'ID), stesso esito.

**Proposta:** (a) `Importer.cancelRecord(folder:)` chiamato da `DiscoverKeeper.cancel`: batch `cancelled`,
`sources[id] = nil`; (b) in `run`, per `.discover`, ricostruire sempre la sorgente dalla cartella (mai quella in
memoria: anche `kept` è una copia vecchia) e fare `drop` se `record.json` non c'è; (c) in `take`, una copia
fallita con la cartella sparita non è «spazio»: riscrivere `record.json` o togliere il lavoro.

**Prova:** test dell'importer — batch discover in coda, pausa, cartella rimossa, ripresa nella stessa istanza →
batch `cancelled`, Inbox vuota.

### F2 — La coda in ascolto non passa ai brani della libreria (medio-bassa)

**Dove:** `GuestListening.shownRows` (`App/Sources/Discover/GuestViews.swift:154`) è l'unico punto che applica
ADR 0053 #9; `PlayerModel.libraryChanged` esclude gli ospiti e nient'altro tocca la coda.

**Scenario (il più naturale della slice):** «Ascolta», poi «Aggiungi alla libreria» mentre il disco suona.
L'import finisce al brano 2.

**Effetto:** i brani 3…N della coda restano ospiti: nessun ascolto registrato, niente cuore nel player e sulla
schermata di blocco, niente testi, coda non salvata — per musica che è già in libreria. Si corregge solo se
l'utente tocca di nuovo un brano nella pagina. L'ADR dice «a track that is in the library plays from there […]
the guest that is on the disc is not cut short»: letto così, solo il brano sul piatto dovrebbe restare ospite.
(È la mia lettura dell'ADR: se la scelta era «solo al tocco», va scritto nell'ADR e questo punto cade.)

**Proposta:** quando il keeper chiude un disco (dopo `refresh`), il player sostituisce nelle voci **dopo quella
corrente** ogni ospite che ha un brano in libreria (stesso ordine), poi `refreshUpcoming()`; quando non restano
ospiti la coda torna a essere salvata. Serve un'operazione pura in `PlaybackQueue` (testabile su Linux).

### F3 — Lavoro di disco sull'attore principale nel keeper (bassa, da misurare)

**Dove:** `DiscoverKeeper.hasRoom` (`:336`) chiama `BackupIO.availableBytes`
(`volumeAvailableCapacityForImportantUsage`) in modo sincrono da `step()`: a ogni brano arrivato, a ogni cambio di
rete, a ogni ritorno in primo piano. Il commit `f82d89f` («the spare space is read off the main actor») ha solo
reso `nonisolated` la costante: la lettura è ancora sull'attore principale. Stessa famiglia: `KeptRecord.write`
in `add`/`allowMetered`, `removeItem` della cartella in `remove` (fino a 400 MB, 40 file), `KeptRecord.exists` in
`bringIn`, e in `GuestShelf.rows(of:)` un `fileExists` per brano quando il disco cambia.

**Effetto possibile:** scatti del disco che gira mentre un'aggiunta è in corso (priorità 1: fluidità). Quella
chiave di sistema è nota per essere lenta a tratti.

**Proposta:** misurare con la Diagnostica (hitch durante un'aggiunta con il player aperto); se si vede, leggere lo
spazio fuori dall'attore principale una volta per brano e tenere il valore.

### F4 — 600 s per l'intero file, senza ripresa (bassa, da misurare)

**Dove:** `GuestSessionFetcher.init` (`App/Sources/Discover/GuestFetcher.swift:48`): `timeoutIntervalForResource =
600`; `maximumTrackBytes` = 80 MB.

**Effetto:** un file da 80 MB chiede in media ≥ 133 KB/s; sotto, il download viene tagliato mentre sta
avanzando, riparte da zero (nessun resume data) e dopo tre tentativi è «L'archivio non risponde». Per un'aggiunta,
quel disco non si completa mai, e con il sì alla rete cellulare ogni «Riprova» riscarica tutto. I brani normali
(5-15 MB) non sono toccati. Lo stallo vero è già coperto dai 60 s di `timeoutIntervalForRequest`.

**Proposta:** portare il tempo della risorsa a 30-40 minuti (o toglierlo); la ripresa con resume data solo se la
misura sul dispositivo la chiede.

### F5 — La copertina attesa dentro la fase «importing» (bassa)

**Dove:** `DiscoverKeeper.bringIn` (`:367`-`:380`) mette `.importing` e poi aspetta `savePicture`, che passa da
`DiscoverPictures.fetch`: fino a 4 attese (5+15+30+60 s) più i tempi delle richieste. Intanto la pagina dice
«Metto il disco in libreria…» e non c'è «Annulla». In `goOn` (`:310`) `savePicture` parte in un `Task` a **ogni**
`step()` finché nessun brano è arrivato: più cicli di attesa in parallelo per la stessa immagine.

**Proposta:** una fase a parte (annullabile, con il suo testo) o un solo tentativo senza attese, dato che il
secondo giro esiste già; in `goOn`, una volta per lavoro.

### F6 — Rete «a consumo» sconosciuta all'avvio (bassa)

**Dove:** `Connectivity.isMetered = false` finché non arriva il primo `NWPath`
(`App/Sources/LibraryUI/PageLookup.swift`); `DiscoverKeeper.start()` chiama `step()` subito.

**Effetto:** avvio su rete cellulare con un disco in attesa del Wi-Fi: per qualche millisecondo `goOn` vede
`isMetered == false` e fa partire il download, poi `follow()` lo ferma. Pochi kB, ma è contro la scelta
dell'utente (ADR 0053 #3). Stessa finestra per il primo brano della pagina aperta (ADR 0052 #6).

**Proposta:** stato «non ancora noto» fino al primo aggiornamento (niente parte prima), oppure — più solido — le
richieste senza consenso con `allowsExpensiveNetworkAccess = false` e `allowsConstrainedNetworkAccess = false`: è
il sistema a rifiutarle.

### F7 — Pulizia della cartella temporanea contro un brano che sta per suonare (bassa)

**Dove:** `GuestShelf.trim` / `empty` (`App/Sources/Discover/GuestShelf.swift:411`): `keptNames()` è una foto
presa prima del lavoro fuori dall'attore principale. Un tocco in quell'istante su un brano pronto e vecchio:
`fileURL` risponde, il file sparisce, `engine.load` fallisce (`PlayerModel.swift:642`) e il player resta in
pausa invece di richiedere il file.

**Proposta:** nel `catch` di `loadWindow`, per un ospite: `guests.retry(id)` e attesa (`awaitGuest`), come per un
file che iOS ha tolto.

### F8 — Un file rifiutato dall'import resta «pronto» (bassa)

**Dove:** dopo un import, un posto il cui file è fallito (coda che non si decodifica) non ha origine, quindi
`missingPlaces` lo ripropone; `goOn` lo trova `.ready` nella cartella temporanea, lo ricopia e l'import lo
rifiuta di nuovo, con un'altra voce nell'Inbox a ogni giro.

**Proposta:** a fine disco, per i posti arrivati ma non entrati, togliere il file dalla cartella temporanea
(`ready.remove` + file), così il prossimo tentativo lo riscarica.

## Note minori

- **N1** `DiscoverKeeper.read` (`:256`) cancella ogni cartella senza `record.json` leggibile: un `add()` nello
  stesso istante dell'avvio può perderla. Finestra di millisecondi, in pratica irraggiungibile.
- **N2** `GuestShelf.bring` (`:308`): un download annullato quando il file era già al suo posto non lo segna
  pronto; viene riscaricato alla prossima richiesta (o trovato al prossimo avvio). Solo traffico in più.
- **N3** Con la fonte spenta o un restore in attesa i lavori mostrano «In coda: N brani»: testo fuorviante.
- **N4** `LibraryData.albumPage`: `origins.isEmpty &&` ferma la ricerca dell'elenco brani anche per un album
  dell'utente che riceve un solo brano da Scopri (stesso titolo e artista).
- **N5** `PlayerModel.fileURL(of:)` statico usa `shared.guests`: un `PlayerModel` di test con un suo scaffale
  leggerebbe quello sbagliato.

## Da decidere (non è un difetto)

- **O1** ADR 0053 #8 esclude le ricerche online per brano e album. Restano per nome la **foto dell'artista**
  (Wikimedia) e i **testi**: per artisti di nicchia un omonimo può portare una foto sbagliata. Non ho verificato
  il percorso della foto: da guardare e decidere al gate 8.

## Controllato, senza difetti

- **Nessuna traccia di un ospite:** ascolti, valutazioni, playlist, testi, patina, volume uniforme, coda salvata
  (salvata prima della sostituzione), comando «Mi piace» di sistema; il backup dell'app copia solo database,
  audio e copertine; nessun aspetto del disco è salvato tra un avvio e l'altro.
- **`GuestShelf`:** il biglietto (`ticket`) scarta le risposte vecchie; i richiami `onArrived` / `onGone` /
  `onSettled` rientrano in `update()` senza stati incoerenti; il background task è sempre rilasciato.
- **`GuestSessionFetcher`:** annullo prima di `register`, 200 soltanto, file troppo grande, `Retry-After`; il file
  è validato anche quando il chiamante ha annullato.
- **App chiusa a metà:** la cartella è lo stato; la copia passa da `.part` e rinomina; `KeptRecord.read` rifiuta
  posti fuori dall'elenco (nessun crash all'avvio); un batch già in coda non è messo due volte.
- **Wi-Fi perso:** senza consenso `step()` ferma il download; offline non consuma i tentativi a vuoto.
- **Disco pieno:** controllo prima di scaricare e prima dell'import; copia fallita → «spazio»; errore durante
  l'import → sospeso, ripreso al ritorno.
- **Restore:** applicato all'avvio, quindi nessuna cache `owned` vecchia; un batch senza cartella è lasciato cadere.
- **Doppioni e origine:** stesso hash → doppione o ricollegamento, l'origine si aggiunge
  (`ON CONFLICT DO NOTHING`, chiave con disco e file); le righe vanno via con il brano; brano nuovo e origine
  nella stessa transazione.
- **Player:** attesa, richiesta dietro la musica, pausa / chiamata / cuffie / timer (`holdGuests`, `heldTicket`),
  brano non più sul sito, fine della chiamata con un ospite in attesa.

## Non controllato

- Comportamento reale su dispositivo (schermo bloccato tra due ospiti, velocità del sito): resta alla prova IPA #63.
- I test (`GuestTrackTests`, `TrackOriginTests`): scorsi, non analizzati.
- `DiscoverPictureCache` e `DiscoverModel` oltre le righe del diff.
