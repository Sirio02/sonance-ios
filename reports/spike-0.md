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
