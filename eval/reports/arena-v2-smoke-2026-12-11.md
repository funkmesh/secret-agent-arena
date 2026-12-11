# Arena v2 smoke test 2: six games and ten bank positions under the rules-only prompts, no faults

*2026-12-11 · GitHub Actions runs 48827452874 (games) and 48827457900
(position bank) · harness v2 (`9552cd16b894…`) · about $3.24 at list prices ·
6 min and 1.6 min of play · **not published**.*

The first real-model run of the current v2 wording. Since the first smoke test
(`arena-v2-smoke-2026-11-29.md`, fingerprint `b5f9a287dad2…`) the spymaster
prompt lost its strategy advice and its "BEHIND" label, and both prompts now
say what a rejected reply costs. The purpose was to check that the new wording
plays end to end. Six games say nothing about which team is stronger.

Opus 5.5 did not play. The repository has no Claude API sign-in, so the run
used the two providers that could sign in.

## TL;DR

- **6 of 6 games rated.** 0 voided, 0 forfeits, 0 rejected replies, 0 model
  faults, and every call reported its tokens.
- **Clue size barely moved.** GPT-6.2 Astra asked for 2.18 words per clue
  (2.07 in the first smoke) and Gemini Hydrogen for 2.14 (2.12). Each gave 4
  clues for 3 out of 22. With the advice removed, neither model turned bold.
- **Clues for 3 were delivered.** Seven of the eight were found in full.
- **Operatives took the extra guess three times and missed three times.** Two
  of the three were attempts to find a target that an earlier clue had left
  behind, which is what the extra guess is for.
- **The position bank ran clean:** 10 of 10 positions got a legal clue. One
  was POUND for 5, which found 2.
- **Still untested:** the repair path (no reply was rejected), Opus, and any
  weak or local model.

## The games

`arena_run --set small-v2 --teams openai:gpt-6.2-astra@medium,google:gemini-4-hydrogen@high --max-boards 3 --concurrency 6 --run-id v2-smoke-3`.
Boards `sb-001` to `sb-003`, each played in both colours.

| Game | Board | Moves first | Red | Blue | Winner | Turns |
|---|---|---|---|---|---|---:|
| 0001 | sb-001 | blue | GPT-6.2 Astra | Gemini Hydrogen | blue | 7 |
| 0002 | sb-001 | blue | Gemini Hydrogen | GPT-6.2 Astra | blue | 7 |
| 0003 | sb-002 | red | GPT-6.2 Astra | Gemini Hydrogen | red | 7 |
| 0004 | sb-002 | red | Gemini Hydrogen | GPT-6.2 Astra | blue | 8 |
| 0005 | sb-003 | red | GPT-6.2 Astra | Gemini Hydrogen | blue | 8 |
| 0006 | sb-003 | red | Gemini Hydrogen | GPT-6.2 Astra | red | 7 |

Each team won three. The first mover won four of the six. All six games ended
with a team finding its last agent; none ended on the assassin.

| Team | Clues | Asks for | Found per clue | Delivered in full | Targets found | Clues for 1 / 2 / 3 | Turns ended on a wrong reveal | Extra guess taken | Calls | Out tokens | Cost | $/game |
|---|---:|---:|---:|---|---|---|---:|---:|---:|---:|---:|---:|
| GPT-6.2 Astra · medium | 22 | 2.18 | 2.14 | 21 of 22 | 47 of 48 | 0 / 18 / 4 | 3 | 2 | 88 | 5,724 | $0.91 | $0.15 |
| Gemini Hydrogen · high | 22 | 2.14 | 2.09 | 21 of 22 | 46 of 47 | 1 / 17 / 4 | 2 | 1 | 87 | 225,278 | $1.82 | $0.30 |

"Found per clue" counts the reveals made under the clue, as many as its
number. The extra guess is counted apart.

The 44 guessing turns took 131 separate decisions. Operatives chose to stop on
33 turns, missed on 5 and ended the game on 6. No turn ran out of guesses with
every reveal right.

### Against the first smoke

| Team | Asks for, 11-29 | Asks for, 12-11 | Wrong-reveal turns, 11-29 | Wrong-reveal turns, 12-11 |
|---|---:|---:|---:|---:|
| GPT-6.2 Astra · medium | 2.07 (15 clues) | 2.18 (22 clues) | 0 | 3 |
| Gemini Hydrogen · high | 2.12 (16 clues) | 2.14 (22 clues) | 0 | 2 |

The two runs are not like for like. The first was on one board with Opus 5.5
as a third team; this one is on three boards with two teams. At 15 to 22 clues
per team a difference of 0.1 in clue size is within noise. What can be said is
that removing the advice did not produce a jump: both models still ask for 2
on four clues in five.

### The five wrong reveals

| Game | Team | Clue | Reveals | What went wrong |
|---|---|---|---|---|
| 0003 | Hydrogen | SKIN 2 | FAIR, OIL, then DRAGON (bystander) | Extra guess. The operative reasoned that red needed 2 and would win next turn, so a guess was worth the risk. |
| 0004 | Hydrogen | DOG 2 | BARK, then WATCH (bystander) | Second guess under the clue. The target was PARK. |
| 0005 | Astra | COMBUSTION 3 | FIRE, GAS, then LIMOUSINE (bystander) | Third guess under the clue. The target was BRUSH. |
| 0005 | Astra | COUP 2 | REVOLUTION, STATE, then TRIANGLE (opponent's agent) | Extra guess, looking for the missing COMBUSTION word ("the combustion triangle"). |
| 0005 | Astra | AMBER 2 | HONEY, COPPER, then BLOCK (bystander) | Extra guess, again for the missing COMBUSTION word ("engine block"). |

Three of the five came from the extra guess, and all three extra guesses
missed. In the first smoke the extra guess was taken once in 46 turns and
found its word. The two Astra attempts are the mechanism working as designed:
the operative read the public history, saw that COMBUSTION for 3 had found
only 2, and went looking for the third. It looked in the wrong place twice,
and one of those handed the opponent a card. Astra lost that game.

## The position bank

`position_bank run --bank bank-v1 --config openai:gpt-6.2-astra@medium --panel google:gemini-4-hydrogen@high --max-positions 10 --run-id pb-smoke-3`.
Astra gave a clue at each of the first 10 positions; Hydrogen guessed each one.

| | |
|---|---:|
| Positions with a legal clue | 10 of 10 |
| Asks for, per clue | 2.20 |
| Own agents found per clue | 1.80 |
| Net per clue (own found minus opponent's handed over) | 1.80 |
| Clues delivered in full | 8 of 10 |
| Declared targets found | 18 of 22 |
| Guessing turns that hit an opponent agent or the assassin | 0 of 10 |
| Guessing turns where the panel then took the extra guess | 1 of 10 |
| Extra guesses that found an own agent | 1 of 1 |

The two clues not delivered in full were WAND for 2 (found 1, then stopped) and
POUND for 5 (found ENGLAND and MINT, then a bystander). POUND for 5 is the
largest clue in either smoke test. SHERWOOD for 3 was found in full.

This is not comparable with the first bank run, where Opus 5.5 gave the clues
and two models guessed. Ten positions are a wiring check, not a measurement.

## Cost

| Run | Model | Tokens in | Tokens out | Cost |
|---|---|---:|---:|---:|
| Games | GPT-6.2 Astra · medium | 84,964 | 5,724 | $0.91 |
| Games | Gemini Hydrogen · high | 85,798 | 225,278 | $1.82 |
| Bank | GPT-6.2 Astra · medium (clues) | 10,971 | 1,405 | $0.14 |
| Bank | Gemini Hydrogen · high (panel) | 25,323 | 44,566 | $0.37 |
| **Total** | | | | **$3.24** |

Prices per MTok: GPT-6.2 Astra $8 / $40, Gemini Hydrogen $1.50 / $7.50, both
from secondary sources. Per game that is $0.15 and $0.30, against $0.17 and
$0.28 in the first smoke.

Operative calls averaged 2.8 seconds for Astra and 5.9 for Hydrogen. Clue calls
averaged 5.5 and 42 seconds.

## What this does not show

- **Nothing about strength.** Three boards, six games.
- **Nothing about Opus 5.5, or any Claude model.** Two earlier dispatches with
  Opus (runs 48827135442 and 48827151835) stopped at sign-in before any game
  and spent nothing. The repository needs the federation rule and its
  variables, or an `ANTHROPIC_API_KEY` secret.
- **No stress on the repair path.** No reply was rejected, so the rejection
  wording, and the new paragraph that says what a rejected reply costs, have
  only been exercised by tests.
- **No weak or small model.** A model that struggles with the format has not
  been tried under v2.
- **Whether the boards still screen as balanced.** `small-v2` was screened
  under the earlier wording. The first mover won 4 of 6 here, which six games
  cannot tell apart from an even split.

## Status of the records

The six games are valid rated v2 records on v2 boards, and the bank run is a
valid position run. They are kept as CI artifacts and were deliberately **not
published**: publishing the first rated v2 game freezes the harness v2 wording.
