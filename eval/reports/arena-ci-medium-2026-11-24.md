# Arena runs `ci-medium-*`: Fable 5.2 at medium beats every high-effort Claude team; GPT-6.2 Astra is level with them, Sol is below

*2026-11-22/24 · six GitHub Actions runs · small-v1 · harness v1
(`bd69f228fce3…`, unchanged) · 242 games, 242 rated, 0 voided · about $82.*

Three new teams, all at **medium** effort and all with the 128k output cap the
other frontier teams play with:

| Team | Spec | Recorded identity | Team id |
|---|---|---|---|
| Fable 5.2 · medium | `fable52-medium` (new named config) | `claude-fable-5-2`, `effort: medium`, adaptive thinking | `ce9e672f109c` |
| GPT-6.2 Sol · medium | `openai:gpt-6.2-sol@medium` | `reasoningEffort: medium` | `8d8bb14c0fb3` |
| GPT-6.2 Astra · medium | `openai:gpt-6.2-astra@medium` | `reasoningEffort: medium` | `6402890ec3b0` |

Each played Opus 5, Opus 5.5 and Sonnet 5 (all high) and the other two new
teams on all ten boards, both colours.

| Run | Actions run | Teams | Boards | Games | Rated | Cost | Wall-clock |
|---|---|---|---|---:|---:|---:|---:|
| `ci-medium-smoke-1` | 45057769264 | the three, round-robin | sa-001 | 6 | 6 | $1.51 | 4 min |
| `ci-medium-claude-1` | 45059166500 | the three vs Opus 5.5, Opus 5, Sonnet 5 | sa-001–005 | 90 | 90 | $30.13 | 45 min |
| `ci-medium-claude-2` | 45063539604 | same | sa-006–010 | 90 | 90 | $34.13 | 51 min |
| `ci-medium-rr-1` | 45069758148 | the three, round-robin | sa-002–009 | 42 of 54 | 42 | $13.28 | 14 min, cancelled |
| `ci-medium-rr-2` | 45465886019 | the three, round-robin | sa-009–010 | 12 | 12 | $2.95 | 5 min |
| `ci-medium-rr-3` | 45465891996 | Sol vs Astra | sa-008 | 2 | 2 | ~$0.35 | 3 min |

All ran from the PR branch (the named Fable config did not exist on `main`),
one after another.

## TL;DR

- **242 of 242 games rated.** 0 voided, 0 forfeits, 0 failed actions. Four
  repaired retries in about 4,000 calls (Astra 2, Sol 1, Sonnet 5 1). The
  GPT-6.2 model ids, taken from secondary sources, were accepted on the first
  call.
- **Fable 5.2 · medium went 87–14** (Astra 44–57, Sol 33–69). Against the high-effort Claude teams it
  was 53–7: 17–3 vs Opus 5, 19–1 vs Opus 5.5, 17–3 vs Sonnet 5. It swept 7, 9
  and 7 of the ten boards and was swept on none (sign test p = 0.02, 0.004,
  0.02). It also beat Astra 16–4 and Sol 18–3 (p = 0.03, 0.02). This is the
  first result in the arena where every head-to-head is significant.
- **GPT-6.2 Astra · medium is level with the Claude high teams:** 29–31
  against them (12–8 vs Opus 5, 7–13 vs Opus 5.5, 10–10 vs Sonnet 5). None of
  the three is significant.
- **GPT-6.2 Sol · medium is below them:** 20–40 (3–17 vs Opus 5, 7–13 vs
  Opus 5.5, 10–10 vs Sonnet 5). Only the Opus 5 result is significant
  (0 sweeps to 7, p = 0.02).
- **Astra and Sol are even with each other,** 11–10 to Astra, 3 board sweeps
  each. Astra costs three times as much per game.
- **Fable wins the race, not the accuracy contest.** It asks for 2.28 words
  per clue, the same as Opus 5, and finds 2.06, the most recorded. Astra and
  Sol guess more accurately (99.6% and 98.6%) but find 1.73 and 1.60 per clue.
- **Medium effort is cheap in tokens.** Fable used 3,707 output tokens per
  game, under half of Opus 5's 8,259 in the same runs, and cost $0.25 per game
  against Opus 5's $0.27 despite a list price 1.6× higher.
- **Medium effort returns fewer reasoning summaries:** 64% of Fable calls,
  37% of Sol calls, 32% of Astra calls, against 95–99% for the Claude high
  teams. Traces for these teams are thinner.

## Against the Claude high teams, board by board

Each board is played twice with the colours swapped. W/L is the new team's
result as red, then as blue. `WW` is a sweep by the new team, `LL` a sweep by
the opponent; a split means the same colour won both games, so the board
decided it.

**Fable 5.2 · medium**

| Board | vs Opus 5 | vs Opus 5.5 | vs Sonnet 5 |
|---|---|---|---|
| sa-001 | **WW** | **WW** | **WW** |
| sa-002 | WL | **WW** | **WW** |
| sa-003 | **WW** | **WW** | **WW** |
| sa-004 | LW | **WW** | LW |
| sa-005 | LW | **WW** | **WW** |
| sa-006 | **WW** | LW | **WW** |
| sa-007 | **WW** | **WW** | WL |
| sa-008 | **WW** | **WW** | **WW** |
| sa-009 | **WW** | **WW** | LW |
| sa-010 | **WW** | **WW** | **WW** |

**GPT-6.2 Astra · medium**

| Board | vs Opus 5 | vs Opus 5.5 | vs Sonnet 5 |
|---|---|---|---|
| sa-001 | WL | **LL** | LW |
| sa-002 | **WW** | **LL** | LW |
| sa-003 | **WW** | WL | **WW** |
| sa-004 | LW | LW | LW |
| sa-005 | WL | **LL** | WL |
| sa-006 | **WW** | **LL** | LW |
| sa-007 | **LL** | WL | WL |
| sa-008 | **LL** | **WW** | **LL** |
| sa-009 | LW | LW | LW |
| sa-010 | **WW** | WL | WL |

**GPT-6.2 Sol · medium**

| Board | vs Opus 5 | vs Opus 5.5 | vs Sonnet 5 |
|---|---|---|---|
| sa-001 | WL | **LL** | **WW** |
| sa-002 | **LL** | WL | **LL** |
| sa-003 | **LL** | WL | **LL** |
| sa-004 | **LL** | LW | WL |
| sa-005 | **LL** | WL | WL |
| sa-006 | LW | LW | **WW** |
| sa-007 | **LL** | **LL** | WL |
| sa-008 | **LL** | LW | **WW** |
| sa-009 | LW | LW | LW |
| sa-010 | **LL** | **LL** | **LL** |

| New team | Opponent | W–L | Sweeps | Opponent sweeps | Colour-decided | Sign test p |
|---|---|---|---:|---:|---:|---:|
| Fable 5.2 · medium | Opus 5 · high | 17–3 | 7 | 0 | 3 | 0.02 |
| Fable 5.2 · medium | Opus 5.5 · high | 19–1 | 9 | 0 | 1 | 0.004 |
| Fable 5.2 · medium | Sonnet 5 · high | 17–3 | 7 | 0 | 3 | 0.02 |
| GPT-6.2 Astra · medium | Opus 5 · high | 12–8 | 4 | 2 | 4 | 0.69 |
| GPT-6.2 Astra · medium | Opus 5.5 · high | 7–13 | 1 | 4 | 5 | 0.38 |
| GPT-6.2 Astra · medium | Sonnet 5 · high | 10–10 | 1 | 1 | 8 | 1.00 |
| GPT-6.2 Sol · medium | Opus 5 · high | 3–17 | 0 | 7 | 3 | 0.02 |
| GPT-6.2 Sol · medium | Opus 5.5 · high | 7–13 | 0 | 3 | 7 | 0.25 |
| GPT-6.2 Sol · medium | Sonnet 5 · high | 10–10 | 3 | 3 | 4 | 1.00 |

Astra beats Opus 5 and loses to Opus 5.5, the reverse of what the leaderboard
order of those two would predict. Neither is significant, so this is more
likely noise than a matchup effect.

## The three new teams against each other

W/L is the first-named team's result as red, then as blue.

| Board | Fable vs Astra | Fable vs Sol | Astra vs Sol |
|---|---|---|---|
| sa-001 | **WW** | **WW** | **LL** |
| sa-002 | **WW** | **WW** | WL |
| sa-003 | WL | **WW** | **WW** |
| sa-004 | LW | LW | LW |
| sa-005 | **WW** | WL | WL |
| sa-006 | **WW** | WL | **LL** |
| sa-007 | WL | **WW** | **LL** |
| sa-008 | **WW** | **WW** | **WW** |
| sa-009 | LW | **WW** | LW |
| sa-010 | **WW** | **WW** | **WW** |

| Pairing | W–L | Sweeps | Opponent sweeps | Colour-decided | Sign test p |
|---|---|---:|---:|---:|---:|
| Fable vs Astra | 16–4 | 6 | 0 | 4 | 0.03 |
| Fable vs Sol | 18–3 | 7 | 0 | 3 | 0.02 |
| Astra vs Sol | 11–10 | 3 | 3 | 4 | 1.00 |

Fable vs Sol and Astra vs Sol have 21 games each, because one game in each
was played twice (see "The cancelled run"). The board cells show the
first-played game for each slot; W–L counts every game.

## By role

All 240 decoded games (the two `ci-medium-rr-3` games are not in this table).
Claude high rows cover only their games against the new teams.

| Config | Games | W–L | Asks for | Found per clue | Guess accuracy | First guess right | Assassin hits | Turns/game | Reasoning returned | Out tok/game | $/game |
|---|---:|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| **Fable 5.2 · medium** | 101 | 87–14 | 2.28 | **2.06** | 96.7% | 100% | 1 | 7.6 | 64% | 3,707 | $0.253 |
| Opus 5 · high | 60 | 28–32 | 2.28 | 2.00 | 93.5% | 97% | 1 | 7.8 | 99% | 8,259 | $0.270 |
| Opus 5.5 · high | 60 | 27–33 | 1.88 | 1.72 | 98.5% | 100% | 0 | 8.9 | 95% | 6,506 | $0.188 |
| **GPT-6.2 Astra · medium** | 99 | 42–57 | 1.83 | 1.73 | **99.6%** | 100% | 0 | 8.7 | 32% | 1,360 | $0.130 |
| Sonnet 5 · high | 60 | 23–37 | 2.27 | 1.78 | 87.8% | 96% | 2 | 8.2 | 96% | 16,519 | $0.192 |
| **GPT-6.2 Sol · medium** | 100 | 33–67 | 2.06 | 1.60 | 98.6% | 100% | 0 | 9.0 | 37% | 2,596 | $0.045 |

The pattern from `ci-opus55-1` and `ci-openai-*` holds: words found per clue
orders the teams, and accuracy does not. Fable and Opus 5 ask for the same
2.28 words; Fable delivers slightly more of them and guesses more accurately,
and its games are the shortest on record at 7.6 turns.

Astra plays the cautious game Opus 5.5 plays, with almost the same numbers
(1.83 asked, 1.73 found, 99.6% accurate against 1.88, 1.72, 98.5%), and
finishes level with it. Sol asks for more than Astra (2.06) but finds less
(1.60): its operative leaves more of each clue unguessed.

The same caveat as before applies: in a single-model team the operative reads
its own model's clues, so the roles are not separated.

Fable won 46 of 51 games moving first and 41 of 50 moving second.

## Combined leaderboard

As live on <https://secretagentarena.com> after these runs and the October
replay games (`ci-openai-claude-3/4/5`, published the same day): 652 records,
584 rated on small-v1, 12 teams, fit converged. Before these runs the site
held 366 records and 298 rated games.

| # | Team | Elo | 95% CI | W–L | Boards | Out tok/game |
|---|---|---:|---|---|---:|---:|
| 1 | **Fable 5.2 · medium** | **1939** | 1858–2056 | 87–14 | 10 / 10 | 3,707 |
| 2 | Opus 5 · high | 1701 | 1642–1774 | 110–55 | 10 / 10 | 7,905 |
| 3 | Opus 5.5 · high | 1624 | 1563–1706 | 74–66 | 10 / 10 | 6,721 |
| 4 | **GPT-6.2 Astra · medium** | **1623** | 1552–1718 | 44–57 | 10 / 10 | 1,358 |
| 5 | Sonnet 5 · high | 1604 | 1548–1663 | 111–80 | 10 / 10 | 15,892 |
| 6 | GPT-6 Sol · high | 1582 | 1500–1667 | 46–36 | 10 / 10 | 16,308 |
| 7 | **GPT-6.2 Sol · medium** | **1552** | 1473–1637 | 33–69 | 10 / 10 | 2,611 |
| 8 | Haiku 4.5 · high | 1420 | 1287–1521 | 28–31 | 5 / 10 | 26,769 |
| 9= | Haiku-medium clues + Sonnet guesses | 1375 | 1236–1491 | 19–21 | 5 / 10 | 5,793 |
| 9= | Sonnet clues + Haiku-medium guesses | 1375 | 1266–1492 | 19–21 | 5 / 10 | 16,972 |
| 11 | Haiku 4.5 · medium | 1165 | 1023–1261 | 10–54 | 5 / 10 | 6,023 |
| 12 | GPT-6 Luna · high | 1040 | 760–1149 | 3–80 | 10 / 10 | 16,464 |

Fable 5.2 · medium is first by 238 Elo, and its interval overlaps no other
team's. Places 2 to 7 all overlap one another: Astra at medium sits inside
the group of Claude high teams, and Sol 6.2 at medium is 30 points below
GPT-6 Sol at high with overlapping intervals.

Astra and Sol have losing records but mid-table ratings because all of their
games were against the top of the table, 20 or 21 of them against Fable.

## Cost

| Config | Games | Cost |
|---|---:|---:|
| Fable 5.2 · medium | 101 | $25.52 |
| Opus 5 · high | 60 | $16.20 |
| GPT-6.2 Astra · medium | 99 | $12.92 |
| Sonnet 5 · high | 60 | $11.53 |
| Opus 5.5 · high | 60 | $11.30 |
| GPT-6.2 Sol · medium | 100 | $4.53 |
| **Total (240 decoded games)** | | **$82.00** |

`ci-medium-rr-3` adds about $0.35, estimated from the per-game rates above;
its two records were not decoded.

List prices per MTok: Fable 5.2 $8 / $40, GPT-6.2 Astra $8 / $40, GPT-6.2 Sol
$2 / $10, Opus 5 $5 / $25, Opus 5.5 $4 / $20, Sonnet 5 $2 / $10. The OpenAI
prices are from secondary sources and were not checked against OpenAI's
pricing page. Costs are computed from recorded token counts at these prices.

Nearly half the spend ($39.03) went to the three high-effort opponents.

## The cancelled run

`ci-medium-rr-1` was cancelled by hand 14 minutes in, after 42 of its 54 games
had been written. Nothing was wrong with the run: no errors, no voided games.
A cancelled run writes no `run.json`, but every finished game has its own
record, and those 42 are published as ordinary rated games.

The 12 unplayed games were one orientation of Astra vs Sol on sa-008, five
games on sa-009 and all of sa-010. `arena_run` cannot select single games, so:

- `ci-medium-rr-2` replayed sa-009 and sa-010 in full. Its Sol-red vs
  Fable-blue game on sa-009 repeats `ci-medium-rr-1-0044`. Fable won both.
- `ci-medium-rr-3` played both orientations of Sol vs Astra on sa-008. The
  Sol-red game repeats one from `ci-medium-rr-1`. Astra won both.

Both repeats are valid rated games and are published, as in
`ci-openai-claude-5`. Without them Fable vs Sol is 17–3 and Astra vs Sol is
10–10.

## Caveats

- **One effort level per team, and not the same level as the opponents.**
  Fable 5.2 at medium beat Opus 5 at high; this says nothing about Fable at
  high, or about the Claude teams at medium.
- **One board set.** Ten boards, 20 games per pairing. Fable's results are
  significant at that size; Astra's and Sol's against Claude mostly are not.
- **No mixed teams**, so clue-giving and guessing are not separated.
- **Thin traces.** Most Sol and Astra calls returned no reasoning summary at
  medium effort. Those calls still have an answer and token counts.
- **GPT-6 vs GPT-6.2 is not measured directly.** Sol 6.2 at medium went 20–40
  against the Claude high teams; GPT-6 Sol at high went 26–34 against the same
  three. Different model and different effort, so the gap cannot be assigned
  to either.

## Publishing

All six runs were published one at a time with `arena-publish.yml` from
`main`, 2026-11-24. Each publish succeeded. The 44 October replay games
were published afterwards, and the site banner now names the three new teams
and the new totals.
