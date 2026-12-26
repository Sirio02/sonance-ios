# Fase 9: Rifinitura (piano)

**Approvato dall'utente il 26/12/2026**, con tre aggiunte sue: eliminare i brani, benvenuto che si può rivedere, via il widget. Uscita richiesta dalla SPEC 15: **«release personale stabile»**.

## Context
Tutte le sezioni dell'app ci sono e la #63 è superata. Restano i conti in sospeso: due misure al limite (memoria 191 MB su 200, blocco di 0,8 s
quando Play toglie l'audio a un'altra app), l'import grande mai provato, il primo avvio che non esiste, le sonde delle prime fasi ancora
dentro l'app. In più **eliminare i brani**, che oggi non si può, e la prova del «solco». Nessuna funzione nuova oltre a queste.

## Passi

### 9.0 Prestazioni e difetti (Opus)
- **Il log completo della #63 è letto** (`reports/slice-8.3-prova.md`): F3 è reale, la memoria sale a gradini grandi come una finestra audio, le
  uscite anomale in più sono falsi allarmi dell'attività in background di prova.
- **Memoria:** obiettivo almeno 25 MB di margine. Sospettato principale, con un indizio forte nel log: le tre finestre di audio decodificato da 60 s
  (`PCMSlotPool`, circa 21 MB l'una a 44,1 kHz), che una volta usate restano occupate. Le leve: restituire a iOS quelle non in uso, o finestre
  più corte. **Mai a scapito dello scratch:** 0 frame affamati, stessa corsa all'indietro.
- **Play sopra un'altra app** (776 ms nell'attivazione della sessione, `PlaybackEngine.play()`): spostarla fuori dall'attore principale. Resta la
  regola che solo Play la attiva (ADR 0042 #2).
- **F8:** un file rifiutato dall'importazione non si ricopia a ogni tentativo. **F3:** lo spazio libero si legge fuori
  dall'attore principale.
- **Pulizia:** via l'attività in background vuota (`MaintenanceTask`: serviva alla prova C4, chiusa l'11/12; svegliava l'app più volte al giorno), il
  widget di prova e le prove di Portachiavi condiviso e App Group. Il contatore delle uscite non si fida più di come iOS descrive l'avvio.

### 9.1 Eliminare i brani (Opus)
- **Dove:** menu del brano (liste, album, player), album intero dalla sua pagina, più brani insieme dalla lista.
- **Sempre con conferma**, che dice quanti brani e quanti MB. Non si annulla: si torna indietro solo con un backup o importando di nuovo.
- **Che cosa sparisce:** file, brano, testi, posto nelle playlist e **i suoi ascolti, anche dalle statistiche**. Album e artisti rimasti vuoti se ne vanno.
- **Se il brano sta suonando** si passa al successivo; la coda si aggiorna da sola. Un disco di Scopri eliminato si può aggiungere di nuovo.
- Base già pronta e provata nel database: `LibraryStore.deleteTrack`. Manca tutto il resto: file, coda, interfaccia.

### 9.2 Import grande (Opus)
- SPEC 19 #6, mai provato: 1.000 file senza scatti; cartella da 10.000 file sotto circa 200 MB; ripresa dopo la chiusura; nessun doppione.
- File finti creati dall'app in Avanzate, in una libreria di prova separata: **la tua non viene toccata**. Prima nel Simulatore, poi sul telefono.

### 9.3 Primo avvio, firma, guida (Sonnet, riviste da Opus)
- **Benvenuto:** al massimo 3 pagine, saltabili (importa i file, come si usa il vinile, dati online sì o no). Chi ha già una libreria non le
  vede da solo. **Da Impostazioni si rivedono quando vuoi**, senza toccare libreria e scelte già fatte.
- **Firma:** conto alla rovescia e promemoria ci sono già. Si aggiunge un avviso in Home nelle ultime 24 ore, con i passi da fare.
- **Guida** in italiano per le altre persone, ognuna con il proprio Apple ID (ADR 0006). Le credenziali le scrive solo chi installa.

### 9.4 Il solco è il brano: prova (Opus)
- La forma del volume del brano a spirale sul disco, con «adesso» leggibile. Prima due o tre immagini da guardare, poi, se ti convincono, una
  versione di prova in Avanzate con la memoria misurata. **Decidi tu**: se è no, si toglie tutto.
- Si fa dopo la 9.0: prima il margine di memoria, poi chi lo usa.

### 9.5 Chiusura
- **Accessibilità:** VoiceOver sulle parti nuove dalla 5.5 in poi (mai provate sul telefono), testo grande, i difetti piccoli del backlog che si vedono.
- **Fable, un solo uso:** revisione finale (ADR 0010). Poi correzioni, documenti e `reports/phase-9.md`.

## IPA e prove
Tre: **#64** dopo la 9.1 (memoria, Play, eliminare), **#65** dopo la 9.4 (import grande, benvenuto, solco), **#66** finale. Altre solo se trovi problemi. Per ognuna:
checklist breve, autotest e **file di log**, non solo il report.

## Fuori
Era, YouTube, Audius, playlist con regole, editor dei testi, 120 Hz (nessuno di voi ha un iPhone ProMotion). Restano nel backlog o nelle idee.

## Regole
L'approvazione vale per tutta la Fase 9: push, CI, IPA e `main` (mai forzato). Nessuna installazione, nessun costo.

## Rischi
- **Memoria:** se le finestre audio non sono la causa, la 9.0 si allunga: prima la misura, poi la correzione.
- **Attivazione della sessione fuori dall'attore principale:** tocca il percorso di Play. Test dedicati e autotest sul telefono.
- **Mac di GitHub:** le code possono fermare una slice per ore.

## Verifica
Autotest senza fallimenti; memoria a fine report sotto 175 MB; Play sopra un'altra app senza blocchi oltre 100 ms; import di 1.000 file con meno
dell'1% di frame persi; accessibilità provata con VoiceOver; revisione finale senza difetti gravi aperti.
