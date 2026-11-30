# Sonnet 5 · high vs Opus 5 · high: Opus wins 9–1

_Run 2026-09-10 (UTC) · GitHub Actions run [34428946311](https://github.com/funkmesh/codenames-ai/actions/runs/34428946311) · 5 boards × 2 orientations = 10 games · concurrency 5 · wall-clock 9m 02s · est. cost **$3.56**._

## TL;DR

- **Opus 5 · high beat Sonnet 5 · high 9–1.** That is significant even at 10 games (two-sided binomial p ≈ 0.02). The 95% CI on Opus's win rate is still wide, 56–100%.
- **Opus won on every board.** It took both orientations on 4 of the 5 boards and split board-04. It won all 5 games where it moved first and 4 of the 5 where it moved second.
- **The games were close; Opus won them anyway.** Every loser finished 1–3 agents short (average 1.8). Opus's edge is small per turn and compounds: **2.16 agents found per turn vs 2.00 for Sonnet**, from more ambitious clues (2.43 vs 2.29 targets) cashed in full at the same rate (78% vs 79%).
- **Both models find the same easy clusters.** On a shared board they often produced the *same* clue for the same cards. Games were decided in the endgame, on awkward leftover words.
- **Opus was cheaper per result and faster.** It used **half the output tokens** of Sonnet (873 vs 1,781 per call) and took 11.6 s per call vs 19.6 s. Opus's list price is 2.5× Sonnet's, but it cost only ~1.5× per game ($0.22 vs $0.14), and **$0.24 vs $1.41 per win**.
- **The run was clean:** 0 fallback turns, 0 invalid outputs, 0 errored games.

## 1. What was run

| Config | Model | Effort | Thinking | `max_tokens` | Price in/out ($/MTok) |
|---|---|---|---|--:|---|
| `sonnet5-high` | claude-sonnet-5 | `output_config.effort="high"` | adaptive | 64,000 | 2 / 10 |
| `opus5-high` | claude-opus-5 | `output_config.effort="high"` | adaptive | 64,000 | 5 / 25 |

Each config plays a whole team (spymaster + operative) on boards 01–05 of the shipped board set, each in both orientations. At `high`, calls averaged under 2k output tokens, so the 64k ceiling was never close. (The ceiling has since been raised to 128k for the current-gen configs; see the [high-vs-max report](sonnet5-high-vs-max-2026-09-10.md).)

## 2. Standings and games

| Config | W–L | Win rate | Own-agent hit rate | First-guess acc. | Avg clue count | Assassin losses |
|---|:--:|--:|--:|--:|--:|--:|
| **Opus 5 · high** | **9–1** | **90%** | **94.1%** (80/85) | **100%** | **2.43** | 0 |
| Sonnet 5 · high | 1–9 | 10% | 90.7% (68/75) | 94.1% | 2.29 | 1 |

| # | Board | Red | Blue | First move | Winner | How it ended | Loser's agents left |
|--:|---|---|---|---|---|---|--:|
| 1 | board-01 | Opus | Sonnet | Blue | Opus | found all agents | 2 |
| 2 | board-02 | Opus | Sonnet | Red | Opus | found all agents | 2 |
| 3 | board-03 | Sonnet | Opus | Blue | Opus | found all agents | 2 |
| 4 | board-02 | Sonnet | Opus | Red | Opus | found all agents | 2 |
| 5 | board-01 | Sonnet | Opus | Blue | Opus | found all agents | 2 |
| 6 | board-04 | Opus | Sonnet | Blue | **Sonnet** | found all agents | 2 |
| 7 | board-05 | Sonnet | Opus | Red | Opus | found all agents | 1 |
| 8 | board-04 | Sonnet | Opus | Blue | Opus | found all agents | 3 |
| 9 | board-03 | Opus | Sonnet | Blue | Opus | found all agents | 1 |
| 10 | board-05 | Opus | Sonnet | Red | Opus | **Sonnet hit the assassin** | 1 |

## 3. Why Opus wins: mechanisms

**(a) More agents per turn, at the same reliability.** Opus asked for 3+ agents on 49% of its clues (18 of 37) vs 38% for Sonnet (13 of 34). Both cashed their full count at nearly the same rate (Opus 29/37 = 78%, Sonnet 27/34 = 79%). Same success rate on bigger asks means more progress: 2.16 vs 2.00 own agents per turn. Over a race that lasts ~4 turns per side, that is about the one-to-two-agent margin the losers finished short.

**(b) Fewer turn-ending mistakes, and knowing when to stop.** Sonnet ended 7 of 34 turns on a wrong guess; Opus ended 5 of 37. Opus's operatives also **stopped early** 3 times, banking a safe turn instead of guessing into doubt. Sonnet's never did. Sonnet's wrong guesses also did more damage: 2 of its 7 hit *opponent* agents (game 3 COURT, game 4 SLUG), handing Opus free progress. Opus gifted Sonnet one.

| Wrong guesses | Bystander | Opponent agent | Assassin | Total |
|---|--:|--:|--:|--:|
| Sonnet 5 · high | 4 | 2 | 1 | 7 |
| Opus 5 · high | 4 | 1 | 0 | 5 |

**(c) Both models share an association space, so the endgame decides.** When the two models played the same team on the same board, they often produced the same clue for the same cards:

| Board / team | Sonnet's clue | Opus's clue | Cards |
|---|---|---|---|
| board-05 red | CONSTRUCTION 3 | CONSTRUCTION 3 | CRANE, TOWER, CONTRACT |
| board-05 blue | wind 3 | WIND 3 | FAN, DRAFT, BUGLE |
| board-05 blue | HIDDEN 3 | SECRET 3 | COVER, SMUGGLER, ATLANTIS |
| board-04 blue | TALL 3 | construction 3 | SKYSCRAPER, TOWER, CRANE |
| board-04 blue | seal 2 | message 2 | BOTTLE, EMBASSY |

The easy clusters come out the same. The games turn on the last one or two awkward words, where the spymaster has to check what *else* on the board a clue could mean.

**(d) Both losses came from the same failure. Only one was fatal.** In both cases the spymaster saw a competing word and underrated it:

- **Game 10 (Sonnet's assassin).** Sonnet (blue) had 2 agents left and clued **"boarding" 2** for HOTEL and VET. Its spymaster explicitly considered the assassin and dismissed it: _"none of the bystanders, TAG, or the assassin CHECK share that strong association."_ Its operative took HOTEL, then CHECK ("check-in for boarding"). A would-be winning turn became an instant loss.
- **Game 6 (Opus's only loss).** Opus's spymaster clued **"LUCK" 3** (RABBIT, ROULETTE, CROSS) and called WELL only _"a distant alternative"_. Its operative took RABBIT, ROULETTE, then WELL ("wishing well"), a bystander. Later, **"CUT" 3** ended on FILM (bystander). Two turns lost to bystanders gave Sonnet the tempo it needed.

Opus's misjudgments landed on bystanders, which are survivable. Sonnet's landed on the assassin. One sample doesn't make that a rate, but it is the pattern to watch in bigger runs.

## 4. Tokens, latency, cost

| Config | API calls | Input tok | Output tok | Out tok/call | Sec/call | Model time | Est. cost | Cost/win |
|---|--:|--:|--:|--:|--:|--:|--:|--:|
| Sonnet 5 · high | 68 | 98,841 | 121,074 | 1,781 | 19.6 s | 22m 13s | $1.41 | $1.41 |
| Opus 5 · high | 74 | 107,390 | 64,601 | **873** | **11.6 s** | 14m 18s | $2.15 | **$0.24** |

_Model time is cumulative time spent inside model calls, summed across concurrent games._

At the same `high` effort, Sonnet thinks about **twice as long** as Opus per call and still plays worse. For this task, the per-token discount doesn't make Sonnet the cheaper model per game won.

## 5. Caveats

- **Sample size.** 10 games on 5 boards. The 9–1 result is significant, but the per-turn gaps (94.1% vs 90.7% hit rate, 2.43 vs 2.29 clue size) are each small and not significant on their own. The finding is that Opus is stronger; how much stronger needs more boards.
- **The quoted reasoning is the models' visible `reasoning` field, not their chain of thought.** Sonnet 5 and Opus 5 default to `thinking.display: "omitted"`, so the traces' `thinking` field is empty.
- **One effort level only.** Both ran at `high`. This says nothing about how either model does at `low`/`medium`, where Sonnet's cost profile might look different.

_Artifacts (local, gitignored): `eval/results/sonnet5-vs-opus5-high-2026-09-10/` (results.json, report.md, dashboard.html, run.log, traces.jsonl)._
