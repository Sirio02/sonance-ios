# Slice 5.0 / 5.0b — prove sull'iPhone (14-15 dicembre)

iPhone 15, iOS 26.2.1, libreria di 112 brani reali, IPA Release. Valori dal report di Diagnostica.

| Criterio | IPA #43 (5.0, 14-12) | IPA #44 (5.0b, 15-12) |
|---|---|---|
| Checklist del player e della coda | superata a orecchio | superata, salti nessun problema |
| Frame affamati (regola: 0) | **11.547** (≈ 0,26 s) | **0** su 114.714 callback |
| «affamati per evento» / salti senza finestra | — | nessuno / 0 |
| Callback audio max / in ritardo | 0,14 ms / 0 | 0,15 ms / 0 |
| Apertura player p95 (≤ 350 ms) | 429,6 ms, una apertura lenta su 14 | 318,9 ms su 26 |
| Chiusura player p95 | 316,0 ms | 300,0 ms |
| Frame persi nella sessione | 1,67% | 0,02% |
| Memoria | 143 MB | 156 MB (limite ~200 MB) |

**Causa dei frame affamati della #43:** ogni salto (tocco su un brano, successivo/precedente, barra, ±10 s,
coda ripristinata a metà brano) partiva prima che il punto di arrivo fosse decodificato; per qualche millisecondo
il motore suonava silenzio. **Correzione 5.0b:** il salto aspetta la finestra decodificata (il brano precedente
continua a suonare), con scadenza di 1 s contata in Diagnostica; il brano successivo non viene più decodificato da
capo a ogni passaggio. Nove test con decodifica in background riproducono i casi.

**Ancora aperto:** l'apertura lenta da 430 ms (probabilmente la prima dopo l'avvio) va misurata nel 5.2.
