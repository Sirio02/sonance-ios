# Slice 5.2 — Mini-vinile di prodotto e transizione (piano approvato il 16-12)

Piano della Fase 5 (`reports/phase-4.md`): «5.2 Mini-vinile di prodotto (non copre titoli e righe), transizione
condivisa ≤ 350 ms». SPEC 7.6 e SPEC 19 #15.

## Situazione di partenza (verificata nel codice il 16-12)
- Già fatto (S0.3b, 3.3): trascinamento con aggancio ai 4 angoli e molla, posizione persistente, anello di
  progresso, tap = apri, doppio tap = play/pausa, azioni VoiceOver (apri, play/pausa, precedente, successivo, sposta
  in un angolo), nascosto con la tastiera, Reduce Motion.
- Misure IPA #45: apertura p95 **319 ms** (≤ 350 ok) ma max **430 ms** (la prima dopo l'avvio); trascinamento 0,93%
  di frame persi (regola SPEC 19 #15: **0**); «a riposo» 2,41% di frame persi, max 484 ms (da capire).
- Mancano: le liste non lasciano spazio al disco (copre ultime righe, titoli in alto, la «x» della ricerca, l'indice
  A–Z in Home); dimensione S/M/L; azioni rapide con pressione prolungata; semitrasparenza durante lo scroll veloce;
  «parcheggio» a bordo schermo; stile **«Barra classica»** (richiesto da SPEC 19 #15).

## Cosa costruire
1. **Non copre mai titoli e righe.**
   - Ogni lista e schermata scorrevole riserva in fondo lo spazio del disco quando è agganciato in basso (Home,
     Libreria, album, artista, ricerca, Impostazioni, foglio Coda): l'ultima riga e i pulsanti finiscono sopra.
   - Agganci in alto: sotto la barra del titolo, non sopra il titolo grande (proposta).
   - Ricerca e indice A–Z in Home: il disco si sposta di lato o l'indice si accorcia.
   - Durante uno scroll veloce il disco diventa semitrasparente (SPEC 7.6).
2. **Parcheggio:** lanciato contro un bordo resta mezzo disco visibile; un tocco lo richiama.
3. **Pressione prolungata → azioni rapide:** precedente, successivo, coda. «Mi piace» e sleep arrivano nel 5.3.
4. **Dimensione S/M/L** (64 / 72 / 88 pt) in Impostazioni → Giradischi.
5. **Stile «Barra classica»** (Impostazioni → Giradischi, consigliato con VoiceOver): una barra sopra la tab bar con
   la copertina, il titolo e play/pausa; tocco = apre il player.
6. **Transizione ≤ 350 ms sempre, anche la prima:** misuro la prima apertura e le successive separatamente; preparo
   il player (vista e texture) dietro lo splash, così la prima non costa di più.
7. **0 frame persi nel trascinamento** e indagine sui frame persi «a riposo» (display link attivi fuori schermo?
   avvio/splash conteggiati?); la Diagnostica separa avvio, riposo e trascinamento.
8. **Cambio brano con lo swipe** (rimandato dal 5.1): swipe orizzontale fuori dal disco, il disco scivola via ed
   entra il successivo col suo pressing (SPEC 7.3). Lo valuto qui: proposta sì, con Reduce Motion = sfumatura.
9. **CI:** lo smoke UI è a ~20 dei 30 minuti; divido gli stati in due job paralleli (ci-release-engineer).

## Fuori scope
Lock screen, «mi piace», sleep timer, crossfade, EQ (5.3); misure di fase SPEC 19 (5.4); mini-scratch col dito sul
mini-vinile ed effetto «needle drop» (idee per dopo).

## Agenti
- **vinyl-ui-engineer:** parcheggio, pressione prolungata, dimensioni, semitrasparenza, swipe di cambio brano,
  transizione e frame persi.
- **app-ui-engineer:** spazio nelle liste, ricerca e A–Z, Barra classica, Impostazioni, screenshot.
- **ci-release-engineer:** smoke UI in due job.
- Io: `ShellModel` (agganci, spazio riservato), Diagnostica, ADR 0038, documenti.

## Verifica
- Test puri (Linux): `MiniVinylLayout` con agganci, parcheggio e spazio riservato per ogni dimensione e posizione.
- Screenshot UI: liste con il disco in basso a destra e a sinistra (ultima riga visibile), in alto, parcheggiato,
  dimensioni S/L, Barra classica, ricerca, XXXL. QA prima che li veda tu.
- `/code-review` + checklist, CI, IPA #46.
- **Sul tuo iPhone (checklist 5.2):** il disco non copre mai titoli, ultime righe o pulsanti; trascinamento senza
  scatti (Diagnostica: 0 frame persi); apertura ≤ 350 ms anche la prima; swipe di cambio brano; Barra classica.
