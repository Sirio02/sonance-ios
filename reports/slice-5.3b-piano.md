# Slice 5.3b: piano (approvato il 19/12)
Equalizzatore, dissolvenza tra i brani, aggancio del mini-vinile. **Stato al 19/12: fatto solo il punto 1**, non
ancora
compilato. Decisioni tecniche: ADR 0040.

## Contesto
La 5.3a è passata sull'iPhone (IPA #48). Audio pulito (0 frame affamati), apertura ≤ 321 ms. Resta un difetto
misurato:
nel trascinamento del mini-vinile si perdono 75 frame su 2889. Nei 22 spostamenti del log, 26 perdite su 32 cadono
nell'aggancio (20 spostamenti su 22, di solito un solo frame da 33-38 ms).

Questa slice completa il punto 5.3 della specifica (SPEC 8 e criterio 4 della SPEC 19). Decisioni dell'utente (19/12):
- la dissolvenza vale a **ogni** cambio automatico di brano, anche dentro un album; spenta di default;
- la chiusura in background nel report era manuale: nessun crash da cercare;
- doppio clic delle cuffie con «±10 secondi»: non provato, torna nella prossima checklist;
- push, CI, IPA e `main` senza chiedere **fino alla fine della 5.3b**.

Ramo: `wip/slice-5.3b`, già creato, con il commit locale che chiude la 5.3a.

## 1. Aggancio del mini-vinile (io) — scritto (commit `64a9d4f`), da compilare in CI e misurare sull'iPhone
La causa non è dimostrata. Due sospetti: le scritture in `UserDefaults` dentro l'animazione al rilascio
(`ShellModel.settleMini`, con notifica a tutti gli osservatori) e la vibrazione all'atterraggio (`snapFinished`).
- `ShellLab`: ogni frame perso nell'aggancio viene registrato con i ms passati dal rilascio, così la prossima prova
  dice se cade all'inizio o alla fine.
- `ShellModel`: posizione e bordo si salvano **dopo** l'aggancio, e subito se l'app va in background.

## 2. Equalizzatore e limitatore nel motore (audio-engineer)
Oggi l'EQ è un nodo Apple (`AVAudioUnitEQ` in `AudioGraph.swift`) e non c'è un limitatore. Sposto entrambi nel nostro
percorso di rendering, in Swift puro: si testano su Linux e il controllo del codice Release li copre già.
- `src/SonanceDSP/Sources/Equalizer.swift` (nuovo): 10 filtri per canale, le bande attuali. I coefficienti si
  calcolano
  sul main thread e passano al thread audio con una tabella doppia, come `FeedExchange`. Ogni modifica sfuma in 20 ms.
- `src/SonanceDSP/Sources/PeakLimiter.swift` (nuovo): soglia −1 dBFS, attacco immediato, rilascio graduale, **nessun
  ritardo aggiunto** allo scratch.
- `RenderState.render`: EQ e limitatore dopo il kernel e prima del gate. Con EQ spento o piatto, e fuori da una
  dissolvenza, vengono saltati: l'uscita resta identica bit per bit.
- `PlaybackEngine`: `setEQ`, `setEQPreset` e `isEQBypassed` restano; il nodo Apple sparisce.
- **Preamplificazione automatica** di default: abbassa il volume quanto il guadagno massimo, così il limitatore lavora
  di rado. Si può regolare a mano.

## 3. Schermata dell'equalizzatore (app-ui-engineer)
- `App/Sources/Player/EqualizerModel.swift` (acceso/spento, preset, 10 guadagni, preamplificazione, salvataggio) e
  `App/Sources/Settings/EqualizerView.swift`.
- 10 cursori verticali da −12 a +12 dB, interruttore, «Ripristina». Preset: Piatto, Bassi, Voce, Vinile caldo,
  Brillante; toccando un cursore diventa «Personalizzato».
- Si apre da Impostazioni → nuova sezione «Suono» e dal menu ⋯ del player (`VinylScreen.swift`).
- VoiceOver: ogni banda regolabile, con frequenza e dB letti. Con testo molto grande i cursori scorrono in
  orizzontale.

## 4. Dissolvenza nel motore (audio-engineer)
**Principio:** la dissolvenza dipende solo dalla posizione del disco. Il secondo brano è legato allo stesso piatto:
se fai scratch durante la dissolvenza i due brani si muovono insieme, e tornando indietro la dissolvenza si riavvolge.
Questo sostituisce l'idea precedente di interromperla al tocco.
- Durata F da 0 a 12 s, mai più di metà del brano più corto. Curva equal-power.
- **Cambio di brano a metà dissolvenza:** titolo, disco e coda passano al nuovo brano quando i volumi sono pari.
- `FeedExchange.swift`: `EntryDescriptor` porta i frame di dissolvenza verso il brano dopo; `plan` fornisce anche la
  finestra del secondo brano. `RenderState` ricorda se si è entrati nel brano con una dissolvenza.
- `ScratchKernel`: seconda lettura con `VariableRateReader`, anche tra 44,1 e 48 kHz. Senza dissolvenza il codice
  attuale non cambia.
- `PCMFeeder.swift`: l'inizio del brano dopo deve essere pronto F secondi prima (`refillAheadSeconds`, `isReady`).
  Se non è pronto all'inizio della dissolvenza, quel passaggio resta gapless: mai un buco.
- Il limitatore scende a −1 dBFS nei 50 ms prima della dissolvenza e poi torna fuori dal percorso.
- **Non sfumano:** avanti/indietro a mano, «Ripeti brano», «Fine del brano» del timer, fine della coda.
- Tornando prima dell'inizio di un brano avviato a mano, con la dissolvenza accesa, c'è silenzio (oggi si rientra nel
  brano precedente).
- Cambiando durata mentre un brano suona, vale subito, tranne se una dissolvenza è già in corso.
- **Aggiunte approvate il 19/12 (s28):** un salto dentro la zona di dissolvenza lascia quel passaggio gapless; i 3
  secondi di ⏮ si contano dal cambio di titolo; un push intermedio dopo i punti 2 e 3 solo per compilare (ADR 0040
  #7-#10).

## 5. Impostazione e integrazione (io)
- Impostazioni → «Suono»: cursore «Dissolvenza» 0-12 s («Spenta» a 0) e riga «Equalizzatore».
- `PlayerModel.createdEngine()` applica EQ e durata; `engineChangedTrack` riceve il nuovo brano già a F/2 secondi:
  controllo tempo, barra e schermata di blocco.
- Chiavi nuove nel backup (`App/Sources/Backup/BackupSettings.swift`). Il vecchio interruttore di prova in
  `PlaybackProbes.swift` sparisce. La Diagnostica mostra EQ, limitatore e dissolvenze eseguite.

## 6. Documenti e chiusura
ADR 0040 (EQ e limitatore nel kernel, dissolvenza legata al piatto, cambio a metà), aggiornamento di ADR 0016, 0036,
`platter-dsp.md`, `ARCHITECTURE.md`, testi italiano e inglese, `docs/checklist-5.3b.md`. Poi la skill `slice-close`.

**Ordine:** 1 e 2 in parallelo, poi 3; 4 dopo 2 (stessi file), 5 alla fine. Un'unica IPA (#49 prevista). Nessuna
installazione nuova e nessun uso di Fable.

## Fuori da questa slice
- **Normalizzazione del volume tra i brani** (SPEC 8): non ha ancora una slice, già nel backlog. Da decidere al gate
  della Fase 5.
- Piccoli difetti grafici della 5.3a e voci mancanti del player (AirPlay, velocità, condividi): restano nel backlog.

## Verifica
- **Linux:** risposta di ogni banda EQ entro 0,5 dB; piatto = identico bit per bit; limitatore mai oltre −1 dBFS;
  equal-power; risultato indipendente dalla dimensione del blocco; scratch avanti e indietro su tutta la dissolvenza
  senza salti.
- **macOS (rendering offline):** dissolvenza tra 44,1 e 48 kHz, brani cortissimi, salto dentro la dissolvenza, brano
  dopo
  non pronto, «Fine del brano»; con dissolvenza a 0 i test gapless attuali restano verdi.
- **CI:** controllo del codice Release sul percorso audio; schermate EQ (tema chiaro e scuro, testo XXXL, inglese).
- **iPhone (checklist 5.3b):** ascolto dei preset, dissolvenza a 3 e 12 s, scratch durante la dissolvenza, schermo
  bloccato, doppio clic delle cuffie, cuore sulla schermata di blocco, ≥ 30 spostamenti del mini. Diagnostica: 0 frame
  affamati, 0 callback in ritardo, e il momento esatto del frame perso nell'aggancio.

## Interfacce fissate tra i due lavori in parallelo (punti 2 e 3)
I due agenti sono stati avviati e fermati il 19/12 prima di scrivere file: vanno rilanciati da zero.
- **`EQPreset`** (SonanceAudio, valori `String`, `CaseIterable`): `flat`, `bassBoost`, `voice`, `warmVinyl`, `bright`;
  `gains: [Float]` (10 valori entro ±12), `static automaticPreamp(for:) -> Float`, `static bandFrequencies: [Double]`.
  Motore: `setEQ(gains:preamp:)`.
- **Motore (audio-engineer, solo `src/`):** con molti aggiornamenti ravvicinati dai cursori deve vincere sempre
  l'ultimo;
  coefficienti ricalcolati se cambia la frequenza; nessuna funzione matematica fuori dall'elenco permesso sul thread
  audio; limitatore con due motivi per essere attivo (EQ, dissolvenza); contatori in Diagnostica (frame limitati,
  riduzione massima).
- **Schermata (app-ui-engineer, solo `App/`, esclusi `Shell/` e `PlayerModel*`):** `EqualizerModel` passato nell'init,
  chiusura `apply(gains, preamp)`, spento o piatto = tutti zeri; salvataggio a fine trascinamento; i guadagni
  personalizzati restano provando un preset; passi da 0,5 dB; preamplificazione manuale da −12 a 0.
  Dissolvenza: `@AppStorage("sound.crossfadeSeconds")` (Double, 0). Identificatori: `eq.switch`, `eq.preset`,
  `eq.band.0`…`eq.band.9`, `eq.reset`. Screenshot da 118 in poi.
- Per entrambi: nessun compilatore Swift su questo PC, tipi espliciti, righe entro 120 caratteri, niente commit o
  push.
