# Slice 8.3 — prova sull'iPhone (IPA #63)
È la prima IPA della Fase 8: contiene tutta la sezione **Scopri** (8.0-8.3). Esito: **superata il 26/12/2026** (iPhone 15, iOS 26.2.1, 130 brani). Le caselle
sotto sono la checklist consegnata: l'utente ha dato un esito unico, «test superati», non uno per voce.

## Esito
- **Dall'utente:** i brani di Scopri arrivano in un paio di secondi al massimo; gli scaffali funzionano.
- **Autotest** poco dopo l'avvio: 20 superati, 0 non superati, 1 non misurato («Play di un brano nuovo»: era il primo play).

| Misura | #62 | #63 | Limite |
|---|---|---|---|
| Primo play | 114,2 ms | 104,6 ms | 150 |
| Tocco → audio | 31,9 ms | 31,9 ms | 32 |
| Karaoke, riga attiva | 35,0 ms | 35,0 ms | 150 |
| Karaoke, tocco su una riga | 37,4 ms | 39,8 ms | 100 |
| Memoria massima nell'autotest | 183 MB | 174 MB | 200 |
| Memoria a fine report | 173 MB | **191 MB** | 200 |

- **Memoria:** entro il limite, ma i 191 MB sono il valore più alto letto finora (prima 163-177).

## Dal file di log completo (letto il 26/12)
- **Memoria passo per passo:** 114 MB al primo play, 139 dopo le dissolvenze, 159 dopo i salti, 168-173 con karaoke e lista. I gradini di 20-25 MB
  sono grandi quanto una finestra di audio decodificato (circa 21 MB): indizio forte, da dimostrare nella 9.0. I 17 MB saliti dopo il test non
  sono spiegati.
- **F3 è reale:** `free space read in` compare 43 volte durante le aggiunte: 18 ms di mediana, 55 al massimo, sull'attore principale. Un frame dura 16,7 ms.
- **Velocità del sito:** 28 brani tutti al primo tentativo, 18 in 1-3 secondi, i più lenti in 10, 13 e 15.
- **Uscite anomale: falsi allarmi.** Le quattro in più sono risvegli di iOS per l'attività in background di prova (`MaintenanceTask`), senza mai
  aprire l'app: all'avvio iOS risponde «attiva» e il contatore le prende per uscite dal primo piano.
- **Database:** versione 16, 130 brani; i 18 nuovi non passano dal riconoscimento, come previsto.

## Prima di installare
- [ ] **Fai un backup dall'app** (Impostazioni → Backup). Il database passa alla versione 16 e non torna indietro: con la #62 non si
      riaprirebbe.
- [ ] Installa con Sideloadly come al solito, **sopra** la #62 (non cancellare l'app). La libreria deve esserci tutta.

## 1. Pescare e ascoltare (Wi-Fi)
- [ ] Scopri → scegli un genere, pesca un disco, apri la pagina: copertina, brani, licenza.
- [ ] «Ascolta» senza musica in corso: il disco compare subito, fermo, con l'anello; poi parte da solo. Quanti secondi, a occhio?
- [ ] «Ascolta» con un tuo brano in corso: la tua musica continua finché il disco nuovo è pronto. Un secondo tocco annulla.
- [ ] Scratch sul disco di Scopri: come su un tuo brano?
- [ ] **Schermo bloccato** da un brano di Scopri al successivo: la musica prosegue da sola?

## 2. Aggiungere alla libreria
- [ ] Ascolta un disco, tocca «Aggiungi alla libreria» e **resta nel player mentre scarica**: il disco gira senza scatti?
- [ ] Finita l'aggiunta, il brano in corso non si interrompe. **Dal brano dopo** compare il cuore.
- [ ] L'album è in Libreria, con copertina, brani in ordine, autore e licenza in fondo.
- [ ] Aggiungi un altro disco e tocca «Annulla» durante lo scaricamento. Poi aggiungilo di nuovo: arriva intero, una volta sola, e
      nell'Inbox non c'è niente di nuovo.
- [ ] Chiudi l'app del tutto a metà di un'aggiunta e riaprila: riprende da dove era.

## 3. Senza Wi-Fi
- [ ] Spegni il Wi-Fi e tocca «Aggiungi»: l'app dice quanti MB sono e chiede. Scegli «Aspetta il Wi-Fi».
- [ ] Chiudi e riapri l'app, sempre su rete cellulare: dice che aspetta il Wi-Fi e non scarica. Riaccendi il Wi-Fi: parte.

## 4. Quello che c'era già
- [ ] Un tuo album si apre, suona, e i brani mancanti ci sono ancora.
- [ ] **Autotest** (Impostazioni → Avanzate → Diagnostica) ad app appena riaperta, poi condividimi il report.

## Che cosa guardo io nel report
- La riga `free space read in`: se c'è, la lettura dello spazio libero va spostata (F3 della revisione Fable).
- `discover: track in … s`: quanto è lento davvero il sito.
- `selftest: memory`: il massimo ora è quello registrato da iOS, quindi sarà più alto di prima a parità di memoria.
