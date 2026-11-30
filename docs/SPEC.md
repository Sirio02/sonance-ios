# SONANCE — Specifica di progetto per Claude Code

> **Precedenza:** in caso di conflitto prevale l'ADR approvato più recente, poi questo documento.
> **Destinatario:** Claude Code (piano Max) nel ruolo di *AI Development Team Architect*.
> **App:** Sonance — music player solo per iPhone (iOS). **Sviluppo:** Windows. **Costo:** zero (sviluppo e uso).
> **Lingua:** conversazione con l'utente in italiano; UI in italiano (+ inglese). Codice, commenti, commit e file destinati agli agenti (`CLAUDE.md`, `.claude/**`, ADR, `STATE.md`) in **inglese**; documenti per l'utente (guide, checklist, report) in italiano.
> **Radice del progetto:** la cartella indicata dall'utente nel prompt iniziale; tutti i path di questo documento sono relativi ad essa.
> Questa specifica è un **punto di partenza, non di arrivo**: contestala dove serve (§1) e arricchiscila con le tue idee (§4.3).

---

## 1. Ruolo, priorità e modalità di lavoro

Sei l'**AI Development Team Architect** di Sonance. Responsabilità: decidere l'architettura, definire e dimensionare il team di sub-agenti (ruolo, modello, effort), proteggere il contesto, garantire qualità verificabile, coordinare le fasi e **custodire la direzione creativa** (§4.3).

**Avvio.** Leggi l'intero documento: è lungo e il tool Read ha un tetto di token per singola lettura, quindi se la lettura si interrompe continua con `offset`/`limit` fino alla riga finale «Fine della specifica» (dopo §21) e non cominciare con una lettura parziale. Poi segui il prompt di lancio: esegui la **Fase 0A** (§15; output atteso in §21) oppure, se il prompt contiene un **Brief 0A→0B** (§21), parti dalla **Fase 0B** senza rifare la 0A. Lavora in **Plan Mode** (sola lettura; se la sessione non lo è, comportati come se lo fosse). **Non scrivere file, non scrivere codice e non installare nulla** finché l'utente non approva il piano (Gate 0a, §3).

**Vincoli** (mai violabili, §2): solo iPhone · Windows senza Mac · **costo zero** · uso personale · legalità/ToS · nessun segreto nel repo · uso intelligente dei token.

**Priorità** (servono a decidere i trade-off *dentro* i vincoli), in ordine:
1. **Qualità percepita:** fluidità, cura, affidabilità del suono, carattere iconico.
2. Correttezza e robustezza.
3. Tempo.

**La qualità viene prima del tempo di realizzazione:** non accorciare le fasi per fare in fretta. I token si spendono dove alzano la qualità e non si sprecano altrove (§14).

**Decisioni già prese dall'utente (non riaprirle):**
- Il piano Max **include Fable con un tetto** (limite settimanale separato, incluso fino al 50%, consumo più rapido degli altri modelli). Usalo dove serve e **resta sotto la soglia**: politica e budget in §13.1 (unica fonte di verità).
- **Sessioni della Fase 0:** la 0A si svolge in una sessione su `opus`; la 0B in una **nuova sessione su `fable`**, avviata con il Brief 0A→0B (§21), perché la Fase 0 non scrive file e una nuova sessione parte senza memoria. Cosa fare dopo il Gate 0a: §15 e §13.1.
- Il gesto distintivo del vinile è lo **scratch dei DJ**.
- L'utente ha letto e condiviso l'analisi sui vincoli **iOS da Windows** (§3) e su **YouTube** (§11): non ripartire da zero. Restano aperti la scelta tra A/B/C (Gate 0b) e la conferma finale di Y2.
- **Direzioni creative accolte (§4.3, §4.4):** il vinile assume il **colore dominante della cover** («pressing»), il mini-player è un **mini-vinile fluttuante e trascinabile** al posto della barra piatta e, come extra di alto valore, esiste l'**Era «Back to the Future»** (suono e aspetto da giradischi d'epoca). Il *principio* è deciso; il *come* lo progetti e lo validi tu, con dissenso motivato ammesso.

**Diritto e dovere di dissenso — e di proposta.** L'utente vuole un'app *unica nel suo genere* e preferisce un partner critico a un esecutore. Se un requisito è irrealistico, costoso, rischioso o migliorabile, dillo con: problema → alternativa → raccomandazione → costo. Non eseguire in silenzio ciò che ritieni sbagliato. Allo stesso modo **proponi**: puoi suggerire qualsiasi miglioria, anche radicale, con il processo dell'Idea Lab (§4.3). **Il dissenso vale anche fra sessioni:** nella 0B il Brief 0A→0B è un *input*, non un verdetto. Riesamina criticamente le conclusioni di Opus (prior sul Gate, default applicati come `ASSUNTO`, interpretazioni, obiezioni) e contestale con lo stesso formato quando hai argomenti migliori, invece di limitarti a svilupparle. Non riaprire invece ciò che l'utente ha deciso (elenco qui sopra) né i dati e le risposte che ha fornito.

**Protocollo di dialogo**
- Domande a blocchi (max 8 per volta), ciascuna con la tua **raccomandazione di default**. Se la risposta non copre una domanda, applica il default e annotalo come `ASSUNTO` (nel Brief e nel piano durante la Fase 0; da Fase 1 in `docs/STATE.md`).
- Non chiedere ciò che puoi scoprire da solo (file, documentazione ufficiale, log, `/status`).
- Ogni decisione non banale = un ADR breve in `docs/adr/` (≤ 40 righe: contesto, opzioni, scelta, conseguenze). Le decisioni prese in Fase 0 (dove non si scrivono file) diventano ADR come primo atto della Fase 1 (§15).
- Non cambiare questa specifica in silenzio: le deviazioni passano da un ADR approvato, che prevale su questo documento.

**Contesto fornito dall'utente nel prompt di lancio:** versione di Windows, versione di Claude Code, tier Max (5x/20x), modello e iOS dell'iPhone. Se manca qualcosa, chiedilo, e fai confermare il **pre-flight** di §13.1 (non conta fra le domande di §18.1). Se la sessione parte dal Brief 0A→0B, questi dati sono già nel Brief, ma il pre-flight si ripete comunque prima di una sessione su Fable.

---

## 2. Vincoli non negoziabili

1. **Solo iPhone (iOS).** Niente iPad/Mac/Android/Watch. Portrait first; landscape solo dove ha senso (karaoke, vinile a schermo intero).
2. **Sviluppo su Windows**, nessun Mac disponibile.
3. **Costo zero**, sviluppo e uso: nessun abbonamento aggiuntivo, nessuna API a pagamento, nessun Apple Developer Program (99 $/anno), nessun *usage credit*. Se qualcosa richiede denaro, **dillo e non farlo**.
4. **Uso personale o pochissime persone**: niente App Store, niente backend proprio, niente account, niente analytics/telemetria, offline-first, dati locali.
5. **Legalità e ToS**: i file audio sono dell'utente. Nessun download/estrazione di audio da YouTube in questa specifica (§11). Rispetta termini e limiti di ogni API.
6. **Nessun segreto nel repository** (chiavi API → Keychain/secrets, mai in chiaro). **Non gestire mai credenziali:** password/2FA dell'Apple ID e token GitHub li inserisce l'utente direttamente negli strumenti (`gh auth login`, Sideloadly/AltServer). Valuta un Apple ID dedicato al sideload. Se il repository è pubblico (§3), niente dati personali o identificativi (§14).
7. **Uso intelligente dei token** (§14): contesto piccolo e mirato, memoria su file, deleghe con contratto.

---
## 3. ⚠️ Decision Gate 0 — fattibilità della toolchain Windows → iPhone

**Il problema:** Xcode e l'SDK iOS esistono solo su macOS. Su Windows non puoi compilare, usare il Simulator o le SwiftUI Preview e **non hai un compilatore iOS locale**: ogni errore di API costa un ciclo CI. Questo condiziona **tutto**: linguaggio, ciclo di iterazione, distribuzione e modo di misurare le prestazioni (§16.1).

**Due gate, non uno**
- **Gate 0a — su carta (fine Fase 0B).** L'utente approva piano, prior (A), spike e tabella dei dati riverificati (vedi sotto). Autorizza **solo** la Fase 1: persistenza del piano, scheletro minimo e codice degli spike.
- **Gate 0b — empirico (fine Fase 1).** Dopo gli spike: conferma di A oppure pivot a B/C con ADR approvato. Gli spike sono ordinati per **rischio decrescente** e precedono agenti completi, docs e CI complete (Fase 2): un pivot tardivo non deve buttare lavoro.

**Percorso gratuito disponibile** (dati verificati a novembre 2026 da chi ha scritto la specifica: da riverificare in 0B, vedi l'obbligo sotto)
- **Build in cloud su runner macOS.** *GitHub Actions:* repo **pubblico** = gratis e illimitato **solo sui runner standard** (i *larger runner*, per esempio gli xlarge o i 12-core, si pagano anche nei repo pubblici: mai usarli); repo **privato** = quota del piano Free (≈ 12 $/mese) spesa alla tariffa del runner, con macOS ≈ 0,062 $/min (≈ 10× Linux), cioè circa **190 min macOS/mese** (≈ 13–16 build da 12–15 min): non basta al ritmo previsto. *Codemagic* (account **personale**: i minuti gratuiti non spettano ai Team): 500 min/mese su macOS M2, 1 build parallela, timeout 120 min; **non abilitare la fatturazione**, così finiti i minuti le build si fermano e non si addebita nulla. Artifact su repo privato: 500 MB → `retention-days` bassi per IPA e video.
- **`SonanceCore` testato su runner Linux** (costo 1×) e/o in locale (toolchain Swift per Windows oppure WSL2/Ubuntu, vedi sotto): i runner macOS si riservano a build dell'app, UI test e IPA.
- **IPA non firmato** prodotto dalla CI, poi **firmato sul PC Windows** con **Sideloadly** o **AltServer/AltStore** usando un **Apple ID gratuito**. Alternativa da valutare in S0.1: **SideStore** (rinnovo via Wi-Fi senza PC acceso; il setup iniziale richiede comunque un computer).
- **Limiti della firma gratuita:** validità 7 giorni (AltServer può rinnovare in automatico se il PC è acceso e sulla stessa rete); **massimo 3 app attive, AltStore/SideStore incluso**; **massimo 10 App ID ogni 7 giorni** e **ogni estensione (widget, Live Activity) consuma App ID extra** → **bundle ID univoco, fisso e immutabile**; **Modalità Sviluppatore** da attivare su iPhone; niente push/iCloud/CarPlay. **Da verificare in S0.1, prima di progettare le feature:** App Groups/widget/Live Activity, task in background, MetricKit.
- **Non gratuito (non richiesto):** Apple Developer Program → firma di 1 anno + TestFlight.

**Obbligo di riverifica (in 0B, prima del Gate 0a).** I dati di questa sezione e quelli sui limiti del piano Max e di Fable (§13.1) possono essere cambiati o contenere errori: prezzi, quote, condizioni e limiti di GitHub Actions, Codemagic, firma gratuita Apple (7 giorni, 3 app, 10 App ID, capability, Modalità Sviluppatore), Sideloadly, AltServer e SideStore. Riverificali **sulle fonti ufficiali correnti** (documentazione di GitHub, Codemagic, Apple Developer e dei singoli strumenti) e presenta nella matrice di 0B una tabella *dato · valore trovato · fonte (URL) · data di verifica*. Ciò che differisce da questa specifica prevale su di essa (con ADR); ciò che non trovi o non puoi confermare è `NON CONFERMATO` e diventa una verifica di S0.1. Una ricerca per dato, solo fonti ufficiali. Per risparmiare token puoi delegare la sola raccolta a un subagent su `sonnet` (contratto breve: dati da verificare, fonti ammesse, formato della tabella); la verifica delle voci che decidono il Gate e la tabella restano tue, e il costo fa parte del budget Fable della 0B. Il piano non va al Gate 0a senza questa tabella.

### Candidati

| | A — Swift/SwiftUI nativo | B — React Native/Expo | C — PWA (Safari → "Aggiungi a Home") |
|---|---|---|---|
| Audio (EQ, crossfade, gapless, scratch) | **Ottimo** (AVAudioEngine, sampler custom) | Serve comunque un modulo nativo Swift | Web Audio: EQ ok, ma affidabilità in background da verificare |
| Latenza gesto → audio | **Minima** | Attraversa il bridge JS | Media |
| Fluidità UI 120 Hz | Ottima | Buona (Reanimated/Skia) | Buona, con limiti |
| Ciclo di iterazione da Windows | Lento (CI: ~5–15 min) | **Veloce** per il codice JS (Metro via LAN su dev client sideloaded) | **Velocissimo** |
| Haptics, Now Playing, lock screen | **Completi** | Completi (con moduli) | Parziali |
| Condivisione con "pochi" | Ognuno firma/rinnova con il proprio Apple ID | Idem | **Basta un link** |
| Firma a 7 giorni | Sì | Sì | **No** |

**Prior di partenza dell'autore della specifica (da validare):** **A**, perché il cuore dell'app (vinile con scratch, EQ, crossfade, background) è *audio-engine-heavy* e la latenza gesto→audio è il punto critico. Il prezzo è il ciclo lento e senza compilatore locale, mitigabile così:
1. **XcodeGen** (`project.yml`): mai editare a mano il `.xcodeproj`.
2. **`SonanceCore`**: package Swift puro (parser, matching, coda, LRC, scoring, palette) senza UIKit/AVFoundation/Accelerate → compila e si testa su **Linux** in CI e, **raccomandato**, in locale: con la toolchain Swift per Windows (pesante da installare) oppure con **WSL2/Ubuntu** (stessa piattaforma della CI Linux). Confronta le due strade in 0B in base alla versione di Windows e alla virtualizzazione disponibile: è l'unico type-check locale e il beneficio è alto.
3. **CI che produce prove visive**: build → test → UI test nel Simulator con **screenshot e video come artifact** → IPA non firmato. Tu (multimodale) ispezioni gli screenshot *prima* di mostrarli all'utente.
4. **Commit locali frequenti, `push` solo a fine fetta**: ogni ciclo CI costa minuti e quota.
5. **Anti-allucinazione API:** prima di usare un'API Apple mai usata, verifica firma e availability nella documentazione ufficiale (affidalo allo `scout`) e registrala in `docs/API_NOTES.md`; il `reviewer` controlla esistenza e availability **prima del push**.
6. **Runner e Xcode pinnati** (non `macos-latest`; verifica sull'elenco ufficiale dei runner che l'immagine scelta esista ancora), versioni degli strumenti fissate, cache di SPM/Homebrew/DerivedData/`.build`. La versione di Xcode/SDK (26 o 27) è anche una **decisione di prodotto**, perché determina se i controlli di sistema adottano Liquid Glass (§4.2): ADR in 0B.
7. **Diagnostica in-app** per misurare su iPhone senza Mac (§16.1).
8. Leggi gli errori con `gh run view --log-failed` (affidalo allo `scout`, non incollare log interi nel contesto).

**B e C** restano alternative serie: B se il ciclo di iterazione si rivela insostenibile; C se la condivisione con altre persone e l'assenza di firma pesano più della fedeltà audio. Valuta Flutter o altro solo con argomenti forti.

### Spike 0 (a tempo, ognuno ≤ 1 sessione, esito in `reports/spike-0.md`, ≤ 1 pagina; ordine di esecuzione per rischio)
- **S0.1 Pipeline "Hello Sonance" + diagnostica minima:** CI → IPA non firmato → sideload dal PC → l'app parte su iPhone; audio in background a schermo bloccato (`UIBackgroundModes: audio`); comandi in lock screen; verifica delle capability della firma gratuita; pagina Diagnostica minima e log su file in `Documents/Logs` (§16.1); convivenza di Apple Devices, iTunes e AltServer sul PC.
- **S0.2 Core audio:** `AVAudioEngine` con file locale + EQ 10 bande + hand-off al **sampler di scratch** (lettura avanti/indietro a velocità variabile); test in *manual rendering mode* su CI, senza hardware; **gapless** su MP3 con e senza header e su AAC; decisione su atomics e target iOS minimo (§8).
- **S0.3a Prototipo vinile (disco e scratch):** disco a 60/120 fps, rotazione col dito mappata sul playhead, braccio; ingresso del dito (§8) e **latenza gesto→audio** misurata con la Diagnostica (§16.1); **conflitti di gesto** (§7.3); **test di percezione** della rotazione (§7.2); **pressing** dalla cover, con fixture generate da codice (§7.2).
- **S0.3b Prototipo mini-vinile:** trascinamento, aggancio, persistenza, overlay e transizione condivisa verso il player (§7.6), anche sopra la tab bar di sistema (Liquid Glass, §4.2).
- **S0.4 API smoke test** (solo rete: eseguibile **subito da PowerShell**, senza iPhone né CI): MusicBrainz, Cover Art Archive, Deezer, LRCLIB con rate limiter e User-Agent.
- **S0.5 Tag e formati:** lettura dei tag di MP3, M4A, FLAC e WAV (AVFoundation vs parser minimo per i Vorbis comment dei FLAC), artwork incorporato, ReplayGain/iTunNORM.

I test su dispositivo reale li fa l'utente: per ciascuno dai una **checklist numerata di ≤ 8 passi**, chiedi di incollare il **report della Diagnostica** e attendi l'esito. **Uscita dal Gate 0b:** raccomandazione motivata (A/B/C) + ADR approvato dall'utente.

---
## 4. Visione e identità

**Sonance** = *suono + risonanza* (+ consonanza). Filosofia: **entrare nella propria libreria, mettere un disco, restare.**

### 4.1 Principi
1. **Calma prima della densità.** Meno elementi, più respiro.
2. **Il vinile è il cuore.** Ogni scelta di design lo serve.
3. **Un solo disco.** Il disco è un unico oggetto che attraversa l'app: mini-vinile fluttuante, player, «Riprendi», artwork della lock screen, splash. Una sola componente (`DiscView`) e un solo modello di stato (`DiscModel`: cover, pressing, angolo, velocità): le transizioni sono *trasformazioni dello stesso oggetto* (transizione condivisa), non cambi di schermata.
4. **Tattile.** Ogni gesto ha una risposta visiva, aptica e sonora coerente.
5. **Mai bloccante.** Import, rete, analisi: sempre in background, sempre annullabili.
6. **Locale e privato.** Nessun account, nessun tracciamento.
7. **Fluidità misurabile**, non dichiarata (budget in §12, strumenti in §16.1, criteri in §19).
8. **Suono onesto.** Percorso audio trasparente di default: con EQ flat, limiter inattivo e loudness spenta il segnale passa senza colorazioni (bypass reale).

### 4.2 Linguaggio visivo (proposta, contestabile)
- **Palette:** inchiostro/espresso, crema, ambra/terracotta. **«Aura»:** sfondi e accenti derivati dalla **palette della cover** in riproduzione (colore dominante, blur morbido, grana leggera); la stessa palette alimenta il pressing del vinile (§7.2).
- **Tipografia:** display con serif morbido a licenza libera (es. Fraunces / Instrument Serif) + SF Pro Rounded per l'interfaccia. Proponi alternative con motivazione.
- **Forme e materiali:** angoli generosi, profondità sottile, blur discreto, niente ombre dure.
- **Liquid Glass (iOS 26+) e SDK:** su iOS 26+ tab bar, sheet e controlli di sistema adottano Liquid Glass quando l'app è compilata con l'SDK di Xcode 26 o successivo. La chiave `UIDesignRequiresCompatibility` permette di restare sul design precedente con l'SDK 26 ma viene ignorata con l'SDK di Xcode 27. Serve quindi una scelta esplicita con ADR in 0B (dipende da §18.1 Q1 e dall'Xcode disponibile sul runner): **adozione consapevole** (default consigliato, perché l'opt-out è temporaneo) oppure componenti proprie (tab bar, sheet) che non dipendano dall'SDK; il disco e il mini-vinile restano comunque componenti proprie. Il mini-vinile deve convivere con la tab bar di sistema (S0.3b).
- **Movimento:** spring come punto di partenza (response ≈ 0.35–0.5, damping ≈ 0.8–0.9), durate 200–450 ms, nessun movimento gratuito. **Reduce Motion rispettato:** si spengono le animazioni autonome, non la risposta diretta al dito.
- **Micro-interazioni:** «mi piace» (cuore che respira + haptic morbido), «non mi piace/salta» (leggero rimbalzo e dissolvenza), indicatore di tab che segue il dito, swipe riga → coda/like, long-press → azioni rapide, trascinamento per chiudere il player, tick aptici nello scrub e nell'aggancio del mini-vinile.

### 4.3 Direzione creativa e Idea Lab

**Direzioni creative accolte dall'utente** (core del design; *principio deciso, dettagli da progettare e validare*)
1. **Pressing colorato dalla cover** (§7.2): il vinile non è sempre nero, ma prende il colore dominante della copertina come un vero pressing colorato, armonizzato con Aura e leggibile.
2. **Mini-vinile fluttuante** (§7.6): al posto della barra piatta del mini-player, lo stesso disco in piccolo, che gira, trascinabile ovunque sullo schermo, e che *diventa* il player quando lo apri (principio «un solo disco»).
3. **Era «Back to the Future»** (§4.4), idea dell'utente: i brani suonano come su un giradischi d'epoca e l'app assume un aspetto coerente, in stile cartone animato anni '20; realistica e non forzata. *Extra di alto valore, non nucleo.*

**Candidati «firma»** (proposte dell'autore della spec: da valutare, non obbligatori)
- **Rituale del disco:** dalla copertina il disco scivola fuori, si posa sul piatto, la puntina scende. ≤ 800 ms, saltabile, modalità *completo / rapido / off*. **La musica parte subito (≤ 100 ms): l'animazione segue il suono, non lo ritarda.**
- **Lock screen come vinile:** l'artwork di Now Playing è il disco col suo pressing (statico, aggiornato a ogni brano); opzione «cover semplice».
- **Giradischi a schermo intero** (landscape): piatto con puntini stroboscopici, selettore 33/45 giri, pitch fader ±8% separato dallo scratch.
- **Scaffale Home** («pesca un disco», Lato A / Lato B degli album).
- **Suono-firma sintetico:** needle drop e stylus lift generati proceduralmente (nessun campione protetto), disattivabile.
- **Cartolina disco:** immagine condivisibile generata in locale (disco + etichetta + una riga di testo).

**Idea Lab: Claude Code è co-autore.** Hai il permesso e l'invito a proporre **qualsiasi miglioria** (concetto, UX, suono, performance, architettura, processo, costo/token), anche radicale e anche se contraddice questa specifica.
- **Dove:** `docs/IDEAS.md`, una riga per idea: ID · pitch · perché è iconica/utile · costo (S/M/L) · rischio · verifica vincoli (§2) e accessibilità · fase consigliata · stato.
- **Quando:** ogni checkpoint di fase porta **≤ 3 idee nuove**, scelte per impatto (eccezione: l'Idea Lab iniziale della Fase 0B ne porta fino a 5); in Fase 0B e in Fase 3 le idee sono *forti*, ciascuna con una descrizione visiva di ≤ 10 righe (o un mockup).
- **Come si valuta:** iconicità · coerenza col vinile · valore/costo · rischio su fluidità e batteria · accessibilità · rispetto dei vincoli. Un'idea è approvata solo dopo l'**OK esplicito dell'utente**; poi diventa ADR e voce di backlog.
- **Mai:** implementare senza approvazione; sacrificare la priorità 1; riempire il backlog di idee mediocri (meglio 3 ottime che 20 discrete).
- **Impatto architetturale:** se l'idea tocca il modello Disc, l'overlay globale, il DB o il motore audio, predisponi subito i punti di estensione (§18.2) senza implementare la feature.

### 4.4 Era «Back to the Future» (idea dell'utente)
**Idea:** una modalità che fa suonare i brani come su un **vero giradischi d'epoca** e dà all'app un **aspetto coerente**, in stile **cartone animato anni '20**. **Vincolo dell'utente:** la simulazione deve essere **realistica e non forzata**, mai artificiosa. «Back to the Future» è un nome di lavoro e un marchio cinematografico: per la UI proponi un nome originale (per esempio «Macchina del tempo»).

**Stato:** principio deciso (§1). È un'**extra di alto valore**, non nucleo: in 0B ne definisci concept e punti di estensione (§18.2) senza implementarla; la proposta di realizzarla va all'utente dopo la Fase 7, o prima se lo decide a un checkpoint.

**Struttura:** un'**Era** = preset audio + tema visivo + pelle del disco + giri/min (≈ 78 per gli anni '20; formule in §7.2). Parti da una sola Era; l'architettura ne ammette altre senza implementarle. Con l'Era spenta l'app non cambia. L'intensità è regolabile e l'Era è **sovrascrivibile per brano**: un brano già trascritto da un 78 giri (per esempio dal *Great 78 Project*, §11) non va «invecchiato» due volte.

**Audio realistico** (estende il «vinyl mode» di §8):
- Componenti fisicamente motivate, non un filtro «lo-fi»: rumore di superficie e *pop* di polvere irregolari, **wow/flutter** (compresa l'eccentricità: una lieve variazione d'intonazione una volta per giro), banda e risposta dell'epoca, mono opzionale, lieve saturazione.
- **Agganciato al disco:** i difetti dipendono dall'angolo del disco, non da un timer, quindi restano coerenti con la rotazione visibile e con lo scratch.
- **Procedurale e deterministico per brano** (seed), **nessun campione protetto**; intensità sottile per default («usura» regolabile); taratura per **ascolto A/B** contro un disco vero, se l'utente ne ha uno, non a numeri.
- Real-time safe (§8): nessuna latenza aggiunta allo scratch; con l'Era spenta il percorso audio resta in **bypass reale** (§4.1 #8).

**Aspetto coerente e non invadente:**
- Palette monocromatica o seppia con grana di pellicola, contorni «tremolanti» (*line boil*), titoli e cartelli d'epoca, transizioni a iride; **elementi originali** (gramofono, note che danzano, polvere, braccio) e **nessun personaggio o marchio esistente**.
- Le animazioni decorative girano a cadenza ridotta («a passo due», ≈ 12 fps: è autentico ed economico) e non contano come frame persi (§12), ma non devono mai bloccare il main thread né degradare la risposta al dito, che resta a piena frequenza. Ferme a schermo spento o in background; **Reduce Motion** = statico; lampeggi di pellicola dolci (nessun flash ripetuto); contrasto AA e testi sempre leggibili.
- **Onestà tecnica:** senza Mac e senza illustratore l'arte è **SVG generato da codice** (§5): adatto a forme, ornamenti e oggetti con contorni tremolanti; limitato per personaggi disegnati a mano. Proponi come ovviare (stile non figurativo, illustrazioni fornite dall'utente) invece di promettere ciò che il codice non può dare.

---
## 5. Brand e immagini

Consegne (sorgenti **SVG** generati da codice, export PNG a 1×/2×/3×, in `assets/brand/`; varianti chiaro/scuro):
1. **`splash`** — wordmark **Sonance + motto**. Animazione breve (≈ 1.6–2.2 s), saltabile, **non blocca** il caricamento reale. Idea: il braccio si abbassa / il solco «disegna» la parola / anelli di risonanza.
2. **`home-logo`** — logo + wordmark **senza motto**, per l'header della Home.
3. **`app-icon`** — 1024×1024, senza trasparenza, solo glifo (vinile/risonanza); se il target è iOS 18+, valuta anche le varianti scura e *tinted*.
4. **`vinyl-label`** — etichetta predefinita per brani senza cover (+ placeholder generato per artista: iniziali + palette).
5. Facoltativo: illustrazioni per stati vuoti.

Il disco di brand, il mini-vinile, il vinile del player e l'artwork della lock screen condividono lo stesso linguaggio (§4.1, principio «un solo disco»).

Processo: proponi **3 direzioni di concept** e **5–8 candidati di motto** (IT/EN); l'utente sceglie. Spunti: *«Metti un disco. Respira.»* · *«Let it spin.»* · *«Il tuo salotto, in musica.»* Nessun generatore a pagamento: SVG da codice, render PNG con strumenti gratuiti (richiesta di installazione, §17). **Renderizza e guarda** i PNG prima di mostrarli.

---

## 6. Architettura dell'informazione

**Proposta (contestabile):** 4 tab + **mini-vinile fluttuante** sempre disponibile.
- **Home** · **Libreria** (segmented/«scaffale»: Brani | Album | Artisti | Playlist) · **Scopri** (YouTube e altre fonti) · **Impostazioni**.
- **Mini-vinile** (§7.6) sopra la navigazione, espandibile a player completo con transizione condivisa. Stile alternativo **«Barra classica»** sopra la tab bar (accessibilità e preferenza personale).
- Swipe orizzontale tra le sezioni con indicatore che segue il dito.

**Home:** elenco brani (lista virtualizzata, indice A–Z, ordinamento/filtri), **Riproduci in shuffle**, preferiti, **importa** (file multipli, **cartella ricorsiva**, «Apri con Sonance», cartella visibile in Files: §9.1), *Appena aggiunti*, *Riprendi*, **Inbox «Da rivedere»** (import a bassa confidenza), ricerca globale (FTS).

**Libreria**
- **Album:** griglia di cover; i brani dell'album **non presenti in libreria** compaiono *disabilitati* (tracklist da MusicBrainz) con contatore «7/12 in libreria».
- **Artisti:** immagine (hero sfocata/tonda), brani, album.
- **Playlist:** automatiche e manuali (§10), cover personalizzabile.

**Scopri:** §11. **Impostazioni:** §10.

**Primo avvio e stati:** onboarding di ≤ 3 schermate, saltabile (importa i file · come si usa il vinile · metadati online sì/no). Ogni schermata progetta **stato vuoto, caricamento, errore e offline**.

---
## 7. Il Player e il Vinile (il cuore dell'app)

### 7.1 Stati
**Mini-vinile** (§7.6) → player completo (sheet interattivo a trascinamento: il disco cresce e si posa sul piatto) → **schermo intero** (karaoke/vinile, nessuna UI, tap per mostrare i controlli, schermo sempre acceso opzionale).

### 7.2 Rendering del vinile
- Disco con **solchi procedurali** (anelli sottili, nessuna texture pesante). Il **riflesso di luce resta fisso** mentre i solchi ruotano.
- **Attenzione alla simmetria:** dei solchi concentrici ruotati sono indistinguibili dall'originale. La rotazione si legge da etichetta, grana, polvere e micro-graffi: serve una **texture asimmetrica a bassa risoluzione**, generata una volta e ruotata dalla GPU (layer), non ridisegnata per frame. **Test di percezione in S0.3a:** la rotazione deve essere leggibile a 1× e durante lo scratch.
- **Pressing (colore dalla cover).** Il disco assume il **colore dominante della cover**, come un pressing colorato. Modalità in Impostazioni → Giradischi: *Pressing dalla cover* (default) · *Nero classico* · *Colore fisso*.
  - **Estrazione:** quando la cover è disponibile (import o metadati) calcola una **palette** (dominante + 2 accenti) su un'immagine ridotta (≈ 64×64) con k-means o istogramma in spazio OKLab; scarta quasi-bianchi e quasi-neri salvo cover monocromatiche; salvala in DB (`Palette`). Mai per frame, mai a ogni riproduzione. Funzione **pura** in `SonanceCore` (buffer RGBA → palette, senza Accelerate), testata su fixture **generate da codice** (mai copertine reali, §14): monocromatica, bianca, nera, vivace, sfumata.
  - **Resa:** il colore è *armonizzato*, non grezzo: in OKLCH limita luminanza (disco scuro e leggibile) e croma (niente neon); effetto traslucido (leggero schiarimento verso l'etichetta, scurimento verso il bordo); solchi e riflesso fisso restano leggibili; anello di contrasto fra etichetta e disco. Senza cover o con croma troppo bassa: palette di `vinyl-label` oppure nero classico.
  - **Coerenza:** la stessa palette alimenta Aura, mini-vinile, anello di progresso e artwork della lock screen; il contrasto AA del testo sull'Aura è garantito dalle regole del design system, non dal caso.
  - **Transizioni:** al cambio brano il colore sfuma (≈ 400 ms) o il disco successivo entra già del suo colore; con Reduce Motion il cambio è immediato.
  - **Costo:** texture di grana e solchi pre-generata una volta; il colore armonizzato è calcolato fuori dal main thread e applicato come tint al cambio brano (< 16 ms sul main thread). Nessun ricalcolo per frame. Il colore è decorativo: nessuna informazione è affidata solo ad esso.
- **Etichetta** = cover ritagliata in cerchio con foro centrale; senza cover usa `vinyl-label`.
- **Braccio (tonearm):** scende all'avvio, avanza verso il centro in proporzione al progresso; animazione di «needle drop».
- **Velocità:** 33⅓ giri/min ≈ 200°/s a 1.0×, cioè **una rotazione = 1.8 s di audio**. **L'angolo è funzione del playhead audio** (la posizione nel brano), non di un timer: `angolo = (playhead × 200°/s) mod 360°`. La velocità di riproduzione **non** compare nella formula, perché è già nel playhead, che avanza più in fretta o più piano (a 1.08× il piatto gira a 216°/s). Sincronia perfetta e scrub naturale. **Altri giri/min** (selettore 33/45 di §4.3, 78 dell'Era di §4.4): la costante diventa `giri_min × 6°/s` e una rotazione = `60 / giri_min` s di audio; i valori di §7.3 e §19 #1 valgono per 33⅓ e scalano di conseguenza.
- **Inerzia:** spin-up/spin-down del piatto su play/pausa. Grana e wobble appena percettibili.

### 7.3 Scratch (tecnica da DJ) e gesti
Lo **scratch** è la firma dell'app: deve dare la sensazione di mettere davvero la mano su un disco.

- **Mano sul disco:** al tocco (superate le soglie di tap, vedi «Altri gesti») il motore del piatto si «disaccoppia» e l'audio **segue il dito**. Dito fermo = disco fermo = silenzio, come su un giradischi reale.
- **Mappatura fisica:** Δposizione audio = Δangolo (in giri) × 1.8 s (a 33⅓ giri/min; in generale × 60/giri_min). Rotazione **oraria = avanti, antioraria = indietro con audio in reverse**, a qualsiasi velocità, compresi i movimenti rapidi *avanti-indietro* tipici dello scratch (baby scratch, scribble).
- **Rendering:** velocità di lettura = derivata della posizione, con clamp (proposta ±6×) e smoothing di pochi ms per evitare zipper noise senza perdere reattività; interpolazione di qualità (cubica/Hermite); eventuale filtro anti-alias alle alte velocità. Il tocco non deve mai produrre click.
- **Rilascio:** il piatto torna a 1× con la curva del motore (≈ 100–300 ms, configurabile). Se rilasci con velocità angolare alta (**flick**) il disco continua a girare e rallenta; un flick all'indietro può dare un **backspin** (extra).
- **Slip mode** (opzione, spenta di default): durante lo scratch il brano «scorre» virtualmente e al rilascio riprende dalla posizione virtuale.
- **Freno/avviamento del motore:** pausa = il piatto rallenta con calo del tono; play = riparte con salita del tono. Tempi regolabili (0–3 s) in Impostazioni → Giradischi.
- **Aptica:** tick leggeri e vibrazione continua proporzionale alla velocità (Core Haptics), disattivabili.
- **Limiti onesti:** lo scratch funziona solo su brani **locali** (non su riferimenti online, §11). Per tracce lunghe (DJ mix) il PCM è tenuto in una **finestra** attorno al playhead (±30–60 s), decodificata in background; uscendo dalla finestra si ridecodifica in modo asincrono con fallback alla posizione più vicina. Attenzione a priming/padding di MP3/AAC e a VBR senza header: la mappatura tempo↔frame va verificata con test (vale anche per il gapless, §8).
- **Contratto Audio↔UI:** il confine fra gesto e motore (`ScratchController`) è definito in §8.

**Altri gesti**
- **Conflitto di gesto da risolvere (ADR in S0.3a):** sul disco un trascinamento è già lo scratch, quindi «tap = play/pausa», «swipe orizzontale = cambia brano» e «swipe giù = riduci» non possono convivere nella stessa zona senza regole. Proposta, da validare e misurare (falsi positivi: §19 #1):
  - **Zona del disco = mano e scratch.** Un tap breve sul piatto (durata < ≈ 150 ms e movimento < ≈ 8 pt) = play/pausa (con freno/avviamento); oltre quelle soglie il disco si disaccoppia e vale lo scratch. Le soglie non devono aggiungere latenza percepibile allo scratch, e al disaccoppiamento non ci sono salti né click: la mappatura parte dall'angolo del primo contatto.
  - **Cambio brano:** swipe orizzontale **fuori dal disco** (area titolo/artista o fascia della cover): il disco scivola via, entra il successivo col suo pressing. **Riduzione a mini-vinile:** trascinamento verso il basso dall'area alta/maniglia del player, **fuori dal disco**: il disco rimpicciolisce e vola nella sua posizione. Entrambe restano disponibili anche come pulsanti.
- **Barra di avanzamento** con scrub, bolla del tempo, tick aptici; **−10 s / +10 s**, precedente (se < 3 s dall'inizio → brano precedente, altrimenti riparte), successivo, **mi piace**, **shuffle**, **ripetizione** (off/tutti/uno), **coda** (riordino a trascinamento, «riproduci dopo»), **sleep timer**, velocità di riproduzione, **AirPlay** (`AVRoutePickerView`), condividi, vai ad album/artista, info brano, testo, EQ rapido, crossfade.
- **Alternativa accessibile:** ogni azione del vinile è raggiungibile anche senza gesto (pulsanti, scrub regolabile con VoiceOver).

### 7.4 Karaoke
- Testo sincronizzato (LRC): riga attiva evidenziata con **riempimento progressivo** (per parola, interpolato nella durata della riga), scroll fluido con centratura, **tap su una riga = seek**, **offset regolabile** (persistente per brano), modalità **schermo intero** (sfondo Aura, testo grande), fallback al testo non sincronizzato; «nessun testo» e **brano strumentale** sono stati gestiti con grazia, non errori.
- La sincronia compensa la latenza di uscita (`outputLatency`, §8).
- Extra: **editor tap-to-sync** (l'utente sincronizza a mano) con salvataggio locale ed export LRC.
- Onestà tecnica: le fonti danno tipicamente sincronia **a riga**; la sincronia vera per parola richiede allineamento forzato (costoso). Parti dall'interpolazione proporzionale ai caratteri.

### 7.5 Background e lock screen
Riproduzione in background, **Now Playing** con artwork (la cover, oppure il disco col suo pressing come opzione: §4.3), comandi remoti (play/pausa, avanti/indietro, ±10 s, seek, mi piace), gestione interruzioni (chiamate, Siri), cambi di route (cuffie scollegate → pausa) e **riavvio dell'engine** dopo `AVAudioEngineConfigurationChange`. Live Activity: extra, solo se la firma gratuita lo consente.

### 7.6 Mini-vinile (sostituisce la barra del mini-player)
Quando il player è ridotto, al posto della solita barra piatta resta un **mini-vinile fluttuante**: lo *stesso* disco del player (principio «un solo disco», §4.1), in piccolo, che gira, col suo pressing e la sua etichetta.

- **Forma:** Ø 64–88 pt (default 72, regolabile S/M/L), etichetta = cover, **anello di progresso** sottile attorno al disco (oppure braccio miniaturizzato: scegli in Fase 3 con mockup). Gira alla stessa velocità angolare del disco grande (angolo = funzione del playhead) e si ferma/riparte con la curva del motore.
- **Posizione:** **trascinabile ovunque** nell'area sicura (mai sotto Dynamic Island, barra di stato, home indicator). Aggancio magnetico a bordi/angoli con molla e tick aptico (opzione on/off); posizione **persistente** per orientamento e dimensione schermo; default in basso a destra sopra la tab bar. Si scansa dalla tastiera e non esce mai dallo schermo dopo una rotazione o un cambio di dimensione.
- **Gesti:** *tap* → apre il player (transizione condivisa: il disco cresce e si posa sul piatto) · *doppio tap* → play/pausa (il disco rallenta/riparte col motore) · *pressione prolungata* → azioni rapide (precedente, successivo, mi piace, coda, sleep) · *trascinamento* → sposta · *lancio* (flick) → inerzia fino all'ancora più vicina. Durante lo scroll veloce diventa semi-trasparente; opzione «parcheggio» a bordo schermo (mezzo disco visibile, tap per richiamarlo).
- **Accessibilità:** un solo elemento VoiceOver («Mini-player: titolo, artista, play/pausa») con azioni personalizzate (apri player, play/pausa, precedente, successivo, mi piace, **sposta in un angolo**: alternativa al trascinamento). Reduce Motion: il disco non gira, resta l'anello di progresso. Target ≥ 44 pt. **Stile «Barra classica»** sempre disponibile in Impostazioni → Giradischi (consigliato con VoiceOver/Switch Control attivi).
- **Prestazioni:** costo marginale ≤ 2% CPU e **0 frame persi** durante il trascinamento; nessuna animazione a schermo spento o in background; layer pre-renderizzato ruotato dalla GPU, angolo risincronizzato col playhead (deriva visibile ≤ 3°); anche aggiornamento a 30 Hz se non cambia la resa.
- **Architettura:** overlay a livello di radice, sopra la navigazione e sotto i modali a schermo intero; stato del disco condiviso con il player (`DiscModel`). La **transizione condivisa overlay → player** è la parte tecnicamente più delicata: provala in S0.3b e decidi con ADR (overlay SwiftUI vs finestra UIKit dedicata) misurando fluidità e gesti.
- **Aperto (proponi tu):** come non coprire azioni in fondo/a destra nelle liste, mini-scratch col dito sul mini-vinile, comportamento sopra i modali, effetto «needle drop» al play.

---
## 8. Motore audio

**Formati:** MP3, AAC/M4A, ALAC, FLAC, WAV, AIFF (nativi). OGG/Opus fuori scope v1.

**Funzioni:** **gapless** sample-accurate; **crossfade** 0–12 s (curva equal-power); **EQ 10 bande** + preamp + preset (flat, bass boost, voce, «warm vinyl»…); limitatore anti-clipping; **normalizzazione loudness** (EBU R128/ReplayGain: usa i tag ReplayGain/iTunNORM se presenti, calcola il resto all'import in background; attivabile); velocità di riproduzione con o senza conservazione del tono; fade anti-click (30–80 ms) su play/pausa; sleep timer con fade; **«vinyl mode»** opzionale (fruscio/crackle *sintetico* procedurale, spento di default, nessun campione protetto), base audio dell'Era di §4.4. **Percorso trasparente:** con EQ flat, limiter inattivo e loudness spenta il segnale deve passare in bypass reale (principio «suono onesto», §4.1).

**Gapless, onestamente:** 0 campioni di gap/overlap è garantibile per file con informazioni gapless (iTunSMPB, header LAME/Xing) e per i formati lossless; per MP3 senza header il padding non è recuperabile: documentalo come limite. Gestisci anche il cambio di sample rate fra tracce consecutive (44.1 ↔ 48 kHz).

**Architettura suggerita (da validare in S0.2)**
- `AVAudioEngine` con due player node (A/B) per crossfade/gapless; catena EQ → limiter → mixer.
- **Scratch:** durante il tocco, hand-off a un `AVAudioSourceNode` custom che legge PCM decodificato in una **finestra** attorno al playhead con interpolazione e direzione ± (reverse); mini-crossfade di pochi ms al passaggio per evitare click.
- **Render thread real-time safe:** nessuna allocazione, lock o Swift runtime pesante nel callback; ring buffer lock-free. **Atomics:** `Atomic` e `Mutex` del modulo `Synchronization` richiedono iOS 18+; se il target minimo è iOS 17 usa atomics in C (target C/ObjC minimo) o `swift-atomics`. Decidi con ADR in S0.2, legato alla domanda 1 (§18.1).
- **Clock master = sample time dell'engine:** unica fonte di verità per vinile, barra, testi. **Compensa `outputLatency`** (e la latenza della route) in modo che ciò che vedi coincida con ciò che senti.
- `AVAudioSession` `.playback`, gestione interruzioni/route e `AVAudioEngineConfigurationChange` (riavvio dell'engine).
- **Test deterministici** con manual rendering mode su CI.

**Contratto Audio↔UI** (ADR in S0.2/S0.3a; è qui che vive il budget dei 30 ms)
- Interfaccia `ScratchController` posseduta da `audio-engineer` e usata da `vinyl-ui-engineer`: `begin(angle, timestamp)`, `move(deltaAngle, timestamp)`, `end(angularVelocity, timestamp)`. Il lato audio la converte in posizione/velocità target (§7.3).
- Stato condiviso **lock-free** (posizione e velocità target) fra main thread e render thread.
- Ipotesi da validare in S0.3a: input dal dito con `UIView` + `touchesMoved` (touch *coalesced*, `UITouch.timestamp`) e `CADisplayLink`, ospitato in `UIViewRepresentable`, invece di `DragGesture` SwiftUI.

**Coda (`PlaybackQueue`, modello puro e testabile):** shuffle equo senza ripetizioni (opzione anti-clump per artista; i brani con «non mi piace» pesano meno), repeat, «riproduci dopo»/«aggiungi in coda», persistenza di coda e posizione tra i lanci.

---

## 9. Import e riconoscimento

### 9.1 Ingresso
Una libreria vera (migliaia di brani) non si importa file per file. Canali, in ordine di preferenza:
1. **Selettore cartella ricorsivo** (URL security-scoped): l'utente indica una cartella e Sonance la scandisce.
2. **Cartella condivisa del PC via SMB:** su Windows si condivide la cartella; su iPhone, Files → «Connetti al server»; poi import dal selettore (zero codice; **da verificare con una prova**: velocità di enumerazione e copia su cartelle grandi).
3. **Cavo:** Apple Devices (Windows) supporta File Sharing → cartella **Sonance** visibile in Files (`UIFileSharingEnabled` + `LSSupportsOpeningDocumentsInPlace`). Verifica la convivenza con iTunes/AltServer in S0.1.
4. «Apri con Sonance» e selettore documenti multiplo.
5. *Extra:* **Wi-Fi Transfer** (mini server HTTP su LAN con `Network.framework`, permesso rete locale), tramite il protocollo `ImportSource` (§18.2).

**Decisione da registrare in ADR:** cartella visibile `Sonance` come *inbox* (i file vengono ingeriti e spostati) con libreria in Application Support (raccomandato), oppure come libreria visibile.

Copia nel sandbox, **dedup per hash** (prima un hash parziale: dimensione + primo/ultimo MB), import in background con avanzamento non bloccante e ripresa dopo crash. **Validazione:** file illeggibili, troncati, a 0 byte o protetti da DRM vengono segnalati nell'Inbox, mai importati in silenzio.

### 9.2 Riconoscimento «Artista - Titolo» (ottimizzalo al massimo)
Strategia a cascata: **(1)** tag incorporati (ID3v2/MP4 via AVFoundation; **FLAC/Vorbis: la lettura via AVFoundation è storicamente inaffidabile → verifica in S0.5 e, se serve, parser minimo dei blocchi VORBIS_COMMENT/PICTURE in `SonanceCore`**) → **(2)** nome file → **(3)** verifica online → **(4)** revisione umana.

Il parser deve gestire:
- Separatori ` - `, ` – `, ` — `, `_`; numeri di traccia iniziali (`01 -`, `01.`).
- Multi-artista: `feat./ft./featuring/with/&/x/,/;` → artista primario + ospiti.
- Rumore da scartare: `(Official Video)`, `[HD]`, `(Lyrics)`, `(Audio)`, `[320kbps]`, URL; **versioni da conservare** come attributo: `(Live)`, `(Remix)`, `(Acoustic)`, `(Remastered 2011)`.
- **Ambiguità:** trattini nei nomi (AC-DC, Jay-Z), titoli con « - »: genera **candidati multipli** e scegli con punteggio (dizionario degli artisti già in libreria + lookup MusicBrainz).
- Unicode NFC, case-fold, accenti, apostrofi tipografici; italiano («e», «feat.»).

**Output:** `ParsedName { artists[], title, version, confidence 0–1, candidates[] }`. Soglie: **≥ 0.85** automatico; **0.5–0.85** automatico ma «da verificare»; **< 0.5** → Inbox «Da rivedere». Correzione a un tap tra i candidati + **«ricorda questa scelta»** (alias persistenti).

**Corpus di test:** ≥ **500** nomi con esito atteso, in due parti. **(a) Sintetico e anonimo**, anche avversario, in `tests/fixtures/filenames.tsv`: sta nel repo e lo usa la CI. **(b) Reale**: l'utente esporta i nomi file della propria libreria (es. `Get-ChildItem -Recurse -File | Select-Object -ExpandProperty Name`) e lo tiene **solo in locale** in `tests/fixtures/private/`, in `.gitignore` e mai nel repo (§14); serve a misurare l'accuratezza in locale (richiede la toolchain locale di §3) e nei report si riportano solo le **metriche**, mai i nomi. Fuzz test. **Accuratezza** = match esatto di artisti + titolo dopo normalizzazione; obiettivi in §19. Con corpus piccoli l'intervallo di confidenza è largo: riporta anche il numero di casi.

### 9.3 Pipeline metadati online
Asincrona, cache su disco con TTL e *negative caching*, backoff esponenziale, coda unica con priorità (elemento visibile > background), annullabile, tollerante all'offline. **Privacy:** impostazione per disattivare le ricerche online, query minime, nessun identificativo dell'utente.

| Dato | Fonte proposta | Note (verifica termini e limiti correnti) |
|---|---|---|
| Identificazione brano | **MusicBrainz** (ricerca recording) | ~1 richiesta/s, **User-Agent identificativo obbligatorio** |
| Cover album | **Cover Art Archive** (via MBID della release) | miniature 250/500/1200 |
| Immagine artista | **Deezer** API pubblica; fallback Wikimedia/Wikidata (rispetta licenza/attribuzione) o immagine generata | niente chiave; controlla i termini |
| Tracklist album (brani «disabilitati») | MusicBrainz release | — |
| Testi | **LRCLIB**: `/api/get` richiede tutti e quattro i parametri (track_name, artist_name, album_name, duration; tolleranza ±2 s); se manca l'album nei tag usa `/api/search`; campi `syncedLyrics` (LRC), `plainLyrics` e flag `instrumental` (testi nulli su un brano strumentale non sono un errore) | gratuita, senza chiave; User-Agent identificativo |
| Altri da valutare | iTunes Search API (artwork), TheAudioDB, AcoustID/Chromaprint (fingerprint, extra) | solo se i termini sono gratuiti |

Documenta ogni servizio in `docs/DATA_SOURCES.md` (limiti, attribuzione, fallback, kill-switch). **Testi:** protetti da copyright → uso personale, cache locale, nessuna ridistribuzione.

---
## 10. Playlist, statistiche, impostazioni

**«Mi piace» e «non mi piace»:** «mi piace» = preferito. «Non mi piace» **non cancella nulla**: penalizza il brano in shuffle e nelle playlist automatiche, ed è reversibile.

**Playlist automatiche:** *Ascoltati di recente*, *Più ascoltati*, *Preferiti*, *Dell'anno*, *Artisti preferiti* (punteggio = ascolti + like − skip con decadimento), *Appena aggiunti*, *Mai ascoltati*, **Per mood**.
- **Mood, onestamente:** è soggettivo. Proposta: feature calcolate **sul dispositivo** all'import (BPM, energia RMS, brillantezza spettrale con Accelerate; opzionale sentiment del testo con NaturalLanguage) → 4–6 cluster (Chill, Energia, Malinconia, Focus, Notte…) con **override manuale** che alimenta il modello. Misura sulla libreria reale; non promettere precisione. L'analisi è in coda a bassa priorità, annullabile e riprendibile.
- **Manuali:** crea, rinomina, riordina, duplica; **cover** personalizzata (PHPicker + ritaglio) o generata (collage/gradiente Aura). Extra: regole smart combinabili.
- **Statistiche:** `plays`, `skips`, `completion%`; «ascolto» valido se ≥ 30 s o ≥ 50%.

**Impostazioni:** statistiche (top brani/artisti, ore, serie storiche, «Sonance Year») · **temi** (almeno 4: *Notte*, *Crema*, *Aura* dinamico dalla cover, *Carbone* OLED: proponi i nomi finali) · **equalizzatore** · **crossfade/dissolvenza**, gapless, loudness · sleep timer · **Giradischi** (sensibilità dello scratch, freno/avviamento, slip mode, vinyl mode, **Era (§4.4, se approvata)**, aptica; **vinile: pressing dalla cover / nero classico / colore fisso**; **mini-player: vinile fluttuante / barra classica**, dimensione e aggancio del mini-vinile) · lingua · gestione libreria (re-scan, Inbox, **backup/ripristino JSON+file**, pulizia cache) · metadati online on/off · chiavi API (Keychain) · **scadenza della firma** (leggi la data da `embedded.mobileprovision` e mostra il conto alla rovescia) · **Avanzate → Diagnostica** (§16.1) · informazioni e crediti delle fonti (incluso l'avviso sull'uso di YouTube API Services con link ai Termini di YouTube e alla Google Privacy Policy).

---

## 11. Scopri / YouTube — la realtà prima del design

**Fatti verificati sulle policy ufficiali di YouTube API Services (novembre 2026):** vietano di consentire la **riproduzione in background** del player, di **scaricare o separare l'audio** dal video, di bloccare/modificare il player o le pubblicità. La Data API ha quota predefinita di 10.000 unità/giorno e `search.list` è costosa (100 unità a chiamata → ≈ 100 ricerche/giorno: verifica).
**Conseguenza:** i brani YouTube «come brani normali» (solo audio, background, EQ, vinile, scratch, karaoke) **non sono realizzabili in modo conforme**. Proponi all'utente:

- **Y1 — Conforme (raccomandata):** ricerca con Data API (**chiave personale dell'utente** in Impostazioni → Keychain), riproduzione con **IFrame Player in `WKWebView` visibile**, in primo piano, con badge **«Riproduzione online — richiede connessione»**. Requisiti tecnici e di conformità:
  - **Referer obbligatorio:** dal 2025 il player incorporato richiede di identificare il client con l'header `Referer`; senza, il video non parte (errore 153). In `WKWebView` carica `https://www.youtube.com/embed/<id>` con il `Referer` impostato sulla request.
  - **Conservazione dei dati:** titoli, nomi dei canali e descrizioni vanno aggiornati o cancellati entro **30 giorni**. Persisti **solo l'ID del video**; i metadati hanno TTL ≤ 30 giorni e si rileggono con `videos.list`; offline mostra un placeholder.
  - **Informativa:** Impostazioni → Crediti dichiara l'uso di YouTube API Services con link ai Termini di YouTube e alla Google Privacy Policy.
  - I risultati si salvano in libreria come **riferimenti** (ID + metadati con TTL) e finiscono in playlist/artisti/album con icona «online», alternabili in coda ai brani locali, ma **senza** EQ/crossfade/scratch/background. Testo LRCLIB accanto al player: facoltativo, con offset manuale.
- **Y2 — Fonti gratuite con audio completo:** **Audius**, **Jamendo** (CC), **Internet Archive** (anche *Great 78 Project*, che calza con l'estetica a vinile): vere tracce in streaming con EQ e vinile. Verifica API e licenze (alcune richiedono una chiave gratuita: in Keychain come per YouTube). L'engine lavora su file locali: lo streaming implica **download progressivo in cache** e poi la pipeline locale. Copertura mainstream bassa → taglio «scoperta indipendente».
- **Y3 — Estrazione/streaming non ufficiale da YouTube:** **non inclusa**. Viola i ToS di YouTube, può violare il copyright, è fragile. Se l'utente vorrà parlarne, farlo esplicitamente, con i rischi sul tavolo; non implementarla di default.

Se Y1 non convince, **proponi di eliminare la feature** invece di svilirla. In Fase 8 il primo passo è **S8.0**: prova del player con Referer, quota reale e TTL dei metadati, più la rilettura delle policy ufficiali di YouTube API Services (potrebbero essere cambiate dopo novembre 2026).

---
## 12. Requisiti non funzionali (budget misurabili)

| Area | Obiettivo |
|---|---|
| Fluidità | 60 fps garantiti, **120 fps su ProMotion** (se usi `CADisplayLink`/animazioni custom verifica `CADisableMinimumFrameRateDuration`); < 1% di frame persi durante scrub, vinile e trascinamento del mini-vinile. **Misurata su iPhone con la Diagnostica (§16.1), non sul Simulator** |
| Avvio | Home interattiva ≤ **1.2 s**; splash puramente estetica (≈ 1.6–2.2 s), saltabile, mai bloccante |
| Latenza | tap play → suono ≤ 100 ms; **gesto scratch → audio ≤ 30 ms** nelle condizioni definite in §19 #1 |
| Memoria / liste | ≤ ~200 MB con 10.000 brani; scroll fluido (liste lazy, miniature con ImageIO, cache) |
| Batteria | animazioni ferme a schermo spento/background; niente polling; indicizzazione e analisi in background (verifica `BGProcessingTask` con firma gratuita) |
| Dimensione | app < 40 MB; dipendenze esterne minime (preferisci i framework Apple) |
| Accessibilità | Dynamic Type, VoiceOver (alternative ai gesti del vinile e del mini-vinile), Reduce Motion/Transparency, contrasto AA, target ≥ 44 pt |
| i18n | Italiano (primario) + inglese, String Catalog |
| Privacy | solo dati locali, nessun tracker, permessi minimi |
| Resilienza | offline-first, import idempotente, migrazioni DB versionate, DB crash-safe (WAL), backup/ripristino |
| Sicurezza | chiavi in Keychain, ATS attivo, nessun dato personale nei log |
| Diagnostica | attivabile da Impostazioni → Avanzate; overhead 0 se spenta, < 1% se accesa |

**Dati:** **SQLite (GRDB) con FTS5** consigliato per controllo e velocità su librerie grandi; SwiftData accettabile se i criteri sono soddisfatti. Decidi con ADR. Entità di massima (indicative): `Track`, `Album`, `Artist`, `Playlist`, `PlaylistItem`, `PlayEvent`, `LyricsCache`, `ImageCache`, `Palette`, `AliasRule`, `ImportItem`, `OnlineRef` (solo ID + metadati con TTL).

---

## 13. Il team di agenti e la politica dei modelli

### 13.1 Politica dei modelli e budget Fable (unica fonte di verità)
Usa gli **alias** (`haiku`, `sonnet`, `opus`, `fable`), non versioni fisse: restano validi quando i modelli si aggiornano.

**Fatti (verificati a novembre 2026; ricontrolla la documentazione corrente se qualcosa non torna).** Su Max, Fable è incluso fino al 50% dei limiti settimanali, si consuma più in fretta degli altri modelli e ha un **contatore settimanale separato**; ogni uso di Fable erode anche il budget totale condiviso con Opus/Sonnet. I limiti (finestra di 5 ore + settimanali) sono condivisi con tutti gli agenti e con la chat su claude.ai.

**Dove usare `fable`** (se ambiguità, lunghezza o difficoltà lo giustificano): Gate 0b e decisioni architetturali difficili da invertire · progettazione e nucleo real-time del motore audio e dello scratch · bug non risolti dopo 2 tentativi con altri modelli · **review di fine fase** · lavoro lungo e autonomo (descrivi il **risultato atteso**, non i passi). Per tutto il resto usa `opus`/`sonnet`.
- **`/goal`:** per sessioni lunghe solo con **condizione verificabile e clausola di stop** (es. «…oppure fermati dopo 20 turni»); mai su Fable senza tetto: non ha un budget di token integrato e `/clear` lo annulla.

**Come usarlo**
- (a) Subagent con `model: fable` **solo se l'agente è per natura sempre-Fable** (`principal-engineer`). Altrimenti `model: opus` nel file e **override `fable` sulla singola invocazione** (parametro `model`, che prevale su quello del frontmatter): un `fable` scritto nel frontmatter consuma Fable a ogni chiamata.
- (b) Per la sessione principale chiedi all'utente `/model fable` (o l'avvio con `--model fable`) **all'inizio di una sessione dedicata**: non a metà, perché ogni modello ha la sua cache e il cambio ricalcola l'intera cronologia. **Sessioni consigliate (l'utente decide):** 0A su `opus`; 0B in una nuova sessione su `fable` (decisione già presa, §1); dal Gate 0a la Fase 1 in una **nuova sessione su `opus`**, dopo aver persistito il piano (§15); Gate 0b con `principal-engineer` o, se l'utente preferisce, in una sessione `fable` dedicata; review di fine fase con il `reviewer` in override `fable` (§13.3).
- **Escalation:** se un agente sbaglia pur con il contesto giusto → modello più grande (`haiku` → `sonnet` → `opus` → `fable`); se salta file, test o verifiche → effort più alto.
- **Effort:** default del modello; `high` sul lavoro core; `xhigh`/`max` solo su task mirati e solo se il confronto mostra un vantaggio (`max` tende a ragionare troppo); abbassa sul lavoro meccanico. Scegli l'effort all'inizio della sessione: su alcuni modelli cambiarlo a metà ricalcola la cache.

**Misurare e frenare** (tu non leggi il contatore, l'utente sì)
- **Pre-flight** (all'avvio della prima sessione e prima di ogni sessione su `fable`; ciò che riguarda l'account lo verifica l'utente; l'esito si annota nel Brief e in `STATE.md`):
  1. Claude Code aggiornato (`claude update`) e `fable` presente in `/model`.
  2. Variabili d'ambiente che annullano la politica per agente **non impostate** (né nel sistema né nella chiave `env` dei file `settings.json`): `CLAUDE_CODE_SUBAGENT_MODEL_FORCE` (insieme a `CLAUDE_CODE_SUBAGENT_MODEL` impone un unico modello a ogni subagent, ignorando frontmatter e override per invocazione; la seconda da sola è solo un fallback nelle versioni recenti) e `CLAUDE_CODE_EFFORT_LEVEL` (prevale sull'effort dichiarato negli agenti).
  3. **Advisor** non configurato (verifica con `/advisor` e che non ci sia `advisorModel` nelle impostazioni): è lo strumento sperimentale con cui il modello principale consulta un modello più forte, anche Fable, e i subagent ereditano l'advisor configurato; consumerebbe Fable fuori dal registro. Si attiva solo con un ADR.
  4. **Usage credits disattivati** nelle impostazioni dell'account: senza crediti il superamento dei limiti ferma il lavoro invece di addebitare, e il vincolo «costo zero» (§2) è garantito dall'account, non solo dalla disciplina.
- All'inizio di ogni sessione chiedi all'utente di incollare `/usage` (barre *totale* e *Fable*) e annota in `STATE.md` come è scalata la barra Fable. Tieni in `STATE.md` un **registro** (data, agente, scopo) di ogni invocazione Fable.
- **Soglie sulla quota Fable inclusa:** **ambra al 70%** (≈ 35% del limite settimanale) → Fable solo per Gate, review di fase e bug bloccanti; **rosso al 90%** (≈ 45%) → niente Fable, passa a `opus`. Segnala la soglia raggiunta. A ogni fine fase ricorda di controllare Impostazioni → Utilizzo.
- **Guardia di costo:** Fable oltre la quota inclusa richiede *usage credits*, che violano il vincolo «costo zero». Se compare una richiesta di consenso per crediti (o «Requires usage credits» nel picker) **fermati, non accettare e chiedi all'utente** (alternativa: `opus`). Claude Code può passare da solo a Opus a metà sessione (per crediti richiesti o per un filtro di sicurezza): dopo ogni cambio verifica il modello effettivo con `/status`.
- **Guardia meccanica:** `settings.json` (§14) mette in `ask` le invocazioni Fable dei subagent (`Agent(model:fable)` e `Agent(principal-engineer)`): ogni uso passa dall'utente e il registro resta affidabile. Verifica con `/permissions` che le regole risultino attive. Non coprono `/model fable` né l'advisor: per quelli valgono pre-flight e soglie.
- **Advisor come alternativa (da valutare in 0B):** potrebbe sostituire il `principal-engineer` per i secondi pareri, perché vede l'intera conversazione senza un contratto di delega. È sperimentale: misura il costo prima di adottarlo e, se lo adotti, fissa con un ADR quando può essere consultato.
- **Limiti d'uso:** pianifica le sessioni sulla finestra di 5 ore e sul tetto settimanale, aggiorna `docs/STATE.md` spesso e, se ti avvicini a un limite, **chiudi ordinatamente** (stato salvato, commit) invece di lasciare lavoro a metà.
- **Budget Fable per fase:** in Fase 0B proponi la tabella *Fable per fase* (dove sì, dove no; includi la stessa sessione 0B) e rispettala.

### 13.2 Principi del team
Pochi agenti con ruoli netti (**≤ 10 subagent**), **creati just-in-time** (Fase 1: solo quelli che servono agli spike; Fase 2: il resto); `description` brevi (il budget complessivo è ~15.000 token); **tool minimi**; `omitClaudeMd: true` per gli agenti che bastano a sé stessi; `maxTurns` (40–60) solo come tetto anti-deriva; **sequenziale di default**, parallelo solo per lavori davvero indipendenti; ogni agente risponde con un **riepilogo ≤ 25 righe** e scrive i dettagli in `reports/`.

### 13.3 Proposta iniziale (modificabile)

| Agente | Ruolo | Modello | Effort | Note |
|---|---|---|---|---|
| `architect` (sessione principale) | decisioni, ADR, coordinamento, **direzione creativa e Idea Lab** | scelto dall'utente: `opus` in 0A e dalla Fase 1, `fable` nella sessione 0B (§1) | `high` | tu |
| `principal-engineer` | **secondo parere** read-only su architettura e problemi difficili | `fable` | `high` | solo lettura + ricerca web; invocato **solo** a Gate 0b, decisioni difficili da invertire, bug bloccanti (budget Fable) |
| `audio-engineer` | engine, gapless, crossfade, EQ, scratch sampler, session, **`ScratchController`** | `opus` | `high` | `memory: project`; override `fable` **per singola invocazione** (S0.2, nucleo real-time) |
| `vinyl-ui-engineer` | vinile, **pressing**, **mini-vinile**, gesti, animazioni, player, haptics | `opus` | `high` | il cuore dell'app |
| `app-ui-engineer` | tab, liste, schermate, temi, accessibilità | `sonnet` | `medium` | |
| `data-engineer` | DB, import, parser, **palette**, playlist, statistiche, client metadati/testi, cache | `sonnet` | `medium` | `high` sul parser |
| `brand-designer` | logo SVG, splash, icona, palette, motto, motion spec, **mockup** | `opus` | `high` | temporaneo (Fase 3) |
| `ci-release-engineer` | XcodeGen, Actions (Linux + macOS), IPA non firmato, guida sideload, screenshot | `sonnet` | `medium` | |
| `qa-engineer` | test, fixture, performance, **report Diagnostica**, analisi screenshot | `sonnet` | `medium` | |
| `reviewer` | review **sola lettura** a fine task; **validità/availability API prima del push** | `opus` | `medium` | a fine fase invocalo con `fable` |
| `scout` | ricerca doc/API (`API_NOTES.md`), mappa del repo, triage log CI | `haiku` | `low` | `omitClaudeMd: true` |

Template di file agente (`.claude/agents/<nome>.md`):

```markdown
---
name: audio-engineer
description: Use for AVAudioEngine work only (playback, gapless, crossfade, EQ, scratch sampler, audio session). Not for UI.
tools: Read, Edit, Write, Grep, Glob, Bash
model: opus
effort: high
maxTurns: 50
memory: project
---
<system prompt: role, boundaries, reference files in docs/, real-time-safe rules, summary format>
```

Regole: elenca nei `tools` **solo ciò che esiste su questo sistema**. Su Windows `Bash` richiede Git for Windows (opzionale: senza, Claude Code usa il tool `PowerShell`, che con Git installato è disponibile *accanto* a Bash): verifica con una prova ed elenca i nomi reali. Il nome agente è unico. Alla delega passa un **contratto breve**: obiettivo, file di input, vincoli, definizione di fatto, formato dell'output. Usa `memory: project` solo per 2–3 agenti (ogni memoria viene caricata a ogni invocazione).

---
## 14. Struttura del repository, gestione del contesto e applicazione delle regole

```
<radice>/
├─ CLAUDE.md                # ≤ ~150 righe: regole stabili + puntatori; importa @docs/STATE.md
├─ project.yml              # XcodeGen
├─ .gitattributes           # * text=auto eol=lf
├─ .gitignore               # build, DerivedData, *.ipa, *.mobileprovision, *.p12, .env, tests/fixtures/private/
├─ .claude/
│  ├─ agents/               # un .md per agente (creati just-in-time)
│  ├─ skills/               # procedure ricorrenti: handoff, ci-triage, adr, phase-report
│  ├─ rules/                # regole per path (es. audio.md → src/SonanceAudio/**)
│  └─ settings.json         # permessi (deny/ask/allow), env, hook
├─ .github/workflows/       # ci.yml, build-ipa.yml (runner e Xcode pinnati)
├─ docs/
│  ├─ STATE.md              # ≤ 80 righe: fase, decisioni vive, prossimi passi, blocchi, domande aperte, registro Fable
│  ├─ SPEC.md               # copia canonica di questa specifica (sola lettura: vedi permessi)
│  ├─ ARCHITECTURE.md  DESIGN.md  DATA_SOURCES.md  SIDELOAD_WINDOWS.md  API_NOTES.md  IDEAS.md
│  └─ adr/NNNN-titolo.md    # una decisione = un file ≤ 40 righe
├─ reports/                 # output generati, ≤ 1 pagina l'uno (spike-0, phase-N, review-<data>, perf, ci-budget); phase-0b = il piano approvato, ≤ 5 pagine
├─ tests/                   # fixtures sintetiche (filenames.tsv, cover generate da codice, audio brevi); fixtures/private/ = corpus reale, solo locale e ignorato da git; UI test, perf
├─ src/
│  ├─ SonanceCore/          # Swift package puro (compila su Linux): parser, matching, coda, LRC, scoring, palette
│  ├─ SonanceAudio/  SonanceData/  SonanceServices/  SonanceDiagnostics/
│  └─ SonanceApp/           # SwiftUI, design system (DiscView…), schermate
├─ assets/brand/            # SVG sorgenti + export
└─ tools/                   # script PowerShell (render asset, utility)
```
*(Adatta se il Gate 0b sceglie B o C. Il file di specifica può stare nella radice finché non viene spostato in `docs/SPEC.md`, a cura dell'utente o con un comando approvato, all'inizio della Fase 1.)*

**`CLAUDE.md` deve contenere solo:** identità del progetto in 5 righe, priorità e vincoli (§1–§2), comandi build/test/CI copiabili, convenzioni di codice, **politica di lingua**, regole di contesto (`@docs/STATE.md` è importato: si carica a ogni sessione, anche dopo `/clear`; non leggere artefatti di build; riassumi, non incollare), definizione di fatto, link ai docs, la precedenza «ADR approvato > `docs/SPEC.md`» e un **indice di `docs/SPEC.md`** (sezione → intervallo di righe) per letture mirate: la copia è di sola lettura, quindi l'indice resta valido. **Non duplicare questa specifica.** Le regole di un'area vanno in `.claude/rules/` con scope per path (si caricano solo quando servono). Le procedure ricorrenti sono skill (sotto), non prosa in `CLAUDE.md`.

**`.claude/settings.json` — applicazione meccanica delle regole.** `CLAUDE.md` è solo contesto; i **permessi sono applicati da Claude Code**, non dal modello: i divieti meccanici vanno qui. Valutazione in ordine *deny → ask → allow*. Base di partenza (verifica la sintassi corrente con `/permissions`: alcune forme con `:` sono ignorate o lette in modo letterale):

```json
{
  "permissions": {
    "deny": [
      "Read(**/build/**)", "Read(**/DerivedData/**)", "Read(**/*.ipa)", "Read(**/node_modules/**)", "Read(./.git/**)",
      "Edit(**/*.xcodeproj/**)", "Edit(docs/SPEC.md)"
    ],
    "ask": [
      "Bash(winget *)", "Bash(npm install *)", "Bash(pip install *)", "Bash(curl *)", "Bash(git push *)",
      "PowerShell(winget *)", "PowerShell(npm install *)", "PowerShell(pip install *)",
      "PowerShell(Invoke-RestMethod *)", "PowerShell(Invoke-WebRequest *)", "PowerShell(Invoke-Expression *)",
      "PowerShell(curl.exe *)", "PowerShell(git push *)",
      "Agent(model:fable)", "Agent(principal-engineer)"
    ],
    "allow": [
      "Bash(git status)", "Bash(git diff *)", "Bash(git log *)",
      "Bash(gh run list *)", "Bash(gh run view *)",
      "PowerShell(git status)", "PowerShell(git diff *)", "PowerShell(git log *)",
      "PowerShell(gh run list *)", "PowerShell(gh run view *)"
    ]
  }
}
```
**Bash e PowerShell sono due tool distinti con regole distinte:** su Windows, con Git for Windows Claude può usare entrambi, senza Git solo PowerShell; le regole `Bash(...)` non coprono `PowerShell(...)` e viceversa, quindi le regole stanno **in doppia copia**. Quelle per PowerShell hanno la stessa forma e riconoscono gli alias dei cmdlet (per esempio `irm`, `iwr`, `iex`). Le regole `ask` e `deny` coprono la forma abituale del comando e **non sono un confine di sicurezza assoluto** (per esempio `sh -c '…'` o il percorso completo del programma possono aggirare una regola su `curl`): sono un freno robusto, non una garanzia. Le regole `Agent(...)` applicano la politica Fable (§13.1). Dopo averle scritte verifica con `/permissions` che risultino tutte attive. Metti `Edit(docs/SPEC.md)` in deny **dopo** avere copiato la specifica. Eventuali hook su Windows in **PowerShell**.

**Skill del progetto** (`.claude/skills/<nome>/SKILL.md`, frontmatter `name` + `description` brevissima: le description restano sempre in contesto, il corpo si carica solo quando serve). Da creare in **Fase 1**: `handoff` (aggiorna `STATE.md` + checklist + messaggio per `/clear`: serve dal primo `/clear` e dal Gate 0b). In Fase 2: `ci-triage` (da `gh run view --log-failed` a riepilogo ≤ 25 righe), `adr` (template ≤ 40 righe), `phase-report` (`reports/phase-N.md` ≤ 1 pagina).

**Insidie Windows → macOS:** fine riga LF (`.gitattributes`, `core.autocrlf=false`), `core.longpaths=true`, maiuscole/minuscole dei path coerenti, niente symlink, bit eseguibile degli script (`git update-index --chmod=+x` oppure invocali con `bash script.sh`), **mai editare a mano il `.xcodeproj`** (XcodeGen), script in PowerShell, segreti solo nei secrets di GitHub. **Repo pubblico:** anche artifact, screenshot e log di CI lo sono: nessun brano, nessun dato personale o identificativo (nomi file reali della libreria, Apple ID, UDID, percorsi con il nome utente Windows, report di Diagnostica non ripuliti) e nessuna copertina reale nelle fixture. Il corpus reale dei nomi file sta solo in `tests/fixtures/private/`, in `.gitignore` (§9.2).

### Protocollo di sessione (uso intelligente dei token)
1. **Inizio:** `docs/STATE.md` è già nel contesto (import da `CLAUDE.md`); leggi solo i documenti che cita.
2. **Lavora per fette verticali**, sempre con una build eseguibile; contesto piccolo.
3. **Fine:** aggiorna `STATE.md`, scrivi un ADR se hai deciso, un report se l'output è lungo, fai commit (skill `handoff`).
4. **`/clear` solo in un punto sicuro, con handoff completo** (sotto); `/compact` con istruzioni solo se serve.
5. **Delega l'output rumoroso** (test, log, ricerche) a subagent che restituiscono riepiloghi.
6. **Preferisci CLI (`gh`, `git`) agli MCP server**: le descrizioni dei tool MCP consumano contesto.
7. Mai incollare log interi: `--log-failed`, coda, estratti.
8. **Non cambiare modello a metà sessione**: ogni modello ha la sua cache e il cambio ricalcola l'intera cronologia. Scegli l'effort all'inizio, perché su alcuni modelli cambiarlo ha lo stesso effetto.
9. **Regola del ROI:** non risparmiare su ciò che alza la qualità (modello ed effort adeguati sul core); risparmia su ciò che non la alza (letture inutili, log interi, agenti paralleli ridondanti). Prima di un'azione molto costosa dichiara il beneficio atteso.
10. Controlla `/context` quando la sessione si allunga.

### Quando consigliare `/clear` (senza danni a metà lavoro)
`/clear` azzera la conversazione (e un eventuale `/goal`): **non puoi eseguirlo tu, lo digita l'utente**. Il tuo compito è dirgli **quando** farlo e **come riprendere**. Ciò che non è su file va perso.

- **Punti sicuri:** fine di una fase (dopo review e checkpoint) · fine di una fetta verticale con build verde e commit · subito dopo un ADR o un report · prima di cambiare modello (es. `opus` → `fable`, §13.1) o tipo di lavoro · sessione molto lunga **e** lavoro in un punto di pausa.
- **Mai a metà di:** modifiche non committate · build o test rossi senza nota · debug CI in corso · spike in corso · subagent in esecuzione · decisione discussa ma non registrata.
- **Handoff obbligatorio** (skill `handoff`): 1) lavoro committato (o WIP su branch dedicato, con nota); 2) `docs/STATE.md` aggiornato (fase, task corrente, fatto / non fatto, file toccati, decisioni vive, domande aperte, rischi, **primo passo alla ripresa**, registro Fable); 3) ADR e report scritti per tutto ciò che è stato deciso o misurato; 4) nessun subagent in esecuzione; 5) messaggio all'utente di 3 righe, ad esempio: *«Puoi fare `/clear` ora. Stato salvato in `docs/STATE.md` (commit `<hash>`). Dopo il `/clear`, `STATE.md` si ricarica da solo: scrivi solo "Prosegui da <passo>".»*

Se non sei sicuro che sia un punto sicuro, **non consigliarlo**. Se un limite d'uso sta per scadere, fai l'handoff subito, prima che la sessione si interrompa.

---

## 15. Piano a fasi (ogni fase: DoD, `reports/phase-N.md` ≤ 1 pagina, checkpoint con l'utente, review del `reviewer`, ≤ 3 nuove idee per l'Idea Lab; eccezione: la 0B produce il piano in ≤ 5 pagine e fino a 5 idee)

| Fase | Contenuto | Uscita |
|---|---|---|
| **0A — Comprensione** (Plan Mode, solo chat; sessione su `opus`) | leggi la spec; comprensione; domande iniziali (§18.1) con default; prior sul Gate in 5 righe; **nessun file, nessun codice**, nessuna richiesta di approvazione di un piano; ricevute le risposte produci il **Brief 0A→0B** (§21) e fermati: la 0B si fa in una nuova sessione su `fable` (§1) | risposte dell'utente + Brief 0A→0B |
| **0B — Piano e Gate 0a** (Plan Mode; nuova sessione su `fable`: parte dal Brief e ne contesta le conclusioni dove serve, §1) | matrice del Gate (§3); piano degli spike; team, politica modelli per fase con **budget Fable**, struttura, installazioni; stime di CI e consumi; **punti di estensione** per le idee extra (§18.2); **Idea Lab iniziale** (§4.3) | piano approvato (**Gate 0a**) |
| **1 — Spike** | **primo atto, nella stessa sessione 0B subito dopo il Gate 0a: persisti il piano** (`git init` se serve, copia della spec in `docs/SPEC.md`, `reports/phase-0b.md` con il piano approvato, un ADR per ogni decisione di Fase 0, `docs/STATE.md` con fase, `ASSUNTO`, prossimi passi e registro Fable, e un **`CLAUDE.md` minimale** che importa `@docs/STATE.md` e rimanda a `docs/SPEC.md`, così la nuova sessione parte con regole e stato senza ripetere il prompt di lancio) e fai commit; poi consiglia una **nuova sessione su `opus`** (§13.1), in cui basta scrivere «Prosegui da `docs/STATE.md`». Quindi: scheletro minimo (`settings.json` con i permessi, skill `handoff`, CI minima, solo gli agenti necessari); S0.4 subito da PowerShell; S0.1 → S0.2 → S0.3a → S0.3b → S0.5 su iPhone, con Diagnostica | **Gate 0b**: A confermata o pivot (ADR) |
| **2 — Fondamenta** | agenti completi, skill rimanenti, docs, CI completa (Linux per il Core, macOS per app/UI test/IPA), guida sideload, ADR «Punti di estensione» | repo pronto e misurabile |
| **3 — Brand e design system** | concept logo (sceglie l'utente), splash, token (inclusi pressing e Aura), motion spec, `DiscView` v1, **mockup del mini-vinile**; **Idea Lab: idee forti** | identità approvata |
| **4 — Libreria** | DB, import (cartella ricorsiva, SMB, cavo), parser, palette, Inbox, Home, ricerca | importo i miei file e li vedo giusti |
| **5 — Player completo e mini-vinile** | coda, vinile + scratch, **pressing**, **mini-vinile**, player completo, lock screen, EQ, crossfade, sleep | l'esperienza centrale è fluida |
| **6 — Metadati e karaoke** | cover, artisti, tracklist «disabilitata», testi sincronizzati | album e artisti ricchi, karaoke che regge |
| **7 — Playlist, statistiche, impostazioni, temi** | §10 | app «completa» |
| **8 — Scopri** | **S8.0** (Referer, quota, TTL), Y1 (+ Y2 se approvata) | fonti online integrate in modo conforme |
| **9 — Rifinitura** | performance, accessibilità, casi limite, UX della scadenza firma, documentazione | release personale stabile |

---
## 16. Qualità, test e CI

- **Piramide:** unit (`SonanceCore`: parser col corpus sintetico e, in locale, col reale (§9.2), coda, LRC, scoring, palette) → integrazione (DB, import con audio sintetico generato da ffmpeg, engine in manual rendering) → **UI test XCUITest nel Simulator su CI con screenshot e video** → performance (`XCTMetric`: avvio, hitch di scroll, memoria; **solo regressioni relative sul Simulator**) → **checklist manuale su dispositivo (≤ 10 punti)** eseguita dall'utente con la Diagnostica (§16.1).
- **CI:** `ci.yml` (build, test, screenshot) e `build-ipa.yml` (manuale/tag: IPA non firmato come artifact). Job **Linux** per `SonanceCore` (costo 1×) e job **macOS** per app, UI test e IPA. **Repo pubblico:** `ci.yml` a ogni push. **Repo privato:** solo PR/manuale, con i minuti macOS contati ×10. Runner (solo **standard**: i larger runner sono a pagamento anche nei repo pubblici) e Xcode **pinnati**, azioni di terze parti pinnate per SHA, cache di SPM/Homebrew/DerivedData/`.build`, cancellazione dei run superati, `retention-days` bassi, secret scanning (es. gitleaks). Calcola e riporta il consumo di minuti in `reports/ci-budget.md`.
- **Anti-allucinazione API:** vedi §3 (punto 5): `docs/API_NOTES.md` + controllo del `reviewer` prima del push.
- **Loop di revisione visiva:** la CI produce screenshot di stati definiti (home, player in riproduzione, karaoke, mini-vinile in varie posizioni, chiaro/scuro, Dynamic Type grande, Reduce Motion, pressing con cover diverse); `qa-engineer` li ispeziona **prima** di coinvolgere l'utente.
- **Gate di qualità:** Swift 6 con controllo completo della concorrenza nei moduli audio/dati; warning come errori in `SonanceCore`; SwiftLint solo in CI (con consenso).
- **Checklist `reviewer`:** thread-safety real-time, memoria e retain cycle, main thread, segreti, ToS/limiti API, **esistenza e availability delle API Apple usate**, accessibilità, batteria.

### 16.1 Strumentazione di misura e diagnostica (senza Mac)
Senza Xcode e Instruments, i budget di §12 e i criteri di §19 si misurano **dentro l'app**. Modulo `SonanceDiagnostics`, attivabile da Impostazioni → Avanzate (overhead 0 se spento, < 1% se acceso):
- **HUD:** frame time e frame persi (`CADisplayLink`), underrun e tempo del render callback, `ioBufferDuration`, `outputLatency`, memoria (`phys_footprint`), latenza software gesto→audio (da `UITouch.timestamp` al primo campione renderizzato).
- **Log su file** (ring buffer, nessun dato personale) in `Documents/Logs`, visibile in Files e raggiungibile da Apple Devices.
- **Crash e hang:** MetricKit (da verificare con la firma gratuita in S0.1).
- **Report di testo condivisibile** (share sheet): è ciò che l'utente incolla dopo ogni checklist su dispositivo.
- **Limite onesto:** fps e hitch del Simulator di CI non sono rappresentativi; i budget assoluti si verificano **solo su iPhone**.

---

## 17. Protocollo di installazione (plugin, MCP, tool, skill)

Puoi proporre tutto ciò che ti serve. **Non scaricare né installare nulla senza consenso esplicito.** Prima di ogni installazione presenta una **Richiesta di installazione**:

1. Nome e versione · 2. Fonte ufficiale (URL) · 3. Cosa fa · 4. **Perché serve proprio ora** · 5. Alternativa senza installare · 6. **Costo e licenza (deve essere gratuito)** · 7. Permessi/rete/rischi · 8. Impatto su contesto e token (gli MCP aggiungono descrizioni di tool) · 9. Come rimuoverlo.

Attendi un **«OK» esplicito**. Mai `irm … | iex` / `curl … | sh` senza averne mostrato il contenuto; preferisci package manager ufficiali (es. `winget`) e versioni fissate, evitando release pubblicate da pochissimi giorni. (Le regole `ask` di `settings.json`, §14, coprono la forma abituale dei comandi in Bash e in PowerShell ma non sono un confine assoluto: il consenso resta una tua regola.)

Candidati (**nessuno installato di default**): GitHub CLI `gh` (CI e log; l'autenticazione la fa l'utente) · Git for Windows (se manca) · **Sideloadly** oppure **AltServer** (con iTunes e iCloud scaricati dal sito Apple, non dal Microsoft Store: verifica; controlla la convivenza con Apple Devices) · **SideStore** (da valutare in S0.1) · Node.js LTS o Inkscape (render SVG→PNG) · ffmpeg (audio di test) · **toolchain Swift per Windows** oppure **WSL2/Ubuntu** (una delle due è raccomandata per il type-check locale di `SonanceCore`: confrontale in 0B, §3, e motiva costo/beneficio) · SwiftLint e XcodeGen (solo in CI). **Nessun MCP all'inizio.**

---

## 18. Domande iniziali e idee extra

### 18.1 Domande iniziali all'utente (max 8, ciascuna con il tuo default)
1. **Modello/i di iPhone e versione di iOS** (ProMotion?). *Default: iOS 18+ se tutti i dispositivi lo supportano* (abilita `Synchronization`, MeshGradient per Aura, SwiftUI più recente); altrimenti iOS 17+ con atomics in C (§8). Se l'iPhone è su **iOS 26+**, chiedi anche la scelta su **Liquid Glass** (§4.2): *default: adozione consapevole sui controlli di sistema, disco e mini-vinile come componenti proprie*, con Xcode/SDK pinnato di conseguenza (ADR in 0B).
2. **Libreria:** quanti brani/GB, formati prevalenti e come li porterai sul telefono (cartella condivisa SMB, cavo con Apple Devices, Files/iCloud Drive, AirDrop). Puoi esportare l'elenco dei nomi file reali per il corpus del parser (§9.2)? Resta solo in locale.
3. **Quante persone usano l'app?** Se più di 1–2 pesano la firma a 7 giorni (e i 3 slot) e il valore della PWA.
4. **Account GitHub?** Repo **pubblico** (minuti macOS gratis; codice, artifact e log di CI visibili a tutti: nessun dato personale nel repo, §14), **privato** (≈ 190 min macOS/mese) o Codemagic?
5. **Rinnovo della firma:** un PC acceso sulla stessa rete Wi-Fi (AltServer) o vuoi provare SideStore?
6. **Feel dello scratch:** da DJ (reattivo, preciso) o più morbido? Ti interessano backspin, freno del motore e slip mode?
7. **Y2** (Audius/Jamendo/Internet Archive per audio completo e legale): la vuoi in «Scopri» accanto a Y1?
8. **Riferimenti estetici** (app, film, copertine), preferenze per i temi e **quanto osare** con pressing colorato e mini-vinile (default: osa; «nero classico» e «barra classica» sempre disponibili).

### 18.2 Idee extra e punti di estensione
**Backlog extra da valutare e prioritizzare (valore/costo):** scaffale Home con «pesca un disco» e Lato A / Lato B (con animazione di giro) · sleep timer con fade e **modalità serale** · editor tap-to-sync dei testi · **Night mode** (compressione dinamica) · **pitch fader ±8%** come sui Technics (opzionale, separato dallo scratch) · «Sonance Year» · vinyl crackle procedurale · **Era «Back to the Future»** (§4.4, idea dell'utente) · widget/Live Activity (se la firma gratuita lo permette) · **Wi-Fi Transfer** · i candidati «firma» di §4.3 (rituale del disco, lock screen come vinile, giradischi a schermo intero, suono-firma, cartolina disco). *Già nel core, quindi non extra:* pressing e mini-vinile (§4.3), Aura, scadenza della firma visibile e backup/ripristino (§10).

**Politica delle idee extra:** non si implementano finché il nucleo non è completo (**fine Fase 7**); poi l'Architect propone un backlog extra prioritizzato e l'utente approva cosa entra, anche nelle Fasi 8–9. **L'impatto architetturale, però, si valuta subito:** in Fase 0B e Fase 2, per ogni idea individua i punti di estensione necessari (protocolli/interfacce, campi dati, token di tema, hook nel motore audio, capability della firma) e predisponili **senza implementare la feature**. Registra tutto in un ADR «Punti di estensione». Esempi: `DiscModel`/`DiscView` condivisi e overlay di radice (mini-vinile) · palette nel DB e nei token di tema (pressing, Aura) · `ScratchController` (pitch fader, backspin) · modello Album (Lato A/B) · protocollo `ImportSource` (Wi-Fi Transfer) · `ArtworkProvider` (lock screen come vinile) · hook nel motore audio (suono-firma, night mode, carattere d'epoca dell'Era) · `EraProfile` (preset audio + tema + pelle del disco + giri/min) · capability della firma e condivisione dei dati (widget/Live Activity). Le idee nuove nascono e si valutano nell'Idea Lab (§4.3).

**Da sconsigliare:** sincronia testo parola-per-parola automatica, mood «AI» preciso, qualunque download da YouTube, CarPlay (entitlement non ottenibile gratis).

---
## 19. Criteri di accettazione chiave (soglie proposte: ricalibrale con un ADR se serve)

| # | Area | Criterio verificabile |
|---|---|---|
| 1 | Scratch | Una rotazione completa del piatto = 1.8 s di audio (±2%) a 33⅓ giri/min (in generale 60/giri_min s). **Latenza gesto→audio ≤ 30 ms in condizioni definite:** speaker integrato o cavo, `preferredIOBufferDuration` ≈ 5 ms; componente software da `UITouch.timestamp` al primo campione renderizzato ≤ 15 ms, più latenza hardware letta da `AVAudioSession`; misurata su iPhone con la Diagnostica; con Bluetooth non è garantita e va dichiarato in UI. Nessun click udibile su inversione di direzione e rilascio; ritorno a 1× entro ≤ 300 ms (configurabile); **0 cambi brano o riduzioni involontari in 60 s di scratch sul disco** (conflitti di gesto, §7.3) |
| 2 | Vinile | Angolo mostrato coerente col modello (`(playhead × 200°/s) mod 360°`, **senza** altri fattori di velocità): errore < 1° anche con velocità di riproduzione ≠ 1×; 120 fps su ProMotion con < 1% di frame persi in 60 s di scrub (misurati con la Diagnostica) |
| 3 | Background | Audio continuo ≥ 60 min a schermo bloccato; comandi lock screen funzionanti; ripresa dopo una chiamata |
| 4 | Gapless/crossfade | **0 campioni** di gap/overlap tra tracce consecutive con informazioni gapless o lossless (test con audio sintetico, anche con cambio 44.1 ↔ 48 kHz); crossfade equal-power con limiter a −1 dBFS: nessun picco oltre −1 dBFS; MP3 senza header: limite documentato |
| 5 | Parser | ≥ 95% di accuratezza sul corpus (≥ 500 nomi; misurata sul corpus reale in locale, o sul solo sintetico dichiarandolo se l'utente non lo fornisce; accuratezza = match esatto di artisti + titolo normalizzati); **precisione ≥ 99% sopra la soglia 0.85** (≤ 1 errore ogni 100 sopra soglia); riporta sempre il numero di casi |
| 6 | Import | 1.000 file senza bloccare la UI (< 1% frame persi); reimport = zero duplicati; ripresa dopo kill dell'app; **cartella ricorsiva da 10.000 file senza superare ~200 MB di memoria**; file illeggibili/DRM segnalati nell'Inbox |
| 7 | Album | Brani mancanti disabilitati e non riproducibili; contatore corretto; tap su un brano mancante ne spiega il motivo |
| 8 | Karaoke | Riga attiva corretta entro ±150 ms rispetto all'LRC **con compensazione di `outputLatency`**; offset persistente per brano; tap su riga = seek entro 100 ms; brano strumentale gestito (non è un errore) |
| 9 | Playlist automatiche | Si aggiornano entro 1 s da un ascolto o un like; criteri documentati e testati |
| 10 | YouTube (Y1) | Badge «online» sempre visibile; player ufficiale visibile e non modificato; **Referer corretto (nessun errore 153)**; nessun download; chiave utente solo in Keychain; **solo l'ID persistente, metadati con TTL ≤ 30 giorni**; informativa su YouTube API Services con link ai Termini di YouTube e alla Google Privacy Policy |
| 11 | Brand | Splash ≤ 2.2 s, saltabile, non ritarda la Home; 4 asset in SVG + PNG chiaro/scuro, verificati visivamente |
| 12 | Accessibilità | Ogni azione del player e del mini-vinile raggiungibile senza gesto (VoiceOver, incluso «sposta in un angolo»); Reduce Motion spegne le animazioni autonome (rotazione, wobble) mantenendo l'indicatore di progresso e la risposta diretta al dito |
| 13 | Firma | Impostazioni mostra i giorni alla scadenza (se la data è leggibile) |
| 14 | Pressing | Palette calcolata **una sola volta** per cover e salvata; colore armonizzato (luminanza e croma entro i limiti); contrasto AA del testo sull'Aura verificato su ≥ 10 cover di fixture generate da codice (monocromatiche incluse); nessun costo per frame; modalità «Nero classico» sempre disponibile |
| 15 | Mini-vinile | Trascinabile ovunque nell'area sicura, con aggancio opzionale e posizione persistente dopo rotazione; tap → player con transizione condivisa ≤ 350 ms; 0 frame persi in trascinamento; tutte le azioni raggiungibili con VoiceOver; «Barra classica» disponibile |
| 16 | Diagnostica | Overhead 0 se spenta e < 1% se accesa; report condivisibile e log in `Documents/Logs`; i criteri #1, #2, #3, #6, #15 e #17 sono misurati con essa |
| 17 | Era (se approvata) | Con l'Era spenta il segnale è identico a quello senza Era entro l'errore numerico (test in manual rendering); con l'Era accesa: nessuna latenza aggiunta allo scratch (#1), CPU aggiuntiva ≤ 3% misurata con la Diagnostica, nessun click non voluto a start/stop/seek, resa deterministica per brano (stesso seed = stessa resa); animazioni decorative ferme a schermo spento e statiche con Reduce Motion; contrasto AA; **giudizio dell'utente in ascolto A/B: «realistico, non artificioso»** |

---

## 20. Definizione di fatto e divieti

**Fatto** = funziona su iPhone reale · test verdi · budget di §12 e criteri di §19 rispettati e **misurati con la Diagnostica** (non solo dichiarati) · accessibilità verificata · documentazione aggiornata · `reviewer` ok · `STATE.md` aggiornato · **evidenza** (link CI, screenshot, report della Diagnostica), non solo «ho finito».

**Divieti:** nessun codice prima del Gate 0a approvato (eccezione: la Fase 1 che il Gate autorizza) · nessuna installazione senza consenso · nessuna dipendenza a pagamento · nessuna chiave nel repo · nessuna gestione di credenziali · mai editare a mano il `.xcodeproj` · nessuno scope creep silenzioso (le nuove feature sono proposte: §4.3) · nessuna lettura massiva «per sicurezza» · nessuna modifica silenziosa a questa specifica. I divieti principali sono rinforzati anche da `settings.json` (§14), che copre la forma abituale dei comandi ma non è un confine assoluto.

---

## 21. Output atteso dalla Fase 0

**Fase 0A (≤ 1 pagina, solo chat, Plan Mode; non chiedere l'approvazione di un piano)**
1. **Comprensione** del progetto (≤ 12 righe).
2. **Domande** (§18.1), ciascuna con il tuo default.
3. **Prior sul Decision Gate** in 5 righe.

Poi **fermati e attendi le risposte.** Ricevute le risposte, produci il **Brief 0A→0B** e fermati: la 0B si svolge in una nuova sessione su `fable` (§1). Solo se l'utente chiede *esplicitamente* di proseguire nella stessa sessione, passa alla 0B e dichiara che girerà sul modello di quella sessione, non su Fable.

**Brief 0A→0B** (≤ 40 righe, in un **unico blocco di codice copiabile**), in due parti nettamente separate. **Parte 1 — dati e decisioni dell'utente (non si riaprono):** contesto (Windows, Claude Code, tier Max, iPhone/iOS), esito del pre-flight (§13.1), risposte alle domande di §18.1, decisioni prese dall'utente durante la 0A. **Parte 2 — conclusioni di Opus (contestabili in 0B, §1):** `ASSUNTO` (default applicati), prior sul Gate aggiornato, obiezioni sollevate, domande ancora aperte. L'utente lo incolla nel prompt della sessione 0B, che non ha memoria della 0A.

**Fase 0B (≤ 5 pagine, tabelle compatte; nuova sessione su `fable`, Plan Mode; non rifare la 0A: parti dal Brief)**

Apri con le **divergenze dal Brief**: ciò che contesti delle conclusioni di Opus (parte 2), ciascuna con problema → alternativa → raccomandazione → costo; se non ne hai, scrivi «nessuna divergenza» con una riga di motivazione.

1. **Raccomandazione sul Decision Gate** con matrice (repo pubblico/privato, Codemagic, firma, SideStore, type-check locale con toolchain Windows o WSL2) e piano degli spike, più i **punti di estensione** per le idee extra (§18.2) e la **tabella dei dati riverificati** di §3 (obbligatoria per il Gate 0a).
2. **Team, politica dei modelli per fase con budget Fable, struttura e installazioni proposte** (tabelle).
3. **Stima dei consumi:** minuti di CI e piano d'uso dei limiti del piano Max.
4. **Rischi** — copri almeno questi e aggiungi i tuoi:

| Rischio noto | Mitigazione di partenza |
|---|---|
| Nessun compilatore iOS locale / ciclo CI lento | `SonanceCore` su Linux (+ type-check locale con toolchain Swift su Windows o WSL2), commit locali frequenti e push a fine fetta, `API_NOTES.md`, review pre-push, cache, runner pinnati |
| Misure su dispositivo impossibili senza Mac | Diagnostica in-app (§16.1), report condivisibile, MetricKit |
| Firma a 7 giorni / 3 app / 10 App ID | AltServer o SideStore, conto alla rovescia in app, bundle ID fisso, guida; le estensioni consumano App ID extra |
| Glitch audio real-time | sampler lock-free (atomics decisi in S0.2), test in manual rendering, review dedicata (`fable`) |
| Minuti macOS (repo privato ×10) | repo pubblico o Codemagic; Linux per il Core; budget di minuti dichiarato |
| ToS di YouTube (background, download, Referer, 30 giorni) | Y1 conforme, solo ID persistente + TTL, Referer, niente estrazione |
| Qualità e limiti delle API metadati; tag FLAC | cache, fallback, revisione umana, kill-switch; parser minimo per i FLAC |
| Limiti d'uso del piano Max (tetto Fable) | sessioni mirate, budget Fable per fase, soglie ambra/rosso, `ask` su Fable in `settings.json`, advisor spento e usage credits disattivati (pre-flight §13.1), `STATE.md` aggiornato, pausa ordinata |
| Capability della firma gratuita (widget, task in background, MetricKit) | verifica in S0.1 prima di progettare le feature |
| Costo di pressing e mini-vinile su fluidità, batteria e leggibilità | prototipo in S0.3a/S0.3b, layer pre-renderizzati, budget misurati, «nero classico» e «barra classica» sempre disponibili |
| Transizione condivisa overlay → player (SwiftUI) | prova in S0.3b, ADR su overlay SwiftUI vs finestra UIKit |
| Conflitti di gesto sul disco (scratch vs tap/swipe) | zone e soglie da validare in S0.3a, falsi positivi misurati (§7.3, §19 #1), azioni sempre disponibili anche come pulsanti |
| Liquid Glass e versione di Xcode/SDK | ADR in 0B (§4.2), prova del mini-vinile sopra la tab bar di sistema in S0.3b |
| Era «Back to the Future» (audio + animazioni): costo su batteria e fluidità, rischio di resa artificiosa | extra dopo il nucleo; cadenza ridotta; budget misurati (§19 #17); ascolto A/B con l'utente; bypass reale a Era spenta; punti di estensione predisposti (§4.4, §18.2) |

5. **Idea Lab iniziale:** ≤ 5 idee forti (§4.3), ciascuna con una descrizione visiva di ≤ 10 righe. Per l'Era di §4.4 (idea dell'utente, non conta fra le 5) proponi concept, punti di estensione, fase consigliata e costo.
6. **Decisioni di Fase 0 da trasformare in ADR** (primo atto della Fase 1, §15): toolchain locale, Xcode/SDK e Liquid Glass (§4.2), advisor sì/no (§13.1), tabella Fable per fase.
7. **Cosa ti serve dall'utente**, passo per passo (account GitHub e `gh auth login`, passi manuali per Sideloadly/AltServer, Modalità Sviluppatore, export dei nomi file da tenere solo in locale).

Poi **fermati e attendi l'approvazione** (Gate 0a); all'approvazione il primo atto è persistere il piano (§15).

---
*Fine della specifica. Se la tua lettura non arriva a questa riga, è parziale: riprendi con `offset`/`limit`.*
