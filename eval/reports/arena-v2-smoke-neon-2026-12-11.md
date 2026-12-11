# Arena v2 smoke test 3: Gemini Neon plays four games and ten bank positions, no faults

*2026-12-11 · GitHub Actions runs 48856196066 (games) and 48856200890
(position bank) · harness v2 (`9552cd16b894…`) · about $6.74 at list prices ·
13 min and 6 min of play · **not published**.*

Gemini Neon's first games under harness v2, on the current wording. It is the
third model to play that wording, after GPT-6.2 Astra and Gemini Hydrogen
earlier the same day (`arena-v2-smoke-2026-12-11.md`). The purpose was to check
that Neon plays v2 end to end. Four games on one board say nothing about which
team is stronger.

## TL;DR

- **4 of 4 games rated.** 0 voided, 0 forfeits, 0 rejected replies, 0 model
  faults, and every call reported its tokens.
- **Neon asks for more than the other two did this morning.** 8 of its 12
  clues were for 3, and it asked for 2.67 words per clue. Ten of the twelve
  were found in full.
- **The second mover won all four games, each in 6 turns.** Neon won both
  games it played as red and lost both it played as blue. The colour decided
  every game.
- **The extra guess worked twice.** Both times Neon's operative used it to pick
  up MARBLE, a target an earlier clue had left behind, and that reveal won the
  game.
- **On the position bank Neon found more per clue than Astra** on the same ten
  positions with the same guesser: 2.20 against 1.80.
- **Neon is slow and costly.** Its clue calls averaged 117 seconds, and it cost
  $0.92 a game against $0.14 for Astra and $0.31 for Hydrogen.

## The games

`arena_run --set small-v2 --teams google:gemini-4-neon@high --versus openai:gpt-6.2-astra@medium,google:gemini-4-hydrogen@high --max-boards 1 --concurrency 6 --run-id v2-smoke-4`.
Board `sb-001`, Neon against each of the other two in both colours. Blue moves
first on this board. Astra against Hydrogen was not replayed.

| Game | Red | Blue | Winner | Turns |
|---|---|---|---|---:|
| 0001 | Gemini Neon | GPT-6.2 Astra | red | 6 |
| 0002 | GPT-6.2 Astra | Gemini Neon | red | 6 |
| 0003 | Gemini Neon | Gemini Hydrogen | red | 6 |
| 0004 | Gemini Hydrogen | Gemini Neon | red | 6 |

All four games went the same way. Red has 8 agents on this board and found
them in three turns: two clues for 3 and one for 2. Blue has 9 and after its
three turns had found 8 (7 in game 0003). No game ended on the assassin.

| Team | Games | Clues | Asks for | Found per clue | Delivered in full | Targets found | Clues for 2 / 3 | Turns ended on a wrong reveal | Extra guess taken | Calls | Out tokens | Cost | $/game |
|---|---:|---:|---:|---:|---|---|---|---:|---:|---:|---:|---:|---:|
| Gemini Neon · high | 4 | 12 | 2.67 | 2.50 | 10 of 12 | 30 of 32 | 4 / 8 | 2 | 2 | 54 | 233,825 | $3.66 | $0.92 |
| GPT-6.2 Astra · medium | 2 | 6 | 2.67 | 2.67 | 6 of 6 | 16 of 16 | 2 / 4 | 0 | 0 | 27 | 1,678 | $0.27 | $0.14 |
| Gemini Hydrogen · high | 2 | 6 | 2.50 | 2.50 | 6 of 6 | 15 of 15 | 3 / 3 | 0 | 0 | 26 | 78,649 | $0.63 | $0.31 |

"Found per clue" counts the reveals made under the clue, as many as its
number. The extra guess is counted apart.

The 24 guessing turns took 83 separate decisions. Operatives chose to stop on
18 turns, missed on 2 and ended the game on 4.

### Neon's two misses, and how it recovered

Both misses were the same idea, in the two games Neon played as red:

| Game | Clue | Targets | Reveals |
|---|---|---|---|
| 0001 | AEGEAN 3 | EUROPE, BEACH, MARBLE | EUROPE, BEACH, then CLIFF (bystander) |
| 0003 | MEDITERRANEAN 3 | EUROPE, BEACH, MARBLE | EUROPE, BEACH, then CLIFF (bystander) |

In both games Neon's next clue was ROD for 2. Its operative found POLE and
WHIP and then took the extra guess on MARBLE, reasoning that one word from the
earlier clue was still out and that stopping would hand the opponent the win.
MARBLE was red's last agent, so that reveal ended the game. This is the extra
guess doing what it is for. In this morning's run it was taken three times and
missed three times.

Hydrogen, as red in game 0004, covered the same three words with GREECE for 3
and its operative found all three.

### The same board this morning

| Team | Asks for, `sb-001` this morning | Clues for 3 | Asks for, `sb-001` here | Clues for 3 |
|---|---:|---|---:|---|
| GPT-6.2 Astra · medium | 2.29 | 2 of 7 | 2.67 | 4 of 6 |
| Gemini Hydrogen · high | 2.29 | 2 of 7 | 2.50 | 3 of 6 |

Astra and Hydrogen both asked for more against Neon than against each other
on the same board. Six or seven clues each is too few to say whether that is
chance or a response to an opponent who is moving faster. Both roles see the
opponent's clues, so the second is possible.

This morning blue, the first mover, won both `sb-001` games in 7 turns. Here
red won all four in 6. Across the three smoke runs the first mover has won 6
of the 12 games played on `sb-001`.

## The position bank

`position_bank run --bank bank-v1 --config google:gemini-4-neon@high --panel google:gemini-4-hydrogen@high --max-positions 10 --run-id pb-smoke-4`.
Neon gave a clue at each of the first 10 positions; Hydrogen guessed each one.
This morning's run `pb-smoke-3` used the same positions, panel and harness
with Astra giving the clues, so the two are comparable.

| | Neon | Astra (`pb-smoke-3`) |
|---|---:|---:|
| Positions with a legal clue | 10 of 10 | 10 of 10 |
| Asks for, per clue | 2.40 | 2.20 |
| Own agents found per clue | 2.20 | 1.80 |
| Net per clue (own found minus opponent's handed over) | 2.20 | 1.80 |
| Clues delivered in full | 8 of 10 | 8 of 10 |
| Declared targets found | 22 of 24 | 18 of 22 |
| Guessing turns that hit an opponent agent or the assassin | 0 of 10 | 0 of 10 |
| Guessing turns where the panel then took the extra guess | 2 of 10 | 1 of 10 |
| Extra guesses that found an own agent | 2 of 2 | 1 of 1 |

The difference comes from three positions:

| Position | Astra's clue | Found | Neon's clue | Found |
|---|---|---:|---|---:|
| p-002 | WAND 2 | 1 | MANA 2 | 2 |
| p-003 | POUND 5 | 2 | INSPECTOR 4 | 4 |
| p-008 | ELECTROSTATIC 2 | 2 | WAR 4 | 3 |

Astra did better on one, p-006: GONE for 2 found both, and Neon's ROMANCE for
3 found 2 and then a bystander. On the other six positions the two found the
same number, and on three of those they gave the same clue word (WALTZ,
DIAMETER, VULTURE).

Ten positions and one guesser are a wiring check. A difference of 0.4 agents a
clue rests on three positions.

## Cost

| Run | Model | Tokens in | Tokens out | Cost |
|---|---|---:|---:|---:|
| Games | Gemini Neon · high | 52,417 | 233,825 | $3.66 |
| Games | GPT-6.2 Astra · medium | 25,546 | 1,678 | $0.27 |
| Games | Gemini Hydrogen · high | 25,180 | 78,649 | $0.63 |
| Bank | Gemini Neon · high (clues) | 11,141 | 107,625 | $1.65 |
| Bank | Gemini Hydrogen · high (panel) | 29,396 | 64,709 | $0.53 |
| **Total** | | | | **$6.74** |

Prices per MTok: Gemini Neon $3 / $15, GPT-6.2 Astra $8 / $40, Gemini Hydrogen
$1.50 / $7.50, all from secondary sources.

Neon cost $0.73 a game on v1, so v2 is about a quarter dearer for it. Nearly
all of its cost is output: a clue averaged about 10,800 output tokens on the
bank. Its largest single reply in the games was 29,050 tokens, against a limit
of 32,000 in its config. None was cut off in this run.

Neon's clue calls averaged 117 seconds and its guessing calls 15. The other
two took 7 and 56 seconds for a clue. A Neon game lasted 9 to 13 minutes.

## What this does not show

- **Nothing about strength.** One board, four games, and the colour decided
  all four.
- **Whether `sb-001` favours a colour at this pace.** When both teams deliver
  3, 3 and 2, the side with 8 agents finishes first. Four games cannot show
  whether that holds, and the board was screened under the earlier wording,
  where models mostly asked for 2.
- **No stress on the repair path.** No reply was rejected in any v2 run so
  far, so the rejection wording is still exercised only by tests.
- **How close Neon runs to its token limit.** One reply reached 91% of it. A
  longer run may see replies cut off, which the harness counts against the
  model.
- **No Claude model, and no weak or local model.** Claude sign-in began
  working today (`ci-federation-smoke-2026-12-11.md`), but no Claude team has
  played the current v2 wording.

## Status of the records

The four games are valid rated v2 records on a v2 board, and the bank run is a
valid position run. They are kept as CI artifacts and were deliberately **not
published**: publishing the first rated v2 game freezes the harness v2 wording.
