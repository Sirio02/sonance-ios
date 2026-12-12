# Checklist slice 4.5 — backup, libreria vera, corpus reale

Cosa provare sull'iPhone con l'IPA della slice 4.5. Segna ok/NO per ogni punto e, alla fine, incolla in chat il
report della Diagnostica (Impostazioni → Avanzate → Diagnostica → «Aggiorna report»). Nel report ci sono solo
conteggi, mai nomi di brani.

## A. Installazione
1. Scarica l'IPA della slice (il numero è in `docs/STATE.md`) e installalo con Sideloadly (guida, sezione 3).
   Lascia attivo il rinnovo automatico.
2. Apri Sonance: Diagnostica, righe «persistenza … presente» ×4 e «Libreria» con lo schema e i brani.

## B. Import della libreria vera
3. Importa i brani di prova (cartella del PC via SMB in File, oppure copiali via cavo nella cartella di Sonance).
   Nota il tempo, a occhio, e se la lista resta fluida mentre importa.
4. Aspetta che il riconoscimento finisca (la sezione «Da rivedere» smette di crescere). Prova un brano di
   «Da rivedere»: conferma o correggi.
5. Lista: scorri fino in fondo, usa la barra A–Z, cerca un titolo, tocca un brano per suonarlo, guarda le copertine.

## C. Corpus reale (SPEC 19 #5)
6. Correggi `tmp/sonance-corpus.tsv` sul PC dove serve (le righe dubbie sono in `tmp/corpus-da-verificare.txt`).
7. Copialo via cavo nella cartella di Sonance (stesso posto dei brani).
8. Sonance → Impostazioni → Avanzate → «Corpus reale» → «Misura». Le righe di conteggio finiscono nel report.
   Se vuoi che migliori il parser, condividi l'elenco «Nomi non riconosciuti» e incollalo in chat: resta fuori dal
   repository.

## D. Backup e ripristino
9. Impostazioni → «Backup e ripristino» → «Includi l'audio» attivo → «Esegui backup…» → scegli una cartella del PC
   (SMB) o un disco. Tieni Sonance aperta fino alla fine. Sul PC controlla che ci sia la cartella
   `Sonance backup <data>` con dentro `manifest.json`.
10. Prova «Annulla» a metà di un secondo backup: la cartella incompleta sparisce, il primo backup resta.
11. **Prova di ripristino vero:** elimina Sonance dall'iPhone, reinstalla lo stesso IPA con Sideloadly, apri
    Sonance → «Ripristina da backup…» → scegli la cartella del backup → conferma. Alla fine chiudi Sonance dalle app
    recenti e riaprila. Controlla: brani, copertine, «Da rivedere», tema e pressing tornati; un brano suona.
12. (Facoltativo) Backup **senza** audio, poi reimporta gli stessi file: devono tornare a suonare (ricollegati),
    non comparire come doppioni.

## E. Controlli rimasti dalle slice 4.2-4.4
13. Condividi un file da un'altra app verso Sonance; chiudi Sonance a forza durante un import e riaprila (riprende).
14. VoiceOver: rotore A–Z anche sulle righe non ancora mostrate; titolo «Libreria» corretto.
15. Diagnostica: righe «Database», «Libreria», «Import», «Riconoscimento», «Backup», «Corpus reale».

## F. Novità della slice 4.5b (IPA #37)
16. Ricerca: scrivi qualcosa, poi scorri i risultati: la tastiera si chiude. Mentre la tastiera è aperta il
    mini-vinile sparisce e la X è libera; chiusa la tastiera, torna.
17. Home, subito dopo un import: la card «Riconosco i brani: N di M» avanza, con «Ancora circa N min». Se un
    servizio è occupato compare «In pausa fino alle …» con «Riprova ora». La riga «Da rivedere» sotto apre la lista.
18. Rifai la misura del punto 8 sullo stesso corpus (attesi circa 19 nomi non riusciti invece di 31) e condividi il
    testo con i 2 accettati sbagliati: ora mostra il valore applicato e quello atteso.

## G. Novità della slice 4.5c (riconoscimento più completo)
19. «Da rivedere»: conferma un brano scegliendo un candidato MusicBrainz. Entro qualche secondo il suo album
    mostra la copertina (se l'album non ne aveva una).
20. Se un servizio è occupato e restano solo brani in attesa, la card in Home dice «Riprende da solo alle HH:MM»;
    a quell'ora, con Sonance aperta, il riconoscimento riparte senza toccare nulla.
21. Importa qualche file già taggato con titolo e artista ma senza album o copertina (per esempio taggato con
    MusicBrainz Picard). Dopo l'import, con la rete, l'album e la copertina compaiono da soli; titolo e artista
    restano quelli dei tag. Nel report della Diagnostica la riga «Riconoscimento» mostra «arricchiti N».

## H. Novità della slice 4.5d (MusicBrainz lento)
22. Installa l'IPA #39 sopra quella attuale (la libreria resta; al primo avvio passa allo schema 5). Con brani
    ancora da riconoscere, il riconoscimento procede a pochi secondi per brano anche se MusicBrainz è lento; le
    pause brevi («In pausa fino alle …») durano meno di un minuto.
23. Diagnostica → condividi il log (`Documents/Logs`): a ogni fine giro c'è una riga «providers» con, per ogni
    servizio, le richieste («sent»), i rifiuti per sovraccarico («shed»), i timeout e le rinunce («busy»).
    Incollami quelle righe e il report (righe «Riconoscimento» e «Corpus reale»).
