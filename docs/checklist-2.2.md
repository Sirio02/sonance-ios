# Checklist dispositivo — slice 2.2 (Diagnostica, C3, C4)

Servono circa 25 minuti, più un passo la settimana prossima. Alla fine incolla il report: Impostazioni → Avanzate
→ «Condividi report». Il report contiene solo conteggi e date, mai nomi.

**Prima di tutto:** installa la build nuova con Sideloadly, sopra quella che hai (stesso Apple ID, come sempre).

1. **Conto alla rovescia.** Apri Impostazioni: in «Firma» vedi i giorni e le ore che restano, e la data di
   scadenza. Premi «Ricordamelo un giorno prima», consenti le notifiche e controlla che sotto compaia la data
   del promemoria.
2. **Persistenza, primo avvio.** Impostazioni → Avanzate → «Aggiorna report». Nella sezione «Diagnostica (2.2)»
   le quattro righe «persistenza …» dicono «NUOVA»: è normale, la sonda nasce con questa build.
3. **HUD.** Accendi «HUD prestazioni». In alto compaiono FPS, frame persi, memoria, buffer audio e callback.
   Muoviti tra le schede e il mini-vinile per circa 30 secondi, poi spegnilo: deve sparire.
4. **C3, soak di 10 minuti.**
   - In Avanzate → Laboratori, sezione «Riproduzione», premi «Riproduci» e poi «Avvia soak 10 minuti».
   - Apri il vinile («Apri il vinile») e per 10 minuti scratcha a intervalli: avanti, indietro, lanci, prese.
   - Alla fine aggiorna il report: le righe «soak», «SCRATCH» e «frame persi» sono la misura.
   - Dimmi anche se hai sentito click, buchi o rallentamenti.
5. **C4, la traccia non sparisce.** Condividi un brano con Sonance («Apri con»). Poi condividi un secondo file
   qualsiasi che non sia audio, per esempio una foto o un PDF: la riproduzione deve restare sul primo brano.
6. **C4, reinstallazione.** Reinstalla con Sideloadly **lo stesso IPA**. Riapri e aggiorna il report:
   - le quattro righe «persistenza» dovrebbero dire «presente», con gli avvii aumentati;
   - in Laboratori la «Fonte» deve essere ancora «file condiviso».
   Se una riga dice «NUOVA», quel posto è stato cancellato: è proprio l'informazione che cerchiamo.
7. **Uscita anomala.** In Avanzate premi «Chiudi l'app come un crash» e conferma. Riapri l'app e aggiorna il
   report: «uscita precedente» deve dire «ANOMALA», con «uscite anomale 1».
8. **MetricKit.** Il giorno dopo il passo 7 apri l'app e aggiorna il report: nella riga «MetricKit» guarda se
   «diagnostici» è salito sopra 0. Ci dice se i crash arrivano anche con la firma gratuita.

**Settimana prossima (dopo il controllo del rinnovo automatico):**

9. **C4, scadenza della firma.** **Non eseguito (decisione 12-11):** C4 chiuso con il rinnovo automatico
   di Sideloadly, tutti i dati rimasti (ADR 0022). Procedura originale: per un ciclo disattiva il rinnovo automatico di Sideloadly e lascia scadere la
   firma: l'app non si apre più, è normale. Poi reinstalla con Sideloadly, riapri e aggiorna il report: le
   righe «persistenza» e la «Fonte» dicono se i dati sono sopravvissuti alla scadenza.
