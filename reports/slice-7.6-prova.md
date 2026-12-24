# Slice 7.6 — prova sull'iPhone (IPA #62, 24/12/2026)
iPhone 15, iOS 26.2.1, 112 brani. **Superata.** È la #61 senza la misura del mood.

- **Autotest**, fatto poco dopo aver riaperto l'app: 20 superati, 0 non superati, 1 non misurato («Play di un brano nuovo»: era il
  primo play).

| Misura | #61 | #62 | Limite |
|---|---|---|---|
| Primo play | 113,7 ms | 114,2 ms | 150 |
| Tocco → audio | 31,9 ms | 31,9 ms | 32 |
| Karaoke, riga attiva | 32,0 ms | 35,0 ms | 150 |
| Karaoke, tocco su una riga | 37,0 ms | 37,4 ms | 100 |
| Memoria massima nell'autotest | 184 MB | 183 MB | 200 |
| Memoria fuori dall'autotest | 177 MB | 173 MB | — |

## Memoria: non è cresciuta, era il «massimo» a essere impreciso
L'ipotesi scritta dopo la #61 (app già usata per qualche minuto) è **smentita**: a freddo il valore è lo stesso.

| MB | #54 | #58 | #59 | #60 | #61 | #62 |
|---|---|---|---|---|---|---|
| Massimo dell'autotest | 169 | 146 | 144 | 142 | 184 | 183 |
| Letta a fine report | 172 | 175 | 173 | 163 | 177 | 173 |

- **Fuori dall'autotest il valore è stabile** dalla #54: 163-177 MB, 173 sia nella #59 sia nella #62.
- **Nelle #58-#60 il «massimo» era più basso della memoria letta subito dopo:** l'autotest la legge solo alla fine di ogni passo, una
  dozzina di volte, e i momenti più alti possono sfuggire. I 142 MB della #60 non erano il vero massimo.
- **Nel Simulatore**, stessa prova e stessi brani finti: 127 MB con il codice della #60, 130 con la #62.
- **Non dimostrato:** quale blocco faccia salire e scendere il valore di 30-40 MB. Il candidato più grosso è l'audio già decodificato
  (tre finestre da circa 21 MB, occupate solo quando servono).
- **Resta aperto:** anche i 183 MB possono non essere il vero massimo, e il margine sul limite è di soli 17 MB. Nella prima IPA della Fase 8
  l'autotest leggerà il massimo registrato da iOS e scriverà la memoria di ogni passo (`docs/BACKLOG.md`).
- **Uscite anomale:** 24, nessuna in più.
