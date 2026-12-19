# Slice 5.4: piano (approvato il 19/12)
Autotest nell'app, misure della SPEC 19, chiusura della Fase 5. Autorizzazione dell'utente (19/12): push del ramo, CI,
build delle IPA e `main` senza chiedere **fino alla fine della 5.4**. Nessuna installazione, niente Fable.

## Cosa si sa prima di iniziare
- **Latenza tocco → audio (32,1 ms):** per l'iPhone a 60 Hz valgono 17 ms software e 32 ms totali (ADR 0017 #4), non
  15/30. Il software passa (16,5); il totale sfora di 0,1 ms, meno del passo dell'istogramma (0,25 ms). Prima si
  rimisura, poi si decide se ottimizzare.
- **Sessione del vinile (1,78%, max 433 ms):** `VinylLab.framePacing` non si interrompe quando il display link va in
  pausa (player chiuso) o l'app non è attiva: una pausa sotto 0,5 s conta come frame persi. Spiegherebbe i 433 ms
  (NON CONFERMATO).
- **#3:** servono 60 minuti a schermo bloccato; il soak più lungo nei report è di 19:54.

## a) Autotest (Impostazioni → Avanzate → «Autotest»)
- **Automatica, con la musica:** preset dell'equalizzatore, dissolvenze di 3 e 12 s, salti e cambi di brano, scratch
  simulati, apertura e chiusura del player, spostamenti del mini-vinile, scorrimento della libreria.
- **Guidata, col dito:** 60 s di scratch e 30 spostamenti del mini (il tocco vero non si simula).
- **Risultato:** un report con «superato», «non superato» o «non misurato» per voce, da condividere.
- **Dati:** libreria in sola lettura; coda, posizione e impostazioni tornano come prima anche se l'app si chiude a
  metà. Import e riconoscimento fuori. Regole di esito in codice puro, testato su Linux.

## b) Misure da correggere o aggiungere
Contatore del vinile corretto e scratch misurato a parte · tempo da play al suono (≤ 100 ms) e cause del blocco di
circa 179 ms al primo play · audio continuo a schermo bloccato · contesto dei frame lunghi all'avvio e a riposo.
Si corregge solo ciò che risulta ancora fuori obiettivo. Latenza ancora sopra 32 ms: prova con un buffer più piccolo.

## c) Criteri SPEC 19 e report di fase
| Criterio | Come si chiude |
|---|---|
| #1 scratch, #2 vinile | test esistenti + parte guidata |
| #3 background | 60 minuti a schermo bloccato e una chiamata (utente) |
| #4 gapless e dissolvenza | test offline esistenti, completati se manca un caso + ascolto |
| #12 accessibilità | controllo automatico in CI, i due contrasti bassi noti corretti, prova VoiceOver (utente) |
| #15 mini-vinile | autotest + parte guidata; rotazione non applicabile (app solo verticale) |

Poi `reports/phase-5.md`. IPA #50 con autotest e misure; una seconda solo se c'è qualcosa da correggere.
**Al gate, non qui:** volume uniforme tra i brani, AirPlay, velocità, condivisione, report via cavo.
