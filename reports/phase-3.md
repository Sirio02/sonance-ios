# Fase 3 — Brand e design system (chiusura)

Periodo: 2026-12-06 (slice 3.0-3.4), senza Fable (ADR 0010). Uscita richiesta dalla SPEC 15: **identità approvata**.

**Esito del gate (12-06):** identità approvata; I-11, I-12, I-13 scartate (complessità superflua); piano della
Fase 4 approvato. Build 27 provata da te: dissolvenza con «Riduci movimento» e inglese ok.

## Cosa c'è
- **Brief e idee forti** (3.0, ADR 0024): salotto contemporaneo; temi Notte, Crema, Aura, Carbone; sobrio con un
  solo guizzo. I-08 luce radente e I-09 etichetta tipografica approvate, I-10 scartata.
- **Marchio** (3.1, ADR 0025): logo «Risonanza», motto «Lascialo girare.» / «Let it spin.», icona chiara, scura e
  tinta, splash (gli anelli si propagano una volta).
- **Design system** (3.2, ADR 0026): colori OKLCH, 4 temi col contrasto AA verificato da test; Fraunces + SF Pro
  Rounded; token di movimento; disco in pausa che suona sotto la mano.
- **Disco v1** (3.3, ADR 0027): `DiscView` + `DiscSkin`, etichetta in curva, luce radente fluida, temi
  nell'app, mini-vinile ad anello (scelto dal mockup). Transizione sull'iPhone: p95 316 ms (limite 333), 0 frame persi.
- **Chiusura** (3.4, ADR 0028): «Riduci movimento» = dissolvenza al posto del volo; inglese per le scritte di
  prodotto; screenshot CI di 12 stati, ispezionati dal nuovo agente `qa-engineer` (6 rilievi: tab bar tagliata col
  testo più grande, righe sotto il mini-vinile, sezione firma mista → corretti). Review del codice: 8 rilievi,
  tutti corretti (dissolvenza robusta se l'impostazione cambia a metà, stringhe inglesi mancanti, test più stabili).

## Debiti e rischi portati avanti
- Mini-vinile parcheggiato in alto copre il titolo della schermata (SPEC 7.6 «come non coprire»: Fase 5).
- Il player attorno al disco è ancora quello delle prove (Fase 5). Splash animato non ancora nell'app (Fase 5,
  insieme al player di prodotto).
- Blocco di ~179 ms al primo play dopo l'avvio; memoria 70 → 128 MB in riproduzione (Fase 5).
- **C4** (test di scadenza della firma) e ADR 0022 «Accepted»: da fare **prima** della Fase 4.

## Idea Lab (≤ 3 idee nuove, da approvare o scartare)
- **I-11 Lato B:** a metà album l'etichetta si gira e mostra «Lato B»; un solo gesto di carattere, costo nullo.
- **I-12 Luce della sera:** dopo il tramonto la luce radente e Aura scaldano leggermente il colore.
- **I-13 Solchi delle tracce:** sull'album intero, i solchi più scuri fra un brano e l'altro cadono dove sono
  davvero le tracce (come su un LP); toccando un solco si va a quel brano.

## Piano proposto per la Fase 4 — Libreria («importo i miei file e li vedo giusti»)
- **4.0** C4 + ADR 0022; scelta del database (ADR: SQLite di sistema, senza dipendenze); modulo `SonanceData`;
  nasce l'`app-ui-engineer`.
- **4.1** Modello della libreria e database con migrazioni, test.
- **4.2** Import: cartella (anche SMB da File), condividi da altre app, cartella Documenti come inbox; copia
  in Application Support; tag e palette dalle cover vere.
- **4.3** Riconoscimento (ADR 0021): MusicBrainz + iTunes come testimone, Inbox sotto soglia con modifica per cartella.
- **4.4** Home, Libreria e ricerca con i token del design system.
- **4.5** Backup (ADR 0011), prova con la tua libreria reale, misura SPEC 19 #5, report di fase.
- Da decidere con te in 4.0: import «via cavo» da Windows senza l'app «Dispositivi Apple» (forse non serve:
  la cartella Documenti + condivisione può bastare).
