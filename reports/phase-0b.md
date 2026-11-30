# Sonance — Piano di Fase 0B (Gate 0a)

> **Stato:** approvato dall'utente il 2026-11-30 (Gate 0a). Autorizza solo la Fase 1. Le decisioni sono negli ADR 0001–0012.

## Contesto
Sonance è un music player per iPhone sviluppato da Windows a costo zero (spec v2.3). La 0A (Opus) ha prodotto il Brief; questa 0B (Fable, Plan Mode, 2026-11-30) lo contesta dove serve, riverifica i dati di §3/§13.1 e chiede l'approvazione del **Gate 0a**, che autorizza **solo la Fase 1** (persistenza del piano, scheletro minimo, spike).
Pre-flight §13.1: dichiarato ok dall'utente; baseline `/usage`: **Fable 1% del settimanale**. Risposte ricevute in 0B: altri utenti tutti su iOS 26+ · da altre app solo file musicali (note vocali Opus fuori v1) · type-check locale con Swift per Windows.

## Divergenze dal Brief (parte 2)
| # | Conclusione di Opus | Problema → raccomandazione | Costo |
|---|---|---|---|
| D1 | Target minimo iOS 18 | L'unico telefono di prova è su iOS 26.2.1: i rami per iOS 18 sarebbero compilati e mai provati. → **Target iOS 26.0** (confermato dall'utente). `Synchronization` resta disponibile, nessun `#available` | Esclusi iPhone XS/XR e chi resta su iOS 18 |
| D2 | «Xcode 26 vs 27 conta meno» | Conta, ma per la **versione di Swift** (deve coincidere fra PC, CI Linux e Xcode) e per la stabilità dell'immagine. → **`macos-26` + Xcode 26.6 (Swift 6.3)** pinnati; Swift 6.3.x anche su Windows e Linux; simulatore 26.2 = iOS del telefono. Nessuna chiave `UIDesignRequiresCompatibility`. `xcode-27` ha stato non dichiarato: ADR di migrazione quando servirà | Nessuno ora |
| D3 | Backspin e slip «da aggiungere al contratto `ScratchController`» | Aggiungere casi a un contratto posizione/velocità moltiplica gli stati. → **`PlatterModel`**: un solo modello fisico (angolo, velocità angolare; coppie di motore, mano, attrito) di cui scratch, rilascio, flick, backspin, freno/avvio, slip (secondo playhead «fantasma»), pitch fader, 33/45/78 e wow/flutter dell'Era sono parametri. `begin/move/end` resta l'ingresso | 1 invocazione Fable per il progetto |
| D4 | Type-check locale solo per parser e logica | Il codice più rischioso (sampler) resterebbe nel ciclo CI da 10 min. → **kernel DSP in Swift puro** (`SonanceDSP`: lettura ±, Hermite, anti-alias, de-click, guadagni) testato sul PC in secondi con test «nessun click» matematici; `AVAudioSourceNode` lo chiama soltanto | Disciplina real-time (niente classi/allocazioni nel kernel); riserva: target C |
| D5 | Obiezione 60 Hz limitata ai fps | A 60 Hz i tocchi arrivano a pacchetti ogni 16,7 ms: «≤ 15 ms da `UITouch.timestamp`» (§19 #1) è irraggiungibile se misurato dal tocco più vecchio, e un inseguitore di posizione produce gradini udibili. → ADR: latenza misurata **dal tocco più recente del pacchetto**; inseguitore **a velocità** (accoppiamento mano–piatto) con tocchi coalesced/predicted; 120 Hz = «non verificato» | Nessuno: è una definizione, validata in S0.3a |
| D6 | No Share Extension «perché costa App ID» | Conclusione giusta, motivo debole (2 App ID su 10). Il rischio vero: la documentazione Apple **non conferma** che i document type bastino per comparire nel foglio di condivisione. → prova anticipata a **S0.1a** (solo `Info.plist` + `onOpenURL`, caso WhatsApp) | +30 min in S0.1a |
| D7 | «Ognuno con SideStore» | SideStore oggi è fragile: stabile 0.6.3 con login rotto («DO NOT USE SIGN-IN IS BROKEN ON 0.6.4 AND BEFORE»), fix solo in 0.7.0-alpha, errori da iOS 26.4+. → **Sideloadly primario** (dichiara iOS 7–27+, rinnovo automatico col PC acceso); SideStore valutato in S0.1b come deciso, ma a tempo (≤ 45 min) e mai come dipendenza. **Non aggiornare l'iPhone a iOS 27** finché S0.1 non passa | PC acceso ~1 volta a settimana |
| D8 | Apple ID dedicato «consigliato» | È una scelta quasi irreversibile: cambiare Apple ID cambia il Team ID, l'app diventa un'altra app e la libreria si perde. → deciso **prima della prima installazione**; **backup/ripristino anticipato a fine Fase 4** (era Fase 7) | 1 fetta anticipata |
| D9 | Componenti proprie = accessibilità rifatta a mano | Vero per la tab bar; per gli sheet no: → `SonanceSheet` su **presentazione UIKit custom** (`UIPresentationController`): aspetto nostro al 100%, modalità/VoiceOver/dismiss di sistema. S0.3b prova tab bar propria + overlay (non più «sopra la tab bar di sistema») | Riduce il costo di Fase 3/5 |
| D10 | Fable su «nucleo real-time di S0.2» | Fable rende di più sul **progetto** del kernel puro (verificabile in locale) che sull'idraulica `AVAudioEngine` (cicli CI). Gate 0b con `principal-engineer` a contratto stretto, non con una sessione intera | Meno Fable, non di più |

Nessuna divergenza su: prior **A**, repo pubblico, ADR 60 fps, formati misti, corpus sintetico, slip spento di default, regole di privacy.

## 1. Decision Gate — raccomandazione e matrice
**A (Swift/SwiftUI) confermata come prior.** B eredita CI e firma di A senza toglierne i rischi; C sacrifica il cuore (libreria locale da 5.000 brani, background, scratch) e resta l'unica uscita se la firma gratuita fallisse.

| Decisione | Scelta | Riserva / scartato |
|---|---|---|
| Repo e CI | GitHub **pubblico**, runner standard `macos-26` (arm64, 3 core, 7 GB) + job Linux per il Core | Privato: 12 $/mese ≈ 193 min macOS, insufficiente. Codemagic (500 min) solo se Actions è fermo |
| Xcode / target | Xcode **26.6**, Swift 6.3, target **iOS 26.0**, Swift 6 strict concurrency | Xcode 27.2 (Swift 6.4): rimandato |
| Liquid Glass | Componenti proprie (tab bar, sheet, disco); glass accettato solo su superfici di sistema transitorie (alert, menu, share sheet, picker, tastiera) | Chiave di compatibilità: no (ignorata da SDK 27) |
| Firma | **Sideloadly** + Apple ID fisso, rinnovo automatico | AltServer (riserva), SideStore (valutazione a tempo) |
| Type-check locale | **Swift 6.3.x per Windows** (`winget Swift.Toolchain` + Visual Studio 2022: Windows 11 SDK, MSVC x64) | WSL2 (VT-x spenta nel firmware: riverificato), Codespaces 120 core-h (riserva) |
| File dal PC via cavo | iTunes versione web (lo richiede già Sideloadly) | **Apple Devices: non installarlo** (toglie a iTunes la gestione dell'iPhone) |

**Corsia veloce anti-allucinazione (aggiunta mia):** primo stadio della CI = solo type-check dell'app (≈ 2–3 min, fallisce subito) + `tools/api-probe/` per provare una firma API prima di usarla. Il giudice delle API è il compilatore, non la lettura della documentazione.

### Spike (ordine per rischio; ognuno ≤ 1 sessione, esito in `reports/spike-0.md`, checklist utente ≤ 8 passi)
| Spike | Contenuto | Criterio di uscita / stop |
|---|---|---|
| S0.4 | API smoke test da PowerShell (MusicBrainz, CAA, Deezer, LRCLIB) | 4 risposte valide con rate limit e User-Agent |
| **S0.1a** | XcodeGen minimo → CI → IPA non firmato → Sideloadly → avvio; Modalità Sviluppatore; «Condividi → Sonance» da WhatsApp | L'app parte. **Stop:** se falliscono Sideloadly *e* AltServer si riapre il Gate (C o fermarsi) |
| S0.1b | Audio in background + lock screen; matrice capability (App Groups, `BGProcessingTask`, MetricKit, estensione); Diagnostica minima + log; data di scadenza; SideStore a tempo | Matrice compilata: decide widget/Live Activity |
| S0.2 | Sul PC: `PlatterModel` + kernel DSP con test. In CI: `AVAudioEngine` + EQ 10 bande + hand-off, manual rendering, gapless MP3/AAC | 0 underrun in 10 min su iPhone; test «nessun click» verdi |
| S0.3a | Disco, tocchi (`UIView`, coalesced/predicted), latenza, conflitti di gesto, percezione della rotazione, pressing da fixture generate | Latenza software ≤ 15 ms (definizione D5); 0 falsi positivi in 60 s |
| S0.3b | Tab bar propria + overlay di radice + transizione condivisa (SwiftUI vs finestra UIKit) | Transizione ≤ 350 ms, 0 frame persi in trascinamento |
| S0.5 | Tag MP3/M4A/FLAC/WAV, artwork, ReplayGain; parser Vorbis se serve | Tabella «tag letto sì/no» per formato |

### Punti di estensione (predisposti, non implementati; ADR completo in Fase 2)
| Punto | Serve a |
|---|---|
| `PlatterModel` (parametri: giri/min, coppia motore, attrito, pitch) | pitch fader, backspin, 33/45/78, wow/flutter dell'Era |
| `AudioEffectSlot` dopo il sampler, con stato del piatto in lettura e bypass reale | vinyl mode, Era, night mode, suono-firma, fader di taglio |
| `EraProfile` + `Track.eraOverride` | Era e override per brano |
| `DiscModel`/`DiscView` + overlay di radice; `DiscSkin` | mini-vinile, rituale, patina, solco-brano |
| `Palette` in DB + token di tema | pressing, Aura, temi |
| `ImportSource` | Files, «Apri con»/condivisione, Wi-Fi Transfer, cache Y2 |
| `ArtworkProvider` · `Album.sideBreaks` · `SigningCapabilities` | lock screen come vinile · Lato A/B · widget/Live Activity |
| `Track.envelope` (inviluppo di loudness calcolato all'import) | solco-brano, aptica del solco, normalizzazione |

### Dati riverificati (2026-11-30, fonti ufficiali; NC = `NON CONFERMATO` → verifica nello spike indicato)
| Dato | Valore trovato | Fonte |
|---|---|---|
| Runner standard nei repo pubblici | Gratis; «Larger runners are billed for public repositories» | docs.github.com/en/billing/concepts/product-billing/github-actions |
| Repo privato, piano Free | 12 $/mese; macOS 0,062 $/min, Linux 0,006 → ≈ 193 min (= spec) | idem |
| Artifact | 500 MB (privati), retention 90 gg; quota sui pubblici NC | idem |
| Immagini macOS | `macos-26` (= `macos-latest`, arm64), `macos-15`, più `xcode-27` (stato non dichiarato) | github.com/actions/runner-images |
| `macos-26` | Xcode 26.0.1–26.6 (default 26.6); simulatori iOS 26.2/26.4/26.5 | idem, `macos-26-arm64-Readme.md` |
| Xcode 26.6 / 27.2 | Swift 6.3, SDK iOS 26.5 / Swift 6.4, SDK iOS 27.2 | developer.apple.com/documentation/xcode-release-notes |
| Limiti runner | 6 h per job; 5 job macOS concorrenti | docs.github.com/en/actions/reference/limits |
| Codemagic | 500 min/mese, Mac mini M2, 1 build, timeout 120 min; stop a minuti finiti NC | codemagic.io/pricing |
| Swift | 6.4.3 stabile; Windows: `Swift.Toolchain` + VS 2022; `swift test` su Windows NC (prova all'installazione) | swift.org/install/windows |
| WSL2 | Richiede virtualizzazione + Virtual Machine Platform; sul PC è spenta nel firmware | learn.microsoft.com/windows/wsl/install-manual + verifica locale |
| Firma gratuita | 7 giorni, 3 app per dispositivo, 10 App ID; le estensioni consumano App ID | developer.apple.com/support/compare-memberships · faq.altstore.io |
| Capability con firma gratuita | NC → S0.1b | developer.apple.com/help/account/reference/supported-capabilities-ios |
| Modalità Sviluppatore | Passi confermati; comparsa dell'interruttore senza Mac NC → S0.1a | developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device |
| Sideloadly | v0.71.0, iOS 7–27+, iTunes e iCloud **versione web**, rinnovo automatico | sideloadly.io |
| AltServer | iTunes e iCloud da Apple; rinnovo Wi-Fi col PC acceso; iOS 26 NC | faq.altstore.io |
| SideStore | Login rotto ≤ 0.6.4; ultimo 0.7.0-alpha; iloader + LocalDevVPN; conta nei 3 slot | github.com/SideStore/SideStore/releases · docs.sidestore.io |
| Apple Devices | File Sharing sì; dopo l'installazione iTunes non gestisce più l'iPhone | support.apple.com/en-us/118290 |
| `UIDesignRequiresCompatibility` | Temporanea; ignorata se si compila per iOS 27+ (= spec) | developer.apple.com/documentation/bundleresources |
| iOS corrente | 27.2.1 (il telefono è su 26.2.1) | support.apple.com/en-us/100100 |
| `Synchronization` | iOS 18.0+ | developer.apple.com/documentation/synchronization/mutex |
| Document type → foglio di condivisione | NC → S0.1a | — |
| Opus / Ogg | Codec sì, contenitore Ogg NC (fuori v1) | developer.apple.com/documentation/coreaudiotypes |
| Max e Fable | Finestra 5 h + settimanale; «up to 50% of your weekly usage limits on Fable»; consumo più rapido; limite Fable separato (pagine non del tutto coerenti: fa fede `/usage`) | support.claude.com/en/articles/15424964 · 11049741 |
| Usage credits | Disattivabili in Settings > Usage; `claude -p`/SDK addebitano Fable senza chiedere → **mai `-p` con Fable** | support.claude.com/en/articles/12429409 |
| Subagent e permessi | Frontmatter di §13.3 confermato; override per invocazione prevale; `deny → ask → allow`; `Agent(nome)` ok; `Agent(model:fable)` NC → `/permissions` in Fase 1 | code.claude.com/docs/en/sub-agents · permissions |
| Advisor | Sperimentale; i subagent lo ereditano | code.claude.com/docs/en/advisor |

## 2. Team, modelli, struttura, installazioni
**Team just-in-time** (≤ 10 subagent; `memory: project` solo per `audio-engineer` e `vinyl-ui-engineer`):
| Fase | Agenti creati | Modello / effort |
|---|---|---|
| 1 | `scout` · `ci-release-engineer` · `audio-engineer` · `vinyl-ui-engineer` · `reviewer` | haiku low · sonnet medium · opus high · opus high · opus medium |
| 1 (fine) | `principal-engineer` (sola lettura, solo Gate 0b) | fable high |
| 2 | `data-engineer` · `app-ui-engineer` · `qa-engineer` | sonnet medium (parser: high) |
| 3 | `brand-designer` (temporaneo) | opus high |

**Fable per fase** (regola: ≤ 1 attività Fable per finestra di 5 h, ≤ 2 a settimana; ambra 70%, rosso 90%; registro in `STATE.md`)
| Fase | Fable | Uso |
|---|---|---|
| 0B | sì | questa sessione + persistenza del piano |
| 1 | 2 invocazioni | progetto `PlatterModel` + kernel DSP (`audio-engineer` in override); Gate 0b (`principal-engineer`) |
| 2, 3, 4 | no | solo escalation dopo 2 tentativi falliti |
| 5 | ≤ 3 invocazioni | integrazione real-time di scratch/backspin/slip; review di fine fase |
| 6, 7, 8 | no | review su `opus` |
| 9 | 1 invocazione | review finale |

**Advisor: no** (sperimentale, ereditato dai subagent, consumo fuori registro).
**Struttura:** quella di §14, con `src/SonanceCore` (parser, coda, LRC, palette, `PlatterModel`) e `src/SonanceDSP` puri, più `tools/api-probe/`.

**Installazioni** (ognuna con Richiesta §17 al momento d'uso, mai in blocco):
| Quando | Cosa | Perché |
|---|---|---|
| Fase 1, subito | GitHub CLI `gh` | repo, CI, log |
| Fase 1, S0.2 | Swift 6.3.x per Windows + Visual Studio 2022 (componenti minimi) | type-check e test locali |
| Fase 1, S0.1a | iTunes + iCloud (web, da Apple) + Sideloadly | firma e installazione |
| Fase 3 | renderer SVG→PNG (resvg o Inkscape: scelta allora) | asset di brand |
| Mai / non ora | Apple Devices, WSL, Node, ffmpeg (le fixture audio si generano in CI con `afconvert`), MCP | — |

## 3. Consumi
- **CI (0 $: repo pubblico, runner standard):** Core su Linux 2–3 min · type-check macOS 2–3 · build + unit 8–12 · UI test con screenshot 10–15 (a fine fetta, non a ogni push) · IPA 8–10. Fase 1 ≈ 40–50 push ≈ 500–700 min macOS: conferma che privato (193) e Codemagic (500) non basterebbero. Consuntivo in `reports/ci-budget.md`.
- **Piano Max 5x:** Fase 1 ≈ 7–9 sessioni `opus` (una per spike più correzioni), ognuna chiusa con handoff entro la finestra di 5 h. Raccolte e triage su `sonnet`/`haiku`. In questa 0B la raccolta dei dati è stata delegata a `sonnet`.

## 4. Rischi
| Rischio | Mitigazione |
|---|---|
| **Nuovo — cambi lato Apple rompono la firma gratuita** (già successo a SideStore) | S0.1a per primo; due strumenti; iOS non aggiornato; criterio di stop esplicito |
| **Nuovo — perdita della libreria** (Team ID diverso, app rimossa dopo la scadenza) | Apple ID fisso; backup/ripristino a fine Fase 4; bundle ID immutabile |
| **Nuovo — kernel Swift non real-time safe** | regole in `.claude/rules/audio.md`, contatore di underrun nella Diagnostica, riserva in C |
| **Nuovo — email e percorsi personali nei commit pubblici** | `user.email` = indirizzo noreply di GitHub; gitleaks + ricerca del nome utente prima di ogni push |
| **Nuovo — il tempo dell'utente per i test su iPhone è il collo di bottiglia** | checklist ≤ 8 passi, una sessione di prova per spike |
| Nessun compilatore iOS locale / ciclo lento | Core + DSP sul PC, corsia di type-check, `api-probe`, push a fine fetta |
| Misure senza Mac · conflitti di gesto · transizione overlay→player | Diagnostica (§16.1) · S0.3a · S0.3b, come da spec |
| Firma 7 giorni / 3 app / 10 App ID | Sideloadly automatico, conto alla rovescia in app, nessuna estensione finché S0.1b non le convalida |
| Glitch audio | kernel testato in locale + manual rendering + review Fable in Fase 5 |
| 60 Hz sul dispositivo di prova | ADR: 60 fps misurati, ProMotion «non verificato» |
| ToS YouTube · API metadati · tag FLAC | invariati (S8.0, cache/kill-switch, S0.5) |
| Limiti Max / tetto Fable | tabella sopra, `ask` su Fable, advisor spento, crediti disattivati |
| Pressing/mini-vinile, Liquid Glass, Era | layer pre-renderizzati e budget misurati · componenti proprie · extra dopo Fase 7 con bypass reale |

## 5. Idea Lab iniziale (nessuna si implementa senza OK esplicito)
1. **«Il solco è il brano»** (M, Fase 3→5). Come su un disco vero, i solchi mostrano la musica: l'inviluppo del brano è avvolto a spirale sul disco (un giro = 1,8 s). I passaggi quieti sono fasce lisce e scure, i pieni fasce fitte e brillanti; la puntina poggia esattamente su «adesso» e vedi arrivare il ritornello. Ogni brano ha un disco unico, e l'asimmetria naturale rende leggibile la rotazione senza polvere finta. Texture generata una volta per brano e ruotata dalla GPU: zero costo per frame.
2. **«Fader di taglio»** (S/M, Fase 5). Solo mentre una mano è sul disco compare, sotto il pollice dell'altra, una piccola leva: tagli il suono mentre scratchi (transformer, chirp). Lo scratch diventa uno strumento. Sparisce al rilascio: calma intatta.
3. **«Aptica del solco»** (S, Fase 5). Con la mano sul disco senti sotto il dito i colpi della musica che passano sotto la puntina (cassa, rullante), più fitti quanto più veloce muovi. Usa lo stesso inviluppo dell'idea 1.
4. **«Solco chiuso»** (S, Fase 5/7). A fine coda la musica non si spegne di colpo: la puntina entra nel solco finale e il disco continua a girare con un «tup» sommesso e sintetico a ogni giro, finché alzi il braccio o passano 30 s. Nella zona liscia attorno all'etichetta, incisi a mano come sui dischi veri, i tuoi dati del brano: ascolti, data di arrivo, una nota.
5. **«Patina»** (S, Fase 7). I dischi che ami si vedono: a ogni ascolto il disco prende micro-segni appena percettibili, deterministici. Un disco nuovo è lucido, il tuo preferito è vissuto. Solo visiva, disattivabile.

**Era (idea dell'utente, non conta fra le 5).** Nome UI, candidati: «Macchina del tempo», «Anni ruggenti», «78 giri». Concept: `EraProfile` = catena audio + token di tema + pelle del disco + 78 giri/min. Audio derivato dall'**angolo del `PlatterModel`**: eccentricità (wow una volta per giro), pop con seme (brano, giro, angolo), risposta da tromba acustica, mono opzionale. Aspetto **non figurativo** (ornamenti Déco, cartelli, seppia, line boil a 12 fps, iride): niente personaggi, che l'SVG da codice non rende bene. Punti di estensione: `AudioEffectSlot`, `EraProfile`, `Track.eraOverride`. Proposta dopo la Fase 7; costo L; 1 invocazione Fable per il modello audio.

## 6. Decisioni di Fase 0 → ADR (primo atto della Fase 1)
0001 Stack A e Gate · 0002 repo pubblico, `macos-26`, Xcode 26.6/Swift 6.3 · 0003 target iOS 26 · 0004 Liquid Glass: componenti proprie · 0005 toolchain locale Swift per Windows · 0006 firma: Sideloadly, Apple ID fisso, SideStore a tempo · 0007 dispositivo a 60 Hz e definizione della latenza (§19 #1, #2) · 0008 `PlatterModel` + kernel DSP puro · 0009 condivisione senza Share Extension, note vocali fuori v1 · 0010 advisor no + tabella Fable · 0011 backup anticipato a Fase 4 · 0012 punti di estensione (bozza).

## 7. Cosa mi serve da te
1. Approvazione di questo piano (Gate 0a).
2. **iPhone: non aggiornare a iOS 27** e spegni gli aggiornamenti automatici finché S0.1 non passa.
3. Scelta dell'**Apple ID per il sideload** (consiglio: dedicato) prima di S0.1a; le credenziali le digiti tu in Sideloadly.
4. GitHub: nome dell'account; dopo l'installazione di `gh` esegui tu `gh auth login`; imposta l'email noreply per i commit.
5. Un «OK» per ogni Richiesta di installazione (tabella §2).
6. Facoltativo: export dei nomi file, solo in locale in `tests/fixtures/private/` (ti do il comando in Fase 4).
7. Per ogni spike su iPhone: esegui la checklist e incolla il report della Diagnostica.

## Dopo l'approvazione — persistenza (stessa sessione, nessuna installazione, nessun push)
`git init` (LF, `core.longpaths`) · `.gitignore`, `.gitattributes` · copia della spec in `docs/SPEC.md` · `reports/phase-0b.md` (questo piano) · `docs/adr/0001…0012` (≤ 40 righe, in inglese) · `docs/STATE.md` (fase, `ASSUNTO`, prossimi passi, registro Fable) · `CLAUDE.md` minimale che importa `@docs/STATE.md` · commit. Nessun percorso con il nome utente Windows nei file. Poi: nuova sessione su `opus` con «Prosegui da `docs/STATE.md`».

## Verifica
- `git status` pulito e `git log` con il commit di persistenza; i file sopra esistono; `STATE.md` ≤ 80 righe, ogni ADR ≤ 40.
- Ricerca del nome utente Windows e di indirizzi email nei file tracciati: zero risultati.
- In una nuova sessione, «Prosegui da `docs/STATE.md`» riparte da S0.4 senza ripetere il prompt di lancio.
- Gate 0b: ogni spike chiude con il proprio criterio di uscita misurato (tabella §1), non dichiarato.
