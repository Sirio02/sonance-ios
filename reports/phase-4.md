# Fase 4 — Libreria (chiusura) · BOZZA

**BOZZA (12-12):** i numeri segnati «da misurare» arrivano dalla prova dell'IPA #38 sul telefono
(`docs/checklist-4.5.md`, A-G). Gate da fare dopo, senza Fable (ADR 0010).

Periodo: 2026-12-08 → 12-12 (slice 4.0-4.5c), senza Fable. Uscita richiesta dalla SPEC 15: **«importo i miei file
e li vedo giusti»**.

## Cosa c'è
- **Database** (4.0-4.1, ADR 0029): SQLite di sistema con migrazioni (oggi v5) e ricerca a testo pieno; con
  10.000 brani sintetici la ricerca sta sotto 1 ms e una pagina della lista in circa 1 ms.
- **Import** (4.2, ADR 0030): cartella (anche SMB), file scelti, «Condividi», cartella Documenti via cavo, Inbox
  con il motivo. Niente duplicati, ripresa dopo la chiusura forzata, pausa in background.
- **Riconoscimento** (4.3, 4.5b, 4.5c; ADR 0031, 0034): nome del file → MusicBrainz con iTunes come testimone; i
  dubbi vanno in «Da rivedere». Poi copertine dal Cover Art Archive, ripresa automatica, ID MusicBrainz e ISRC
  letti dai tag, arricchimento dei brani già taggati.
- **Libreria** (4.4, ADR 0032): Home, Libreria (brani, album, artisti), pagine album e artista, ricerca, indice
  A–Z, copertine.
- **Backup e ripristino** (4.5, ADR 0033): cartella con database, copertine e, se vuoi, l'audio; il ripristino si
  applica all'avvio successivo.

## Criteri (SPEC 19)
- **#5 Parser:** sul corpus sintetico (1036 nomi inventati) le soglie sono superate. Sul corpus reale (91 nomi) la
  prima misura era 66%; la nuova misura con le regole della 4.5b è **da misurare** (stima ≈ 79%). Precisione sopra
  0.85: **da misurare** (2 abbinamenti automatici sbagliati nella prima prova).
- **#6 Import:** zero duplicati, ripresa e Inbox provati sul telefono con 91 file. 1.000 file senza scatti e
  10.000 file sotto ~200 MB: **non provati con file reali** (solo il database con 10.000 brani sintetici).
- **#14 Pressing:** palette calcolata una volta e salvata, verificata dai test.

## Proposta per il gate
- **Il 95% del parser non si raggiunge a regole** su questi nomi: senza separatore, troncati a 60 caratteri,
  senza artista. Altre regole porterebbero più errori che recuperi.
- **Misura proposta** (ADR che ricalibra la SPEC 19 #5): il risultato finale del riconoscimento, cioè la quota di
  brani che finiscono con titolo e artista giusti (automatici corretti + confermati in «Da rivedere»). La
  precisione sopra 0.85 resta ≥ 99%.
- Se gli abbinamenti automatici sbagliati restano dopo la nuova misura: decidere fra una correzione del punteggio
  e un falso negativo della misura.

## Debiti e rischi portati avanti
- Le voci rinviate per fase sono in `docs/BACKLOG.md`. Per la Fase 5: blocco al primo play, mini-vinile che copre
  titoli e righe, contrasto di due bottoni.
- **Riconoscimento:** tasso di riconoscimento reale e tasso di arricchimento NON CONFERMATI. I nomi dei tag di
  Picard sono verificati sul codice di Picard, non su file reali.
- **Firma:** scadenza del profilo mai osservata direttamente (C4 chiuso con il rinnovo).

## Idea Lab (≤ 3 idee nuove, da approvare o scartare)
- **I-14 Prima puntina:** il primo ascolto di un album appena arricchito mostra per un attimo la copertina
  «stampata» sull'etichetta.
- **I-15 Scaffale dei dubbi:** in Home, un solo gesto per rivedere tre brani alla volta mentre la musica suona.
- **I-16 Cartella come lato:** un album senza tag diviso in due cartelle diventa «Lato A / Lato B».

## Piano proposto per la Fase 5 — Player completo e mini-vinile («l'esperienza centrale è fluida»)
- **5.0** Coda di riproduzione al posto del ponte `LibraryPlayback`; player di prodotto attorno al disco.
- **5.1** Vinile + scratch nel player vero, pressing dalla copertina, splash animato.
- **5.2** Mini-vinile di prodotto (non copre titoli e righe), transizione condivisa ≤ 350 ms.
- **5.3** Lock screen e comandi remoti, gapless, crossfade, EQ, sleep timer.
- **5.4** Misure SPEC 19 #1-#4, #12, #15 con la Diagnostica; report di fase.
