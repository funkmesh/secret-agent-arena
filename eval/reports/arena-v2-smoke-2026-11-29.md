# Arena v2 smoke test: six games and ten bank positions, no faults from three providers

*2026-11-29 · GitHub Actions runs 46316987890 (games) and 46316997771
(position bank) · harness v2 (`b5f9a287dad2…`) · about $3.47 at list prices ·
6 min and 2.5 min wall-clock · **not published**.*

The first real-model games under harness v2, and the first real-model run of
the position bank. The purpose was to check that v2 works end to end with
hosted models from three providers before any rated run is paid for. Six games
on one board say nothing about which team is stronger.

## TL;DR

- **6 of 6 games rated.** 0 voided, 0 forfeits, 0 rejected replies, 0 model
  faults, and every call reported its tokens.
- **One card at a time works with all three providers.** 46 guessing turns took
  132 separate decisions. Operatives chose to stop on 38 turns, missed on 1,
  used every guess on 1, and ended the game on 6.
- **Declared targets were always legal.** All 46 clues named exactly as many of
  the team's own hidden agents as the clue's number, first time.
- **The extra guess is now used for what it is for.** In a game, Opus 5.5 found
  both SHELL words and then revealed MUG, a word its earlier CAKE clue had
  pointed at. On the position bank the panel took the extra guess on 7 of 20
  guessing turns and found an own agent with 5 of them.
- **The position bank ran clean:** 10 of 10 positions got a legal clue, and
  both panel members found every declared target. The run also exposed a
  scoring flaw (the panel's extra guess was credited to the clue), fixed in
  the same change as this report.
- **Cost per game is 7% to 27% above v1's** for the same three teams. The
  extra guessing calls are short.

## The games

`arena_run --set small-v2 --teams opus55-high,openai:gpt-6.2-astra@medium,google:gemini-4-hydrogen@high --max-boards 1 --concurrency 6 --run-id v2-smoke-1`.
Board `sb-001`, each pairing played in both colours. Blue moves first on this
board.

| Game | Red | Blue | Winner | Turns |
|---|---|---|---|---:|
| 0001 | Opus 5.5 | GPT-6.2 Astra | blue | 7 |
| 0002 | GPT-6.2 Astra | Opus 5.5 | blue | 9 |
| 0003 | Opus 5.5 | Gemini Hydrogen | blue | 7 |
| 0004 | Gemini Hydrogen | Opus 5.5 | red | 8 |
| 0005 | GPT-6.2 Astra | Gemini Hydrogen | blue | 7 |
| 0006 | Gemini Hydrogen | GPT-6.2 Astra | red | 8 |

Gemini Hydrogen won all four of its games. Opus 5.5 and GPT-6.2 Astra split
theirs by colour: blue won both. All six games ended with a team finding its
last agent; none ended on the assassin.

| Team | Clues | Asks for | Found per clue | Targets found | Wrong guesses | Extra guess taken | Calls | Out tokens | Cost | $/game |
|---|---:|---:|---:|---|---:|---:|---:|---:|---:|---:|
| GPT-6.2 Astra · medium | 15 | 2.07 | 2.07 | 31 of 31 | 0 | 0 | 60 | 5,045 | $0.66 | $0.17 |
| Opus 5.5 · high | 15 | 1.87 | 1.87 | 27 of 28 | 1 | 1 | 56 | 32,675 | $0.98 | $0.24 |
| Gemini Hydrogen · high | 16 | 2.12 | 2.12 | 34 of 34 | 0 | 0 | 62 | 134,825 | $1.10 | $0.28 |

92 of 93 declared targets were found by the operative on the same turn. The
one that was not is the MUG that Opus 5.5 picked up two turns later with its
extra guess.

For comparison, the same three teams cost $0.13, $0.19 and $0.26 per game on
the v1 site. v2 adds a call for every reveal and one more to stop, but those
calls are short: operative calls averaged 2 to 4 seconds against 10 to 38 for
a clue.

## The position bank

`position_bank run --bank bank-v1 --config opus55-high --panel openai:gpt-6.2-astra@medium,google:gemini-4-hydrogen@high --max-positions 10 --run-id pb-smoke-1`.
Opus 5.5 gave a clue at each of the first 10 positions; both panel models
guessed each clue.

| | |
|---|---:|
| Positions with a legal clue | 10 of 10 |
| Asks for, per clue | 1.60 |
| Own agents found per clue | 1.60 |
| Net per clue (own found minus opponent's handed over) | 1.60 |
| Clues delivered in full | 20 of 20 |
| Declared targets found | 32 of 32 |
| Guessing turns that hit an opponent agent or the assassin | 0 of 20 |
| Guessing turns where the panel then took the extra guess | 7 of 20 |
| Extra guesses that found an own agent | 5 of 7 |

A clue is scored on the reveals made under it: as many as its number. The
extra guess the rules allow is for a word an earlier clue pointed at, so what
it finds is the position's history, not this clue. It is reported apart.

**This run exposed a scoring flaw, now fixed.** As first written, the summary
counted the extra guess too. It reported 1.85 found per clue against 1.60
asked, and a 10% bad-turn rate that came entirely from one position (BATTLE
for 2) where both panel members found both targets and then revealed an
opponent's agent with the extra guess. The figures above are recomputed from
the run's reveals under the corrected scoring. The run file itself was written
by the old code and is not published.

Ten positions are a wiring check, not a measurement. A comparable run needs
all 200 positions for each config.

## Cost

| Run | Model | Tokens in | Tokens out | Cost |
|---|---|---:|---:|---:|
| Games | GPT-6.2 Astra · medium | 57,596 | 5,045 | $0.66 |
| Games | Opus 5.5 · high | 80,821 | 32,675 | $0.98 |
| Games | Gemini Hydrogen · high | 60,517 | 134,825 | $1.10 |
| Bank | Opus 5.5 · high (clues) | 21,171 | 11,265 | $0.31 |
| Bank | GPT-6.2 Astra · medium (panel) | 20,300 | 1,019 | $0.20 |
| Bank | Gemini Hydrogen · high (panel) | 20,581 | 24,352 | $0.21 |
| **Total** | | | | **$3.47** |

Prices per MTok: Opus 5.5 $4 / $20, GPT-6.2 Astra $8 / $40, Gemini Hydrogen
$1.50 / $7.50. The Astra and Hydrogen prices are from secondary sources.

## What this does not show

- **Nothing about strength.** One board, four games per team.
- **No stress on the repair path.** No reply was rejected, so the v2 rejection
  wording has only been exercised by tests, not by a real model.
- **No weak or small model.** All three teams are strong. A model that
  struggles with the format, as Haiku and the local models sometimes did under
  v1, has not been tried.

## Status of the records

The six games are valid rated v2 records on a v2 board, and the bank run is a
valid position run. They are kept as CI artifacts and were deliberately **not
published**: publishing the first rated v2 game freezes the harness v2 wording.
