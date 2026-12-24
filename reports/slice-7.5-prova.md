# Slice 7.3-7.5 — prova sull'iPhone (IPA #61, 24/12/2026)
iPhone 15, iOS 26.2.1, 112 brani. **Superata**, tranne la misura del mood, che l'utente ha deciso di togliere.

- **Statistiche, cartolina, volume uniforme, giradischi, impostazioni:** prove della checklist superate (utente).
- **Autotest:** 20 superati, 0 non superati, 1 non misurato («Play di un brano nuovo»: era il primo play).

| Misura | #60 | #61 | Limite |
|---|---|---|---|
| Primo play | 120,6 ms | 113,7 ms | 150 |
| Tocco → audio | 31,9 ms | 31,9 ms | 32 |
| Karaoke, riga attiva | 32,0 ms | 32,0 ms | 150 |
| Karaoke, tocco su una riga | 37,3 ms | 37,0 ms | 100 |
| Scorrimento della libreria | non misurato | 0 frame persi su 601 | < 1% |
| Memoria massima nell'autotest | 142 MB | **184 MB** | 200 |
| Memoria fuori dall'autotest | 163 MB | 177 MB | — |

- **Memoria:** entro il limite, ma 42 MB sopra la #60. Causa probabile, non dimostrata: l'autotest della #61 è partito dopo un paio di
  minuti d'uso, quello della #60 subito dopo l'apertura. Nel codice nuovo non ci sono cache senza limite e i buffer audio sono gli
  stessi. **Smentita dalla #62** (183 MB a freddo): vedi `reports/slice-7.6-prova.md`.
- **Database:** schema 15, 112 brani: migrazione a buon fine.
- **Uscite anomale:** 24, nessuna in più.
- **Mood:** 112 brani misurati, 0,31 s a brano, 9 senza tempo, sei gruppi da 12 a 28 brani. La misura funziona, i gruppi non convincono:
  troppo complessa e soggettiva. Tolta nella #62 (ADR 0048).
- **Non misurato:** i secondi a brano del volume uniforme (al momento del report era spento).
