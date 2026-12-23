# Fase 6 — Metadati e karaoke (report per il gate)
Periodo: 2026-12-21 → 12-22 (slice 6.0-6.6, IPA #55-#59, ADR 0045-0047), senza Fable. Uscita richiesta dalla SPEC 15:
**«album e artisti ricchi, karaoke che regge»**.

**Stato: bozza.** Manca la prova sull'iPhone della 6.6 (IPA #59, `docs/checklist-6.6.md`).

## Cosa c'è
- **Album** (6.1): elenco completo da MusicBrainz, brani mancanti spenti con il motivo, contatore «7/12 in libreria».
- **Artisti** (6.2, 6.5): foto da Wikimedia con autore e licenza, oppure scelta dal telefono.
- **Testi e karaoke** (6.3-6.5): da LRCLIB, riga intera accesa, tocco = salto, correzione per brano, schermo intero.
- **Modifica dati** (6.6, richiesta tua): titolo, artisti, versione e album di qualsiasi brano.

## Criteri (SPEC 19) — iPhone 15, 112 brani
| # | Prova | Esito |
|---|---|---|
| 7 Album | contatore e abbinamento: 15 test; un brano mancante non entra mai in coda: test; il tocco spiega il motivo: test dell'interfaccia; checklist 6.1 e 6.2 | **superato** |
| 8 Karaoke | riga attiva entro 35,0 ms e salto entro 33,3 ms (autotest #58, limiti 150 e 100); latenza d'uscita compensata: test; correzione che resta e brano strumentale: test e checklist 6.4 | **superato** |

- **La misura del karaoke** confronta la riga accesa con i tempi scritti nel testo. Se quei tempi sono imprecisi, la riga
  segue l'errore: c'è la correzione di 0,1 s per brano.
- **Copertura sulla tua libreria** (report #58): 52 brani cercati: 39 con il karaoke, 4 con le sole parole, 2 strumentali, 7 non trovati;
  foto automatiche per 11 artisti su 16.
- **Autotest #58:** 20 superati, 0 falliti. Primo play 115 ms, tocco → audio 31,9 ms.

## Non fatto o diverso dalla SPEC
- **Deezer** non usato: i termini non lo permettono (ADR 0045).
- **Editor dei testi** (sincronizzare a mano) e karaoke in orizzontale: in `docs/BACKLOG.md`.
- **Modifica dati** cambia un brano per volta: niente album o artista interi, anno e copertina.
- **Rischi:** tocco → audio a 0,1 ms dal limite; memoria a 175 MB su 200 nell'ultimo report.

## Decisioni per il gate
1. **Chiudere la fase?** Proposta: sì, se la prova della 6.6 è a posto.
2. **Backup:** fatto il 23/12, prima della IPA #59. Conviene rifarlo prima della Fase 7, che aggiunge dati nuovi.
3. **Editor dei testi:** proposta: no per ora; con la ricerca nuova i testi mancanti sono pochi.

## Piano proposto per la Fase 7 — Playlist, statistiche, impostazioni («app completa»)
- **7.0 Ascolti:** conteggio di ascolti e salti (valido da 30 s o dal 50%), sul telefono; base di tutto il resto.
- **7.1 Playlist manuali:** crea, rinomina, riordina, duplica, copertina scelta o generata.
- **7.2 Playlist automatiche** (#9): recenti, più ascoltati, preferiti, dell'anno, appena aggiunti, mai ascoltati.
- **7.3 Statistiche:** brani e artisti più ascoltati, ore, andamento, «Sonance Year».
- **7.4 Suono e giradischi:** volume uniforme tra i brani, velocità, freno, avviamento, slip mode, «Solco chiuso» (I-04).
- **7.5 Impostazioni e gate:** lingua, pulizia della cache, crediti delle fonti; criterio #9 sull'iPhone.
- **Playlist per mood:** prima una misura sulla tua libreria; se non è affidabile, si lascia fuori.

Nessuna installazione prevista. Niente Fable (ADR 0010).
