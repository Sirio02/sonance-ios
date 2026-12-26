# Slice 8.3 — prova sull'iPhone (IPA #63)
È la prima IPA della Fase 8: contiene tutta la sezione **Scopri** (8.0-8.3). Esito: **da fare**.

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
