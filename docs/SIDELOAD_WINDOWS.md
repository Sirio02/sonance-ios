# Installare Sonance dal PC Windows

Guida per installare e rinnovare Sonance sull'iPhone con Sideloadly. Non serve un Mac.
La scadenza della firma si legge sul telefono: Sonance → Ascolti → Informazioni, riga «Firma».

## 1. Cosa serve (una sola volta)

1. Un PC Windows e il cavo USB dell'iPhone.
2. **iTunes** e **iCloud** scaricati dal sito di Apple, in versione web. Non quelli del Microsoft Store:
   Sideloadly non li riconosce.
3. **Sideloadly** (versione provata: 0.71.0). L'installer non è firmato: Windows può avvisarti, è normale.
4. **L'Apple ID dedicato**, gratuito, creato solo per questo. Non usarne un altro e non accedervi sull'iPhone.
5. Sull'iPhone: **Modalità Sviluppatore** attiva (Impostazioni > Privacy e sicurezza). Compare anche senza Mac.
   Dopo averla attivata il telefono si riavvia.
6. Non installare l'app "Apple Devices": dopo, iTunes non gestisce più l'iPhone.

## 2. Scaricare l'IPA

L'IPA nasce non firmato su GitHub (workflow "Build IPA") e resta disponibile **7 giorni**.

Dal browser:
1. Apri il repository `Sirio02/sonance-ios` su GitHub, scheda **Actions**, workflow **Build IPA**.
2. Se non c'è una esecuzione recente: **Run workflow**, scegli il ramo, conferma. Dura pochi minuti.
3. Apri l'esecuzione verde e in fondo, sotto **Artifacts**, scarica `Sonance-unsigned-ipa-b<N>` (un file zip).
   `<N>` è il numero di build: lo stesso che Sonance mostra in Ascolti → Informazioni, riga «Versione». Estrailo: dentro c'è
   `Sonance-unsigned.ipa`.

Da terminale (PowerShell, con `gh` già autenticato):

```powershell
gh run list --workflow build-ipa.yml --limit 5
gh run download <id> --pattern 'Sonance-unsigned-ipa-*' --dir <cartella-fuori-dal-repo>
```

Tieni **l'ultimo IPA buono** in una cartella sul PC fuori dal repository: l'artifact scade dopo 7 giorni e
ti servirà per rinnovare la firma. Non metterlo nel repository.

## 3. Installare o aggiornare con Sideloadly

1. Collega l'iPhone al PC, sbloccalo e tocca "Autorizza" se richiesto.
2. Apri Sideloadly. Seleziona l'iPhone in alto.
3. Trascina `Sonance-unsigned.ipa` nella finestra.
4. Scrivi **l'Apple ID dedicato**. Sempre lo stesso, ogni volta. Le credenziali le digiti solo tu in Sideloadly.
5. Premi **Start**. Inserisci la password e il codice a due fattori (arriva per SMS).
6. Aspetta "Done". Al primo avvio, se l'app non si apre: Impostazioni > Generali > VPN e gestione dispositivo,
   tocca il profilo sviluppatore e scegli **Autorizza**.

Per aggiornare l'app ripeti gli stessi passi con il nuovo IPA, **senza disinstallare** l'app e con lo stesso
Apple ID. Con un Apple ID diverso (o un bundle ID diverso) l'iPhone la tratta come un'app nuova e **perdi i dati**.

## 4. Rinnovo settimanale

La firma gratuita dura **7 giorni** (verificato: 7 giorni esatti). Due modi:

**A. A mano (provato).** Ogni settimana, prima della scadenza, ripeti la sezione 3 con l'IPA tenuto da parte.
Il PC deve essere acceso e l'iPhone collegato.

**B. Rinnovo automatico di Sideloadly (verificato l'11-12).** Sideloadly ha rifirmato da solo la build 27:
scadenza spostata dal 13-12 al 18-12, e tutti i dati dell'app sono rimasti (report Diagnostica, ADR 0022).
1. Dopo l'installazione lascia attiva l'opzione di rinnovo automatico.
2. Condizioni in cui ha funzionato: PC acceso, Sideloadly aperto (anche ridotto nell'area di notifica),
   iPhone collegato con il cavo. Via Wi-Fi: NON VERIFICATO.
3. Ogni tanto controlla in Sideloadly (o in Sonance → Ascolti → Informazioni, riga «Firma») che la scadenza si sposti.
   Se a due giorni dalla scadenza non si è spostata, rinnova a mano (A).

## 5. Limiti della firma gratuita

- Al massimo **3 app** sviluppatore sull'iPhone.
- Al massimo **10 App ID ogni 7 giorni**. Sonance ne usa 1 (dalla #64; prima 2, con il widget). Sideloadly mostra "N app ids
  remaining": se arriva a 0 non puoi installare finché la finestra di 7 giorni non scorre.
  Non cambiare bundle ID e non reinstallare inutilmente.
- **Cosa succede alla scadenza:** l'app non si apre più. Un rinnovo **prima** della scadenza tiene tutti i dati
  (verificato l'11-12). Se la firma scade davvero e poi rifirmi con lo stesso Apple ID, i dati dovrebbero restare:
  **NON VERIFICATO** (scelta dell'11-12: niente scadenza di prova). Per questo il rinnovo automatico resta attivo
  e la libreria ha un backup (Ascolti → Archivio).
- App Groups e Portachiavi condiviso non funzionano con la firma gratuita: lo sapevamo, l'app è fatta senza.

## 6. Problemi incontrati

- **Errore di rete durante la build su GitHub** (download di uno strumento): rilancia l'esecuzione
  ("Re-run failed jobs").
- **Il brano di prova è sparito dopo un'installazione** (build 4): con ogni probabilità un errore dell'app
  ("cancella prima di copiare"), corretto nella slice 2.2; da allora le reinstallazioni hanno tenuto tutti i file
  (`reports/slice-2.2.md`). Anche il rinnovo automatico li ha tenuti (Gate C4 chiuso l'11-12, sezione 5).
- **L'app non parte dopo l'installazione:** autorizza il profilo sviluppatore (sezione 3, passo 6).

## Cosa NON fare

- Non aggiornare a iOS 27 e non attivare gli aggiornamenti automatici.
- Non installare "Apple Devices".
- Non usare un Apple ID diverso da quello dedicato e non accedervi sull'iPhone.
- Non cambiare il bundle ID.
- Non cancellare l'app per "pulizia": i dati vanno persi.
- Non scrivere Apple ID, UDID o password in file, issue o messaggi del repository (è pubblico).
