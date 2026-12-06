# Slice 3.3 — DiscView v1, etichetta tipografica, luce radente, temi

Data: 2026-12-06 · Branch `wip/slice-3.3` · Decisioni: ADR 0027 (più 0024-0026) · Dettagli: `docs/DESIGN.md`.

## Cosa è stato fatto
- **Mini-vinile:** mockup con due varianti (`docs/design/mini-vinyl-mockup.html`); scelta dell'utente:
  **anello di progresso** (A). Anello nei colori del tema (traccia testo 22 %, arco nell'accento).
- **`DiscSkin`** (punto di estensione ADR 0012): fornisce la texture al `DiscModel`; v1 = `StandardDiscSkin`.
  `DiscLayerView` rinominato `DiscView`.
- **Etichetta tipografica (I-09):** cover al centro, fascia armonizzata col pressing, titolo in curva in alto,
  artista in basso, «Lato A» e «33⅓» sui lati, in Fraunces. Geometria pura e colori AA testati su Linux.
  Primo screenshot: la riga in basso era troncata → corretta in due passi (build 22 e 23).
- **Luce radente (I-08):** Core Motion, solo col player aperto e l'app attiva; «Riduci movimento» = riflesso
  fermo; interruttore in Laboratori → Disco 3.3; riga nel report Diagnostica.
- **Temi in SwiftUI:** Impostazioni → Aspetto (Notte, Crema, Aura, Carbone); Aura segue il pressing.
  Tab bar, Home, segnaposto, Impostazioni e anello del mini-vinile usano i token.
- **Fraunces** nel bundle con la licenza OFL; titoli delle schermate in Fraunces. Scoperta: il file ha come
  istanza predefinita «9pt Black» (peso 900, WONK 1), quindi il codice imposta sempre tutti e quattro gli assi.
- **Movimento:** volo 0,28 s (era 0,30); aggancio del mini-vinile con la molla `emphasis` (piccolo rimbalzo).

## Misure sull'iPhone (build 23, report dell'utente del 06-12)
| Criterio | Risultato | Esito |
|---|---|---|
| Transizione apertura (n 20) | p50/p95/max 314,1 / 316,3 / 324,4 ms | ✅ ≤ 333 ms |
| Transizione chiusura (n 20) | 315,9 / 316,2 / 316,3 ms | ✅ |
| Frame persi nelle transizioni | 0 / 828 | ✅ |
| Test 60 s con luce radente | PASS, latenza p95 16,5 ms, persi 10/3606 (max 178,9 ms) | ✅ |
| Test 60 s senza luce radente | PASS, latenza p95 16,5 ms, persi 3/3607 (max 68,4 ms) | ✅ |
| Sensore | ~17 Hz effettivi (30 richiesti) | vedi sotto |
| Etichette, temi | ok a occhio | ✅ |

- **Costo della luce radente:** i 10 frame persi del primo test vengono quasi tutti da un blocco unico di ~179 ms
  al primo «play» dopo il riavvio dell'app (installazione dei comandi remoti), assente nel secondo test. Il
  sensore non mostra un costo misurabile in frame.
- **Leggeri scatti del riflesso** (segnalati dall'utente): il sensore consegna ~17 Hz e ogni campione veniva
  applicato così com'era su un display a 60 Hz. Correzione dopo il test: il riflesso si avvicina alla posa del
  sensore a ogni frame (costante 60 ms). Confermato fluido dall'utente sulla build 25.

## Review (`/code-review` + checklist)
Sette segnalazioni, tutte corrette prima della chiusura (build 25, CI #90 verde con smoke UI):
- il riflesso saltava nel passaggio player ↔ disco in volo → il disco in volo parte dalla posa del player e
  scivola a riposo; alla chiusura il player torna a riposo (alla riapertura niente posa vecchia);
- l'etichetta usava i pixel della texture come dimensione ottica di Fraunces (taglio sottile da titolo) → ora
  10 pt, la dimensione vista; i titoli di navigazione sono costruiti alla dimensione già scalata;
- Aura partiva in Notte a ogni avvio e cambiava dopo il render → ultimo pressing salvato e riletto all'avvio;
- minori: righe curve centrate senza la spaziatura finale, commento sul font di riserva, nuove API in
  `docs/API_NOTES.md`.
Checklist: 1 tempo reale n/a (nessun cambio nel percorso audio) · 2 memoria ok (sensore e display link fermi a
player chiuso, cache invariata) · 3 main thread ok (render e font fuori dal main; `@unchecked Sendable` e
`nonisolated(unsafe)` commentati) · 4 API annotate · 5 privacy ok (nomi inventati, gate 0 risultati) · 6 n/a ·
7 accessibilità: etichetta decorativa, Dynamic Type, Riduci movimento per il riflesso; aperti il volo in
dissolvenza e l'inglese · 8 batteria ok · 9 logica nuova in Core con test Linux · 10 XcodeGen, LF, ADR e STATE.

## Osservazioni (non introdotte da questa slice)
- Blocco di ~179 ms sul main thread al primo play dopo l'avvio: da indagare in Fase 5 (player di prodotto).
- `phys_footprint` 70 → 99 → 128 MB nei tre report, cresciuto con la riproduzione: da verificare in Fase 5
  rispetto al budget di memoria (SPEC 12).
- Il sensore a 17 Hz invece di 30: accettabile con l'interpolazione; nessuna azione.

## Aperto per la 3.4
- «Riduci movimento»: il volo mini-vinile ↔ player deve diventare una dissolvenza di 0,2 s (DESIGN.md).
- Catalogo delle stringhe (inglese) per le nuove scritte.
- Il player resta quello delle prove (sfondo nero): sarà rifatto coi token.
