# Arena run `ci-mixed-1` — 100 games, first mixed teams

*2026-09-21 · GitHub Actions run 35662700906 · `arena_run --set small-v1
--teams haiku-medium,haiku-high,sonnet5-high,haiku-medium+sonnet5-high,sonnet5-high+haiku-medium
--max-boards 5` · 100 games · 86 min wall-clock at concurrency 6.*

## TL;DR

- **100 of 100 games rated.** 1,694 model calls, 12 repaired retries, **0
  forfeits, 0 model faults, 0 provider errors, 0 voided games.** Harness v1
  (fingerprint `bd69f228fce3…`) again needed nothing.
- **Sonnet 5 is clearly best** (33–7; Elo 1707 across all 112 published
  games, interval 1626–1830, no overlap with anyone).
- **Both chairs matter about equally.** The two mixed teams finished with
  identical records (19–21 each) and identical Elo (1484), almost exactly
  the average of their two same-model parents (1502). Swapping *either* seat
  from Haiku-medium to Sonnet 5 moves the team half-way between the two
  same-model teams. Neither role is "the one that matters".
- **Guessing accuracy is nearly the same for all three configs (78–81%).
  The difference is in the clues.** Sonnet 5 asks for 2.23 words per clue
  and its operatives find 1.61; Haiku medium asks for 2.74 and delivers 1.35.
  Haiku medium loses by over-reaching, not by guessing badly.
- **Thinking helps Haiku a lot:** Haiku high beat Haiku medium 7–3 head to
  head and rates 230 Elo above it, at 4.5× the output tokens per game.
- Estimated API cost of the run: about $30 at list prices (2.3M input,
  2.8M output tokens; Sonnet 5 accounts for two-thirds of it).

## What was run

Five teams, round robin, boards `sa-001`–`sa-005`, both orientations:
10 pairings × 5 boards × 2 = 100 games. Same three configs as
`ci-validate-1`, plus the two ways of mixing Haiku medium and Sonnet 5:

| Team | Spymaster | Operative |
|---|---|---|
| Haiku 4.5 · medium | Haiku 4.5, thinking off, 4k max tokens | same |
| Haiku 4.5 · high | Haiku 4.5, thinking 8k budget, 16k max | same |
| Sonnet 5 · high | Sonnet 5, adaptive thinking, effort high, 128k max | same |
| Haiku-medium + Sonnet-high | Haiku 4.5 medium | Sonnet 5 high |
| Sonnet-high + Haiku-medium | Sonnet 5 high | Haiku 4.5 medium |

## Results (this run)

| # | Team | Elo | 95% CI | W–L | Assassin losses |
|---|---|---:|---|---|---:|
| 1 | Sonnet 5 · high | 1723 | 1634–1882 | 33–7 | 0 |
| 2 | Haiku 4.5 · high | 1531 | 1440–1636 | 22–18 | 3 |
| 3 | Haiku-medium (clues) + Sonnet (guesses) | 1484 | 1375–1584 | 19–21 | 6 |
| 4 | Sonnet (clues) + Haiku-medium (guesses) | 1484 | 1392–1567 | 19–21 | 3 |
| 5 | Haiku 4.5 · medium | 1277 | 1118–1373 | 7–33 | 6 |

Head to head (wins for the row team, 10 games per pairing):

| | Hmed | Hhigh | S5 | Hmed+S5 | S5+Hmed |
|---|---:|---:|---:|---:|---:|
| **Haiku medium** | – | 3 | 1 | 3 | 0 |
| **Haiku high** | 7 | – | 2 | 8 | 5 |
| **Sonnet 5** | 9 | 8 | – | 7 | 9 |
| **Hmed clues + S5 guesses** | 7 | 2 | 3 | – | 7 |
| **S5 clues + Hmed guesses** | 10 | 5 | 1 | 3 | – |

First mover won 53 of 100. Average game 8.4 turns, 5 minutes; the longest
took 11 minutes (Sonnet 5 thinking on both sides).

## By role

| Config | Clues | Asks for | Operatives found per clue | Guesses | Accuracy | First guess right | Assassin hits |
|---|---:|---:|---:|---:|---:|---:|---:|
| Haiku 4.5 · medium | 337 | 2.74 | 1.35 | 553 | 81.7% | 88% | 9 |
| Haiku 4.5 · high | 169 | 2.39 | 1.51 | 322 | 78.3% | 89% | 3 |
| Sonnet 5 · high | 335 | 2.24 | 1.61 | 671 | 80.5% | 93% | 6 |

(Found-per-clue figures are over all 112 published games; the rest are this
run only. Found-per-clue describes the pair: a clue is credited with what
*its* operative found.)

The striking thing is how flat the operative column is. All three configs
reveal their own agent on roughly four guesses in five. What separates them
is the spymaster: Sonnet 5 asks for fewer words per clue and gets more of
them found. Haiku medium's clues promise 2.74 and deliver 1.35 — half of what
it asks for goes unfound, and its operatives keep guessing on the strength
of the number, which is where the assassin hits come from (9 of its 553
guesses, against 6 of Sonnet's 671).

## Mixed teams

This is the first data on the question "does a model play better with
itself or with a different partner?" The answer, so far: **neither, and
neither chair dominates.**

- Haiku-medium alone: 7–33. Sonnet 5 alone: 33–7. Either mixed team: 19–21.
- Both mixed teams rate 1484, 18 Elo below the average of their parents
  (1502). That gap is well inside the margin of error; the site labels it
  "not settled".
- Sonnet 5 giving clues to Haiku medium and Haiku medium giving clues to
  Sonnet 5 are indistinguishable (they split their 10 games 7–3 in favour of
  Haiku-clues, but the overall records are identical).

One thing worth watching: Sonnet 5 alone lost 0 games on the assassin, but
with Haiku medium in *either* chair the assassin losses come back (6 and 3).
Sonnet 5's zero looks like a property of the pair — clues it knows its own
operative will read correctly — rather than of either role alone.

## Boards

| Board | Red wins | Blue wins | Assassin endings |
|---|---:|---:|---:|
| sa-001 | 6 | 14 | 3 |
| sa-002 | 10 | 10 | 1 |
| sa-003 | 12 | 8 | 4 |
| sa-004 | 9 | 11 | 4 |
| sa-005 | 10 | 10 | 6 |

sa-001 leans blue 14–6 (blue starts on it), but 20 games at 70% is a
p ≈ 0.12 split for a fair coin, so the site does not call it colour-decided.
Nothing is flagged yet.

## Harness

- 1,694 calls; 12 needed the repair turn (0.7%), all fixed by it.
- Haiku high returned thinking on 341/341 calls, Sonnet 5 on 646/668
  (adaptive thinking skipped 22 short answers).
- Token totals: Haiku medium 0.81M in / 0.48M out; Haiku high 0.41M / 1.10M;
  Sonnet 5 1.10M / 1.24M.

## Standings after this run (all 112 published games)

| # | Team | Elo | 95% CI | Games | W–L |
|---|---|---:|---|---:|---|
| 1 | Sonnet 5 · high | 1707 | 1626–1830 | 48 | 39–9 |
| 2 | Haiku 4.5 · high | 1527 | 1439–1622 | 48 | 26–22 |
| 3 | Haiku-medium + Sonnet 5 | 1484 | 1387–1576 | 40 | 19–21 |
| 4 | Sonnet 5 + Haiku-medium | 1484 | 1399–1568 | 40 | 19–21 |
| 5 | Haiku 4.5 · medium | 1297 | 1171–1382 | 48 | 9–39 |

One connected group, solver converged. Still provisional: every team has
covered 5 of the 10 boards in small-v1.

## Next

- The other 5 boards of small-v1 for these five teams (another 100 games)
  would complete the set and remove the "provisional" flag.
- A third model family (or Opus 5) would make the "who is best" question
  more interesting than Sonnet-vs-Haiku.
