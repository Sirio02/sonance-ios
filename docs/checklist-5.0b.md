# Checklist 5.0b — frame affamati della coda (da fare sull'iPhone)

Prima di iniziare: chiudi l'app dal multitasking mentre suona e riaprila (i contatori del motore ripartono da 0 a
ogni avvio). Premi play: la coda riparte dal punto salvato (è anche il primo controllo: ripresa a metà brano).

1. Ascolta almeno 10 minuti con cambi brano: lascia finire qualche brano da solo, poi usa successivo e precedente
   (anche «indietro» entro e oltre i 3 secondi).
2. Trascina la barra di avanzamento in punti lontani e usa −10 s / +10 s più volte, anche verso la fine di un brano.
3. Tocca un brano diverso nella libreria mentre la musica suona; tocca un brano lontano nel foglio «Coda».
4. Attiva e disattiva shuffle e repeat mentre suona.
5. Fai qualche scratch sul disco, anche veloce.
6. Ad orecchio: salti e cambi brano devono essere puliti, senza buchi di silenzio. Nota se un salto ti sembra
   più lento di prima (è il tempo di decodifica del punto di arrivo).
7. In Diagnostica → report, riga sotto «Motore»:
   - «frame affamati» atteso **0**;
   - «affamati per evento: nessuno» e «salti senza finestra 0».
   Se non sono a zero, incolla il report: il log dice dopo quale evento (skip, seek, load, crossing, scratch…)
   sono mancati i frame.
