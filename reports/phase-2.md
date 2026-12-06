# Fase 2 — Fondamenta · report di chiusura (2026-12-06)

**Esito:** il repo è pronto e misurabile. Lo provano CI completa, Diagnostica, regole audio controllate sul codice
compilato e punti di estensione decisi. Le 5 fette sono state fatte in 2 giorni, senza Fable (ADR 0010).
Resta un controllo sul dispositivo (C4, scadenza della firma) prima della libreria vera.

| Fetta | Esito | Prove |
|---|---|---|
| 2.0 Regole audio, checklist di review, guida al sideload | fatto | `.claude/rules/`, `docs/SIDELOAD_WINDOWS.md` |
| 2.1 S0.6 riconoscimento | superato: 74/97 accettati in automatico, 0 sbagliati; niente ShazamKit con la firma gratuita | ADR 0021 |
| 2.2 Diagnostica come modulo, firma, uscite anomale, storage | fatto; reinstallazione e aggiornamento 11 → 19 conservano 4/4 posti | ADR 0022 (Proposed) |
| 2.3 CI completa | fatto; il controllo C2 ha trovato e fatto correggere 11 retain/release nel render | ADR 0023, `reports/ci-budget.md` |
| 2.4 Punti di estensione, fonti dati, report | fatto | ADR 0012, `docs/DATA_SOURCES.md` |

**Condizioni di Gate 0b (ADR 0020)**
- **C1** (riconoscimento prima degli ADR su estensioni e storage): rispettata.
- **C2** (sicurezza real-time): chiusa con un controllo in CI a ogni push e prima di ogni IPA. È ammessa una sola
  eccezione, motivata: 1 retain/release per callback nel thunk.
- **C3** (soak di 10 min con scratch): superata a orecchio (tua decisione).
- **C4**:
  - traccia sparita: causa corretta;
  - reinstallazione e aggiornamento: dati conservati;
  - **scadenza della firma: da provare** (punto 9 di `docs/checklist-2.2.md`). Con questo l'ADR 0022 diventa
    Accepted. Il rinvio a «prima della Fase 4» è una tua decisione del checkpoint, scritta nell'ADR 0020.

**Misure.** Mediana push→verde 6,4 min, coda macOS 0,1 min, 0 €. Totale 353 min macOS dal 1° novembre.

**Differenze dalla SPEC 14-15 per la Fase 2.** Nessun agente nuovo, come stabilisce l'ADR 0020. Sono invece
**scostamenti dalla SPEC**:
- `docs/ARCHITECTURE.md` e `docs/IDEAS.md` non ci sono ancora. Approvato: li scrivo in apertura della 3.0.
- `docs/DESIGN.md` nasce con la Fase 3.
- Le skill `ci-triage`, `adr`, `phase-report` non ci sono. Proposta da approvare: scriverle quando una procedura
  si ripete per la terza volta.

**Rischi aperti:**
- cambi lato Apple sulla firma gratuita;
- libreria persa al cambio di Team ID (backup a fine Fase 4);
- tempo che hai per i test sul dispositivo;
- termini di Deezer (prima della Fase 6).

**Piano proposto per la Fase 3 — Brand e design system** (senza Fable, ADR 0010)
- **3.0** Idea Lab «idee forti» (al massimo 3) e brief di brand: tre domande a te su riferimenti, nomi dei temi
  e quanto osare.
- **3.1** Tre concept di logo in SVG, generati da codice e senza asset esterni. Scegli tu.
- **3.2** Token: colori OKLCH, pressing, Aura e i 4 temi (Notte, Crema, Aura, Carbone, con i nomi finali da
  proporre). Poi tipografia e motion spec.
- **3.3** `DiscView` v1 con `DiscSkin` e mockup del mini-vinile. La transizione deve stare a **p95 ≤ 333 ms**;
  la molla va regolata (0,27-0,28 s) senza frame persi a riposo.
- **3.4** Chiusura con screenshot CI degli stati principali (nasce il `qa-engineer`) e report.
- Da decidere in Fase 3: cosa succede quando si scratcha un disco in pausa.
