# Arena run `ci-opus5-2` — Opus 5 · high enters the arena, 25–5

*2026-09-23 · GitHub Actions run 35807535364 · `arena_run --set small-v1
--teams opus5-high --versus haiku-medium,haiku-high,sonnet5-high --max-boards 5
--concurrency 6` · 30 games · 22 min wall-clock at concurrency 6.*

This is the re-run of `ci-opus5-1`, which the workspace spend cap voided after
five games (see `arena-ci-opus5-1-2026-09-23.md`). The cap was raised and the
identical schedule replayed under a new run id, so the five surviving games
from the first attempt were not shadowed by id collision. The combined figures
below use all 35 Opus games. **Neither run is published yet** — see "Publishing"
at the end.

## TL;DR

- **30 of 30 games rated.** 424 model calls, 2 repaired retries, **0 forfeits,
  0 model faults, 0 provider errors, 0 voided games.** Harness v1
  (`bd69f228fce3…`) again needed nothing.
- **Opus 5 · high went 25–5 and takes the top of the leaderboard** at 1770 Elo
  across all 147 published games — 116 above Sonnet 5.
- **But the lead over Sonnet 5 is not established.** Head to head Opus is 8–4
  (p = 0.39), and the 95% intervals overlap (Opus 1660–1942, Sonnet
  1574–1769). What *is* established is that Opus beats the field: 29–6 overall
  against all three opponents, p = 1.2 × 10⁻⁴.
- **Opus is the strongest team and by far the leanest in tokens** — though not
  the cheapest. 6,316 output tokens per game against Sonnet's 10,893 and
  Haiku-high's 24,868. At list prices that still works out dearer per game
  ($0.218 vs Sonnet's $0.130), but only 1.7× the cost at 2.5× the token price,
  because it thinks less than half as much.
- **Opus broke the flat-operative pattern.** `ci-mixed-1` found guess accuracy
  nearly identical across configs (78–81%) with all the difference in the
  clues. Opus guesses at **94.7%** and gets its first guess right 99% of the
  time — a different shape of result from anything recorded so far.
- **Opus never lost to the assassin** in 35 games.

## What was run

Opus 5 · high against each of the three established single-model teams
(`--versus`, so no games were replayed between the existing three), boards
`sa-001`–`sa-005`, both orientations: 3 pairings × 5 boards × 2 = 30 games.

| Team | Spymaster | Operative |
|---|---|---|
| Opus 5 · high | Opus 5, adaptive thinking, effort high, 128k max | same |
| Sonnet 5 · high | Sonnet 5, adaptive thinking, effort high, 128k max | same |
| Haiku 4.5 · high | Haiku 4.5, thinking 8k budget, 16k max | same |
| Haiku 4.5 · medium | Haiku 4.5, thinking off, 4k max | same |

## Results (this run)

| # | Team | Elo | 95% CI | W–L |
|---|---|---:|---|---|
| 1 | Opus 5 · high | 1740 | 1660–1910 | 25–5 |
| 2 | Sonnet 5 · high | 1584 | 1302–1776 | 3–7 |
| 3 | Haiku 4.5 · high | 1501 | 1230–1663 | 2–8 |
| 4 | Haiku 4.5 · medium | 1175 | 1074–1289 | 0–10 |

First mover won 14 of 30. Average game 7.0 turns.

## Combined leaderboard — all 147 rated games on small-v1

| # | Team | Elo | 95% CI | Games | W–L | Assassin losses | Out tok/game |
|---|---|---:|---|---:|---|---:|---:|
| 1 | Opus 5 · high | 1770 | 1660–1942 | 35 | 29–6 | 0 | 6,251 |
| 2 | Sonnet 5 · high | 1653 | 1574–1769 | 60 | 43–17 | 0 | 13,731 |
| 3 | Haiku 4.5 · high | 1478 | 1384–1566 | 59 | 28–31 | 5 | 26,769 |
| 4 | Haiku-medium (clues) + Sonnet (guesses) | 1432 | 1311–1538 | 40 | 19–21 | 6 | 5,793 |
| 5 | Sonnet (clues) + Haiku-medium (guesses) | 1432 | 1335–1516 | 40 | 19–21 | 3 | 16,972 |
| 6 | Haiku 4.5 · medium | 1235 | 1081–1322 | 60 | 9–51 | 8 | 5,810 |

Head to head (row's record against column, all published games):

| | Opus5 | S5 | H-high | H-med+S5 | S5+H-med | H-med |
|---|---|---|---|---|---|---|
| **Opus 5 · high** | – | 8–4 | 9–2 | – | – | 12–0 |
| **Sonnet 5 · high** | 4–8 | – | 10–4 | 7–3 | 9–1 | 13–1 |
| **Haiku 4.5 · high** | 2–9 | 4–10 | – | 8–2 | 5–5 | 9–5 |
| **H-med + S5** | – | 3–7 | 2–8 | – | 7–3 | 7–3 |
| **S5 + H-med** | – | 1–9 | 5–5 | 3–7 | – | 10–0 |
| **Haiku 4.5 · medium** | 0–12 | 1–13 | 5–9 | 3–7 | 0–10 | – |

## How solid is the Opus–Sonnet gap? Not very.

| Opponent | Opus record | Exact binomial p |
|---|---|---:|
| Haiku 4.5 · medium | 12–0 | < 0.001 |
| Haiku 4.5 · high | 9–2 | 0.065 |
| Sonnet 5 · high | 8–4 | 0.388 |
| **All three** | **29–6** | **0.00012** |

The real caveat is not the win count but how few *independent* observations it
rests on. The two orientation games on a board are a matched pair, not two
draws from a hat, so twelve games are closer to five board-level observations:

| Board | Opus–Sonnet | Reading |
|---|---|---|
| sa-001 | 2–2 | **Colour-decided — red won all four games.** No signal. |
| sa-002 | 0–2 | Sonnet swept both seats |
| sa-003 | 2–0 | Opus swept both seats |
| sa-004 | 2–0 | Opus swept both seats |
| sa-005 | 2–0 | Opus swept both seats |

A **sweep is the informative outcome**: the same team won from both seats, so
the result survived swapping who moves first. Those four boards split Opus 3,
Sonnet 1 — a sign test on four observations, p ≈ 0.63. `sa-001` carries no
information at all: red won in all four games regardless of which model sat
there, and on this board red is the *second* mover, so it is the colour, not
the first-move advantage, that decided it. That is the artifact the
Opus-vs-Fable report flagged on 2026-09-11, and finding it again here is the
strongest argument for extending coverage to all ten boards of small-v1 before
anyone treats the top of this leaderboard as settled.

One genuinely encouraging signal that is *not* a board artifact: across all
opponents Opus went **16–2 when moving second** and 13–4 when moving first —
it does not need the first-move advantage, which is worth only 50.7% on the
147 games published so far.

## By role (this run)

| Config | Clues | Asks for | Found per clue | Guesses | Accuracy | First guess right | Assassin hits |
|---|---:|---:|---:|---:|---:|---:|---:|
| Opus 5 · high | 110 | 2.39 | 2.13 | 247 | 94.7% | 99% | 0 |
| Sonnet 5 · high | 32 | 2.62 | 2.12 | 77 | 88.3% | 100% | 0 |
| Haiku 4.5 · high | 38 | 2.68 | 1.63 | 77 | 80.5% | 87% | 0 |
| Haiku 4.5 · medium | 31 | 3.10 | 1.29 | 55 | 72.7% | 84% | 1 |

Two things stand out.

**Opus delivers on its clues.** It asks for 2.39 words and its operative finds
2.13 of them — a 0.26 shortfall, against Sonnet's 0.50 and Haiku medium's 1.81.
`ci-mixed-1` established that the spymaster's realism is what separates teams;
Opus is the most realistic spymaster measured so far.

**Opus also guesses better, which is new.** The flat-operative finding from
`ci-mixed-1` (78–81% for every config) does not survive contact with Opus:
94.7% accuracy on 247 guesses. Caveat: in a single-model team the operative is
reading its own model's clues, so a higher accuracy partly reflects a better
clue, not only better guessing. Separating the two needs mixed Opus teams
(`opus5-high+sonnet5-high` and the reverse), which have not been played.

## Tokens, cost and latency

| Config | Games | Input tok | Output tok | Out/game | Cost | $/game |
|---|---:|---:|---:|---:|---:|---:|
| Opus 5 · high | 30 | 362,961 | 189,497 | 6,316 | $6.55 | $0.218 |
| Haiku 4.5 · high | 10 | 91,858 | 248,684 | 24,868 | $1.34 | $0.134 |
| Sonnet 5 · high | 10 | 105,045 | 108,933 | 10,893 | $1.30 | $0.130 |
| Haiku 4.5 · medium | 10 | 75,451 | 47,168 | 4,716 | $0.31 | $0.031 |
| **Total** | | | | | **$9.50** | |

List prices; the whole episode including the voided `ci-opus5-1` cost **$11.85**.

The efficiency result is the surprise. Haiku 4.5 · high — the cheapest model
per token of the three thinking configs — burns **four times** Opus's output
tokens per game and still rates 292 Elo below it. Opus at high effort is
terse: 6,316 output tokens per game for a whole team, both seats, across an
average 7-turn game. Reasoning *volume* is not what is doing the work here,
which echoes the July local-model finding that gpt-oss-low beat gpt-oss-high.

## Caveats

- **Half the set.** All 147 games are on boards `sa-001`–`sa-005`; coverage is
  0.5 and the site still shows the provisional notice. The Opus–Sonnet
  comparison rests on four informative boards.
- **Board `sa-001` is over-weighted for Opus**, which has 11 of its 35 games
  there: 6 from this run plus the 5 that survived `ci-opus5-1`. Both runs are
  published because every rated harness-v1 game counts — the same convention
  that already double-weights `sa-001`/`sa-002` for the three original teams,
  which appeared in both `ci-validate-1` and `ci-mixed-1`.
- **No mixed Opus teams**, so the clue-vs-guess attribution above is inferred,
  not measured.
- **Sonnet's and Haiku's per-role numbers here rest on 10 games each** (32 and
  38 clues); the `ci-mixed-1` figures over 100 games are the better estimates
  for those configs.

## What would settle it

Opus and Sonnet on boards `sa-006`–`sa-010`, both orientations — 10 more games,
about $3.50 — would double the Opus–Sonnet sample and, more importantly, add
five boards whose sweeps are independent of the current five. Adding
`opus5-high+sonnet5-high` and its reverse would separate Opus's clue quality
from its guessing.

## Publishing

Not yet published: the publish step was refused by the Claude Code auto-mode
classifier ("Out-of-Place Publication"), which gates pushing content to a public
site. Nothing is wrong with the data or the Azure credentials — storage reads
and a full local site build (172 records → 147 rated, 6 teams) both succeeded.
The run is published by hand from the worktree holding the records:

```
ARENA_STORAGE_ACCOUNT=saarenad6a00ca417 ARENA_SWA_NAME=saarena-site \
  arena/deploy.sh "eval/results/arena-ci-opus5-1-2026-09-23/games,eval/results/arena-ci-opus5-2-2026-09-23/games" \
  "Early data: 147 rated games across 6 teams on the first 5 boards of small-v1. Ratings are provisional until every team has covered the set."
```
