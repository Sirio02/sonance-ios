# Slice 5.5 — prova sull'iPhone (IPA #53, 20/12)
**Superata a mano** («lato mio tutto a posto, anche bluetooth con cassa e nuove sezioni nel menu», checklist
`docs/checklist-5.5.md`). **Autotest: 15 voci superate, 1 non superata, 1 non misurata** su 17.

| Voce | IPA #52 | IPA #53 | Obiettivo | Esito |
|---|---|---|---|---|
| **Primo play dopo l'avvio** (dal log, 3 avvii) | 121-166 ms (n 5) | **73, 104, 104 ms** | ≤ 150 ms (ADR 0043) | ok |
| Play con il brano già pronto | max 93 ms | 82 ms nell'uso; 38, 36, 36 nell'autotest | ≤ 100 ms | ok |
| **Play di un brano nuovo, dopo una pausa** | — | **104,9 ms** (n 1) | ≤ 100 ms | **no, di 5 ms** |
| Motore audio nell'autotest | 0 affamati | 0 affamati su 50999 callback, max 0,15 ms su 2,52 | 0 | ok |
| Tocco → audio, totale | 31,9 ms | 31,9 ms (software 16,2, uscita 15,6) | ≤ 32 ms | ok, al limite |
| 60 s di scratch col dito | 0 persi su 3605 | 0 persi su 3605, 0 gesti involontari | < 1% / 0 | ok |
| Mini-vinile, simulato / col dito | — / 0 su 1186 | 0 su 1649 / 0 su 1179 | 0 | ok |
| Apertura / chiusura del player | — | p95 321 / 317 ms (n 11) | ≤ 350 ms | ok |
| Transizioni / scorrimento | — | 0 su 396 / 0 su 602 | < 1% | ok |
| Memoria nell'autotest | 169 MB | 176 MB | ≤ 200 MB | ok, in crescita (141 nella #50) |

## Lettura
- **Primo play:** scende sotto il limite in tutti e tre gli avvii. Le parti note (sessione, attesa dei dati, avvio) sono
  quasi uguali a prima; è sceso il resto, com'era previsto con il buffer corto. Tre misure sono poche per un valore medio.
- **Il 104,9 ms** non è una ripresa dalla pausa, anche se il report lo chiama così: l'autotest carica la sua coda con il
  motore fermo da 13 secondi (avvio 41 ms invece di 9, attesa dei dati 14). È lo stesso lavoro di un primo play.
- **Primo play «non misurato» nell'autotest:** in quell'avvio la musica era già partita. I valori vengono dal log.
- **Blocco e sblocco:** nel log i cinque passaggi con il player aperto, poi 12 minuti in background con 4 cambi brano
  automatici. Nessun problema riferito all'ascolto.
- **Non misurato:** i frame affamati durante blocco e sblocco, e quante volte al secondo lavora il motore in background.
  L'autotest azzera quei contatori e la checklist lo metteva dopo. Da registrare nel log (proposto per la 5.6).
- **Bluetooth:** provato con una cassa. AirPlay vero non provato.
- **Senza un obiettivo:** a riposo qualche frame lungo (113-140 ms); all'avvio 6-10 persi su circa 150.
