# Fase 8 — Scopri (report per il gate)
Periodo: 2026-12-24 → 12-26 (slice 8.0-8.3, IPA #63, ADR 0051-0053). Uscita richiesta dalla SPEC 15: **«fonti online integrate in modo
conforme»**.

**Esito del gate: superato il 26/12/2026.** IPA #63 superata sull'iPhone al primo tentativo (`reports/slice-8.3-prova.md`).

## Cosa c'è
- **Pagine di Scopri** (8.0, 8.1): pesca, scaffali per genere, ricerca e pagina del disco. Solo Internet Archive con licenza Creative Commons.
- **Ascolto sul disco** (8.2): il brano suona sul vinile come ospite, senza lasciare tracce in statistiche, playlist e backup.
- **Aggiungi alla libreria** (8.3): scaricamento che riprende, copertina, autore e licenza conservati (migrazione 16).

## Criteri
- **SPEC 19 #10 (YouTube) non si applica:** YouTube è fuori per tua scelta (ADR 0051).
- **Autotest:** 20 superati, 0 falliti, 1 non misurato. Tocco → audio 31,9 ms (limite 32), 0 frame affamati.
- **Velocità del sito:** un paio di secondi al massimo per brano, a occhio.
- **Memoria:** 174 MB il massimo dell'autotest, ma **191 MB a fine report** (limite 200). È il valore più alto letto finora: margine 9 MB.

## Non fatto o non ancora saputo
- **F3** (spazio libero letto sull'attore principale) e la memoria passo per passo: il report contiene solo le ultime 30 righe del log e
  quelle righe non ci sono. Serve il file di log completo.
- **O1:** foto dell'artista e testi si cercano per nome anche per la musica di Scopri; un omonimo può portare la foto sbagliata. Mai visto accadere: resta così.
- **F8** e quattro note minori della revisione Fable: `docs/BACKLOG.md`.

## Modelli: che cosa dicono i numeri
| Slice | Scrittura | Righe aggiunte | Difetti trovati | Ogni 1.000 righe |
|---|---|---|---|---|
| 8.0 regole e fonte | Opus | 1.205 | 15 | 12 |
| 8.1 pagine | **Sonnet** | 1.843 | 17 (almeno 3 dalle istruzioni o da codice più vecchio) | 9 |
| 8.2 ascolto | Opus | 1.537 | 15 | 10 |
| 8.3 aggiunta | Opus | 1.141 | 9, più 8 di Fable | 8, 15 con Fable |

Righe: solo il codice dell'app e dei pacchetti nel primo commit di scrittura, senza test né correzioni.
- **Sonnet per le pagine ha retto:** difetti in linea con Opus. Ma le pagine sono più facili di player e dati, e sono state rilette una volta in più.
- **Fable, un solo uso:** 8 difetti che le revisioni di Opus non avevano visto, nessuno bloccante; 6 corretti.
- **Le revisioni restano la parte che rende di più:** sull'iPhone non hai trovato problemi.
- **Il tempo perso è ancora l'attesa dei Mac di GitHub:** uno shard ne ha avuto uno solo al quinto tentativo.
- **Limite:** poche slice e compiti diversi. È un indizio, non una prova. I token dei sottoagenti non sono stati contati.

**Proposta per la Fase 9:** Sonnet per le pagine semplici, Opus per audio, dati, disco e revisioni, Fable una volta per la revisione finale
(già prevista dall'ADR 0010).

## Fase 9 — Rifinitura: contenuto proposto
1. **9.0 Correzioni e misure:** F8, F3 se il log lo conferma, memoria, i 776 ms di blocco quando Play toglie l'audio a un'altra app,
   importazione di 1.000 e 10.000 file (SPEC 19 #6, mai provata).
2. **9.1 Primo avvio e firma:** al massimo 3 pagine di benvenuto saltabili (SPEC 6), avviso di scadenza della firma, guida per le altre persone.
3. **9.2 «Il solco è il brano»** (I-01): prima una prova da guardare, poi decidi. Costa memoria, e il margine è poco.
4. **9.3 Chiusura:** accessibilità, pulizia delle sonde rimaste (widget di prova, attività in background vuota), revisione finale, documenti.

## Decisioni del gate
Confermate dall'utente il 26/12:
- Fase 8 chiusa; modelli della Fase 9 come proposto.
- O1: foto e testi cercati per nome anche per la musica di Scopri, come oggi.
- I-01: prima una prova con la memoria misurata, poi la decisione.
