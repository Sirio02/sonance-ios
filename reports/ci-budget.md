# Budget CI — consuntivo (6 dic 2026)

Misurato con `tools/ci/Measure-CiBudget.ps1`, che usa `gh` in sola lettura, sulle esecuzioni completate del repo
pubblico `Sirio02/sonance-ios`. Il repo è pubblico e usa solo runner standard, quindi **costo 0 €** (ADR 0002).
I minuti indicati sono il consumo equivalente, arrotondato al minuto per job come fa GitHub.

**Totale dal 1° novembre** (Fasi 1-2, 82 esecuzioni): **353 min macOS**, **75 min Linux**. La stima di
`reports/phase-0b.md` per la sola Fase 1 era 500-700 min macOS.

| Job | Stima phase-0b | Misurato (mediana · p90) |
|---|---|---|
| SonanceKit su Linux | 2-3 min | 1,0 · 1,1 min |
| Build Release + controllo C2 (al posto del type-check) | 2-3 min | 1,8 · 2,5 min |
| SonanceKit + SonanceAudio su macOS | — | 1,7 · 2,6 min |
| Unit test dell'app (Simulator) | 8-12 min (build + unit) | 6,8 · 8,8 min |
| Smoke UI con screenshot (solo dispatch) | 10-15 min | 8,3 · 9,3 min (n=2) |
| IPA Release | 8-10 min | 1,7 · 2,1 min |
| Controllo dati personali (Linux) | — | 0,3 · 0,4 min |

**Push→verde** (CI su push riuscite, dall'inizio dell'ultimo tentativo all'ultimo job):
- con la CI completa della fetta 2.3: mediana **6,4 min**, p90 8,9 min (n=4);
- su tutto il progetto: mediana 2,0 min, p90 6,7 min, max 11,1 min (n=47).

La soglia di ADR 0020 (~15 min, oltre la quale si riapre il fallback di ADR 0015) è **lontana**. Il tempo lo
detta il job degli unit test dell'app, cioè avvio del Simulator e build Debug dell'app; gli altri job girano in
parallelo.

**Coda dei runner macOS:** mediana 0,1 min, p90 0,3 min, max 10,1 min (una volta sola, n=143). Su 82 esecuzioni,
3 cancellate (sostituite da un push successivo o per capacità dei runner).

**Per ogni push** oggi: circa 12 min macOS (3 job in parallelo) e 2 min Linux. A fine fetta si aggiungono la CI
in dispatch (circa 22 min macOS, smoke UI compreso) e un'IPA (circa 2 min).

**Cache:** nessuna, per ora. Il pacchetto non ha dipendenze e i job di build durano meno di 3 min. Se gli unit
test dell'app diventano il collo di bottiglia, la prima mossa è un `build-for-testing` con DerivedData in cache
(ADR 0023, punto 9).

Per aggiornare questo report: `powershell -NoProfile -File tools/ci/Measure-CiBudget.ps1 -Since <data>`.
