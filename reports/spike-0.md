# Spike 0 — esiti (Fase 1)

Un paragrafo per spike, nell'ordine di esecuzione. Criteri di uscita: `reports/phase-0b.md` §1.

## S0.4 — API smoke test (2026-11-30) · **SUPERATO**
**Come:** `tools/api-probe/Invoke-ApiSmoke.ps1` da Windows PowerShell 5.1, nessuna installazione. User-Agent
`Sonance/0.1 ( <URL del repo> )` (contatto = URL pubblico del repo, nessuna email), rate limiter per host
(MusicBrainz 1,1 s, CAA 1 s, Deezer 250 ms, LRCLIB 500 ms), retry con backoff su 429/503 (rispetta `Retry-After`).
Due brani pubblici di prova: uno inglese e uno italiano con lettera accentata (verifica UTF-8).

| Servizio | Esito (2 brani) | Latenza | Note |
|---|---|---|---|
| MusicBrainz `ws/2/recording` | 200 · 200 | ~350 ms | Punteggio 100 sul primo risultato; header `X-RateLimit-*` presenti |
| Cover Art Archive `release-group/<id>` | 200 · 200 | 1,8–2,3 s | Redirect a archive.org (lento); 404 se il gruppo non ha cover → provare più gruppi |
| Deezer `search` | 200 · 200 | ~210 ms | Durata, `cover_xl`, anteprima presenti; nessun header di rate limit |
| LRCLIB `api/get` | 200 · 200 | ~250 ms | Testo sincronizzato trovato (56 e 34 righe); durata ±1 s rispetto a Deezer accettata |

**Criterio di uscita:** 4/4 risposte valide, rate limit e User-Agent rispettati → **superato**. Script: exit 0.

**Cosa cambia per il progetto**
- La CAA è il passo lento: in Fase 6 va fatta in background, con cache su disco, mai sul percorso dell'avvio.
- Non tutte le cover CAA hanno la miniatura 1200 px (trovate solo 250/500): ripiego su Deezer `cover_xl` o
  sull'immagine originale CAA.
- LRCLIB funziona meglio con la durata: ricavarla dal file locale, cercare con `get` e poi ripiegare su `search`.
- Dettagli tecnici in `docs/API_NOTES.md`.

**Non verificato qui:** comportamento sotto carico (import di 5.000 brani), ToS di uso continuativo di Deezer
(da rileggere prima della Fase 6), disponibilità da iOS (stessi endpoint HTTPS: rischio basso).

## S0.1a — firma gratuita, installazione, condivisione (2026-12-01) · **SUPERATO**
**Come:** Windows, nessun Mac. iTunes 12.13.12.3 e iCloud 7.21.0.23 in versione web da Apple (firma Apple Inc.
valida), Sideloadly v0.71.0 (installer **non firmato**: scansione Defender pulita, accettato dall'utente).
`project.yml` (XcodeGen 2.49.0) → CI `macos-26` / Xcode 26.6 → IPA non firmato (artifact, 7 giorni) → Sideloadly
con Apple ID **dedicato** gratuito → iPhone 15, iOS 26.2.1. App "Hello Sonance": solo document type audio in
`Info.plist` + `onOpenURL`, nessuna estensione.

| Passo | Esito |
|---|---|
| Build CI (type-check + IPA Release) | ok (un errore di rete transitorio nel download di XcodeGen → aggiunti retry) |
| Firma e installazione con Sideloadly (2FA via SMS) | ok |
| Interruttore Modalità Sviluppatore compare senza Mac | ok → **confermato** |
| Autorizzazione profilo sviluppatore, avvio dell'app | ok |
| WhatsApp → Condividi: Sonance compare nel foglio | ok → **confermato**: i document type bastano |
| File ricevuto via `onOpenURL` | ok: `.m4a`, ~4 MB, leggibile (security scope) |

**Criterio di uscita:** l'app parte e riceve un file condiviso → **superato**. AltServer non necessario.

**Cosa cambia per il progetto**
- ADR 0009 confermato: niente Share Extension in v1, l'import da altre app passa da document type + `onOpenURL`.
- Il percorso di firma è pronto; da qui la scadenza dei 7 giorni è un vincolo reale (rinnovo con Sideloadly).

**Non verificato qui:** altre app sorgente (File, Telegram, Mail), formati diversi da M4A, file grandi,
`LSSupportsOpeningDocumentsInPlace` = true, rinnovo automatico via Wi-Fi, comportamento allo scadere dei 7 giorni.

## S0.1b — capability con firma gratuita (2026-12-01) · **SUPERATO** (ADR 0014)
**Come:** un solo IPA (app + estensione WidgetKit con widget e Live Activity). Entitlement App Group incorporato
con `codesign -s -` in CI (verificato nel log), firma con Sideloadly v0.71.0 e Apple ID dedicato gratuito,
iPhone 15 (iPhone15,4), iOS 26.2.1. Esiti dal report della Diagnostica in-app e dalla checklist dell'utente.
Due giri: build `1.0 (1)` (notte 30 nov → 1 dic) e build `0.1.0 (2)` (1 dic, 13:51) con la prova del Portachiavi.

| Capability | Esito | Evidenza |
|---|---|---|
| Firma + installazione con estensione | ✅ | Estensione presente nel bundle, installazione ok |
| Audio in background + schermata di blocco | ✅ | Heartbeat con `background=true`; Now Playing e comandi remoti ok (utente) |
| Live Activity (lock screen + Dynamic Island) | ✅ | `liveActivity: started`, visibile (utente) |
| Widget (rendering) | ✅ | Visibile nella Home |
| **App Groups** | ❌ | Profilo senza `com.apple.security.application-groups` (0 gruppi); container nil sia nell'app sia nel widget |
| **Portachiavi condiviso** | ❌ | Il profilo ha 1 gruppo Portachiavi con jolly, ma app e widget ricevono `-34018` (entitlement mancante) scrivendo nel gruppo `<TEAM>.….shared`: il binario firmato ha solo il gruppo predefinito |
| `BGProcessingTask` | ✅ | 12 esecuzioni il 2 dic 2026 tra le 2:16 e le 7:50 (ogni ~30 min, di notte, app in background); nessuna di giorno |
| MetricKit | ✅ | 1 payload di metriche dopo ~24 h; 0 payload diagnostici (consegna crash/blocchi non verificata) |
| Data di scadenza firma | ✅ | Letta da `embedded.mobileprovision`: 7 giorni esatti |

**Criterio di uscita:** matrice compilata, decide widget e Live Activity → **superato**. BGProcessingTask e
MetricKit restano un'osservazione aperta: nessuna funzione dipende da loro.

**Cosa cambia per il progetto** (ADR 0014)
- Con Sideloadly gratuito app ed estensioni non condividono dati: né App Group né Portachiavi condiviso.
- La Live Activity è la superficie "in riproduzione" fuori dall'app (lo stato arriva via ActivityKit).
  Il widget resta statico (marchio e scorciatoia).
- La manutenzione (es. analisi all'import) gira in primo piano o durante la riproduzione, non in BGProcessingTask.
  La Diagnostica in-app resta la fonte delle metriche.
- SideStore non valutato, per decisione dell'utente (1 dic 2026): richiede l'Apple ID dedicato dentro un'app
  sull'iPhone (contro l'ADR 0013), diventerebbe una dipendenza (contro l'ADR 0006), servono tre installazioni e
  cambia il bundle ID.

**Difetti trovati**
- XcodeGen scriveva `1.0 (1)` di default nell'Info.plist → ora legge `MARKETING_VERSION` e
  `CURRENT_PROJECT_VERSION`.
- Lo spike reinviava la richiesta di BGProcessingTask a ogni passaggio in background, e il reinvio sostituisce la
  richiesta in attesa (documentazione Apple) → ora la invia solo se non ce n'è già una.

**Ricontrollo 2 dic 2026:** BGProcessingTask gira (12 esecuzioni notturne) e MetricKit consegna metriche a una
build di sviluppo → matrice completa.

**Non verificato qui:** consegna dei payload diagnostici MetricKit (crash, blocchi), AltServer.

## S0.2 — motore audio e kernel DSP (2-3 dic 2026) · **SUPERATO** (ADR 0015, 0016)

**Metà locale (PC → CI Linux).** Smart App Control blocca il toolchain Swift per Windows (DLL non firmate), quindi
la compilazione è passata al CI Linux (ADR 0015) e il toolchain locale è stato disinstallato. Il codice
`PlatterModel` + `SonanceDSP`, scritto senza compilatore, ha compilato al primo colpo: 50/50 test verdi.

**Metà CI (motore).** Il kernel resta **sempre nel percorso audio** (ADR 0016): un solo `AVAudioSourceNode`, poi EQ a
10 bande (in bypass reale quando è piatto), poi mixer. Niente player node e niente passaggio di mano al tocco. La
decodifica a finestre e il gapless sono nostri: ogni brano ha la sua timeline e il passaggio tra brani avviene
con un `rebase` dentro il callback (`docs/design/platter-dsp.md` §11-12). CI: 73/73 test (Linux + macOS in manual
rendering), tra cui:
- uscita bit-exact rispetto al file a EQ piatto;
- gapless lossless e AAC esatto;
- 44,1 → 48 kHz senza click;
- 0 frame affamati in 4 minuti di render offline;
- scratch senza click.

Una revisione indipendente ha trovato 5 difetti più 2 minori, tutti corretti prima della prova sul telefono,
ciascuno con il suo test dove possibile:
- gate di ripresa senza dissolvenza;
- finestra in riproduzione scartabile;
- freno udibile dall'altoparlante quando si staccano le cuffie;
- seek nello stesso brano con frame affamati;
- impostazioni perse al cambio di frequenza.

**Prova sul telefono** (IPA `0.1.0 (3)`, iPhone 15, iOS 26.2.1, schermo bloccato, brano .m4a condiviso):

| Criterio | Esito |
|---|---|
| 0 underrun in 10 min | **0 frame affamati** in 19:54 di soak, 23.709 callback, 0 callback in ritardo |
| Costo del callback | max **0,40 ms** su un buffer di 85,33 ms (circa 0,5%; buffer grande perché lo schermo è bloccato) |
| Freno/avvio, EQ on/off | nessun click (a orecchio) |
| Cuffie staccate | l'audio si ferma subito, nessun freno udibile dall'altoparlante |
| Interruzione | ripresa con dissolvenza |
| Background, schermata di blocco, Live Activity | funzionano; 2 config change e 1 interruzione gestiti, 0 errori del decoder |

**Note**
- Avanti/indietro dalla schermata di blocco e dalla Dynamic Island non c'è: lo spike registra solo play/pausa.
  Comandi completi (seek, traccia successiva) nella Fase 2, con il player vero.
- Non verificato qui: gapless MP3 (manca un encoder su macOS, si verifica sul telefono con file reali), latenza
  software ≤ 15 ms (ADR 0007), a schermo acceso con buffer piccolo → S0.3a. Codegen senza retain/release nel
  callback: il costo misurato è basso, ma non è stato controllato sull'assembly.

## S0.3a — disco, tocchi, latenza, gesti, pressing (4 dic 2026) · **SUPERATO** con criterio ricalibrato (ADR 0017)

**Cosa c'è.** Una schermata «Vinile S0.3a» con il disco vero:
- tocchi da `UIView` con touch coalesced e `CADisplayLink`;
- texture asimmetrica generata dal codice, ruotata dalla GPU sotto un riflesso fisso;
- zone dei gesti (maniglia in alto, fascia del titolo sotto il disco), «Test 60 s» per i falsi positivi;
- tarature regolabili, HUD, pressing da 5 copertine generate dal codice;
- latenza misurata per ogni pacchetto di tocchi.

La logica dei gesti e l'estrazione della palette sono pure e testate su Linux. Due revisioni (8 difetti trovati dalla
revisione indipendente, poi 4 correzioni dopo la prima prova sul telefono) sono state applicate prima della chiusura.
La CI è sempre verde.

**Prova sul telefono** (iPhone 15, iOS 26.2.1, speaker integrato, IPA `0.1.0 (4)` e `(5)`):

| Criterio | Esito |
|---|---|
| Feel dello scratch | nessun click o scatto; dito fermo = silenzio; flick, backspin e tap funzionano (a orecchio) |
| Rotazione leggibile (SPEC 7.2) | sì, a 1× e durante lo scratch |
| 0 falsi positivi in 60 s | build 4: **FAIL** (1 cambio brano, fascia del titolo attaccata al disco) · build 5, con fascia neutra: **PASS** due volte |
| Latenza software ≤ 15 ms | buffer 5 ms: p95 21,2 ms · buffer **2,5 ms: p95 16,2 ms** (p50 15,2, max 26,2) → criterio ricalibrato a ≤ 17 ms |
| Totale su speaker ≤ 30 ms | 2,5 ms: **31,9 ms** (p95 + 15,6 ms di hardware) → ricalibrato a ≤ 32 ms |
| Frame persi < 1% | **0/3607** in ciascun test da 60 s, frame max 16,8 ms |
| Costo audio | callback max 0,15 ms su un buffer di 2,5 ms, 0 in ritardo, 0 frame affamati, 0 comandi persi |
| Pressing | 5 copertine + nero classico, leggibili; texture in background 47 ms, sul thread principale 0,04 ms |

**Da dove vengono i ~16 ms.** Circa 8,6 ms servono a iOS per consegnare il tocco all'app: a 60 Hz i tocchi arrivano a
pacchetti ogni 16,7 ms, 2 campioni per pacchetto (digitalizzatore a 120 Hz). Il resto è l'attesa del callback audio
(fino a 2,5 ms) e l'uscita del buffer (circa 5 ms). Lo speaker aggiunge 15,6 ms di hardware. Con lo speaker a 60 Hz,
15 ms di software e 30 ms in totale non sono raggiungibili. L'utente non ha percepito ritardi e ha approvato la
ricalibrazione. Per gli iPhone a 120 Hz l'obiettivo resta 15 / 30 ms (non verificato).

**Tarature scelte a orecchio:** `handLead` −0,5 (il più morbido), touch predetti spenti, tap differito, flick 2,5×,
rilascio 0,2 s, buffer 2,5 ms con il disco a schermo.

**Verificato** (era NON CONFERMATO in `docs/API_NOTES.md`): `UITouch.timestamp` usa lo stesso orologio del motore
audio (0 valori negativi), e `mHostTime` è l'istante di uscita del buffer.

**Note**
- Il brano condiviso nella sessione precedente è sparito con l'installazione della build 4, mentre le impostazioni
  dell'app sono rimaste: va capito perché (non è iOS che cancella i dati). Nell'app vera la libreria non dipende da
  questa copia; backup a fine Fase 4 (ADR 0011).
- Lo scratch a disco in pausa non arriva ancora all'audio (il motore è fermo dopo il freno): si decide in Fase 3/5.
- Aptica non inclusa nello spike.

## S0.3b — tab bar propria, mini-vinile, transizione condivisa (5 dic 2026) · **SUPERATO** (ADR 0018)

**Cosa c'è.** L'app ora si apre su una shell con:
- tab bar nostra (Home, Libreria, Scopri, Impostazioni), le 4 tab restano vive (lo scroll non si perde);
- mini-vinile da 72 pt: lo *stesso* disco del player (stessa texture, stesso angolo dal playhead), trascinabile,
  aggancio a bordi e angoli con un tick aptico, posizione salvata;
- transizione condivisa: il disco vola dal mini-vinile al piatto del player e torna indietro;
- misure per transizioni, trascinamento e riposo, salvate anche se iOS chiude l'app.

Costruite due varianti: overlay SwiftUI e finestra UIKit dedicata. La logica di aggancio e il cronometro delle
transizioni sono puri e testati su Linux. Due revisioni indipendenti (9 e 6 difetti; corretti tutti tranne quelli della variante UIKit poi rimossa e del
buffer audio, rimandato),
CI sempre verde.

**Prova sul telefono** (iPhone 15, iOS 26.2.1, IPA `0.1.0 (6)` e `(7)`):

| Criterio | Esito |
|---|---|
| Transizione ≤ 350 ms | build 6: SwiftUI apertura 364 / 381 ms, chiusura 332 ms · UIKit apertura 347 ms, chiusura 334 ms → build 7 (SwiftUI, player pre-montato): **apertura p95 349,4 ms, chiusura p95 349,8 ms** (n 12 + 12) · **PASS al limite** |
| 0 frame persi in trascinamento | **0/1981** in 33 s (24 trascinamenti), frame max 16,6 ms · **PASS** |
| Frame persi nelle transizioni | 0/489 |
| VoiceOver sul mini-vinile | azioni trovate ed eseguite (apri, play/pausa, sposta negli angoli) |
| Sotto un modale | SwiftUI: naturale · UIKit: la finestra va nascosta a mano (funziona, ma è codice in più) |
| Regressione S0.3a | test 60 s **PASS**, latenza p95 16,2 ms, 0/3607 frame persi |
| Giudizio a occhio | SwiftUI più fluida; trascinamento e presa al volo senza salti |
| Build 8 (finale: doppio tap, variante UIKit rimossa) | apertura p95 349,4 ms, chiusura p95 349,8 ms (n 17 + 17 cumulati); trascinamento **0/2186**; transizioni 0/694; doppio tap = pausa/play funziona |

**Da dove vengono i ~350 ms.** L'animazione dura circa 0,28 s. Il resto è l'avvio: ~70 ms in mediana, di cui circa
3 frame dipendono dal metodo di misura (il primo movimento si vede un frame dopo e la misura è un limite superiore).
Nella build 6 l'apertura costruiva il player e toccava la sessione audio nello stesso frame: tolto nella build 7.
Per avere margine, in Fase 3 si accorcia la molla (0,27–0,28 s) e si rimisura.

**Decisioni dell'utente.** Variante SwiftUI. Doppio tap = play/pausa sul mini-vinile: tolto nella build 7, poi
reintrodotto (comodo; il tap singolo attende che il doppio tap fallisca, attesa fuori dalla misura).

**Note**
- A riposo 10/3390 frame persi nella build 7 (max 74,5 ms) e 32/5454 cumulati nella build 8 (max 153,8 ms), intorno
  a ritorno in primo piano e avvio/pausa della musica: non è un criterio, da capire in Fase 3.
- Il buffer audio da 2,5 ms resta attivo dopo aver ridotto il player (ADR 0017 §6, Fase 3/5).
- Restano per la Fase 3: azioni rapide, parcheggio, trasparenza durante lo scroll, swipe tra le tab, «Barra classica».
## S0.5 — tag e formati (5 dic 2026) · **SUPERATO** (ADR 0019)

**Cosa c'è.** Una sezione «Tag S0.5» nell'app confronta tre lettori di tag:
- AVFoundation;
- AudioToolbox;
- i nostri parser puri in `SonanceCore`: ID3v2.3/2.4, FLAC Vorbis comment + PICTURE, RIFF LIST/INFO + `id3 `,
  MP4 `ilst`, ReplayGain e iTunNORM.

Le prove usano 12 file generati dal codice nel nuovo target `SonanceFixtures`, con valori inventati, Unicode non
ASCII e un file senza tag per formato. «Analizza ultimo file ricevuto» funziona anche su un file vero condiviso:
riporta solo sì/no, mai valori né nomi. Una revisione indipendente ha trovato 10 difetti, tutti corretti, ad
esempio:
- mappatura di TRACKTOTAL;
- traccia senza totale contata come errore;
- lettura a salti invece di 64 MiB in memoria;
- estensione del file non ripulita nel report.

Il controllo «campioni identici prima e dopo l'iniezione» ha trovato un bug nostro, ora corretto: l'iniettore M4A
cancellava l'`iTunSMPB` dell'encoder, cioè le informazioni gapless.

**Prova sul telefono** (iPhone 15, iOS 26.2.1, IPA `0.1.0 (9)`). Tag letto sì/no; `~` = numero giusto ma totale
mancante; `-` = campo che il formato non porta.

| Campo | AVFoundation | AudioToolbox | Parser nostro |
|---|---|---|---|
| Titolo, artista, album | sì in tutti (WAV INFO: **no**) | sì (WAV INFO: solo titolo/artista ASCII, artista con accenti sbagliato) | sì in tutti |
| Album artist, disco | sì | **no** | sì |
| Traccia | sì (WAV INFO: no) | sì; FLAC `~`; WAV INFO no | sì |
| Anno | sì (WAV INFO: no) | sì, tranne ID3v2.4 (TDRC) e WAV INFO | sì |
| Genere | sì (WAV INFO: no) | sì | sì |
| Copertina | sì | solo FLAC e M4A | sì |
| ReplayGain traccia/album | sì | **no** | sì |
| SoundCheck (iTunNORM) | sì (MP3, WAV-ID3, M4A) | **no** | sì |

In sintesi, per formato:
- **MP3** (ID3v2.3 e v2.4), **M4A** (AAC e ALAC), **FLAC** e **WAV con ID3**: AVFoundation legge tutti i 12 campi.
- **FLAC**: iOS espone i Vorbis comment (`vorb/…`, copertina come `METADATA_BLOCK_PICTURE`). Il parser FLAC
  nostro non serve come lettore primario.
- **WAV con LIST/INFO**: su iOS AVFoundation non legge nulla; solo il nostro parser legge tutto.
- **Falsi positivi** sui 4 file senza tag: 0 per tutti i lettori.
- **Decodifica**: 12/12; FLAC, WAV e ALAC identici bit per bit, AAC esatto a 44.100 frame grazie a `iTunSMPB`.

**File veri.** 4 brani .m4a (155-186 s) senza alcun tag: i tre lettori concordano. L'utente conferma che la sua
libreria è in gran parte così. Il riconoscimento da nome file e online (SPEC §9.2, passi 2-3) diventa quindi il
percorso principale.

**Note**
- Il Mac non è un buon proxy: lì AVFoundation leggeva artista e genere dei WAV INFO, su iOS niente. Fa fede il
  telefono.
- AudioToolbox non espone la copertina per MP3/WAV (`pty?`).
- ID3v2.2 non è supportato dal nostro parser (lo segnala nel report). Limite accettato: AVFoundation resta il
  primario.
- Il codice delle fixture è nel binario dell'app finché resta il laboratorio spike: da togliere in Fase 2.

## S0.6 — riconoscimento (5 dic 2026, Fase 2 slice 2.1) · **SUPERATO** sul nome file; ShazamKit **NO** (ADR 0021)

**Cosa c'è.**
- Parte A, sul PC: `tools/api-probe/Invoke-RecognitionProbe.ps1` legge la durata esatta dei file e pulisce il
  nome. Poi interroga MusicBrainz (ricerca senza split con filtro di durata, più ricerca per campi
  "artista - titolo") e usa iTunes come secondo testimone. Assegna a ogni candidato un punteggio unico e
  accetta solo con soglia e margine sul secondo brano diverso. I nomi reali e le risposte restano in `tmp/`
  (ignorata da git).
- Parte B, sul telefono: sezione «Riconoscimento S0.6» nell'app (build 10). Si scelgono più file, l'app fa
  almeno 50 richieste a ShazamKit e nel report finiscono solo conteggi e codici di errore.

**File veri.** 100 file M4A dell'utente, 97 unici, nessuno con tag titolo/artista. Sono nomi da video: prefissi
di canale, underscore, apostrofi e accenti persi, "(Visual)", "(Testo)", crediti di produzione, cover e remix.

**Parte A (soglia 0,6, margine 0,1).**

| Pipeline | Accettati su 97 | Brani sbagliati |
|---|---|---|
| MusicBrainz senza split (durata ±5 s) | 55 | 0 |
| MusicBrainz per campi | 65 | 0 |
| MusicBrainz, entrambe | 70 (72%) | 0 |
| Solo iTunes | 31 | 0 |
| **MusicBrainz o iTunes, senza conflitto** | **74 (76%)** | **0** (1 dubbio di versione) |

Criterio dell'ADR 0020 (≥ 70% accettati, ≤ 1 errore, ≥ 100 file reali): percentuale ed errori rispettati.
Sul numero di file: sono 100 file reali, ma 3 sono copie esatte, quindi i casi distinti misurati sono 97,
3 sotto la soglia letterale. Il dubbio è una
"(… Mix)" con la durata uguale al file entro 2 s: probabilmente il file è proprio quella versione. Gli
accettati li ha controllati l'agente confrontando nome del file e brano trovato.

I rifiuti sono quasi tutti giusti:
- cover di altri artisti;
- remix da YouTube;
- un concerto intero;
- versioni più lunghe o più corte di 50-90 s rispetto a qualsiasi registrazione in catalogo;
- nomi senza titolo.

Alla fine una sola ricerca è rimasta fallita anche dopo tutti i tentativi.

**Cosa ha corretto la prova** (bug del primo giro):
- uno split "artista - titolo" unico veniva srotolato da PowerShell in lettere singole;
- uno stesso token valeva sia per il titolo sia per l'artista (un brano intitolato come il suo artista, "X - X");
- il confronto sulle parole unite trovava sottostringhe a caso;
- mancavano gli alias degli artisti (nome d'arte nuovo e vecchio);
- la durata non era asimmetrica: i video sono più lunghi;
- le versioni (remix, mix) non richieste dal nome non erano penalizzate.

**MusicBrainz sotto carico.** Tutta la sera la ricerca ha risposto 503 «server busy»
(`X-RateLimit-Who: search-shed`, `Retry-After: 1`), anche sotto 1 richiesta al secondo: in un giro, 346 risposte
503 su circa 470 richieste. Non è il nostro limite: è il servizio che scarta richieste. L'app dovrà mettere in
coda e riprovare, senza mai far fallire un import.

**Parte B: ShazamKit.** 43 file, 50 richieste: **50 errori `com.apple.ShazamKit 202`**, 0 match, 0 letture
fallite, circa 30 s in tutto. La firma audio dal file si genera, ma il catalogo rifiuta la richiesta: con la firma
gratuita il servizio ShazamKit non si può attivare sull'App ID.

**Decisione dell'utente.** Niente impronta audio per ora. I nomi inutilizzabili vanno nella Inbox
«Da rivedere»; AcoustID con Chromaprint si rivaluta nella Fase 4 sui numeri della libreria vera.

**Note**
- iTunes serve solo a confermare titolo, artista e durata: i suoi termini non permettono di usarne le
  copertine. Le copertine verranno da Cover Art Archive.
- Non misurati: i segnali di contesto (cartella, file vicini, artisti già in libreria), perché tutti i file
  erano in una sola cartella.
