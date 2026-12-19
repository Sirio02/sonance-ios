# Slice 5.3a — prova sull'iPhone (IPA #48, 19/12)
**Superata a mano** («Test superati», checklist `docs/checklist-5.3a.md`).

| Voce | Valore | Obiettivo | Esito |
|---|---|---|---|
| Apertura (n 5) | max 321 ms | ≤ 350 ms | ok |
| Chiusura (n 5) | max 300 ms | ≤ 350 ms | ok |
| Transizioni | 0 frame persi su 180 | 0 | ok |
| Trascinamento del mini (n 55, 48,2 s) | 75 frame persi su 2889 (2,60%), max 44,7 ms | 0 | **no** |
| Scorrimento | 0,78%, max 99 ms | < 1% | ok |
| Avvio | 9,27% (29 su 313), max 214 ms | — | da seguire (IPA #47: 5,73%) |
| Riposo | 1,06%, max 146 ms | — | da capire |
| Motore audio | 0 frame affamati, 0 callback in ritardo, max 0,25 ms | 0 | ok |
| Pressing | applicazione sul main max 0,28 ms | < 16 ms | ok |
| Libreria | schema v6 (migrazione dei «Mi piace» riuscita), 112 brani | — | ok |

## Lettura
- **Trascinamento:** stavolta il campione basta. Nei 22 spostamenti visibili nel log i frame persi sono 32: 26
  nell'aggancio (in 20 spostamenti su 22, quasi sempre uno solo da 33-38 ms) e 6 sotto il dito (in 4 spostamenti). Un
  costo così regolare ha una causa fissa nel codice del rilascio o dell'atterraggio, ancora da individuare.
- **Uscita precedente:** l'app risulta finita durante l'audio in background (sessione iniziata alle 2:44, IPA #48).
  Il report non distingue tra crash, memoria e chiusura dal multitasking; MetricKit non ha diagnostici. L'ha chiusa
  l'utente a mano: nessun problema.
- **Non detto dalla prova:** se iOS mostra «Mi piace» sulla schermata di blocco e cosa fa il doppio clic delle cuffie
  con «±10 secondi» (ADR 0039, NON CONFERMATO; il doppio clic non è
  stato provato). Vanno nella checklist 5.3b.
