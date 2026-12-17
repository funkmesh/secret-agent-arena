# What the traces say: reading the moves, not only the results

2026-12-17. Every rated v2 game published so far: 1,065 games, 7,548 clues,
25 models (`small-v2`, harness `arena-v2`).

The Insights page has so far worked from the outside of a game: who won, how
many agents a clue found, how many tokens were spent. A v2 record also holds
what was *meant*. Each spymaster declares the words its clue is aimed at
(`targets`), each operative gives a reason for every reveal, and each call
records how much the model wrote before answering. This report reads those.

## Findings

| # | Finding | Evidence |
|---|---|---|
| 1 | Wrong guesses are misreadings, not greed | 1,336 of 1,562 wrong reveals (86%) were made while a word the clue was meant for was still hidden |
| 2 | Models make the same clue mistakes | On `sb-007`, nine models opened with BASEBALL 37 times. It was delivered in full once |
| 3 | The extra guess pays only as a catch-up | On a word an earlier clue named: 228 right of 228. Anywhere else: 25 right of 258 |
| 4 | Spymasters know which word is the stretch | In a clue for 3 that loses one word, it is the one listed last 73% of the time |
| 5 | A missed word usually costs a second clue | 797 missed words were found only after being clued again; 253 were picked up by the operative on its own |
| 6 | Teams that are behind over-reach | 3 or more behind: asks for 2.5 words, 45% of turns hit a wrong card. Level: 1.9 words, 15% |
| 7 | Not every model sees its last turn | Opponent needs 1, own team needs 2 or 3: Neon asks for all of them 47 of 48 times, Haiku 5.5 18 of 52 |
| 8 | Long thinking marks the reveals that go wrong | For all 11 models with enough data, the reveals thought about longest are wrong 13–48% of the time, the shortest 0–31% |

One limit applies to all of it: **every v2 team so far is one model in both
chairs.** A misread is a failure of the pair. Whether the clue or the guess
was at fault can be told only where different models faced the same clue
(finding 2). The games that would settle it are in the backlog issue.

## 1. Wrong guesses are misreadings, not greed

A wrong reveal is a **misread** if a word the clue was meant for was still
hidden when it was made, and an **over-reach** if every meant word had already
been found.

| Wrong reveal | Bystander | Opponent's agent | Assassin | All |
|---|---|---|---|---|
| Misread | 906 | 341 | 89 | 1,336 |
| Over-reach | 139 | 71 | 16 | 226 |

Operatives do not lose turns by pushing their luck. They lose them by taking a
different word for one the clue meant. 89 of the 105 assassin reveals were
misreads. The assassin is mostly found by an operative who thinks it is doing
exactly what it was asked.

A reveal that is one of the declared words is always right (the words are the
team's own). A reveal that is not is right about 1 time in 12 (115 of 1,448
within the clue's number). So nearly all of a team's guessing accuracy is
whether the two chairs agree on what the clue means.

Per model, as the pair (clues given and read by the same model):

| Model | Clues | Asks for | Clues for 3+ | Delivered in full | Misreads / 100 turns | Over-reaches / 100 | Catch-ups taken | Last turn: asked for all |
|---|---|---|---|---|---|---|---|---|
| Haiku 5.5 · medium | 1170 | 1.86 | 10% | 74% | 25.1 | 7.3 | 34 of 253 | 18 of 52 |
| gpt-6.2-astra · medium | 739 | 2.25 | 27% | 90% | 9.7 | 0.5 | 33 of 65 | 33 of 36 |
| gemini-4-hydrogen · medium | 648 | 2.21 | 23% | 89% | 11.0 | 1.2 | 13 of 40 | 38 of 41 |
| gemini-4-neon · medium | 546 | 2.35 | 36% | 93% | 6.4 | 1.1 | 8 of 40 | 28 of 28 |
| gpt-6.2-astra · high | 520 | 2.55 | 51% | 85% | 14.6 | 0.8 | 38 of 56 | 20 of 20 |
| Opus 5.5 · high | 497 | 2.15 | 19% | 82% | 17.5 | 3.4 | 26 of 62 | 18 of 29 |
| claude-opus-5-5 · medium | 491 | 2.10 | 16% | 86% | 14.3 | 2.4 | 15 of 47 | 20 of 25 |
| gemini-4-hydrogen · high | 490 | 2.28 | 29% | 91% | 6.7 | 1.4 | 9 of 29 | 35 of 38 |
| gemini-4-neon · high | 473 | 2.47 | 43% | 92% | 6.6 | 0.4 | 20 of 45 | 19 of 20 |
| z-ai/glm-5.3-flash · high | 323 | 2.27 | 31% | 56% | 43.0 | 9.3 | 0 of 87 | 15 of 20 |
| gpt-6.3-astra · medium | 280 | 2.42 | 39% | 86% | 13.9 | 1.8 | 6 of 18 | 16 of 16 |
| deepseek/deepseek-v4.1-flash-1017 · high | 186 | 2.23 | 26% | 78% | 22.0 | 1.1 | 6 of 23 | 9 of 10 |
| moonshotai/kimi-k3.1-pro · high | 184 | 2.15 | 22% | 87% | 13.0 | 1.6 | 4 of 17 | 7 of 8 |
| z-ai/glm-5.4 · high | 183 | 2.25 | 31% | 72% | 28.4 | 2.2 | 3 of 51 | 6 of 6 |
| gpt-6-luna · medium | 175 | 1.73 | 10% | 81% | 18.9 | 1.7 | 2 of 28 | 4 of 12 |
| qwen/qwen4-35b-a3b · high | 87 | 1.68 | 13% | 90% | 10.3 | 3.4 | 0 of 14 | 2 of 4 |
| Haiku 4.5 · medium | 78 | 2.42 | 49% | 33% | 55.1 | 0.0 | 0 of 18 | 3 of 4 |
| openai/gpt-oss-120b · high | 75 | 2.00 | 24% | 75% | 25.3 | 6.7 | 5 of 18 | 1 of 2 |
| nvidia/nemotron-3-ultra-550b-a55b · high | 71 | 2.63 | 51% | 56% | 43.7 | 1.4 | 0 of 26 | 4 of 4 |
| minimax/minimax-m3.1-flash · high | 71 | 2.06 | 20% | 68% | 32.4 | 15.5 | 4 of 17 | 0 of 1 |
| openai/gpt-oss-20b · MXFP4-Q8 mlx · medium | 66 | 2.95 | 53% | 35% | 63.6 | 10.6 | 0 of 6 | 1 of 1 |
| openai/gpt-oss-20b · MXFP4-Q8 mlx · low | 66 | 3.27 | 50% | 29% | 71.2 | 6.1 | 1 of 8 | 0 of 0 |
| deepseek/deepseek-v4-pro-0813 · high | 64 | 2.28 | 30% | 88% | 12.5 | 0.0 | 1 of 7 | 1 of 1 |

What separates the top of the board from the middle shows here. Neon misreads
on 6–7 turns in 100 while asking for 2.4–2.5 words. Opus 5.5 asks for less
(2.1) and misreads more than twice as often (14–18). The weakest models ask
for the most: gpt-oss-20b asks for 3 words a clue and delivers under a third
of its clues.

## 2. Models think of the same clue, and walk into the same trap

Every game on a board starts from the same position, so the first clue is a
like-for-like comparison across models.

The openings converge. On `sb-009`, 14 different models opened with PYRAMID,
in 59 of the 98 games there. CINEMA opened 51 of 116 games on `sb-002`
(14 models), DOWNLOAD 52 of 98 on `sb-008` (12 models). These common openings
are almost always delivered: 58 of 59, 51 of 51, 52 of 52.

The mistakes converge too:

| Board | Opening clue | Given | Models | Delivered in full | Taken instead |
|---|---|---|---|---|---|
| `sb-007` | BASEBALL (for 3 or 4) | 37 | 9 | 1 | FENCE 23, LINE 14 |
| `sb-005` | MACBETH (mostly for 4) | 17 | 7 | 1 | GHOST 16 |
| `sb-008` | COMPUTER (for 3 to 5) | 11 | 5 | 2 | TOWER 5, CARD 2 |
| `sb-001` | WING (for 3) | 11 | 8 | 5 | HELICOPTER 7 |
| `sb-006` | AIRSTRIKE (for 2 or 3) | 13 | 4 | 8 | FLY 5 |

When seven models' operatives all take GHOST for MACBETH, the guess is not the
problem. The spymaster did not check its clue against the cards it was *not*
aiming at. This is the clearest evidence in the data that a misread is often
the clue-giver's oversight, and it is one that stronger models share with
weaker ones.

## 3. The extra guess pays only as a catch-up

An operative may reveal one card more than the clue's number. The rule exists
so a word an earlier clue pointed at can be picked up.

| The extra reveal was aimed at | Times | Right |
|---|---|---|
| A word an earlier clue was meant for | 228 | 228 |
| A word of the current clue | 15 | 15 |
| Anything else | 258 | 25 |

Used as intended it has never failed. Used as a free guess it is right one
time in ten. Models differ in which they do. With a clue delivered in full and
an earlier word still hidden, Astra · high takes the catch-up 38 of 56 times;
GLM 5.3 Flash 0 of 87, and nemotron 0 of 26. Haiku 5.5 took 68 extra reveals
with no earlier word to find.

## 4. Spymasters know which word is the stretch

Spymasters list a clue's words strongest first. The operative's first reveal is
the first word listed 71% of the time (4,644 of 6,533). When a clue for 3 loses
exactly one word, it is the one listed last in 286 of 390 cases (73%), the
middle one in 71 and the first in 33.

So the spymaster's own ordering already says which word is at risk. The
operative is not told the order, and the spymaster asks for the weak word
anyway.

## 5. A missed word usually costs a second clue

Each time a clue left one of its words hidden (2,187 times):

| What happened to the word | Times |
|---|---|
| Clued again later, and found | 797 |
| Clued again later, and missed again | 206 |
| Picked up by the operative without a new clue | 253 |
| Still hidden when the game ended | 931 |

v2 shows both roles every earlier clue and reveal, so an operative can work
out what is still owed. Mostly it does not: a missed word is three times as
likely to need a second clue as to be picked up. Astra is the exception
(73 picked up against 43 clued again, across both settings).

## 6. Teams that are behind over-reach

Clues from the third turn on, by the state of the game when the clue was given:

| Team giving the clue is | Clues | Asks for | Agents found | Turn hit a wrong card |
|---|---|---|---|---|
| 3 or more behind | 506 | 2.51 | 1.92 | 45% |
| 1 or 2 behind | 3,016 | 2.21 | 2.00 | 22% |
| Level | 1,176 | 1.93 | 1.77 | 15% |
| 1 or 2 ahead | 642 | 1.72 | 1.51 | 19% |
| 3 or more ahead | 95 | 1.59 | 1.27 | 25% |

A team far behind asks for more and gets no more for it (1.92 found against
2.00 when just behind), at twice the rate of wrong cards. This is part of why
early leads hold (117 of 130 games).

## 7. Not every model sees that it is on its last turn

When the opponent needs one more agent, a team almost certainly has one turn
left. Asking for fewer words than it needs cannot win.

| Own team needs | Such turns | Asked for all of them | Won on that turn |
|---|---|---|---|
| 2 | 227 | 212 (93%) | 176 (78%) |
| 3 | 154 | 87 (56%) | 52 (34%) |
| 4 or more | 147 | 44 (30%) | 6 (4%) |

Needing 2 or 3: Neon asks for everything 47 of 48 times, Astra 6.2 53 of 56,
Hydrogen 73 of 79. Haiku 5.5 does on 18 of 52, Luna on 4 of 12, Opus 5.5 on
38 of 54. A model that gives a careful clue for 1 here has read the board and
missed the score.

## 8. Long thinking marks the reveals that go wrong

For each model, its second and later reveals of a turn were split into thirds
by how many tokens it wrote (reasoning included) before the reveal. From the
full traces of the 821 rated v2 games in the 2026-12-15 backup:

| Model | Reveals | Wrong when it thought least | Wrong when it thought most |
|---|---|---|---|
| gpt-6.2-astra · high | 821 | 1% | 22% |
| gpt-6.2-astra · medium | 809 | 2% | 20% |
| gemini-4-hydrogen · medium | 686 | 0% | 27% |
| gemini-4-neon · high | 674 | 0% | 13% |
| gemini-4-neon · medium | 648 | 0% | 16% |
| gemini-4-hydrogen · high | 602 | 0% | 17% |
| Opus 5.5 · high | 582 | 3% | 30% |
| Haiku 5.5 · medium | 572 | 19% | 44% |
| claude-opus-5-5 · medium | 540 | 2% | 26% |
| z-ai/glm-5.3-flash · high | 295 | 31% | 48% |
| gpt-6.3-astra · medium | 204 | 7% | 24% |

Every model shows it. A model writes more where it is unsure, and then reveals
the card anyway. The length of its thinking is a usable confidence signal that
no model acts on: stopping instead of making its most-laboured reveals would
have avoided most of its wrong cards.

The same holds for clues. In every one of the 13 models with 150 or more clues
for 2 or 3, the third of clues thought about longest is delivered in full less
often than the shortest third (for example Astra 6.2 · medium 81% against
100%, Neon · high 88% against 100%).

The wording of the stated reason carries the signal too, more weakly. A reveal
whose reason contains a hedge ("might", "could", "probably", "risk", …) is
right 81% of the time, one without 93%.

First reveals are left out of the table: they are wrong under 2% of the time
for most models, however long the thought.

## What is on the site

`eval/src/arena/insights_trace.dart` computes findings 1–8 from the game
summaries each time the site is built, with their sample sizes, and the
Insights page gains four tables: Reading the clue, Behind/level/ahead, Opening
clues, and Thinking before a reveal. The summaries now keep each reveal's own
output-token count so finding 8 can be computed without the full traces.

Records without declared targets (all of v1) are skipped; the v1 page is
unchanged.

## How this was computed

Findings 1–7 use the per-game summaries of all 1,065 rated v2 games as
published on 2026-12-17. Finding 8's table needs per-call token counts, which
before this change were only in the full traces; it uses the 821 rated v2
games in the `backup-weekly-2026-12-15` release. The site's own numbers for
finding 8 will cover every game once it is rebuilt.
