# Screening the small-v2 boards: 10 of 10 candidates pass, and the screen rejects sa-009

*2026-11-29 · GitHub Actions runs 46314518878 (screen) and 46315730832
(calibration) · `eval/bin/screen_boards.dart` · harness v2
(`b5f9a287dad2…`) · panel Opus 5.5 high and GPT-6.2 Astra medium, 3 probes each
per colour · about $7.60 at list prices · 10 min and 5 min wall-clock.*

No game was played or rated in either run. These are opening-clue probes used
to choose the boards of `small-v2`.

## TL;DR

- **`small-v2` is the first 10 candidates, `sb-001` to `sb-010`.** All ten
  passed; none was rejected.
- **The screen works on the board it was built for.** Run on v1's `sa-009`,
  every one of the 6 probes gave OCEAN for 4 and found all 4, against 2.00 for
  the other colour. The rule rejects it on both counts.
- **It does not catch milder skew, by design.** `sa-004` (first mover won 69%
  of v1 games) and `sa-007` (second mover won 65%) both pass. Their gaps point
  the same way as the v1 results but sit inside the limit.
- **The panel is cautious, so the screen is blunt.** On 116 of 120 small-v2
  probes the clue was for 1 or 2 words. A board passes unless its opener is
  obvious enough that even these two models reach for 4.
- **No provider failure in either run.** Every call reported its tokens.

## What was run

For each candidate board, each panel model gave the opening clue for each
colour and guessed it itself, three times, under harness v2 (one card at a
time, declared targets). A board is rejected when:

- one colour's opening clue finds more than 1.0 agent more than the other's,
  on average, or
- at least half of a colour's probes find 4 or more agents.

The second team's clue is probed from the untouched board, as if it moved
first. Candidates come from seeds 9000 onward; a board's id and content depend
only on its own seed.

## small-v2 candidates

"Found" is own agents found per probe, six probes per colour.

| Board | Starter | Starter found | Second found | Gap | Verdict |
|---|---|---:|---:|---:|---|
| sb-001 | blue | 2.17 | 2.00 | +0.17 | accepted |
| sb-002 | red | 2.00 | 2.00 | 0.00 | accepted |
| sb-003 | red | 2.00 | 2.00 | 0.00 | accepted |
| sb-004 | blue | 2.00 | 2.17 | −0.17 | accepted |
| sb-005 | blue | 1.83 | 1.83 | 0.00 | accepted |
| sb-006 | red | 2.00 | 2.00 | 0.00 | accepted |
| sb-007 | red | 2.00 | 2.00 | 0.00 | accepted |
| sb-008 | red | 2.17 | 1.67 | +0.50 | accepted |
| sb-009 | red | 2.00 | 1.83 | +0.17 | accepted |
| sb-010 | red | 2.00 | 2.00 | 0.00 | accepted |

The largest gap is +0.50 (`sb-008`). Of the 120 probes, 113 asked for 2, four
asked for 3 and three asked for 1. Three fell short of their number.

Seven of the ten boards start with red. Starting colour is fixed per board and
teams swap colours, so this does not favour a team.

Every candidate's probes, with the clue words, are in
`eval/sets/MANIFEST.json` under `small-v2.screening`.

## Calibration on small-v1

The same panel, harness and probe count, run on three v1 boards whose
first-mover results are known from 63–86 rated games each.

| Board | First mover won (v1 games) | Starter found | Second found | Gap | Screen says |
|---|---:|---:|---:|---:|---|
| sa-009 | 86% | 4.00 | 2.00 | +2.00 | **rejected** (4+ found in 6 of 6 probes) |
| sa-004 | 69% | 2.00 | 1.67 | +0.33 | would pass |
| sa-007 | 35% | 1.50 | 2.00 | −0.50 | would pass |

All six `sa-009` starter probes gave OCEAN for 4. On the two boards that pass,
the sign of the gap matches which side won more v1 games, but three boards are
too few to call that a pattern.

## Cost

| Run | Model | Calls | Tokens in | Tokens out | Cost |
|---|---|---:|---:|---:|---:|
| Screen | Opus 5.5 · high | 240 | 309,825 | 106,619 | $3.37 |
| Screen | GPT-6.2 Astra · medium | 238 | 206,555 | 20,486 | $2.47 |
| Calibration | Opus 5.5 · high | 78 | 101,635 | 30,145 | $1.01 |
| Calibration | GPT-6.2 Astra · medium | 75 | 65,060 | 6,830 | $0.79 |
| **Total** | | | | | **$7.64** |

Prices per MTok: Opus 5.5 $4 / $20, GPT-6.2 Astra $8 / $40. The Astra price is
from a secondary source.

## Limits

- **A two-model panel.** Both models ask for about 2 words. A bolder
  clue-giver could find a 3-word opener on a board this panel scores as 2 and
  2. Adding a bolder model to the panel would make the screen sharper.
- **Opening clues only.** A board can be lopsided later in the game in ways an
  opening probe does not see. First-mover rates on small-v2 should be checked
  again once rated games exist.
- **Six probes per colour.** The gap between two colours has a standard error
  of roughly half an agent, so a true gap near the 1.0 limit is a coin toss.
  The rule is aimed at boards like `sa-009`, which are far outside that.
