# Slice 5.4a — prova sull'iPhone (IPA #50, 20/12)
**Autotest: 16 voci superate su 17, nessuna non misurata.** Fuori obiettivo: il primo play dopo l'avvio.
Checklist `docs/checklist-5.4.md`: punti 3 (chiamata), 4 (cambio brano all'orecchio), 5 (VoiceOver) e 6 (Riduci movimento)
superati. Punto 2 (60 minuti) da completare. Se la coda sia tornata come prima dell'autotest non è stato riferito.

| Voce | Valore | Obiettivo | Esito |
|---|---|---|---|
| Motore audio nell'autotest | 0 frame affamati su 34399 callback, 0 in ritardo, max 0,70 ms su 21,34 | 0 | ok |
| **Primo play dopo l'avvio** | **340 ms** (n 1) | ≤ 100 ms | **no** |
| Play dalla pausa | autotest max 89 ms (n 3); con l'uso normale max 115 ms (n 4) | ≤ 100 ms | autotest ok, uno sopra |
| Dissolvenze | autotest 2 su 2; in tutto 18, 0 saltate, 0 interrotte | tutte complete | ok |
| Apertura / chiusura del player | p95 321 / 317 ms (n 11) | ≤ 350 ms | ok |
| Frame nelle transizioni | 0 su 376 | < 1% | ok |
| Frame con scratch simulato | 0 su 1023 | < 1% | ok |
| Frame in 60 s di scratch col dito | 0 su 3605, max 16,8 ms | < 1% | ok |
| Gesti involontari in 60 s di scratch | 0 (5 prese del disco) | 0 | ok |
| Tocco → audio, software | p95 16,2 ms (n 3045) | ≤ 17 ms | ok |
| Tocco → audio, totale | 31,9 ms, di cui uscita 15,6 | ≤ 32 ms | ok, al limite |
| Mini-vinile, simulato / col dito | 0 su 1650 / 0 su 1246 (30 spostamenti ciascuno) | 0 | ok |
| Scorrimento della libreria | 1 su 601 (0,17%) | < 1% | ok |
| Memoria | max 141 MB nell'autotest; 180 MB dopo un'ora di musica | ≤ 200 MB | ok, da seguire |
| Audio a schermo bloccato | 38 minuti di fila, 0 frame affamati | ≥ 60 minuti | da ripetere |

## Lettura
- **Sessione del vinile:** 0 persi su 4625, max 18,6 ms (IPA #49: 1,78%, max 433 ms). È coerente con l'ipotesi
  dell'ADR 0041: erano pause del display link contate come frame persi.
- **Latenza totale:** il margine è 0,1 ms, meno del passo dell'istogramma (0,25 ms). Rispetta il limite, ma non lo si può
  dire largo. Il buffer resta com'è.
- **60 minuti:** la chiamata è arrivata durante l'ora e l'ha divisa. Il tratto più lungo è quello dopo la chiamata. La
  ripresa dopo la chiamata funziona; per il criterio #3 serve un'ora intera senza chiamate.
- **Trascinamento nel report (5 su 1432):** totale conservato tra gli avvii, quindi contiene anche i 2 su 1395 della #49.
  Nelle due prove dell'autotest i persi sono 0.
- **Senza un obiettivo in SPEC:** avvio 7,93% di frame persi (max 196 ms), riposo 2,13% (max 135 ms).

## 5.4b — IPA #52 (20/12)
**Autotest: 16 voci superate su 17**, nessuna non misurata. Fuori obiettivo resta il primo play dopo l'avvio.

| Voce | IPA #50 | IPA #52 | Obiettivo |
|---|---|---|---|
| **Primo play dopo l'avvio** | 340, 203 ms | **129, 165, 152, 166, 121 ms** | ≤ 100 ms |
| Play dalla pausa | max 115 ms | max 93 ms (n 3) | ≤ 100 ms |
| **Audio a schermo bloccato** | 38 minuti | **74 minuti di fila, 0 frame affamati** | ≥ 60 minuti |
| Tocco → audio, totale | 31,9 ms | 31,9 ms | ≤ 32 ms |
| Scratch e spostamenti col dito | 0 persi | 0 persi su 3605 e 1186 | < 1% / 0 |
| Memoria | 141 MB | 169 MB nell'autotest, 135 dopo 74 minuti | ≤ 200 MB |

- **Schermo bloccato:** confermato dall'utente; nessuna interruzione sentita. Cambio brano e «altra app»: superati.
- **Coda dopo l'autotest:** nel log 20 brani prima e 20 dopo.
- **Primo play, dal log:** sessione 2-10 ms, attesa dei dati 0-23, avvio del motore 46-66, uscita circa 16; il resto è
  circa 35-70. Con l'app appena aperta il buffer audio è di 21 ms: accorciarlo è il tentativo della 5.5.
- **Buffer di 2,5 ms anche a schermo bloccato:** 1.797.587 callback in 74 minuti, circa 400 al secondo. Da correggere (5.5).
