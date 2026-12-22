# Slice 6.3-6.4 — testi e karaoke, prova sull'iPhone (IPA #57, 22/12)
**Autotest: 20 voci superate, 0 non superate, 1 non misurata** su 21. Checklist `docs/checklist-6.4.md`: tutto ok, con due
richieste (sotto). La slice è **passata**.

| Voce | IPA #54 | IPA #57 | Obiettivo |
|---|---|---|---|
| **Karaoke, riga attiva** | — | max 25,0 ms (n 8) | ≤ 150 ms |
| **Karaoke, tocco su una riga** | — | max 31,6 ms (n 5) | ≤ 100 ms |
| Primo play dopo l'avvio | 103 ms | 116,3 ms (n 1) | ≤ 150 ms |
| Play dalla pausa | max 37 ms | max 36,4 ms (n 3) | ≤ 100 ms |
| Tocco → audio, totale | 32,1 ms | **31,9 ms** (software 16,2) | ≤ 32 ms |
| Scratch a disco in pausa | 1,72 s su 1,72 | 1,72 s su 1,72, risveglio 12 ms | segue la mano |
| Motore audio | 0 affamati | 0 affamati su 59468, max 0,15 ms su 2,49 | 0 |
| Apertura / chiusura del player | p95 320 / 317 ms | p95 321 / 328 ms (n 11) | ≤ 350 ms |
| Transizioni / scorrimento / scratch col dito | 0 persi | 0 su 396 / 0 su 601 / 0 su 3605 | < 1% |
| Mini-vinile, simulato / col dito | 0 persi | 0 su 1649 / 0 su 1121 | 0 |
| Memoria | 169 MB | 143 MB | ≤ 200 MB |

I 167 ms del primo play visti sulla #56 non si sono ripetuti. Non misurato: il play di un brano nuovo (era il primo play).

## Richieste
1. **Evidenziare la riga intera.** Il riempimento progressivo era una stima e nelle canzoni veloci non seguiva la voce.
2. **Due brani noti senza testo**, presenti su LRCLIB (verificato dal vivo):
   - un artista che ha cambiato nome: LRCLIB ha il brano sotto il nome nuovo, la libreria usa il vecchio;
   - un remix 6 secondi più lungo di quello su LRCLIB: veniva scartato del tutto.

La versione unplugged di un altro brano ha ricevuto le parole senza i tempi dell'originale: è il comportamento voluto.
Entrambe le richieste sono nella IPA successiva (ADR 0046 #2 e #5).
