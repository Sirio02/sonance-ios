# Fase 6 — Metadati e karaoke (report per il gate)
Periodo: 2026-12-21 → 12-23 (slice 6.0-6.6, IPA #55-#59, ADR 0045-0047), senza Fable. Uscita richiesta dalla SPEC 15:
**«album e artisti ricchi, karaoke che regge»**.

**Esito del gate (12-23): fase chiusa.** Tutte le prove sull'iPhone superate, fino alla IPA #59 (`reports/slice-6.6-prova.md`).

## Cosa c'è
- **Album** (6.1): elenco completo da MusicBrainz, brani mancanti spenti con il motivo, contatore «7/12 in libreria».
- **Artisti** (6.2, 6.5): foto da Wikimedia con autore e licenza, oppure scelta dal telefono.
- **Testi e karaoke** (6.3-6.5): da LRCLIB, riga intera accesa, tocco = salto, correzione per brano, schermo intero.
- **Modifica dati** (6.6, richiesta tua): titolo, artisti, versione e album di qualsiasi brano.

## Criteri (SPEC 19) — iPhone 15, 112 brani
| # | Prova | Esito |
|---|---|---|
| 7 Album | contatore e abbinamento: 15 test; un brano mancante non entra mai in coda: test; il tocco spiega il motivo: test dell'interfaccia; checklist 6.1 e 6.2 | **superato** |
| 8 Karaoke | riga attiva entro 35,0 ms e salto entro 40,5 ms (peggiori fra #58 e #59, limiti 150 e 100); latenza d'uscita compensata: test; correzione che resta e brano strumentale: test e checklist 6.4 | **superato** |

- **La misura del karaoke** confronta la riga accesa con i tempi scritti nel testo. Se quei tempi sono imprecisi, la riga
  segue l'errore: c'è la correzione di 0,1 s per brano.
- **Copertura sulla tua libreria** (report #59): 52 brani cercati: 40 con il karaoke, 4 con le sole parole, 2 strumentali, 6 non trovati;
  foto automatiche per 11 artisti su 16.
- **Autotest #59:** 19 superati, 1 non superato: tocco → audio 32,1 ms su 32, valore già accettato il 21/12. Primo play 106 ms.

## Non fatto o diverso dalla SPEC
- **Deezer** non usato: i termini non lo permettono (ADR 0045).
- **Editor dei testi** (sincronizzare a mano) e karaoke in orizzontale: in `docs/BACKLOG.md`.
- **Modifica dati** cambia un brano per volta: niente album o artista interi, anno e copertina.
- **Rischi:** tocco → audio oscilla tra 31,9 e 32,1 ms, a cavallo del limite; memoria a 173 MB su 200 nell'ultimo report.

## Decisioni del gate (12-23)
1. **Fase 6 chiusa.** Editor dei testi: rimandato, i testi mancanti sono pochi.
2. **Mood:** prima una misura sulla libreria; le playlist si fanno solo se i gruppi convincono.
3. **Idee approvate:** I-05 Patina, I-20 Cartolina disco, I-21 Disco dell'anno (oltre a I-04 Solco chiuso).
4. **Due sole IPA** nella Fase 7. Permesso per push, CI, IPA e `main` rinnovato per tutta la fase.

## Piano della Fase 7 — Playlist, statistiche, suono, impostazioni («app completa»)
**Primo blocco, IPA #60**
- **7.0 Ascolti:** tempo davvero suonato; ascolto valido da 30 s o dal 50%, altrimenti salto. Sul telefono, dalla #60 in poi.
- **7.1 Playlist automatiche** (criterio 9, entro 1 s): recenti, più ascoltati, preferiti, dell'anno, artisti preferiti, appena
  aggiunti, mai ascoltati. I «non mi piace» in fondo.
- **7.2 Playlist manuali:** crea, rinomina, riordina, duplica, elimina; copertina generata o dal telefono; comprese nel backup.

**Secondo blocco, IPA #61**
- **7.3 Statistiche:** classifiche, ore, andamento; Disco dell'anno; Cartolina disco.
- **7.4 Suono e giradischi:** volume uniforme, velocità (con il tono, come su un giradischi), freno, avviamento, slip mode, Solco
  chiuso, Patina.
- **7.5 Impostazioni:** lingua, pulizia della cache, crediti, avviso di ripristino, ritocchi. Misura del mood. Poi il gate 7.

**Fuori:** editor dei testi, regole combinabili, tono conservato, album interi in «Modifica dati», Era.

Nessuna installazione, nessun servizio online nuovo, niente Fable. Prima della #60 serve un backup: aggiunge tabelle al database.
