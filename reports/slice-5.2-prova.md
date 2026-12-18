# Slice 5.2 — prova sull'iPhone (IPA #46, 17-12)

iPhone 15 (iOS 26.2.1), libreria reale da 112 brani. Report della Diagnostica del 17-12 alle 23:10 e una foto della
Home.

## Cosa hai visto
- **Disco in alto:** la Home lasciava una grande fascia vuota sopra la lista (lo spazio riservato in alto).
  Brutto: spostare il disco non deve muovere l'interfaccia. → 5.2b: uno spazio fisso solo in fondo alle liste,
  uguale ovunque sia il disco; l'indice A–Z ha sempre la stessa altezza e lascia libero il fondo.
- **Pressione prolungata:** funziona, ma il menu compare solo quando stacchi il dito. → 5.2b: il menu compare
  mentre tieni premuto; scorri sul pulsante e stacchi per sceglierlo.
- **Barra classica:** ok, ma mancano avanti e indietro. → 5.2b: ⏮ ⏯ ⏭.

## Misure (report)
| Voce | Valore | Obiettivo | Esito |
|---|---|---|---|
| Apertura, prima dopo l'avvio | 319 ms | ≤ 350 ms | ok |
| Apertura, p95 (n 50) | 319 ms (max 430 ms, misura vecchia conservata) | ≤ 350 ms | ok |
| Chiusura, p95 (n 46) | 300 ms | ≤ 350 ms | ok |
| Trascinamento del mini | 7,56% frame persi, max 105 ms | 0 | **no** (IPA #45: 0,93%) |
| Scorrimento veloce | 0% | — | ok |
| Avvio | 4,88%, max 132 ms | — | da seguire |
| Riposo | 2,34%, max 484 ms | — | da capire |
| Motore audio | 0 frame affamati, callback max 0,25 ms | 0 | ok |
| Pressing | applicazione sul main max 0,13 ms | < 16 ms | ok |

## Lettura
- **Trascinamento peggiorato:** a ogni atterraggio del disco cambiava lo spazio riservato nelle liste dentro
  l'animazione dell'aggancio, quindi tutte le liste (112 righe) si ricalcolavano per tutta la molla, e quei frame
  contano nel trascinamento. Con lo spazio fisso della 5.2b quel lavoro sparisce. Da rimisurare su IPA #47 dopo
  «Reset misure shell».
- **Riposo:** finora comprendeva anche lo scorrimento lento delle liste. Nella 5.2b qualunque scorrimento va nella
  finestra «scorrimento»; il riposo resta davvero fermo. Un frame lungo registrato: 122 ms con la Barra classica.
- La preparazione del player dietro lo splash funziona: la prima apertura (319 ms) costa come le altre.

# Slice 5.2b — prova sull'iPhone (IPA #47, 18-19/12)
**Superata a mano:** il disco non sposta più niente, il menu «tieni premuto, scorri, stacca» e la Barra classica con
⏮ ⏯ ⏭ vanno bene.

| Voce | Valore | Obiettivo | Esito |
|---|---|---|---|
| Apertura (n 4) | max 317 ms, prima dopo l'avvio 313 ms | ≤ 350 ms | ok |
| Chiusura (n 4) | max 300 ms | ≤ 350 ms | ok |
| Trascinamento del mini (n 4, 2,2 s) | 3 frame persi su 129 (2,33%), max 35,7 ms | 0 | **da confermare** (IPA #46: 7,56%) |
| Scorrimento | 0,91%, max 92 ms | < 1% | ok |
| Avvio | 5,73%, max 142 ms | — | da seguire |
| Riposo | 2,09%, max 117 ms | — | da capire |
| Motore audio | 0 frame affamati, callback max 0,14 ms | 0 | ok |

- **Trascinamento:** nelle due sessioni visibili nel log il dito non perde frame; l'unico perso è nell'aggancio. Quattro
  spostamenti sono pochi per dire che l'obiettivo è raggiunto: nella prossima prova ne servono almeno 30.
- **Riposo:** un frame da 117 ms circa un secondo dopo aver parcheggiato il disco. Da cercare nella 5.4.
