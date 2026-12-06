# Slice 2.3 — CI completa (6 dic 2026)

Branch `wip/slice-2.3`, decisioni in ADR 0023. Le prove vengono dalle esecuzioni di GitHub Actions citate per
numero. Sul dispositivo (6 dic): build 19 installata sopra la build 11. Ascolto e scratch come prima, a orecchio
dell'utente. Il log mostra riproduzione e vinile senza errori del motore e 4/4 posti conservati
nell'aggiornamento.

| Punto (ADR 0020) | Esito |
|---|---|
| Unit test dell'app | `SonanceTests` (bundle, tab, privacy del report Diagnostica) verdi a ogni push sul Simulator iPhone 17 Pro, iOS 26 |
| Smoke XCUITest con screenshot | `SonanceUITests` verde su dispatch (run 47646787214 e, dopo la review, 47648373263): 3 screenshot (Home, Impostazioni, player). Controllati: solo dati sintetici |
| **C2, codice compilato del render** | **controllo attivo a ogni push e prima di ogni IPA**. La prima esecuzione ha trovato problemi veri, ora corretti (sotto) |
| Numero di build dal run | build IPA = numero di esecuzione di Build IPA: build 18, poi **build 19** dopo la review (`Sonance-unsigned-ipa-b19`, 0,8 MB) |
| Controllo dati personali | percorsi, email, UDID, termini privati (secret `PRIVATE_TERMS`) nei file, nei nomi dei file e nella storia dei commit: 0 risultati |
| `reports/ci-budget.md` | scritto. Mediana push→verde 6,4 min con la CI completa: soglia dei 15 min lontana |
| `@_noLocks` (audio.md) | **scartato**: rifiuta ogni chiamata a funzioni fuori dal modulo, anche in Debug |

**C2 nel dettaglio**
- Lo script disassembla l'app Release per iPhone e parte da `sonance_render_entry` e dalla closure del render.
  Segue ogni chiamata, comprese quelle condizionali e i salti in coda, e fallisce su:
  - retain/release e allocazioni;
  - lock e messaggi Objective-C;
  - chiamate indirette;
  - qualsiasi chiamata esterna fuori dalla lista ammessa (`mach_absolute_time`, `memcpy`, `memmove`, `memset`,
    `bzero`).
- Prima esecuzione, run 47643893339 (fallita, come doveva):
  - 11 coppie retain/release nel render, una per ogni uso di un riferimento `unowned(unsafe)`;
  - l'aiutante CoreAudio `UnsafeMutableAudioBufferListPointer` non inlinato, con coroutine e 5 chiamate
    indirette.
  Il Diagnostico sul telefono non poteva vederli: costano poco, ma violano le regole del render.
- Correzione: riferimenti `Unmanaged` usati con `_withUnsafeGuaranteedRef`, e `AudioBufferList` letto con
  l'aritmetica dei puntatori. Risultato: 26 funzioni raggiunte, 0 problemi.
- Eccezione accettata: il thunk del blocco ObjC, generato dal compilatore, fa 1 retain/release per callback
  sul contesto della closure. È un'operazione atomica senza lock, senza allocazione e senza contesa. Il
  controllo ne ammette al massimo una.
- Prove negative: oltre alla prima esecuzione reale, 5 listati di prova (retain, chiamata indiretta, chiamata
  esterna sconosciuta, salto in coda indiretto, ramo condizionale verso una funzione con retain) falliscono a
  ogni esecuzione.

**Review** (`/code-review` + checklist): 10 osservazioni, 5 importanti. Riguardavano i buchi del controllo C2
(lista ammessa, `br`, rami condizionali, closure e thunk obbligatori) e due del controllo privacy (nomi dei file
binari, accenti su PowerShell 5.1). Tutte corrette.

**Chiusura:** secret `PRIVATE_TERMS` impostato con 4 termini (CI: 4 caricati, 0 risultati). Secret scanning e
Push protection risultano attivi sul repo. Branch unito in `main` il 6 dic.
