# Fase 4 — Libreria (chiusura)

Periodo: 2026-12-08 → 12-13 (slice 4.0-4.5f, IPA #28-#42), senza Fable; gate senza Fable (ADR 0010). Uscita richiesta dalla SPEC 15: **«importo i miei file
e li vedo giusti»**.

## Cosa c'è
- **Database** (4.0-4.1, ADR 0029): SQLite di sistema con migrazioni (oggi v5) e ricerca a testo pieno; con
  10.000 brani sintetici la ricerca sta sotto 1 ms e una pagina della lista in circa 1 ms.
- **Import** (4.2, ADR 0030): cartella (anche SMB), file scelti, «Condividi», cartella Documenti via cavo, Inbox
  con il motivo. Niente duplicati, ripresa dopo la chiusura forzata, pausa in background.
- **Riconoscimento** (4.3, 4.5b-e; ADR 0031, 0034): nome del file → MusicBrainz con iTunes come testimone; i
  dubbi vanno in «Da rivedere». Poi copertine dal Cover Art Archive, ripresa automatica, ID MusicBrainz e ISRC
  letti dai tag, arricchimento dei brani già taggati, tenuta con MusicBrainz sovraccarico, ospiti «(feat. …)»
  come artisti ospiti; correzione a mano in «Da rivedere».
- **Libreria** (4.4, ADR 0032): Home, Libreria (brani, album, artisti), pagine album e artista, ricerca, indice
  A–Z, copertine.
- **Backup e ripristino** (4.5, ADR 0033): cartella con database, copertine e, se vuoi, l'audio; il ripristino si
  applica all'avvio successivo. **Provato sul telefono (IPA #42):** backup con audio sulla cartella del PC,
  cancellazione, reinstallazione e ripristino: libreria tornata giusta (utente).

## Criteri (SPEC 19)
- **#5 Parser:** sul corpus sintetico (1036 nomi inventati) le soglie sono superate. Sul corpus reale (91 nomi):
  **79%** (prima 66%), **NON SUPERATO** (soglia 95%).
- **#5 Precisione sopra 0.85:** **1 errore su 56** automatici (≈ 98%, soglia 99%); quell'uno è il brano giusto
  accreditato col vecchio nome d'arte dell'artista. Errori di brano: 0.
- **Riconoscimento sul telefono (90 file):** **62% automatico**, 13% da verificare, 24% Inbox; 9,7 s/brano con
  MusicBrainz che rifiutava il 53% delle richieste; 41 copertine. Dei 34 «da rivedere», secondo l'utente **la
  maggior parte** ha già il candidato giusto in cima (i restanti sono soprattutto cover e live): risultato finale
  stimato **oltre l'80%** dei brani giusti con al più un tocco (55 automatici giusti + più di 17 su 90).
- **Quarta prova (IPA #42, 40 file nuovi):** tutti riconosciuti giusti tranne i nomi «particolari», davvero non
  riconoscibili, che l'utente corregge a mano (utente).
- **#6 Import:** 1227 file/min, zero duplicati, ripresa e Inbox provati sul telefono con 90 file. 1.000 file senza
  scatti e 10.000 file sotto ~200 MB: **non provati con file reali** (solo il database con 10.000 brani sintetici).
- **#14 Pressing:** palette calcolata una volta e salvata, verificata dai test.

## Gate: ADR 0035 (ricalibra la SPEC 19 #5)
- **Il 95% del parser sui nomi reali non si raggiunge a regole** (nomi senza separatore, troncati a 60 caratteri,
  senza artista); altre regole porterebbero più errori che recuperi. La libreria reale è ~100 file, non 500.
- **#5a** parser ≥ 95% sul corpus sintetico (1036 nomi): **superato**, resta controllo in CI.
- **#5b** risultato finale sul corpus reale ≥ 80% dei brani giusti in automatico o con un tocco: **superato**
  (stima della terza prova, confermata dalla quarta).
- **#5c** precisione sopra 0.85 ≥ 99%; giusto anche il brano giusto accreditato con un vecchio nome dello stesso
  artista; sotto 100 casi vale «0 registrazioni sbagliate»: **superato** (0 su 56).
- Il parser sui nomi reali (79%) resta nel report come diagnosi, non come soglia.

**Esito: Fase 4 superata (gate 12-13, utente)** — ADR 0035 accettato; piano della Fase 5 approvato; I-14..I-16
non scelte, scartate.

## Debiti e rischi portati avanti
- Le voci rinviate per fase sono in `docs/BACKLOG.md`. Per la Fase 5: blocco al primo play, mini-vinile che copre
  titoli e righe, contrasto di due bottoni.
- **Riconoscimento:** tasso di riconoscimento reale e tasso di arricchimento NON CONFERMATI. I nomi dei tag di
  Picard sono verificati sul codice di Picard, non su file reali.
- **Firma:** scadenza del profilo mai osservata direttamente (C4 chiuso con il rinnovo).
- **#6 Import:** 1.000 file senza scatti e 10.000 file sotto ~200 MB non provati con file reali: in Fase 9.
- Conteggio esatto del risultato finale: la condivisione del corpus deve registrare le conferme in «Da rivedere»
  (Fase 6).

## Idea Lab (≤ 3 idee nuove, da approvare o scartare)
- **I-14 Prima puntina:** il primo ascolto di un album appena arricchito mostra per un attimo la copertina
  «stampata» sull'etichetta.
- **I-15 Scaffale dei dubbi:** in Home, un solo gesto per rivedere tre brani alla volta mentre la musica suona.
- **I-16 Cartella come lato:** un album senza tag diviso in due cartelle diventa «Lato A / Lato B».

## Piano della Fase 5 (approvato) — Player completo e mini-vinile («l'esperienza centrale è fluida»)
- **5.0** Coda di riproduzione al posto del ponte `LibraryPlayback`; player di prodotto attorno al disco.
- **5.1** Vinile + scratch nel player vero, pressing dalla copertina, splash animato.
- **5.2** Mini-vinile di prodotto (non copre titoli e righe), transizione condivisa ≤ 350 ms.
- **5.3** Lock screen e comandi remoti, gapless, crossfade, EQ, sleep timer.
- **5.4** Misure SPEC 19 #1-#4, #12, #15 con la Diagnostica; report di fase.
