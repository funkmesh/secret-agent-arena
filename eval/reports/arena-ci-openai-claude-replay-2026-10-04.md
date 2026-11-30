# Arena runs `ci-openai-claude-3/4/5`: the 43 voided GPT-6 vs Claude games, replayed

*2026-10-03/04 · three GitHub Actions runs · small-v1 · harness v1
(`bd69f228fce3…`, unchanged) · 44 games, 44 rated, 0 voided · $14.20.*

`ci-openai-claude-2` hit the Anthropic workspace usage limit 17 games in and
voided the other 43 (see `arena-ci-openai-2026-09-26.md`). This replays exactly
those 43 under new run ids, because publishing is first-id-wins and reusing
`ci-openai-claude-2` would shadow the 17 records that survived. The voided list
came from the run's own records, not the report: all 36 games on sa-008–010,
Sol's six games on sa-007, and one orientation of Luna vs Sonnet 5 on sa-007.

| Run | Actions run | Teams | Boards | Games | Rated | Cost | Wall-clock |
|---|---|---|---|---:|---:|---:|---:|
| `ci-openai-claude-3` | 37161507374 | Sol, Luna vs Opus 5.5, Opus 5, Sonnet 5 | sa-008–010 | 36 | 36 | $10.89 | 46 min |
| `ci-openai-claude-4` | 37164058508 | Sol vs Opus 5.5, Opus 5, Sonnet 5 | sa-007 | 6 | 6 | $2.86 | 15 min |
| `ci-openai-claude-5` | 37164923313 | Luna vs Sonnet 5 | sa-007 | 2 | 2 | $0.44 | 7 min |

All three ran from `main`, at `--concurrency 4` like the original. They ran one
after another so they never hit the API in parallel, since a plain rate-limit
429 is not a usage-limit error and would still void games.

**One extra game.** `arena_run` can't select a single orientation, so
`ci-openai-claude-5` played both: `-0002` (Sonnet red, Luna blue) replaces the
voided `ci-openai-claude-2-0018`, and `-0001` (Luna red, Sonnet blue) repeats
the rated `ci-openai-claude-2-0017`. It is a valid rated game (models are not
deterministic; replays count, as `arena_run --repeats` assumes), so it was kept,
not deleted. sa-007 therefore has three Luna–Sonnet games. Luna lost all three.
Whether to publish `-0001` is up to you.

## TL;DR

- **44 of 44 games rated.** 796 model calls, 0 retries, 0 failed actions,
  0 forfeits, 0 refusals, 0 voided. GPT-6 vs Claude now covers all 10 boards
  of small-v1.
- **Sol went 11–13 on the new boards** (2–6 vs Opus 5, 6–2 vs Opus 5.5, 3–5 vs
  Sonnet 5), and **26–34 against Claude overall** across all ten boards.
- **Opus 5's edge over Sol is now nearly significant.** 15–5 in games; by
  board, Opus 5 swept 5 and Sol swept none, with 5 board-decided (sign test
  p = 0.06). It was 0–3 (p = 0.25) after sa-001–006.
- **Sol now leads Opus 5.5 head-to-head**, 12–8 (3 sweeps to 1, p = 0.63),
  after Sol swept sa-008 and sa-010. Against Sonnet 5 it is 9–11 (1 sweep to 2,
  p = 1.0). Neither is significant.
- **Leaderboard movement (342 rated games):** Opus 5.5 drops from 2nd to 3rd
  (1692 → 1673), Sonnet 5 rises to 2nd (1665 → 1674), Sol 1634 → 1649. The
  four top teams' intervals still overlap.
- **Luna lost all 20 of its games** (3–80 overall). It has now lost every game
  it has played against Claude in both colours on all 10 boards.
- **The fix in PR #52 was not exercised.** The cap had reset on 2026-10-01 and
  nothing else had used the key since, so no usage-limit error came up.

## Sol vs Claude, board by board (all ten boards)

W/L is Sol's result as red, then as blue. `WW` is a Sol sweep, `LL` an
opponent sweep, a split means the board's colour decided it. Rows sa-007–010
are new; sa-001–006 are from `ci-openai-claude-1/2`.

| Board | vs Opus 5 | vs Opus 5.5 | vs Sonnet 5 |
|---|---|---|---|
| sa-001 | **LL** | **LL** | WL |
| sa-002 | **LL** | LW | WL |
| sa-003 | **LL** | WL | **LL** |
| sa-004 | LW | LW | LW |
| sa-005 | WL | WL | **WW** |
| sa-006 | WL | **WW** | WL |
| sa-007 | **LL** | WL | **LL** |
| sa-008 | **LL** | **WW** | WL |
| sa-009 | LW | LW | LW |
| sa-010 | LW | **WW** | LW |

| Opponent | Sol W–L | Sol sweeps | Opponent sweeps | Colour-decided | Sign test p |
|---|---|---:|---:|---:|---:|
| Opus 5 · high | 5–15 | 0 | 5 | 5 | 0.06 |
| Opus 5.5 · high | 12–8 | 3 | 1 | 6 | 0.63 |
| Sonnet 5 · high | 9–11 | 1 | 2 | 7 | 1.00 |

Half or more of every row is colour-decided, the same pattern as in the
Claude-only runs. Twenty games per pairing give 10 board-level observations,
of which only 3–5 carry information.

## By team, replayed games only

| Config | Games | W–L | Asks for | Found per clue | Guess accuracy | First guess right | Assassin hits | Out tok/game | $/game |
|---|---:|---|---:|---:|---:|---:|---:|---:|---:|
| Opus 5 · high | 14 | 12–2 | 2.05 | **1.89** | 95.1% | 98% | 0 | 8,926 | $0.296 |
| Sonnet 5 · high | 16 | 13–3 | 2.03 | 1.72 | 89.4% | 97% | 1 | 16,350 | $0.194 |
| **GPT-6 Sol · high** | 24 | 11–13 | 1.89 | 1.71 | 98.9% | 99% | 0 | 14,327 | $0.162 |
| Opus 5.5 · high | 14 | 8–6 | 1.75 | 1.57 | **99.1%** | 100% | 0 | 7,075 | $0.207 |
| **GPT-6 Luna · high** | 20 | 0–20 | 1.58 | 1.10 | 98.0% | 99% | 0 | 14,921 | $0.008 |

The picture from the first five runs holds. Ranked by words found per clue,
the teams fall in leaderboard order, apart from Opus 5.5's accuracy edge. Sol
asked for a little more per clue than before (1.89 vs 1.80) and found more
(1.71 vs 1.57). Its one assassin-ended game was a win: Sonnet 5 revealed the
assassin on turn 5 of `ci-openai-claude-3-0011` (sa-008, Sol red).

## Combined leaderboard: all 342 rated games on small-v1

Rebuilt locally with `eval/bin/arena_site.dart` from the artifacts of all 14
arena runs. Before the replay it reproduces the published 298-game board
exactly, which checks the rebuild. Includes the extra Luna–Sonnet game.

| # | Team | Elo | 95% CI | W–L | Boards | Out tok/game | Before |
|---|---|---:|---|---|---:|---:|---:|
| 1 | Opus 5 · high | 1786 | 1712–1890 | 82–23 | 10 / 10 | 7,702 | 1778 (1st) |
| 2 | Sonnet 5 · high | 1674 | 1619–1757 | 88–43 | 10 / 10 | 15,586 | 1665 (3rd) |
| 3 | Opus 5.5 · high | 1673 | 1580–1783 | 47–33 | 10 / 10 | 6,885 | 1692 (2nd) |
| 4 | **GPT-6 Sol · high** | **1649** | 1549–1763 | 46–36 | 10 / 10 | 16,308 | 1634 |
| 5 | Haiku 4.5 · high | 1490 | 1375–1587 | 28–31 | 5 / 10 | 26,769 | 1484 |
| 6= | Haiku-medium clues + Sonnet guesses | 1443 | 1320–1572 | 19–21 | 5 / 10 | 5,793 | 1437 |
| 6= | Sonnet clues + Haiku-medium guesses | 1443 | 1324–1556 | 19–21 | 5 / 10 | 16,972 | 1437 |
| 8 | Haiku 4.5 · medium | 1235 | 1080–1338 | 10–54 | 5 / 10 | 6,023 | 1231 |
| 9 | **GPT-6 Luna · high** | **1107** | 818–1233 | 3–80 | 10 / 10 | 16,464 | 1142 |

First mover won 52% between equal teams (51% before).

## Cost

| Config | Cost |
|---|---:|
| GPT-6 Sol · high | $3.89 |
| Opus 5 · high | $4.14 |
| Opus 5.5 · high | $2.89 |
| Sonnet 5 · high | $3.10 |
| GPT-6 Luna · high | $0.17 |
| **Total** | **$14.20** |

List prices as in the previous report. Estimated at $13–15 before dispatch
from `ci-openai-claude-1`'s $0.31 per game; came in at $0.32 per game (per-run figures above are rounded separately). The
Anthropic share was $10.13, all of it in the new billing month.

## Caveats

- **Sol vs Opus 5 at p = 0.06 is suggestive, not settled.** With half the
  boards colour-decided, 20 games give five informative boards. Settling it
  would take a bigger set or `--repeats` on small-v1.
- **One extra Luna–Sonnet game** on sa-007, as above. It moves nothing that
  matters: Luna is 0–20 against Sonnet 5 without it and 0–21 with it.
- **One effort level, single-model teams**, as before.

## Publishing

Published 2026-11-24, one run at a time with `arena-publish.yml`, all 44
games including the extra `ci-openai-claude-5-0001`. The artifacts were due
to expire on 2027-01-01. The combined leaderboard with these games is in
`arena-ci-medium-2026-11-24.md`.
