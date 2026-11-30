# Arena run `ci-opus5-1` — VOIDED by a workspace spend cap (5 of 30 games rated)

*2026-09-23 · GitHub Actions run 35806826667 · `arena_run --set small-v1
--teams opus5-high --versus haiku-medium,haiku-high,sonnet5-high --max-boards 5
--concurrency 6` · 30 planned, 5 rated, 25 voided · 5 min wall-clock.*

This is a negative-result write-up. The run is recorded because every run is,
not because it measured anything: five games is not a rating.

## TL;DR

- The run was killed by the Anthropic **workspace API spend limit**, not by
  anything in the harness or the models. Every voided game carries the same
  provider message: *"You have reached your specified workspace API usage
  limits. You will regain access on 2026-10-01 at 00:00 UTC."*
- **25 of 30 games voided; 5 rated.** All five rated games are on one board
  (`sa-001`) — the first wave of six that the scheduler launched at once. The
  sixth game of that wave hit the cap 266 s in; everything from `sa-002`
  onward failed within seconds of starting.
- **The run did not cause the exhaustion, it discovered it.** Total spend
  before the wall was about **$2.35** (of which ~$1.46 bought the five rated
  games). The workspace was already at its limit when the run started —
  `ci-mixed-1` (~$30, 2026-09-21) had consumed the headroom.
- **The voiding logic did exactly what it is supposed to do.** A provider
  failure is `voided/unrated`, never a forfeit charged to the model: all four
  configs show **0 forfeits** and the 25 dead games contribute nothing to any
  rating. No bad data entered the system.
- Nothing was published. The five games are real and rated, but a rating built
  on a single board is precisely the board-decided artifact earlier reports
  warned about.

## What happened, minute by minute

The scheduler launched the first six games (board `sa-001`, all three pairings,
both orientations) concurrently at 01:35:35:

| Game | Pairing (red vs blue) | Result |
|---|---|---|
| 0001 | Opus 5 high vs Haiku 4.5 medium | rated — red won, 152 s |
| 0002 | Haiku 4.5 medium vs Opus 5 high | rated — blue won, 191 s |
| 0003 | Opus 5 high vs Haiku 4.5 high | rated — red won, 258 s |
| 0004 | Haiku 4.5 high vs Opus 5 high | **voided at 266 s** — cap hit |
| 0005 | Opus 5 high vs Sonnet 5 high | rated — red won, 169 s |
| 0006 | Sonnet 5 high vs Opus 5 high | rated — red won, 196 s |

Game 0004 is the moment the budget ran out. Games 0007–0012 (`sa-002`) had
already started and died part-way (41–113 s, 2–10 events each). Games 0013–0030
never made a successful call at all: each holds a single failed event and a
0 s duration. The job still exited 0 and wrote its leaderboard, which is the
behaviour `eval.yml` was fixed to have — a run that loses games must still
report the ones that finished.

## The five rated games

| | Opus 5 · high |
|---|---|
| vs Haiku 4.5 · medium | 2–0 (both orientations) |
| vs Haiku 4.5 · high | 1–0 (reverse orientation voided) |
| vs Sonnet 5 · high | 1–1 (split — **red won both**, whichever model sat there) |

Opus finished 4–1. Read nothing into it: one board, and the only pairing that
got both orientations against a serious opponent split 1–1 — with **red winning
both games**, regardless of which model played red. On `sa-001` red is the
*second* mover, so this is the colour deciding the game, not first-move
advantage and not skill. The later complete run reproduced the same pattern on
this board.

Per-role figures over those five games, for the record only:

| Config | Clues | Asks for | Found/clue | Guesses | Accuracy | Forfeits | API errors |
|---|---:|---:|---:|---:|---:|---:|---:|
| Opus 5 · high | 20 | 2.15 | 1.95 | 41 | 95.1% | 0 | 11 |
| Sonnet 5 · high | 7 | 2.29 | 2.29 | 16 | 100.0% | 0 | 4 |
| Haiku 4.5 · high | 4 | 2.50 | 2.00 | 9 | 88.9% | 0 | 5 |
| Haiku 4.5 · medium | 8 | 2.88 | 1.38 | 14 | 78.6% | 0 | 5 |

The one durable observation: Opus 5 asks for 2.15 words per clue and its
operative finds 1.95 of them, the tightest clue/delivery gap yet recorded on
this harness. `ci-mixed-1` put Sonnet 5 at 2.24 asked / 1.61 found and Haiku
medium at 2.74 / 1.35. On 20 clues this is suggestive, nothing more.

## Cost

| Config | Input tok | Output tok | Cost |
|---|---:|---:|---:|
| Opus 5 · high | 93,636 | 50,940 | $1.74 |
| Haiku 4.5 · high | 20,827 | 50,267 | $0.27 |
| Sonnet 5 · high | 22,891 | 16,695 | $0.21 |
| Haiku 4.5 · medium | 28,456 | 18,616 | $0.12 |
| **Total** | | | **$2.35** |

At list prices, including the tokens spent on games that were then voided.

## Caveats and what this changes

- **Operational, not scientific.** The only finding is about the account, not
  the models: arena runs need spend-cap headroom checked before dispatch, and
  a cap message is indistinguishable from any other provider error in the run
  log until you read a record's `endReason`.
- **The failure mode is well-handled but silent.** Exit code 0, a green CI run
  and a printed leaderboard all looked normal; only `rated: 5, voided: 25` in
  `run.json` and the `endReason` on a record revealed it. A future improvement
  worth having: abort the run on the first quota error (the legacy runner
  already does this for 429s) rather than burning 25 games' worth of scheduling
  into a wall, and surface `voided` prominently in the CI step summary.
- **Records kept, nothing published.** Artifacts are in
  `eval/results/arena-ci-opus5-1-2026-09-23/`. The five rated games remain
  valid harness-v1 (`bd69f228…`) games and may be published later alongside a
  complete run; they were deliberately not published on their own.
