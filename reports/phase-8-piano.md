# Fase 8: «Scopri», musica libera e di nicchia (piano)

**Approvato dall'utente il 24/12/2026.** Decisioni: ADR 0051.

## Context
La Fase 7 è chiusa (IPA #62, `main` aggiornato). Per la Fase 8 la specifica prevedeva YouTube (SPEC 11). Rilette le regole ufficiali, **l'utente ha scelto di
lasciare YouTube fuori**: suonerebbe solo in un video visibile, senza vinile. «Scopri» diventa il posto dove trovare **dischi di nicchia che
gli altri player non hanno**, ascoltarli sul vinile e, se piacciono, tenerli in libreria.

**Fonte: Internet Archive, etichette indipendenti («netlabel»).** Prove fatte oggi:
- **61.667 pubblicazioni** con licenza Creative Commons; per esempio 1.461 hip-hop, 1.510 jazz, 14.604 ambient, 5.020 techno, 3.812 rock.
- 18 schede su 20 hanno MP3 originali, quasi sempre con titolo e artista già scritti e una copertina.
- Un brano pesa circa 10 MB. Nessuna chiave, nessun costo.
- I più scaricati sono spesso gli stessi in tutti i generi e ci sono anche raccolte enormi, podcast e scherzi: **serve una selezione nostra**.

**Fuori:** YouTube (anche il link), Audius (nel backlog), Jamendo (vieta l'uso offline), i 78 giri del Great 78 Project (nessuna licenza).

## Cosa vedrai
- **Pesca un disco:** un tocco e ne esce uno a caso, con la copertina e il colore del suo vinile. Si può limitare a un genere.
- **Scaffali per genere** e **ricerca** per artista, titolo o genere.
- **Pagina del disco:** copertina, brani, durata, autore, licenza e link alla scheda originale.
- **Ascolta:** il brano si scarica e suona **sul disco**, con scratch ed equalizzatore. È un ospite: non entra in statistiche, playlist o backup.
- **Aggiungi alla libreria:** scarica tutto l'album, che da lì è tuo come gli altri. Autore e licenza restano visibili.
- **Rete cellulare:** prima di scaricare un album chiede conferma e mostra i MB. Un interruttore in Impostazioni spegne la fonte.

## Passi

### Prima del `/clear`: salvare tutto nel repo (fatto il 24/12)
1. `reports/phase-8-piano.md`: questo piano. ADR 0051: «Scopri» = Internet Archive con licenza CC, niente YouTube (sostituisce la SPEC 11 e il
   criterio 19 #10), con i motivi e le regole lette il 24/12.
2. `docs/API_NOTES.md` e `docs/DATA_SOURCES.md`: indirizzi, formati, limiti e termini verificati. `docs/BACKLOG.md`: Audius; **pagine di
   benvenuto al primo avvio** (SPEC 6), che nell'app non ci sono ancora: Fase 9.
3. `docs/STATE.md`, commit, controllo privacy, push, skill `handoff`.

### 8.0 Fondamenta (senza interfaccia)
- **Subito, prima del codice:** lettura dei termini attuali di archive.org nel browser. Se vietano questo uso mi fermo e te lo dico.
- **Provider** in `src/SonanceServices` accanto agli altri: ricerca, scheda, scelta dei file. Usa `ProviderQueue` (1 richiesta al secondo),
  `ResponseCache` e lo `User-Agent` già esistenti.
- **Regole pure** in `src/SonanceCore/Sources/Discover/`, con test su Linux: licenza CC valida; scarto di podcast, raccolte enormi, schede senza MP3,
  titoli o autore; un solo formato per brano; pesca casuale che non premia sempre i più scaricati.
- **Memoria:** l'autotest legge il massimo registrato da iOS e scrive il valore di ogni passo (`SelfTestModel.noteMemory`,
  `DiagnosticsCenter.physFootprint`), per capire l'oscillazione di 30-40 MB.

### 8.1 La sezione «Scopri»
- `App/Sources/Discover/` al posto di `PlaceholderTab` in `ShellRoot.swift`: pesca, scaffali, ricerca, pagina del disco.
- Stati vuoto, caricamento, errore e offline; testo grande, VoiceOver, inglese. Miniature con il downsampling di `CoverImage`.

### 8.2 Ascolto sul disco
- **Brani ospiti:** `TrackRow` con ID negativo e file in una cartella temporanea, risolti in `PlayerModel.fileURL(of:)`. Coda, disco e motore restano
  quelli di oggi.
- **Nessuna traccia:** per gli ospiti niente ascolti, mi piace, playlist, testi, segni del tempo, volume uniforme e ripristino della coda. Un solo
  controllo comune, con un test per ognuno di questi punti.
- **Scaricamento:** prima il brano toccato, poi il successivo; avanzamento sul disco; spazio temporaneo con un limite, visibile in Impostazioni → Spazio.

### 8.3 Aggiungi alla libreria
- Nuovo `ImportSource` di tipo `discover` che passa dall'importazione esistente (`Importer.process`): doppioni, controllo e impronta già fatti.
- Copertina presa dalla scheda quando manca nei file, con il suo pressing (`Importer.saveCover`, `ImportWorker.palette`).
- **Migrazione 16:** provenienza, autore e licenza del brano, comprese nel backup e mostrate in Info brano e nella pagina dell'album.
- Scaricamento che riprende dopo un'interruzione; «già in libreria» sui dischi che hai. Internet Archive in Fonti e licenze.

### Consegna
Revisione, CI completa, controllo delle schermate, **una sola IPA (#63)** con checklist e autotest. Una #64 solo se trovi problemi. Poi gate 8.

## Modelli
- **Opus:** dati, player, disco e revisioni delle slice.
- **Sonnet per le pagine della 8.1**, riviste da Opus: è il confronto che al gate 7 mancava. Se i difetti sono troppi, la riscrittura passa a Opus.
- **Fable, un solo uso:** revisione finale della 8.2 e della 8.3 insieme. È il punto dove un errore costa di più: player, database e backup.
  Annotato in `docs/STATE.md`.
- **Al gate 8** stessa analisi con numeri e proposta per la Fase 9.

## Regole
L'approvazione vale per tutta la Fase 8: permesso per **push, CI, IPA e `main`** (mai forzato) e per le richieste a archive.org. Nessuna chiave, nessuna installazione, nessun costo. A Internet Archive arrivano solo il testo cercato, il genere e l'ID del disco.
Prima della #63 serve un backup dell'app.

**Rischi:**
- **Termini del sito:** la copia del 2014 parla di «studio e ricerca». Ti resta l'incertezza che hai accettato, salvo quanto leggo nella 8.0.
- **Velocità:** l'Archivio a volte è lento e il primo suono arriva dopo lo scaricamento del brano. La misuro nella 8.0 e lì fisso il limite.

## Verifica
- **Test:** regole e provider su Linux con risposte registrate e nomi inventati; migrazione 16; ospiti senza tracce; importazione doppia = zero doppioni.
- **CI:** nuove schermate di Scopri (chiaro, scuro, testo grande, inglese, offline) e build Release con il controllo del percorso audio.
- **Sull'iPhone (#63):** pesco un disco, lo ascolto con lo scratch, lo aggiungo, chiudo e riapro. L'ospite non è in statistiche né in coda; l'album
  aggiunto ha copertina, autore e licenza, anche dopo un ripristino dal backup.
- **Autotest** senza fallimenti, con il picco di memoria vero sotto i 200 MB.
