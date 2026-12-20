# Fase 5 — Player completo e mini-vinile (report per il gate)
Periodo: 2026-12-14 → 12-20 (slice 5.0-5.5, IPA #43-#53, ADR 0036-0043), senza Fable. Uscita richiesta dalla SPEC 15:
**«l'esperienza centrale è fluida»**.

**Stato: in attesa del gate.** Manca un comportamento deciso con te (vedi «Non fatto»).

## Cosa c'è
- **Player** (5.0, 5.1, 5.5): coda, shuffle, ripetizione, disco del colore della copertina; menu con album, artista, info e
  condivisione; AirPlay.
- **Mini-vinile** (5.2): spostabile ovunque senza muovere le liste, azioni rapide, Barra classica.
- **Ascolto** (5.3): «Mi piace», schermata di blocco, sleep timer, equalizzatore, limitatore, dissolvenza 0-12 s.
- **Misure** (5.4): autotest nell'app e controllo di accessibilità nella CI.

## Criteri (SPEC 19) — iPhone 15, 60 Hz, 112 brani
| # | Prova | Esito |
|---|---|---|
| 1 Scratch | un giro = 1,8 s, inversioni e rilascio senza clic: test; 0 gesti involontari in 60 s; tocco → audio 31,9 ms | **superato** con il limite di 32 ms per i 60 Hz (ADR 0017), non con i 30 della SPEC |
| 2 Vinile | angolo legato alla posizione: test; 0 frame persi su 3605 in 60 s di scratch | **superato a 60 Hz**; 120 Hz non provabile su questo iPhone |
| 3 Background | 74 minuti di fila a schermo bloccato, 0 frame affamati (#52); comandi e ripresa dopo una chiamata | **superato** |
| 4 Gapless e dissolvenza | test al campione su lossless e AAC, cambio 44,1/48 kHz, picchi sotto −1 dBFS; ascolto ok | **superato**; MP3 reali non provati |
| 12 Accessibilità | VoiceOver e Riduci movimento provati (#50), controllo in CI | **superato**; le voci nuove della 5.5 non provate con VoiceOver |
| 15 Mini-vinile | apertura 321 ms, 0 frame persi su 1179 col dito, Barra classica | **superato**; rotazione non applicabile (app solo verticale) |

**Play → suono (SPEC 12):** primo play 73-104 ms (limite 150, ADR 0043). Un play con brano nuovo a motore fermo: 104,9 ms
su 100, **non superato di 5 ms**. Dettagli in `reports/slice-5.5-prova.md`.

## Non fatto, trovato chiudendo la fase
- **Scratch a disco in pausa:** deciso con te il 6/12 (ADR 0026 #4) e assegnato alla Fase 5, **manca**. Nel codice, con
  il brano in pausa il disco non segue la mano e non suona. Le prove dello scratch erano tutte con la musica accesa.
- **Previsti dalla SPEC 7, mai fatti né rimandati:** il braccio del giradischi nel player; i comandi per freno, avviamento e
  slip mode in Impostazioni → Giradischi (il motore li ha già). Vibrazioni durante lo scratch: `docs/DESIGN.md` sceglie «nessuna».
- **Gapless degli MP3:** mai provato con file reali (i tuoi sono M4A); il limite è scritto in `docs/design/platter-dsp.md`.
- **Rimandati alla Fase 7:** velocità, volume uniforme tra i brani. Ritocchi minori in `docs/BACKLOG.md`.
- **Rischi:** memoria a 176 MB su 200 con soli 112 brani; latenza dello scratch con 0,1 ms di margine.

## Decisioni per il gate
**Risposta del 20/12: tutte le proposte confermate**, idee comprese (I-17 sì, I-18 e I-19 no) e piano della Fase 6.
1. **Chiudere la fase?** Proposta: prima una slice breve, la **5.6**: scratch a disco in pausa, contatori audio in background nel
   log, etichetta corretta nell'autotest. Poi il gate.
2. **I 5 ms in più del play con brano nuovo:** proposta: accettarli, senza cambiare il limite.
3. **Braccio nel player:** proposta: no. Il disco occupa tutta la larghezza e il braccio coprirebbe la zona dello scratch.
4. **Freno, avviamento, slip mode:** proposta: Fase 7, con le altre impostazioni.
5. **Idee in sospeso:** proposta: I-04 «Solco chiuso» in Fase 7; I-02 «Fader di taglio» e I-03 «Aptica del solco» scartate;
   I-01 «Il solco è il brano» da rivedere in Fase 9.
6. **Report via cavo:** proposta: no, richiede un'installazione e incollare il report funziona.

## Idee nuove (al massimo 3, da approvare o scartare)
- **I-17 Testo sotto la puntina:** nel karaoke il disco resta visibile; con lo scratch il testo torna indietro e avanti.
- **I-18 Retro di copertina:** un tocco sulla copertina dell'album la gira e mostra la tracklist, compresi i brani mancanti.
- **I-19 Da completare:** in Libreria, un filtro con gli album a cui mancano uno o due brani.

Proposta: I-17 sì (costa poco, il testo segue già la posizione), I-18 e I-19 no per ora.

## Piano proposto per la Fase 6 — Metadati e karaoke («album e artisti ricchi, karaoke che regge»)
- **6.0 Fonti e misure:** termini di Deezer letti prima di usarlo, altrimenti Wikimedia o immagine generata;
  conferme di «Da rivedere» nel conteggio del riconoscimento.
- **6.1 Album:** tracklist da MusicBrainz, brani mancanti disabilitati con il motivo, contatore «7/12 in libreria» (#7).
- **6.2 Artisti:** immagine con attribuzione, pagina artista, cache su disco.
- **6.3 Testi:** LRCLIB, lettura dei testi sincronizzati, testo semplice, strumentale, nessun testo, offline.
- **6.4 Karaoke:** riga attiva, tocco = salto, offset per brano, schermo intero (#8).
- **6.5 Prova e gate:** criteri #7 e #8 sull'iPhone, `reports/phase-6.md`.

Nessuna installazione prevista. Niente Fable (ADR 0010).
