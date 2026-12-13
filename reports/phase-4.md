# Fase 4 — Libreria (chiusura) · BOZZA

**BOZZA (12-13):** numeri della terza prova sul telefono (IPA #40, 90 file reali, `reports/slice-4.5-prova.md`).
Manca il resto di `docs/checklist-4.5.md` (backup e ripristino). Gate dopo, senza Fable (ADR 0010).

Periodo: 2026-12-08 → 12-13 (slice 4.0-4.5e), senza Fable. Uscita richiesta dalla SPEC 15: **«importo i miei file
e li vedo giusti»**.

## Cosa c'è
- **Database** (4.0-4.1, ADR 0029): SQLite di sistema con migrazioni (oggi v5) e ricerca a testo pieno; con
  10.000 brani sintetici la ricerca sta sotto 1 ms e una pagina della lista in circa 1 ms.
- **Import** (4.2, ADR 0030): cartella (anche SMB), file scelti, «Condividi», cartella Documenti via cavo, Inbox
  con il motivo. Niente duplicati, ripresa dopo la chiusura forzata, pausa in background.
- **Riconoscimento** (4.3, 4.5b-e; ADR 0031, 0034): nome del file → MusicBrainz con iTunes come testimone; i
  dubbi vanno in «Da rivedere». Poi copertine dal Cover Art Archive, ripresa automatica, ID MusicBrainz e ISRC
  letti dai tag, arricchimento dei brani già taggati, tenuta con MusicBrainz sovraccarico, ospiti «(feat. …)»
  come artisti ospiti.
- **Libreria** (4.4, ADR 0032): Home, Libreria (brani, album, artisti), pagine album e artista, ricerca, indice
  A–Z, copertine.
- **Backup e ripristino** (4.5, ADR 0033): cartella con database, copertine e, se vuoi, l'audio; il ripristino si
  applica all'avvio successivo.

## Criteri (SPEC 19)
- **#5 Parser:** sul corpus sintetico (1036 nomi inventati) le soglie sono superate. Sul corpus reale (91 nomi):
  **79%** (prima 66%), **NON SUPERATO** (soglia 95%).
- **#5 Precisione sopra 0.85:** **1 errore su 56** automatici (≈ 98%, soglia 99%); quell'uno è il brano giusto
  accreditato col vecchio nome d'arte dell'artista. Errori di brano: 0.
- **Riconoscimento sul telefono (90 file):** **62% automatico**, 13% da verificare, 24% Inbox; 9,7 s/brano con
  MusicBrainz che rifiutava il 53% delle richieste; 41 copertine. Dei 34 «da rivedere», secondo l'utente **la
  maggior parte** ha già il candidato giusto in cima (i restanti sono soprattutto cover e live): risultato finale
  stimato **oltre l'80%** dei brani giusti con al più un tocco (55 automatici giusti + più di 17 su 90).
- **#6 Import:** 1227 file/min, zero duplicati, ripresa e Inbox provati sul telefono con 90 file. 1.000 file senza
  scatti e 10.000 file sotto ~200 MB: **non provati con file reali** (solo il database con 10.000 brani sintetici).
- **#14 Pressing:** palette calcolata una volta e salvata, verificata dai test.

## Proposta per il gate
- **Il 95% del parser non si raggiunge a regole** su questi nomi: senza separatore, troncati a 60 caratteri,
  senza artista. Altre regole porterebbero più errori che recuperi.
- **Misura proposta** (ADR che ricalibra la SPEC 19 #5): il risultato finale del riconoscimento, cioè la quota di
  brani che finiscono con titolo e artista giusti (automatici corretti + confermati in «Da rivedere»). La
  precisione sopra 0.85 resta ≥ 99%.
- Con questa misura la Fase 4 supera la soglia proposta (≥ 80% dei brani giusti con al più un tocco; numero
  esatto alla prossima prova, contando in «Da rivedere» le conferme e le correzioni a mano).
- Precisione: proposta di contare giusto un brano giusto con un nome d'arte precedente dello stesso artista (alias
  MusicBrainz), oppure di accettare 98% su un campione di 56.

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
