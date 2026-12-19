# Slice 5.3b — prova sull'iPhone (IPA #49, 19/12)
**Superata a mano** («Test fatti, tutto ok», checklist `docs/checklist-5.3b.md`).

| Voce | Valore | Obiettivo | Esito |
|---|---|---|---|
| Motore audio | 0 frame affamati, 0 callback in ritardo, max 0,17 ms su 2,52 | 0 | ok |
| Dissolvenze (12 s) | 3 eseguite, 0 saltate, 0 interrotte | 0 saltate | ok |
| Limitatore | al lavoro su 175264 frame (circa 4 s), riduzione massima 1,1 dB, EQ spento | — | ok |
| Trascinamento del mini (n 37, 23,2 s) | 2 frame persi su 1395 (0,14%), max 34,1 ms | 0 (SPEC 12: < 1%) | quasi |
| Apertura (n 4) | max 321 ms | ≤ 350 ms | ok |
| Chiusura (n 3) | max 299 ms | ≤ 350 ms | ok |
| Transizioni | 1 frame perso su 127 (0,79%), max 25,9 ms | 0 | da seguire |
| Scorrimento | 0 su 120 | < 1% | ok (campione piccolo) |
| Avvio | 6,76% (10 su 148), max 156 ms | — | da seguire (IPA #48: 9,27%) |
| Riposo | 1,00%, max 118 ms | — | da capire |
| Sessione del vinile | 1,78% (238 su 13338), max 433 ms | < 1% durante lo scrub | da capire |
| Latenza tocco → audio | p95 16,5 ms + uscita 15,6 ms = 32,1 ms | ≤ 15 ms software, ≤ 30 ms totali | appena sopra |
| Memoria | 160 MB in riproduzione, 112 brani | ≤ ~200 MB | ok, da seguire |
| Pressing | applicazione sul main max 0,43 ms | < 16 ms | ok |

## Lettura
- **Mini-vinile:** da 75 frame persi su 2889 (2,60%, IPA #48) a 2 su 1395. Salvare la posizione solo a disco fermo ha
  tolto quasi tutto il costo dell'aggancio. I 2 rimasti sono entrambi nell'aggancio, in due spostamenti diversi.
- **Dissolvenza:** con due brani insieme il motore non ha mancato un frame, e il callback resta al 7% del buffer.
- **Cuffie con «±10 secondi»:** il doppio clic cambia brano lo stesso. All'utente va bene così: resta (ADR 0039).
- **Schermata di blocco:** iOS mostra una stella e non un cuore. Il comando è quello del «Mi piace» e l'icona la
  sceglie iOS. Confermato dall'utente: toccandola il brano riceve il «Mi piace» nell'app. La stella va bene così.
- **Uscita precedente:** «finita durante l'audio in background», sessione avviata alle 22:42:32. La checklist chiedeva di
  chiudere l'app dal multitasking; l'utente conferma di averla chiusa a mano. MetricKit: 0 diagnostici.
- **Sessione del vinile:** la finestra conta tutta la sessione, non solo lo scratch, quindi non dice se il criterio è
  rispettato. Va misurata a parte nell'autotest della 5.4, come la latenza.
