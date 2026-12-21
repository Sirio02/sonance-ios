# Slice 5.6 — prova sull'iPhone (IPA #54, 21/12)
**Autotest: 17 voci superate, 1 non superata, 1 non misurata** su 19. Lo scratch a disco in pausa funziona sul telefono.
Giudizio a orecchio (`docs/checklist-5.6.md`, punto 1, 21/12): **nessun clic** quando la mano si appoggia; con un colpo secco
il disco gira e poi si ferma da solo. **Passato.** Tocco → audio 32,1 ms: **accettato** dall'utente (21/12), limite invariato.

| Voce | IPA #53 | IPA #54 | Obiettivo | Esito |
|---|---|---|---|---|
| **Scratch a disco in pausa** (autotest) | — | audio mosso 1,72 s su 1,72, resta in pausa | segue la mano | ok |
| Risveglio del motore sotto la mano (dal log) | — | 15, 17, 55, 56 ms (n 4) | — | i due da 55-56 sono i primi dopo l'avvio |
| **Tocco → audio, totale** | 31,9 ms | **32,1 ms** (software 16,5, uscita 15,6) | ≤ 32 ms | **no, di 0,1 ms** |
| Primo play dopo l'avvio | 73-104 ms | 103 ms (n 1) | ≤ 150 ms | ok |
| Play dalla pausa | max 38 ms | max 37 ms (n 3) | ≤ 100 ms | ok |
| Motore audio nell'autotest | 0 affamati | 0 affamati su 53753 callback, max 0,15 ms su 2,49 | 0 | ok |
| 60 s di scratch col dito | 0 persi su 3605 | 0 persi su 3605, 0 gesti involontari | < 1% / 0 | ok |
| Mini-vinile, simulato / col dito | 0 su 1649 / 0 su 1179 | 0 su 1649 / 0 su 1182 | 0 | ok |
| Apertura / chiusura del player | p95 321 / 317 ms | p95 320 / 317 ms (n 11) | ≤ 350 ms | ok |
| Transizioni / scorrimento | 0 / 0 persi | 0 su 396 / 0 su 601 | < 1% | ok |
| Memoria nell'autotest | 176 MB | 169 MB | ≤ 200 MB | ok; non cresce da una versione all'altra |

## Lettura del log
- **Appena aperta l'app** (punto 2): in due avvii la mano ha svegliato il motore senza un play prima. Nel primo sono passati
  18 secondi senza che la musica partisse: il disco resta in pausa.
- **Altra app** (punto 4): il motore è rimasto fermo in 7 tocchi su 7, come voluto.
- **Schermo bloccato** (punto 5): circa 13 minuti in background, 4 cambi brano automatici, 0 frame affamati. Il motore lavora
  42-47 volte al secondo: il buffer corto resta quindi solo in primo piano (ADR 0043).
- **Trovato: Play mentre suona un'altra app.** L'avvio ferma l'interfaccia per **784 e 820 ms** (776 sono l'attivazione della
  sessione audio); nei log precedenti il massimo era 69 ms. Non viene dalla mano sul disco. In `docs/BACKLOG.md`.
- **I 32,1 ms:** la parte software resta sotto il suo limite (16,5 su 17) e quella hardware non dipende dall'app. Il margine era
  già di 0,1 ms. Il limite non è stato cambiato.
- **Senza un obiettivo:** all'avvio 8 frame persi su circa 152; a riposo tre frame lunghi (111-135 ms).
- Il primo autotest è stato annullato dopo 21 secondi; i valori sopra sono del secondo.
