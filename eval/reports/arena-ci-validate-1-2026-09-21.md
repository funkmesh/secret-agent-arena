# Arena run `ci-validate-1` — the first rated games, and harness v1 validated live

*2026-09-21 · GitHub Actions run 35547218449 · `arena_run --set small-v1
--teams haiku-medium,haiku-high,sonnet5-high --max-boards 2` · 12 games ·
12m 38s wall-clock at concurrency 6.*

## TL;DR

- **Harness v1 held up under real play.** 184 model actions: **184 legal, 0
  forfeits, 0 model faults, 0 provider errors, 0 voided games.** One retry in
  185 calls, and the repair turn fixed it.
- The v1 wording changes (game described not named, rules for both roles, clue
  number 1–9, operative must guess) caused **no measurable regression** against
  the app prompt's record — the caveat in `arena-harness-v1.md` is now a
  small-sample measurement instead of an expectation.
- **Reasoning traces work for current Claude models.** Sonnet 5 returned
  reasoning text on 59 of 66 calls, so `thinking.display: "summarized"` is
  confirmed on the wire.
- Standings are **provisional**: 12 games cannot separate these teams.
- These are the first games published on the live site. **Harness v1 is now
  frozen**: any further change means a new harness version and leaderboard.

## What was run

Three single-model teams, round robin, boards `sa-001` and `sa-002`, both
orientations: 3 pairings × 2 boards × 2 = 12 games. Harness `arena-v1`,
fingerprint `bd69f228fce3…` (every record matches the current harness).

| Team | Model | Thinking | Max output tokens |
|---|---|---|---:|
| Haiku 4.5 · medium | `claude-haiku-4-5` | off | 4,000 |
| Haiku 4.5 · high | `claude-haiku-4-5` | enabled, 8k budget | 16,000 |
| Sonnet 5 · high | `claude-sonnet-5` | adaptive, effort high | 128,000 |

## Standings (this run only)

| # | Team | Elo | 95% interval | W–L |
|---|---|---:|---|---|
| 1 | Sonnet 5 · high | 1618 | 1478–1845 | 6–2 |
| 2 | Haiku 4.5 · high | 1500 | 1295–1721 | 4–4 |
| 3 | Haiku 4.5 · medium | 1382 | 1139–1526 | 2–6 |

All three intervals overlap. Head to head: Sonnet 5 beat Haiku-medium 4–0 and
split 2–2 with Haiku-high; the two Haikus split 2–2.

## Robustness — the point of the run

| | Haiku · medium | Haiku · high | Sonnet 5 · high |
|---|---:|---:|---:|
| Actions (clue or guess turn) | 58 | 60 | 66 |
| Legal | 58 | 60 | 66 |
| Forfeited turns | 0 | 0 | 0 |
| API calls / retries | 59 / 1 | 60 / 0 | 66 / 0 |
| Model faults (truncated, refused, empty) | 0 | 0 | 0 |
| Provider errors | 0 | 0 | 0 |
| Calls with reasoning text returned | 0 | 60 | 59 |
| `max_tokens` on the wire | 4,000 | 16,000 | 128,000 |

- **The one rejection** was a genuine rule slip: Haiku-medium offered `SHARK`
  while `SHARK` was on the board. It was shown the engine's reason and repaired
  it on the next attempt — the repair loop doing its job.
- **No empty guess lists.** The "you must reveal at least one word" rule, added
  after a review found the prompt contradicted the engine, was never tripped.
- **No schema, no temperature, and it did not matter.** Neither Haiku config
  returns bare JSON (they wrap it in prose or a code fence — 0 of 59 and 17 of
  60 answers started with `{`), and every answer was still read correctly.
- **Token values were honoured on the wire**, matching each config — the
  review finding that the trace could misreport them is closed.
- For comparison, under the app prompt Haiku lost 4 turns in 651 and frontier
  models had 0 invalid outputs in 194 turns.

## Play

| | Haiku · medium | Haiku · high | Sonnet 5 · high |
|---|---:|---:|---:|
| Guess accuracy | 77% (36/47) | 78% (49/63) | **91%** (58/64) |
| Assassin reveals | 1 | 2 | **0** |
| Mean clue number (max) | 2.72 (5) | 2.73 (5) | 2.18 (4) |
| Median latency per call | 7.4 s | 30.8 s | 7.9 s |

- Sonnet 5 plays a visibly different game: **smaller clue numbers, far more
  accurate guesses, never touched the assassin.** The Haikus reach for bigger
  numbers and pay for it.
- 3 of 12 games (25%) ended on the assassin — all three revealed by a Haiku.
- Extended thinking bought Haiku little here: near-identical accuracy for ~4×
  the latency. (n is far too small to call that a result.)

## Observations to watch, not conclusions

- **Side effects.** In all four Haiku-high vs Sonnet 5 games the **red** side
  won, whichever model played it, on both boards. The Opus 5 vs Fable 5.1 run
  saw the same kind of "board-decided" games. It is why every pairing plays
  both orientations — and with n = 4 it is an anecdote.
- The first mover won 6 of 12.

## Caveats

- **12 games.** Enough to validate the harness; nowhere near enough to rank
  teams (`small-v1` in full is 20 games per pairing, and even that only
  resolves ~±150 Elo).
- **Cost was not measured.** Arena records carry latency but not token usage;
  the legacy eval's usage tracker is not wired into `arena_run` yet. From list
  prices and the older per-game figures this run was on the order of $3. Adding
  per-call usage to the record is a worthwhile follow-up.
- Only Anthropic models, so the no-schema contract is validated for hosted
  Claude and (separately, 2 free games) local `gpt-oss-20b` — not yet for other
  hosted providers.

Records: `eval/results/arena-ci-validate-1-2026-09-21/` (local, git-ignored) and
published at https://saarenad6a00ca417.z13.web.core.windows.net/
