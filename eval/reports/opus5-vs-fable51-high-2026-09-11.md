# Opus 5 · high vs Fable 5.1 · high: Opus 7–3, mostly decided by the boards

_Run 2026-09-11 (UTC) · GitHub Actions run [34554280209](https://github.com/funkmesh/codenames-ai/actions/runs/34554280209) · 5 boards × 2 orientations = 10 games · concurrency 5 · wall-clock 8m 39s · est. cost **$7.01**._

## TL;DR

- **Opus 5 · high beat Fable 5.1 · high 7–3. That is not significant** (two-sided binomial p ≈ 0.34; 95% CI on Opus's win rate 35–93%). Treat the two as unresolved at this sample size.
- **On three of five boards the board decided, not the model.** On boards 01, 02, and 04 the *same team color* won both orientations, so each model won once with that color. Opus's whole edge is **sweeping boards 03 and 05** (4–0 on the two boards that separated the models).
- **Fable's operatives are the most cautious in the eval.** They took fewer cards than the clue asked for on **8 of 37 turns**, each time because the next candidate was ambiguous; Opus did so once. Fable's spymaster asked for more (2.32 targets per clue vs 2.15), but Fable cashed the full count only **73%** of the time vs Opus's **90%**. Net progress was identical: **2.05 vs 2.03 agents per turn**.
- **That caution was safe but slow.** Fable made zero opponent-agent or assassin reveals and had the best accuracy in the eval (97.4% own-agent hits, 100% first guess). In a race this close (losers finished 1–3 agents short, average 1.5), tempo decided it. Fable lost 4 games that included a banked turn, three of them by exactly one agent.
- **Fable costs about 2× per game at the same speed.** At `high` it used about the same tokens and time per call as Opus (986 vs 880 output tokens; 12.7 vs 11.7 s), so its 2× list price passes straight through: **$0.47 vs $0.23 per game, $1.58 vs $0.33 per win**.
- **The run was clean:** 0 fallback turns, 0 invalid outputs, 0 refusals, 0 assassins.

## 1. What was run

| Config | Model | Effort | Thinking | `max_tokens` | Price in/out ($/MTok) |
|---|---|---|---|--:|---|
| `opus5-high` | claude-opus-5 | `output_config.effort="high"` | adaptive | 128,000 | 5 / 25 |
| `fable51-high` | claude-fable-5-1 | `output_config.effort="high"` | adaptive (always on for Fable) | 128,000 | 10 / 50 |

Each config plays a whole team (spymaster + operative) on boards 01–05 of the shipped board set, each in both orientations. There are **no server-side refusal `fallbacks`**: a refused Fable turn had to count as Fable's own failure, not be answered by another model. None occurred.

## 2. Standings and games

| Config | W–L | Win rate | Own-agent hit rate | First-guess acc. | Avg clue count | Full-count cash rate | Agents/turn |
|---|:--:|--:|--:|--:|--:|--:|--:|
| **Opus 5 · high** | **7–3** | **70%** | 96.3% (79/82) | 97.4% | 2.15 | **90%** (35/39) | 2.03 |
| Fable 5.1 · high | 3–7 | 30% | **97.4%** (76/78) | **100%** | **2.32** | 73% (27/37) | 2.05 |

| # | Board | Red | Blue | First move | Winner (color) | Loser's agents left | Game time |
|--:|---|---|---|---|---|--:|--:|
| 1 | board-01 | Opus | Fable | Blue | Opus (red) | 1 | 3m 02s |
| 2 | board-01 | Fable | Opus | Blue | Fable (red) | 3 | 3m 28s |
| 3 | board-03 | Opus | Fable | Blue | Opus (red) | 1 | 3m 49s |
| 4 | board-02 | Opus | Fable | Red | Fable (blue) | 1 | 5m 08s |
| 5 | board-02 | Fable | Opus | Red | Opus (blue) | 1 | 5m 10s |
| 6 | board-03 | Fable | Opus | Blue | Opus (blue) | 1 | 3m 18s |
| 7 | board-04 | Fable | Opus | Blue | Opus (blue) | 2 | 2m 49s |
| 8 | board-04 | Opus | Fable | Blue | Fable (blue) | 2 | 3m 17s |
| 9 | board-05 | Opus | Fable | Red | Opus (red) | 2 | 2m 28s |
| 10 | board-05 | Fable | Opus | Red | Opus (blue) | 1 | 3m 29s |

## 3. Mechanisms

**(a) Board color, not model, decided three boards.**

| Board | Winner as red | Winner as blue | Reading |
|---|---|---|---|
| board-01 | red won both (Opus g1, Fable g2) | n/a | board favors red: a wash |
| board-02 | n/a | blue won both (Fable g4, Opus g5) | board favors blue: a wash |
| board-04 | n/a | blue won both (Opus g7, Fable g8) | board favors blue: a wash |
| board-03 | Opus (g3) | Opus (g6) | **Opus sweep** |
| board-05 | Opus (g9) | Opus (g10) | **Opus sweep** |

The orientation swap exists to cancel this, and it did: the three board-decided boards contribute 3–3. The model signal is Opus 4–0 on boards 03 and 05, which is too few games to generalize from. The team moving *first* won only 4 of 10, so first-move advantage wasn't the driver.

**(b) Fable asks big and then doesn't trust its own clue.** Fable's spymaster sets up 3-card clues more often (14 of 37 vs 10 of 39), but its operative banks the turn whenever the next slot has competing readings. Every one of its 8 stop-short turns has the same reasoning shape:

> _"SPY and AGENT are the direct, dominant matches for espionage. The third slot is split between TAP (wiretap), CELL (spy cell), THIEF and NOVEL with no single clear winner, so I stop after two to avoid a risky reveal."_ (Fable operative, game 1)

Opus's operative stopped short exactly once, on the **same clue**. In game 2, Opus's spymaster also clued **"espionage" 3** on board-01, and its operative also stopped after SPY and AGENT. As in the [Sonnet run](sonnet5-vs-opus5-high-2026-09-10.md), the models converge on the same clusters, and the difference comes from how often the operative presses on. In this run Opus's spymaster asked for less and got all of it. Fable's asked for more and left one agent behind on almost a quarter of its turns (8 of 37).

**(c) Safety bought nothing because nobody was reckless.** Fable's caution has a real payoff in principle: no opponent agents gifted, no assassin exposure. But Opus also made only bystander errors (3, against Fable's 2), and neither side ever revealed an opponent agent or the assassin. When the opponent isn't handing you free agents, the game is a pure tempo race. Fable's 8 banked turns each gave up a card its own clue had already set up. It lost games 1, 3, and 5 by a single agent after banking a turn earlier in each.

**(d) Fable at `high` is not slower on this task.** Anthropic's guidance says Fable turns can run many minutes on hard tasks. A Codenames move is not that: Fable averaged 12.7 s and 986 output tokens per call, about the same as Opus. What you pay for is purely the price tier.

## 4. Tokens, latency, cost

| Config | API calls | Input tok | Output tok | Out tok/call | Sec/call | Model time | Est. cost | Cost/win |
|---|--:|--:|--:|--:|--:|--:|--:|--:|
| Opus 5 · high | 78 | 113,355 | 68,657 | 880 | 11.7 s | 15m 15s | $2.28 | **$0.33** |
| Fable 5.1 · high | 74 | 107,833 | 72,951 | 986 | 12.7 s | 15m 37s | $4.73 | $1.58 |

_Model time is cumulative time spent inside model calls, summed across concurrent games._

## 5. Across this batch of runs

| Matchup (all `high`, 10 games) | Result | Significant? |
|---|---|---|
| Opus 5 vs Sonnet 5 | Opus 9–1 | yes (p ≈ 0.02) |
| Opus 5 vs Fable 5.1 | Opus 7–3 | no (p ≈ 0.34) |

Opus 5 · high is 16–4 across both runs and is the cheapest per win in each. Tentatively the ordering is **Opus ≥ Fable > Sonnet**, with Opus vs Fable unresolved and Fable vs Sonnet never played head to head.

## 6. Caveats and next steps

- **Sample size.** 10 games on 5 boards, three of which cancelled out. Separating Opus from Fable needs more boards: the harness's full 10-board set in both orientations would give 20 games and roughly double the signal-bearing boards.
- **Operative caution may be prompt-sensitive.** Fable's stop-short rate could shift with a prompt that states the tempo stakes (e.g. "the opponent is N agents from winning"). Opus's operative reasoned about game state unprompted in an earlier run. That makes this a capability difference as measured, not necessarily a fixed one.
- **One effort level only.** Everything here is at `high`. Fable at `low`/`medium` may match Opus · high at a lower cost, which is the more useful question if Fable is ever a candidate for the app.
- **The quoted reasoning is the models' visible `reasoning` field, not their chain of thought.** Both models default to `thinking.display: "omitted"`, so traces carry no thinking text.

_Artifacts (local, gitignored): `eval/results/opus5-vs-fable51-high-2026-09-11/` (results.json, report.md, dashboard.html, run.log, traces.jsonl)._
