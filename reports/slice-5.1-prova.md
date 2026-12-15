# Slice 5.1 — prova sull'iPhone (16 dicembre)

iPhone 15, iOS 26.2.1, libreria di 112 brani reali, IPA Release **#45**. Valori dal report di Diagnostica.

| Criterio | Esito |
|---|---|
| Checklist 5.1 (disco del brano, sfumatura, scratch, Giradischi, splash) | **superata** |
| Frame affamati (regola: 0) | **0** su 70.290 callback, nessun evento |
| Callback audio max / in ritardo | 0,14 ms su buffer 2,52 ms / 0 |
| Pressing applicato sul main (SPEC 7.2: < 16 ms) | max **0,21 ms** |
| Render del pressing in background | 77-138 ms (fuori dal main) |
| Sfumature / interrotte | 31 / 0 |
| Copertine non decodificate | 0 |
| Cache delle texture | 5 hit / 27 miss; preparati 16, usati 5 (molti salti a brani lontani) |
| Apertura player p95 (≤ 350 ms) | 318,9 ms su 38, max 429,6 ms (la solita apertura lenta) |
| Chiusura player p95 | 300,0 ms |
| Frame persi nelle transizioni | 0,15% (max 33 ms) |
| Memoria | 145 MB (prima 143-156 MB; cache texture ~16 MB) |

**Decisione dell'utente:** il motto dello splash è sempre l'inglese «Let it spin.», motto fisso di Sonance, anche
con l'app in italiano (ADR 0037 #7).

**Da guardare nel 5.2:** frame persi «a riposo» 2,41% (max 484 ms) su tutta la sessione, senza riferimento
precedente; l'apertura lenta da 430 ms; i frame persi durante il trascinamento del player (0,93%, max 38 ms).
