# Fase 1 — Spike · report di chiusura (2026-12-05)

**Esito:** Gate 0b **GO con condizioni**. Lo stack A (Swift/SwiftUI) è confermato. Decisione: ADR 0020.
La review è del `principal-engineer` (Fable, seconda e ultima invocazione Fable della Fase 1). Dettagli degli
spike: `reports/spike-0.md`.

## Spike (tutti superati sull'iPhone 15, iOS 26.2.1, 60 Hz)
| Spike | Esito | ADR |
|---|---|---|
| S0.4 API | superato | — |
| S0.1a firma gratuita, condivisione | superato | 0013 |
| S0.1b capability (background, Live Activity, widget) | superato | 0014 |
| S0.2 motore audio + kernel (19:54 senza buchi, callback max 0,40 ms) | superato | 0015, 0016 |
| S0.3a disco, latenza (16,2 / 31,9 ms a 2,5 ms di IO) | superato con criterio ricalibrato | 0017 |
| S0.3b tab bar, mini-vinile, transizione (p95 349,8 ms) | superato al limite | 0018 |
| S0.5 tag e formati | superato | 0019 |

## Condizioni da chiudere in Fase 2
1. Spike di riconoscimento S0.6 come fetta 2.1.
2. Sicurezza real-time controllata: regole audio e controllo del codice compilato in CI.
3. Prova di 10 minuti a 2,5 ms con il player aperto e scratchando.
4. Traccia sparita (build 4) e sopravvivenza dei dati a reinstallazione e scadenza, prima della libreria vera.

I criteri ammorbiditi (latenza, transizione) restano come soglie contro i peggioramenti. In Fase 3 l'obiettivo per
la transizione è p95 ≤ 333 ms.

## Piano della Fase 2 (5 fette, una per sessione, senza Fable)
- **2.0** Regole audio e checklist di review, guida al sideload. Tu verifichi il rinnovo automatico di Sideloadly
  prima del 12-12.
- **2.1** S0.6 riconoscimento. Criteri:
  - ShazamKit funziona con la firma gratuita;
  - su ≥ 100 file veri, ≥ 70% accettati in automatico con ≤ 1 errore;
  - nel report solo numeri, nessun nome.
- **2.2** Diagnostica come modulo, via le fixture dall'app, conto alla rovescia della firma, prove sul dispositivo
  (condizioni 3 e 4).
- **2.3** CI completa: test dell'app e smoke UI con screenshot, controllo del codice compilato, numero di build
  automatico, controllo dei dati personali, `reports/ci-budget.md`.
- **2.4** ADR sui punti di estensione, `docs/DATA_SOURCES.md`, report di fase, checkpoint con te.

Agenti: nessuno nuovo in Fase 2. Il ruolo di reviewer lo fa `/code-review` con la checklist.

## Consumi
- Fable: Fase 0B 1%→2%, Fase 1 al 8% settimanale (2 invocazioni su 2).
- CI: run solo su repo pubblico con runner standard, 0 €.

## Idea Lab
L'agente ha proposto 2 idee; tu le hai scartate. Restano le 5 proposte iniziali, nessuna approvata.
