# Arena run `ci-opus5-3` — Opus 5 vs Sonnet 5 on fresh boards: 6–4, mostly noise

*2026-09-24 · GitHub Actions run 35946645477 · `arena_run --set small-v1
--teams opus5-high --versus sonnet5-high --skip-boards 5 --max-boards 5
--concurrency 6` · 10 games · 12 min wall-clock.*

`ci-opus5-2` left Opus ahead of Sonnet 8–4, but on only five boards and with one
of them (`sa-001`) pure colour noise. This run played the two on the five boards
neither had seen, `sa-006`–`sa-010`, so the new games are independent of the old
ones. `--skip-boards` was added for this (PR #44); without it the run would have
had to replay boards 1–5 as well.

## TL;DR

- **10 of 10 games rated.** 158 model calls, 0 retries, 0 forfeits, 0 faults,
  0 provider errors, 0 voided. Harness v1 (`bd69f228fce3…`), unchanged.
- **Opus won 6–4, but four of the five boards were colour-decided.** The same
  colour won both orientations, whichever model sat there, so those boards carry
  no information. The one informative board, `sa-006`, was an Opus sweep.
- **Across all ten boards the Opus–Sonnet question is still open.** 14–8 in
  games (p = 0.29). On informative boards: **Opus 4 sweeps, Sonnet 1**, with 5
  colour-decided (sign test p = 0.38). The gap on the leaderboard narrowed from
  116 to **100 Elo** (Opus 1758, Sonnet 1658), and the intervals still overlap.
- **On these boards the two played almost identically:** 2.05 words asked per
  clue each, 1.74 vs 1.75 found per clue, 88% vs 91% guess accuracy. Opus's
  94.7% accuracy edge in `ci-opus5-2` did not reappear.
- **Sonnet hit the assassin twice**, its first assassin losses in 70 games. Opus
  is still at zero in 45.
- **Colour matters more on this set than anyone assumed.** Five of the ten
  boards are now known to be colour-decided for this pair.
- Cost **$4.77**, above the $3.50 estimate: both models thought harder on boards
  6–10 (Sonnet 18.0k output tokens per game against 10.9k on 1–5; Opus 8.2k
  against 6.3k).

## Board by board

Every board starts with blue. In each pair of games the orientations swap, so
Opus plays red once and blue once.

| Board | Opus as red | Opus as blue | Opus–Sonnet | Reading |
|---|---|---|---|---|
| sa-006 | Opus won | Opus won | 2–0 | **Opus sweep**: informative |
| sa-007 | Opus won | Sonnet won | 1–1 | red won both: colour-decided |
| sa-008 | Opus won (Sonnet hit assassin) | Sonnet won | 1–1 | red won both: colour-decided |
| sa-009 | Sonnet won | Opus won | 1–1 | blue won both: colour-decided |
| sa-010 | Sonnet won | Opus won (Sonnet hit assassin) | 1–1 | blue won both: colour-decided |

A 1–1 split where the same colour won both games means the board, not the model,
decided the result. On `sa-007` and `sa-008` red won twice and red is the second
mover, so it is not the first-move advantage either; on `sa-009` and `sa-010`
the starting colour won twice.

## All ten boards, Opus vs Sonnet

| Boards | Games | Opus sweeps | Sonnet sweeps | Colour-decided |
|---|---|---:|---:|---:|
| sa-001–sa-005 (`ci-opus5-1`, `ci-opus5-2`) | 8–4 | 3 | 1 | 1 |
| sa-006–sa-010 (this run) | 6–4 | 1 | 0 | 4 |
| **All ten** | **14–8** | **4** | **1** | **5** |

| Test | Result | p |
|---|---|---:|
| Games, two-sided binomial | 14–8 | 0.29 |
| Informative boards, sign test | 4–1 | 0.38 |

The board-level test is the honest one: the two games on a board are a matched
pair, not independent draws. Opus leads 4 to 1 on the boards that say anything,
which is suggestive but a long way from settled. With half of all boards
colour-decided, each further informative board costs about two boards' worth of
games, so settling this at p < 0.05 would take something like 10–15 more
informative boards: another eval set, or repeats (`--repeats`) on this one. The
second option only helps if a board's colour bias is weaker than it looks from
one replay.

## By role (this run)

| Config | Clues | Asks for | Found per clue | Guesses | Accuracy | First guess right | Assassin hits |
|---|---:|---:|---:|---:|---:|---:|---:|
| Opus 5 · high | 39 | 2.05 | 1.74 | 77 | 88.3% | 92% | 0 |
| Sonnet 5 · high | 40 | 2.05 | 1.75 | 77 | 90.9% | 100% | 2 |

Almost a tie. Both asked for fewer words per clue than on boards 1–5 (Opus 2.39,
Sonnet 2.62), which fits these boards being harder: the models took fewer risks
and still found fewer words per clue.

## Combined leaderboard: all 157 rated games on small-v1

| # | Team | Elo | 95% CI | W–L | Boards covered | Assassin losses |
|---|---|---:|---|---|---:|---:|
| 1 | Opus 5 · high | 1758 | 1663–1888 | 35–10 | 10 / 10 | 0 |
| 2 | Sonnet 5 · high | 1658 | 1584–1756 | 47–23 | 10 / 10 | 2 |
| 3 | Haiku 4.5 · high | 1479 | 1387–1567 | 28–31 | 5 / 10 | 5 |
| 4= | Haiku-medium (clues) + Sonnet (guesses) | 1434 | 1328–1541 | 19–21 | 5 / 10 | 6 |
| 4= | Sonnet (clues) + Haiku-medium (guesses) | 1434 | 1334–1530 | 19–21 | 5 / 10 | 3 |
| 6 | Haiku 4.5 · medium | 1236 | 1110–1323 | 9–51 | 5 / 10 | 8 |

Opus and Sonnet are the first teams to cover the whole of small-v1.

## Tokens and cost

| Config | Input tok | Output tok | Out/game | Cost | $/game |
|---|---:|---:|---:|---:|---:|
| Opus 5 · high | 128,321 | 82,374 | 8,237 | $2.70 | $0.270 |
| Sonnet 5 · high | 131,462 | 180,393 | 18,039 | $2.07 | $0.207 |
| **Total** | | | | **$4.77** | |

List prices. On these boards Sonnet used 2.2× Opus's output tokens, up from
1.7× on boards 1–5. Opus still ran at under half of Sonnet's thinking volume.

## Publishing

Published to both endpoints and checked: 182 records, 157 rated, 5 runs, on the
Static Web App (the main public URL) and on the storage endpoint.

It took two tries. The first full deploy failed at the Static Web App step. Its
deploy tool (the SWA CLI's `StaticSitesClient`) is an x86_64-only binary, and
this Mac had just been upgraded to macOS 27 without Rosetta, so it failed with
`spawn Unknown system error -86` (EBADARCH). `deploy.sh` deploys the Static Web
App before uploading to storage and aborts on failure, so nothing was lost. The
records went to storage alone first, and once Rosetta was installed
(`softwareupdate --install-rosetta`) a full deploy rebuilt the Static Web App
from storage.
