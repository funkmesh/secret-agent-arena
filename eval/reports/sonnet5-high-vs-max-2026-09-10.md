# Sonnet 5 · high vs Sonnet 5 · max: voided (token-ceiling forfeits)

_Run 2026-09-10 (UTC) · GitHub Actions run [34428199338](https://github.com/funkmesh/codenames-ai/actions/runs/34428199338) · 5 boards × 2 orientations = 10 games · concurrency 5 · wall-clock 55m 43s · est. cost **$11.44**._

> **Status: VOID as a high-vs-max comparison.** 6 of 10 games errored out, and the cause was the harness config (a 64k `max_tokens` ceiling), not the model. The ceiling has since been raised to 128k (commit `8e527ef`). This matchup was **not re-run**: the budget went to Opus 5 · high vs Fable 5.1 · high instead ([report](opus5-vs-fable51-high-2026-09-11.md)). The run is recorded here as a negative result, and for the cost/latency profile of max effort, which is valid.

## TL;DR

- **6 of 10 games ended undecided, all six on the max side.** Every one was a spymaster **clue** call that used up the whole 64,000-token budget thinking and never started its answer. The harness has no fabricated fallback clue, so a single lost clue ends the game. Six bad calls voided six games.
- **Max effort costs about 10× high per call:** 23,186 vs 2,216 output tokens, and 256.6 s vs 24.0 s. Throughput is the same (~90 tok/s), so max thinks *longer*, not slower. Even with the six truncated calls excluded, max averaged **~16.7k output tokens per call, 7.5× high**.
- **Clue calls blew the budget; guess calls didn't.** 6 of max's 25 clue calls (**24%**) ran out at 64k. None of its 19 guess calls did.
- **The 4 decisive games went 3–1 to max.** That is far too few to read anything into (two-sided binomial p ≈ 0.63). One of the three wins was handed to max when high's operative revealed max's last agent (game 6).
- **Max was 90% of the spend:** $10.33 of $11.44, over the same 44 API calls as high.

## 1. What was run

| Config | Model | Effort | Thinking | `max_tokens` | Price in/out ($/MTok) |
|---|---|---|---|--:|---|
| `sonnet5-high` | claude-sonnet-5 | `output_config.effort="high"` | adaptive | 64,000 | 2 / 10 |
| `sonnet5-max` | claude-sonnet-5 | `output_config.effort="max"` | adaptive | 64,000 | 2 / 10 |

Both configs had the same budget on purpose, so that effort would be the only variable. Each config plays a whole team (spymaster + operative). Boards 01–05 of the shipped board set, each played in both orientations to cancel first-move advantage.

## 2. Games

| # | Board | Red | Blue | Result | Turns | Game time |
|--:|---|---|---|---|--:|--:|
| 1 | board-02 | high | max | **error** (max clue, turn 2) | 2 | 13m 25s |
| 2 | board-01 | high | max | **error** (max clue, turn 3) | 3 | 20m 38s |
| 3 | board-01 | max | high | max won (found all agents) | 8 | 22m 41s |
| 4 | board-03 | max | high | high won (found all agents) | 7 | 13m 00s |
| 5 | board-02 | max | high | max won (found all agents) | 7 | 26m 28s |
| 6 | board-03 | high | max | max won (high's operative revealed max's last agent) | 6 | 28m 20s |
| 7 | board-04 | high | max | **error** (max clue, turn 1) | 1 | 11m 35s |
| 8 | board-05 | high | max | **error** (max clue, turn 2) | 2 | 12m 15s |
| 9 | board-04 | max | high | **error** (max clue, turn 6) | 6 | 29m 38s |
| 10 | board-05 | max | high | **error** (max clue, turn 5) | 5 | 29m 14s |

All six forfeits were `sonnet5-max` **spymaster** turns. `sonnet5-high` lost zero turns.

## 3. Tokens, latency, cost

| Config | API calls | Input tok | Output tok | Out tok/call | Sec/call | Model time | Est. cost |
|---|--:|--:|--:|--:|--:|--:|--:|
| Sonnet 5 · high | 44 | 64,221 | 97,519 | 2,216 | 24.0 s | 17m 37s | $1.10 |
| Sonnet 5 · max | 44 | 64,885 | 1,020,167 | **23,186** | **256.6 s** | **3h 08m** | **$10.33** |

_Model time is cumulative time spent inside model calls, summed across concurrent games._

## 4. Mechanism: the ceiling has to clear the tail, not the mean

- A 64k budget looks generous against a 23k average. But per-call spend at max effort has a long tail. Clue-giving (seeing the whole board and searching for a multi-word link that avoids the assassin) is where max thinks hardest, and about 1 in 4 clue calls ran past 64k.
- The timing confirms it. At ~90 tok/s, burning 64,000 tokens takes ~710 s. Game 7 forfeited max's very first clue at **695 s**. Game 8 forfeited max's first clue at 735 s, after one quick high turn.
- **The report mislabels these.** The auto-generated insights call them "API/provider errors". The provider throws `LlmException` on a `max_tokens` stop with no answer text, and `agents.dart` classifies every `LlmException` as `api`. To tell a real transport error apart from budget exhaustion, check the **Out tok/call** column: a transport error doesn't bill 64k output tokens. The runner also discards the exception text (`run.log` just says `error`), so the token column is the only evidence.
- This is the third time the eval has hit the same failure: 8k for the first 4.6/4.8 tournament, "fixed" at 32k, and now 64k at Sonnet 5 · max. Current-gen configs now use the model's full 128k output ceiling. `max_tokens` is a cap these models spend against on demand, not a target, so the ceiling costs nothing at `high`.

## 5. Caveats and next steps

- **No conclusion about playing strength.** With 4 decisive games, one of them decided by the opponent's own error, this run says nothing about whether max plays better than high.
- **Max at 128k is untested.** Whether 128k fully clears the tail is unknown. A clean 10-game re-run is estimated at ~$15–20 and 1.5–2 h wall-clock. Logging per-call output tokens (not only aggregates) would show the real distribution and make a ceiling choice evidence-based.
- **Cost-benefit is already clear.** Even if max turned out stronger, it pays ~10× the tokens and ~11× the latency per move for it.

_Artifacts (local, gitignored): `eval/results/sonnet5-high-vs-max-2026-09-10/` (results.json, report.md, dashboard.html, run.log, traces.jsonl)._
