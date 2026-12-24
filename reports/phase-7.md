# Fase 7 — Playlist, statistiche, suono, impostazioni (report per il gate)
Periodo: 2026-12-23 → 12-24 (slice 7.0-7.6, IPA #60-#62, ADR 0048-0050), senza Fable. Uscita richiesta dalla SPEC 15:
**«app completa»**.

**Esito del gate: superato il 24/12/2026.** #60, #61 e #62 superate sull'iPhone.

## Cosa c'è
- **Ascolti e playlist** (7.0-7.2): ascolti valutati sul tempo davvero suonato, sette playlist automatiche, playlist tue con copertina,
  comprese nel backup.
- **Statistiche** (7.3): ore, grafico, classifiche, Disco dell'anno, Cartolina del disco.
- **Suono e giradischi** (7.4): volume uniforme, velocità, avvio e freno, slip mode, solco finale, segni del tempo.
- **Impostazioni** (7.5): lingua, spazio, fonti e licenze, avviso di ripristino.

## Criteri (SPEC 19) — iPhone 15, 112 brani
| # | Prova | Esito |
|---|---|---|
| 9 Playlist automatiche | regole nell'ADR 0048 e test; aggiornamento da solo, a occhio, nella checklist 7.2 (il tempo non è cronometrato) | **superato** |

- **Autotest:** 19 superati nella #60, 20 nella #61 e nella #62, nessuno fallito. Tocco → audio 31,9 ms (limite 32).
- **Memoria:** massimo 183 MB nella #62 (limite 200). Non è cresciuta: fuori dall'autotest 173 MB, come nella #59. Il massimo delle
  versioni prima era sottostimato (`reports/slice-7.6-prova.md`); va letto meglio nella prima IPA della Fase 8.

## Non fatto o diverso dalla SPEC
- **Playlist per mood:** misurate sulla libreria e scartate, troppo complesse e soggettive (tua decisione, 24/12).
- **Fuori, in `docs/BACKLOG.md`:** regole combinabili, velocità che conserva il tono.
- **Non misurato:** quanto ci mette il volume uniforme a misurare un brano.

## Modelli ed effort più alti per i sottoagenti: è servito?
**Cosa è cambiato:** sette incarichi di scrittura e tre revisioni, tutti con Opus.

| | Primo blocco | Secondo blocco |
|---|---|---|
| Incarichi di scrittura | 2 | 5 |
| Difetti trovati dalle revisioni | 3 | 7 |
| Errori del codice dell'app scoperti dalla CI (esclusi i test) | 0 | 0 |
| Problemi scoperti da te sull'iPhone | 0 | 0 |

- **A favore:** due IPA superate al primo tentativo (la #62 toglie solo codice). Nelle Fasi 5 e 6 più di una era tornata indietro con correzioni.
- **Le revisioni sono la parte che rende di più:** 10 difetti veri, tra cui audio mancante dopo una lunga presa in slip mode e uno schermo
  che poteva restare acceso senza fine.
- **Costo:** circa 2,4 milioni di token per i sottoagenti.
- **Limite di questo bilancio:** non c'è una prova alla pari con modelli più piccoli, quindi il merito non è dimostrato.
- **I tempi morti sono altrove:** l'attesa dei Mac di GitHub pesa più della scrittura del codice.

**Proposta:** Opus per la scrittura di audio, dati e disco e per tutte le revisioni; modelli più piccoli per ricerche, documenti e lettura
dei log. Da rivedere quando finisce l'usage doppio, il 31/12.

## Decisioni del gate
Confermate dall'utente il 24/12:
- Fase 7 chiusa.
- Sottoagenti: proposta accettata. La stessa analisi, con numeri e proposta, si rifà al gate di ogni fase successiva.
- Fase 8 avviata: prima la rilettura delle regole di YouTube, poi il piano. Nella Fase 8 Fable è ammesso dove l'architetto lo ritiene
  utile (eccezione all'ADR 0010; ogni uso resta annotato in `docs/STATE.md`).
