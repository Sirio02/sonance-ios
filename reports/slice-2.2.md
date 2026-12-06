# Slice 2.2 — Diagnostica: misure sul dispositivo (6 dic 2026)

iPhone 15, iOS 26.2.1, build 11 installata con Sideloadly. Fonte: il log dell'app (`Documents/Logs/sonance.log`),
condiviso dall'utente. Checklist: `docs/checklist-2.2.md`.

| Punto | Esito |
|---|---|
| 1. Promemoria firma | permesso notifiche concesso, promemoria programmato |
| 2. Sonde al primo avvio | 4/4 «nuova», come previsto |
| 3. HUD | usato dall'utente, nessun problema segnalato |
| 4. C3, soak 10 min con scratch a IO 2,5 ms | **superato a orecchio** (nessun click né buco, decisione dell'utente); numeri non registrati |
| 5. Secondo brano condiviso | il vecchio è stato sostituito correttamente |
| 6. **C4, reinstallazione dello stesso IPA** | **4/4 posti conservati** (Application Support, Documents, UserDefaults, Portachiavi) |
| 7. Crash di prova | rilevato: «ANOMALA in primo piano», uscite anomale 1 |
| 8. MetricKit | **1 payload diagnostico 3 s dopo la riapertura**: i report di crash arrivano anche con la firma gratuita |
| 9. Scadenza della firma | da fare, dopo il controllo del rinnovo automatico |

**Conclusioni**
- Reinstallare con Sideloadly non cancella i dati. La traccia sparita nella build 4 viene molto probabilmente dal
  bug "cancella prima di copiare", già corretto.
- MetricKit con la firma gratuita: confermato per i crash. Non ancora verificato per gli hang.
- Il soak era misurato solo in memoria: reinstallazione e crash di prova ne hanno azzerato i numeri. Dalla
  build 12 il soak e lo scratch finiscono nel log ogni minuto e alla chiusura del vinile.

**Aperti:** il punto 9. La riga «aggiornamento a build nuova» è chiusa il 6 dic: la build 19 è stata installata
sopra la build 11 e tutti e 4 i posti sono stati conservati (log del dispositivo). Con il punto 9 l'ADR 0022
diventa Accepted.
