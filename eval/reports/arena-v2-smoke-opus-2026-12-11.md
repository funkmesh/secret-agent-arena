# Arena v2 smoke test 4: Opus 5.5 plays four games and ten bank positions, no faults

*2026-12-11 · GitHub Actions runs 48864415713 (games) and 48864419234
(position bank) · harness v2 (`9552cd16b894…`) · about $2.21 at list prices ·
6 min and 2 min of play · **not published**.*

The first Claude games on the current v2 wording, and the first v2 run to sign
in to the Claude API by federation. Opus 5.5 is the fourth model to play this
wording, after GPT-6.2 Astra, Gemini Hydrogen and Gemini Neon earlier the same
day. The purpose was to check that a Claude team plays v2 end to end. Four
games on one board say nothing about which team is stronger.

## TL;DR

- **4 of 4 games rated.** 0 voided, 0 forfeits, 0 rejected replies, 0 model
  faults, and every call reported its tokens. Federated sign-in worked.
- **Opus lost all four.** It lost as red and as blue, to Astra and to Hydrogen.
- **Opus still asks for 2.** 10 of its 13 clues were for 2, and it asked for
  2.08 words per clue against 1.87 under the earlier wording. Astra asked for
  2.43 in these games and Neon for 2.67 on the same board earlier.
- **It fell behind on pace as much as on mistakes.** In two of the four games
  Opus made no wrong reveal at all and still lost: it was a turn short.
- **On the position bank Opus found the least per clue** of the three models
  tried on the same ten positions: 1.40, against 1.80 for Astra and 2.20 for
  Neon.
- **Opus is cheap and fast here:** $0.18 a game, and 13 seconds for a clue.

## The games

`arena_run --set small-v2 --teams opus55-high --versus openai:gpt-6.2-astra@medium,google:gemini-4-hydrogen@high --max-boards 1 --concurrency 6 --run-id v2-smoke-5`.
Board `sb-001`, Opus against each of the other two in both colours. Blue moves
first on this board and has 9 agents; red has 8.

| Game | Red | Blue | Winner | Turns | Agents found, red / blue |
|---|---|---|---|---:|---|
| 0001 | Opus 5.5 | GPT-6.2 Astra | blue | 7 | 6 / 9 |
| 0002 | GPT-6.2 Astra | Opus 5.5 | red | 6 | 8 / 5 |
| 0003 | Opus 5.5 | Gemini Hydrogen | blue | 7 | 6 / 9 |
| 0004 | Gemini Hydrogen | Opus 5.5 | red | 8 | 8 / 7 |

The first mover won two games and the second mover two. Opus was the loser
each time. No game ended on the assassin.

| Team | Games | Clues | Asks for | Found per clue | Delivered in full | Targets found | Clues for 1 / 2 / 3 | Turns ended on a wrong reveal | Extra guess taken | Calls | Out tokens | Cost | $/game |
|---|---:|---:|---:|---:|---|---|---|---:|---:|---:|---:|---:|---:|
| Opus 5.5 · high | 4 | 13 | 2.08 | 1.85 | 11 of 13 | 24 of 27 | 1 / 10 / 2 | 2 | 0 | 50 | 22,869 | $0.74 | $0.18 |
| GPT-6.2 Astra · medium | 2 | 7 | 2.43 | 2.43 | 7 of 7 | 17 of 17 | 0 / 4 / 3 | 0 | 0 | 29 | 1,698 | $0.29 | $0.14 |
| Gemini Hydrogen · high | 2 | 8 | 2.12 | 2.12 | 8 of 8 | 17 of 17 | 1 / 5 / 2 | 0 | 0 | 31 | 77,179 | $0.62 | $0.31 |

"Found per clue" counts the reveals made under the clue, as many as its
number. Nobody took the extra guess in these games.

The 28 guessing turns took 82 separate decisions. Operatives chose to stop on
22 turns, missed on 2 and ended the game on 4.

### How each game was lost

| Game | Opus's clues | Opponent's clues | What decided it |
|---|---|---|---|
| 0001 | CRIME 2, MEDITERRANEAN 2, ROD 2 | AVIAN 3, GEOMETRY 2, WALLOP 2, BLINDING 2 | Opus found all 6 it asked for. Astra's opening 3 let blue find 9 in four turns. |
| 0002 | BEAK 2, GEOMETRY 2, BALL 2 | GREECE 3, CRIME 3, EQUESTRIAN 2 | Astra found 8 in three turns. Opus's third turn found SNOW and then DANCE, a bystander. |
| 0003 | CRIME 3, PARLIAMENT 2, WHITE 3 | ANIMAL 3, PAPER 3, MITTEN 2, POINTER 1 | Hydrogen found 9 in four turns. WHITE for 3 found MARBLE and then CLIFF, a bystander. |
| 0004 | GEOMETRY 2, BEAK 2, VAMPIRE 1, FOOTPRINT 2 | SHELL 2, PALACE 2, CRIME 2, ROD 2 | Both sides asked for 2. Red needs 8, so four clues for 2 finish it; blue's 9 need a fifth turn. |

The same groups of words are there for every team on this board. RACKET, MUG
and BOMB went as CRIME for 3 from Astra, from Neon earlier, and from Opus in
game 0003, but as CRIME for 2 from Opus in game 0001 and from Hydrogen in game
0004. EUROPE, BEACH and MARBLE went as GREECE for 3 from Astra; Opus gave
MEDITERRANEAN for 2, for EUROPE and BEACH alone.

Game 0004 shows the arithmetic plainly. With every clue for 2 delivered, the
side with 8 agents wins. As blue, Opus needed one clue for 3 somewhere and
instead gave one for 1.

### Against the earlier wording

| | Opus, 11-29 (earlier wording) | Opus, 12-11 (current wording) |
|---|---:|---:|
| Clues | 15 | 13 |
| Asks for, per clue | 1.87 | 2.08 |
| Found per clue | 1.87 | 1.85 |
| Targets found | 27 of 28 | 24 of 27 |
| Turns ended on a wrong reveal | 1 | 2 |
| Extra guess taken | 1 | 0 |
| Games won, of 4 | 1 | 0 |

Both runs were on `sb-001` against the same two opponents. Opus's clue size
rose a little with the advice removed, but 13 to 15 clues cannot separate that
from chance. Its opponents asked for more than it did in both runs.

## The position bank

`position_bank run --bank bank-v1 --config opus55-high --panel google:gemini-4-hydrogen@high --max-positions 10 --run-id pb-smoke-5`.
Opus gave a clue at each of the first 10 positions; Hydrogen guessed each one.
The Astra run (`pb-smoke-3`) and the Neon run (`pb-smoke-4`) used the same
positions, panel and harness, so the three are comparable.

| | Opus | Astra | Neon |
|---|---:|---:|---:|
| Positions with a legal clue | 10 of 10 | 10 of 10 | 10 of 10 |
| Asks for, per clue | 1.90 | 2.20 | 2.40 |
| Own agents found per clue | 1.40 | 1.80 | 2.20 |
| Net per clue (own found minus opponent's handed over) | 1.40 | 1.80 | 2.20 |
| Clues delivered in full | 8 of 10 | 8 of 10 | 8 of 10 |
| Declared targets found | 14 of 19 | 18 of 22 | 22 of 24 |
| Guessing turns that hit an opponent agent or the assassin | 0 of 10 | 0 of 10 | 0 of 10 |
| Guessing turns where the panel then took the extra guess | 2 of 10 | 1 of 10 | 2 of 10 |
| Extra guesses that found an own agent | 2 of 2 | 1 of 1 | 2 of 2 |

Clue by clue, with the agents found under each:

| Position | Opus | Astra | Neon |
|---|---|---|---|
| p-001 | TIGHTS 2 → 2 | TIGHTS 2 → 2 | TUNIC 2 → 2 |
| p-002 | INCANTATION 1 → 1 | WAND 2 → 1 | MANA 2 → 2 |
| p-003 | POUND 5 → 1 | POUND 5 → 2 | INSPECTOR 4 → 4 |
| p-004 | OUTLAW 2 → 2 | SHERWOOD 3 → 3 | TEA 3 → 3 |
| p-005 | WALTZ 1 → 1 | WALTZ 1 → 1 | WALTZ 1 → 1 |
| p-006 | DRAMA 2 → 2 | GONE 2 → 2 | ROMANCE 3 → 2 |
| p-007 | RAT 2 → 2 | LISTENING 2 → 2 | POLE 2 → 2 |
| p-008 | ELECTRON 2 → 1 | ELECTROSTATIC 2 → 2 | WAR 4 → 3 |
| p-009 | RADIUS 1 → 1 | DIAMETER 1 → 1 | DIAMETER 1 → 1 |
| p-010 | TALON 1 → 1 | VULTURE 2 → 2 | VULTURE 2 → 2 |

Opus trails for two reasons. It asked for less than both others at three
positions (p-002, p-004, p-010), and two of its clues fell short: POUND for 5
found ENGLAND and then a bystander, and ELECTRON for 2 found CHARGE and then a
bystander. Opus and Astra both chose POUND for 5 at p-003, the only clue above
4 in any of today's runs, and it failed for both.

One guesser and ten positions are a wiring check. The ordering Neon, Astra,
Opus matches the clue sizes in the games, but it rests on a handful of
positions.

## Cost

| Run | Model | Tokens in | Tokens out | Cost |
|---|---|---:|---:|---:|
| Games | Opus 5.5 · high | 70,240 | 22,869 | $0.74 |
| Games | GPT-6.2 Astra · medium | 27,628 | 1,698 | $0.29 |
| Games | Gemini Hydrogen · high | 30,636 | 77,179 | $0.62 |
| Bank | Opus 5.5 · high (clues) | 16,189 | 8,909 | $0.24 |
| Bank | Gemini Hydrogen · high (panel) | 21,354 | 38,364 | $0.32 |
| **Total** | | | | **$2.21** |

Prices per MTok: Opus 5.5 $4 / $20, GPT-6.2 Astra $8 / $40, Gemini Hydrogen
$1.50 / $7.50. The Astra and Hydrogen prices are from secondary sources.

Opus cost $0.18 a game, against $0.24 in the first smoke and $0.92 for Neon
earlier the same day. Its clue calls averaged 13 seconds and its guessing calls
2.5. The run was played before prompt caching for Claude landed on `main`, so
these figures have no cache discount in them.

## What this does not show

- **Nothing about strength.** One board and four games. A 0–4 record on four
  games is weak evidence, and all four were on a board where pace decides.
- **Whether Opus's caution is the wording or the model.** It asked for about 2
  under both wordings. A run on more boards would show whether it ever opens
  up.
- **No stress on the repair path.** No reply has been rejected in any v2 run,
  so the rejection wording is still exercised only by tests.
- **No weak or local model.** Haiku and the local models, which struggled with
  the format under v1, have not played v2.

## Status of the records

The four games are valid rated v2 records on a v2 board, and the bank run is a
valid position run. They are kept as CI artifacts and were deliberately **not
published**: publishing the first rated v2 game freezes the harness v2 wording.
