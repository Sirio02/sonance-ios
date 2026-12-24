# Slice 7.0-7.2 — prova sull'iPhone (IPA #60, 24/12/2026)
iPhone 15, iOS 26.2.1, 112 brani. **Superata.**

- **Ascolti e playlist:** prove della checklist superate (utente).
- **Autotest:** 19 superati, 0 non superati, 2 non misurati («Play di un brano nuovo»: era il primo play; «Scorrimento della
  libreria»: nessuna misura).

| Misura | #59 | #60 | Limite |
|---|---|---|---|
| Primo play | 106,0 ms | 120,6 ms | 150 |
| Tocco → audio | 32,1 ms | **31,9 ms** | 32 |
| Karaoke, riga attiva | 27,0 ms | 32,0 ms | 150 |
| Karaoke, tocco su una riga | 40,5 ms | 37,3 ms | 100 |
| Memoria massima nell'autotest | 144 MB | 142 MB | 200 |

- **Database:** schema 14, 112 brani: le due migrazioni sono andate a buon fine.
- **Uscite anomale:** 24 (23 nella #59). L'ultima è del 24/12 all'1:12, prima di installare la #60: con la #60 nessuna in più.
- **Audio continuo in background:** 74 minuti, 0 frame affamati.
- **Memoria fuori dall'autotest:** 163 MB (173 nella #59).
