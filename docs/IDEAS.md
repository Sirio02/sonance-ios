# Idea Lab

Registro delle idee (SPEC 4.3). Un'idea si implementa solo dopo il tuo OK esplicito; poi diventa ADR e backlog.
Stati: **proposta** · **approvata** (ADR) · **scartata** · **rinviata**. Costo: S ≤ 1 slice, M 2-3, L > 3.

| ID | Idea | Perché | Costo | Rischio | Vincoli · accessibilità | Fase | Stato |
|---|---|---|---|---|---|---|---|
| I-01 | **Il solco è il brano:** l'inviluppo del brano avvolto a spirale sul disco, la puntina su «adesso» | ogni disco è unico, la rotazione si legge senza polvere finta | M | texture per brano: memoria | ok · decorativa, nessuna info solo visiva | 9 | **fatta** (9.4-9.5, ADR 0058): proposta A, «come un vinile vero», provata con la #65 e accesa per tutti |
| I-02 | **Fader di taglio:** con una mano sul disco compare una leva sotto l'altro pollice | lo scratch diventa uno strumento | S/M | gesto a due mani su schermo piccolo | ok · facoltativa, nascosta di default | – | scartata (12-20) |
| I-03 | **Aptica del solco:** colpi della musica sotto il dito mentre scratchi | tattile (SPEC 4.1 #4) | S | batteria, Taptic Engine saturato | ok · rispetta «Vibrazioni» di sistema | – | scartata (12-20) |
| I-04 | **Solco chiuso:** a fine coda il disco gira nel solco finale con un «tup» sintetico; dati del brano incisi vicino all'etichetta | rituale, fine dolce | S | nessuno rilevante | ok · testo inciso anche in VoiceOver | 7 | approvata (12-20) |
| I-05 | **Patina:** micro-segni deterministici a ogni ascolto | i dischi amati si vedono | S | estetica «sporca» | ok · disattivabile | 7 | **approvata** (12-23) |
| I-06, I-07 | Due proposte della review del Gate 0b | — | — | — | — | — | scartate (12-05) |
| I-11, I-12, I-13 | Lato B, Luce della sera, Solchi delle tracce (`reports/phase-3.md`) | — | — | complessità superflua | — | — | scartate (12-06) |
| I-14, I-15, I-16 | Prima puntina, Scaffale dei dubbi, Cartella come lato (`reports/phase-4.md`) | — | — | non scelte al gate | — | — | scartate (12-13) |
| I-08 | **Luce radente:** il riflesso sui solchi segue l'inclinazione del telefono | il gesto più naturale con un disco vero: inclinarlo sotto la luce | S | sensori di movimento: batteria | ok · Riduci movimento = riflesso fisso | 3 (spec) → 3.3 | **approvata** (12-06, ADR 0024) |
| I-09 | **Etichetta tipografica:** intorno alla cover al centro, un anello con titolo e artista in curva, come su una stampa vera; stesso sistema per splash, etichetta predefinita e segnaposto artista | unisce brand e disco in un solo oggetto | M | testo curvo da comporre a mano (Core Text) | ok · font OFL · testo decorativo, il titolo leggibile resta altrove | 3.2-3.3 | **approvata** (12-06, ADR 0024) |
| I-10 | **Disco accessibile:** con VoiceOver il disco è un elemento regolabile: su/giù = ±10 s con un breve scratch udibile; azioni «backspin», «pausa col freno» | il cuore dell'app usabile anche senza vista | S | nessuno rilevante | migliora l'accessibilità del gesto principale | 3 (spec) → 5 | scartata (12-06) |
| I-17 | **Testo sotto la puntina:** nel karaoke il disco resta visibile, piccolo e in alto; niente scratch, più il testo a schermo intero (scelta dell'utente, 12-22) | il testo segue già la posizione del disco | S | – | ok · con Riduci movimento il testo passa di riga senza animazione | 6 | approvata (12-20), rivista (12-22, ADR 0046) |
| I-18 | **Retro di copertina:** un tocco sulla copertina dell'album la gira e mostra la tracklist, brani mancanti compresi | rituale del disco in mano | S | doppione della lista sotto | ok · lista normale sempre presente | – | scartata per ora (12-20) |
| I-19 | **Da completare:** filtro in Libreria con gli album a cui mancano uno o due brani | aiuta a finire gli album | S | poche voci in una libreria piccola | ok | – | scartata per ora (12-20) |
| I-20 | **Cartolina disco:** immagine da condividere con il disco del brano, l'etichetta e una riga di testo (candidato della SPEC 4.3) | il disco esce dall'app | S | copertine di altri dentro un'immagine condivisa: scelta dell'utente | ok · creata sul telefono, testo anche come descrizione | 7 | approvata (12-23), **tolta** il 30-12 con le altre cartoline (ADR 0062) |
| I-21 | **Disco dell'anno:** «Sonance Year» è un vinile con i colori delle copertine più ascoltate e i numeri dell'anno | le statistiche diventano un oggetto | S | pochi dati il primo anno | ok · numeri anche in testo | 7 | **approvata** (12-23) |
| Era | **Era «Macchina del tempo»** (idea tua, SPEC 4.4) | — | L | — | punti di estensione in ADR 0012 | dopo 7 | principio deciso, non approvata |

## Idee forti della Fase 3 (descrizione visiva, ≤ 10 righe ciascuna; I-08 e I-09 approvate, I-10 scartata)

**I-08 Luce radente.** Il disco ha già un cuneo di luce che non ruota col disco, come sotto una lampada vera.
Con la luce radente quel cuneo si sposta quando inclini il telefono: lo pieghi verso di te e il riflesso
scivola verso il bordo, lo ruoti e il cuneo gira come se la lampada stesse ferma nella stanza. Sul disco
nero i solchi brillano a raggiera, sul pressing colorato la luce prende il colore della cover. Movimento
morbido (filtro sui sensori a 30 Hz), solo col player aperto e lo schermo acceso; mini-vinile e lock screen
restano fermi. Un solo strato ruotato dalla GPU, nessun ridisegno per frame. Con «Riduci movimento» il
riflesso resta nella posizione di riposo.

**I-09 Etichetta tipografica.** Sulle stampe vere il testo sta sull'etichetta. Oggi l'etichetta è la cover
ritagliata in cerchio: la cover resta al centro, un po' più piccola, e intorno corre un anello col titolo e
l'artista composti in curva nel serif del brand, più una piccola riga «Lato A · 33⅓». L'anello prende un
colore armonizzato col pressing, quindi ogni album ha la sua etichetta. Lo stesso sistema dà lo splash (un'etichetta «Sonance» che gira e si ferma), l'etichetta
predefinita per i brani senza cover e i segnaposto per artista (iniziali + palette). L'etichetta si compone
una volta per album dentro il `DiscSkin`: ruota con il disco senza costo per frame. Il titolo leggibile e
VoiceOver restano nel player, l'etichetta è decorativa.

**I-10 Disco accessibile.** Con VoiceOver il disco si annuncia «Disco, 1:42 di 3:58, regolabile».
Scorrimento verso l'alto o il basso: avanti o indietro di 10 s, con un breve scratch sintetico che ti fa
sentire il movimento. Dal rotore: «Backspin» (torna all'inizio con il suono del disco riavvolto), «Ferma il
piatto» (pausa con il freno del motore). Le stesse azioni sono disponibili con Controllo interruttori e
tastiera. In Fase 3 si scrive la specifica nel design system; il codice arriva in Fase 5 con lo scratch
del prodotto.
