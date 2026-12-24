# 0010 — Fable budget per phase; advisor not used

Status: Accepted (Gate 0a, 2026-11-30)

## Context
Plan: Max 5x. Verified 2026-11-30: up to 50% of the weekly limits can be used on Fable at no extra cost, Fable
consumes limits faster, and beyond the included amount it needs usage credits (which would violate zero cost).
Non-interactive runs (`claude -p`, SDK) bill Fable to credits without asking. The advisor is experimental and
subagents inherit it. Baseline on 2026-11-30: 1% of the weekly Fable bar.

## Decision
| Phase | Fable | Use |
|---|---|---|
| 0B | yes | planning session and persistence |
| 1 | 2 invocations | PlatterModel + DSP kernel design (`audio-engineer`, per-call override); Gate 0b (`principal-engineer`) |
| 2, 3, 4 | no | escalation only after 2 failed attempts with other models |
| 5 | up to 3 | real-time integration of scratch/backspin/slip; end-of-phase review |
| 6, 7, 8 | no | reviews on opus |
| 9 | 1 | final review |

- 2026-12-24, by the user: in Phase 8 Fable may be used where the architect finds it worth it. The limits below still hold.
- At most one Fable activity per 5-hour window and two per week.
- Amber at 70% of the Fable bar (Gates, phase reviews and blocking bugs only); red at 90% (no Fable).
- `model: fable` in frontmatter only for `principal-engineer`; elsewhere a per-invocation override.
- Advisor: not configured. Usage credits: disabled. Never `claude -p` with Fable.
- Every Fable use is logged in `docs/STATE.md`; subagent Fable calls sit behind `ask` rules in settings.

## Consequences
- If a credits prompt appears, stop and ask the user; the alternative is opus.
- Verified 2026-11-30 (Claude Code 2.1.333): `Agent(model:<alias>)` in `ask` is honoured. A temporary
  `Agent(model:haiku)` rule made a haiku subagent call prompt the user. No hook needed.
