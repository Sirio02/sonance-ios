# Slice 5.1 — Il disco del brano: copertina come etichetta, pressing dalla copertina, splash

Piano della Fase 5 (`reports/phase-4.md`): «5.1 Vinile + scratch nel player vero, pressing dalla copertina, splash
animato». Lo scratch è già nel player vero dal 5.0; resta da far diventare il disco **il disco del brano**.

## Situazione di partenza (verificata nel codice il 15-12)
- La palette del pressing (`PressingPalette`, dominante + 2 accenti, OKLab) è già calcolata da `PaletteExtractor`
  (Core, testata) all'import (copertina incorporata) e al riconoscimento (Cover Art Archive), e salvata per album
  (`album.palette`, `album.cover_file`).
- Il disco (`DiscModel` → `DiscSkin` → `StandardDiscSkin`, ADR 0012/0027) disegna una texture per pressing fuori
  dal main thread (≈ 71 ms sul telefono), con l'etichetta I-09 (titolo e artista su due archi, «Lato A», «33⅓»).
- Ma il pressing viene ancora dalle **fixture di laboratorio** (`PressingChoice`: vivace, monocromatica, …): il disco
  non segue il brano. Con la coda vuota mostra l'ultima fixture (BACKLOG 5.0 QA).
- Aura segue già il pressing del disco (`ThemeStore`); il mini-vinile usa lo stesso `DiscModel`.
- Nessuno splash nell'app; gli SVG del brand ci sono (`assets/brand/splash-*.svg`, ADR 0025).

## Cosa costruire
1. **Pressing del brano.** Quando cambia il brano corrente, `DiscModel` riceve dal `PlayerModel` una richiesta
   «brano»: palette dell'album, file della copertina, titolo, artista. Senza copertina o con croma troppo bassa:
   palette `vinyl-label` (etichetta di marca) o nero classico, come da SPEC 7.2. Coda vuota: disco di marca
   «Sonance · Lascialo girare.» (chiude la voce del BACKLOG).
   - Lettura dal DB: `tracks(ids:)` porta già `coverFile`; si aggiunge la palette dell'album (join, nessuna
     migrazione).
   - Album con copertina ma senza palette: la palette si calcola alla prima riproduzione (fuori dal main) e si
     salva, così non si ricalcola più.
2. **Etichetta = copertina.** La copertina ritagliata in cerchio al centro dell'etichetta, con il foro; l'anello
   I-09 resta attorno (titolo, artista, «Lato A», «33⅓»), colori dell'anello derivati dal pressing con contrasto
   AA già garantito dai test (`DiscLabelColors`). Decodifica della copertina con ImageIO fuori dal main, alla
   dimensione della texture. Copertine reali mai nei test né negli screenshot: la libreria demo riceve copertine
   **generate da codice**.
3. **Cambio brano.** Il colore sfuma in ≈ 400 ms (due texture sovrapposte, opacità; nessun ridisegno per frame);
   con Reduce Motion il cambio è immediato. Il pressing del brano successivo della coda viene **preparato in
   anticipo** (cache LRU già presente), così il passaggio gapless trova la texture pronta. Durante uno scratch il
   render aspetta la fine del gesto (regola già esistente).
4. **Impostazioni → Giradischi → Pressing:** *Dalla copertina* (default) · *Nero classico* · *Colore fisso* (6-8
   colori dai token del design system, contrasto verificato). Le fixture di laboratorio restano solo in
   «Strumenti di misura → Taratura», per le misure del 5.4.
5. **Splash animato** (ADR 0024/0025: «un solo momento memorabile»): il disco di marca, gli anelli di risonanza
   che partono una volta dall'etichetta, wordmark + motto «Lascialo girare.» / «Let it spin.». 1,6-2,2 s,
   **saltabile con un tocco, mai bloccante** (la Home si carica sotto ed è interattiva entro 1,2 s, SPEC 12); con
   Reduce Motion una dissolvenza breve. Solo all'avvio a freddo.
6. **Diagnostica:** riga pressing con sorgente (copertina / marca / nero / fisso / laboratorio), tempo di render in
   background e di applicazione sul main, cache (hit/miss), sfumature interrotte. Nessun titolo né nome di file.

## Fuori scope
Mini-vinile che non copre le righe e transizione ≤ 350 ms (5.2); copertina o disco come artwork della lock screen
(5.3); disco che «scivola via» con lo swipe (lo valuto nel 5.2 insieme alla transizione condivisa); karaoke.

## Agenti
- **vinyl-ui-engineer:** `DiscModel`/`DiscSkin` (richiesta brano, etichetta con copertina, sfumatura, pre-render),
  splash.
- **app-ui-engineer:** Impostazioni → Giradischi, copertine demo generate da codice, screenshot.
- Io: `PlayerModel` → `DiscModel`, lettura della palette dal DB, Diagnostica, documenti (ADR 0037: sorgente del
  pressing, etichetta con copertina, splash).

## Verifica
- **Test puri** (Linux): scelta della sorgente del pressing (copertina, croma bassa, nessuna copertina, modalità
  impostata), layout dell'etichetta con la copertina (foro, anello), colori fissi AA.
- **Test App:** richiesta brano → pressing atteso; coda vuota → disco di marca; impostazione persistente.
- **Screenshot UI** (con copertine generate): player con copertina vivace, con copertina monocromatica (fallback),
  senza copertina, coda vuota, Impostazioni → Giradischi, splash (it/en), XXXL. QA prima che li veda tu.
- **`/code-review` + checklist, CI, IPA #45.**
- **Sul tuo iPhone (checklist 5.1):** ogni brano ha il suo disco e la sua copertina; il colore sfuma al cambio brano
  senza scatti; lo scratch resta identico; Nero classico / Colore fisso funzionano; splash saltabile, Home pronta
  subito; in Diagnostica 0 frame affamati, render del pressing fuori dal main, frame persi nelle transizioni 0.
