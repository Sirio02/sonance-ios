# Slice 4.5 — prima prova sul telefono (12-12, IPA #36)

Solo conteggi: i nomi reali restano fuori dal repository (`tmp/`, ignorata da git).

## Corpus reale (SPEC 19 #5)
- Tabella di verità: 91 nomi di file reali (`tmp/sonance-corpus.tsv`), corretta dall'utente.
- Parser: **31 nomi su 91 non riusciti** → accuratezza ≈ **66%** (soglia SPEC: 95%). NON SUPERATO.
- Accettati in automatico ma sbagliati: **2**. Il totale degli accettati non è stato riportato (manca il report
  della Diagnostica), quindi la precisione non è ancora calcolabile.
- Cause principali dei 31: rumore incollato («TestoLyrics»), numero di traccia in mezzo, tre spazi al posto di «&»,
  trattino attaccato, versione con il nome del remixer; poi nomi senza separatore, troncati a 60 caratteri o senza
  artista, non risolvibili con regole.

## Problemi d'uso
- La tastiera della ricerca si chiude solo con la X, coperta dal mini-vinile.
- Il riconoscimento non mostra se sta lavorando: i brani in «Da rivedere» compaiono lentamente.

## Cosa segue
Slice 4.5b: sei regole nuove del parser (stima ≈ 12 nomi recuperati), card di stato del riconoscimento, tastiera.
Poi nuova misura sullo stesso corpus e checklist 4.5 completa.
