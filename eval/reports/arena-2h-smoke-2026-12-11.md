# 2h window smoke test: every call took five minutes or more, and every call was served

*2026-12-11 · GitHub Actions run 48892311553, from `main` · run id
`ci-2h-smoke-1` · harness v2 · `--tier 2h` · about $0.15 at list prices,
about $0.10 at the window rate · 2 h 27 min wall clock · **not published**.*

This is the first live use of a completion window. The `flex` test is in
`arena-flex-smoke-2026-12-11.md`. The run used two models covered by the window: GPT-6 Luna and GPT-6.2
Sol. Flex does not cover GPT-6.2 Sol, so for that model a window is the only
discount available. Two games say nothing about which team is stronger.

## TL;DR

- **2 of 2 games rated.** None were voided, no team forfeited and no model made an error.
- **The window served every call.** All 52 calls came back with
  `service_tier: "2h"`, none fell back to standard, and the 30-minute
  fallback limit was never reached.
- **No call took less than 5 minutes.** The fastest call took 313 seconds,
  the median 313 s for Sol and 333 s for Luna, and the slowest 454 s. Our
  polling backs off to at most 20 seconds, so the floor is set by OpenAI's
  queue, not by the harness.
- **That makes games about 30 times slower.** The two games took 147 and
  134 minutes, against 4 to 5 minutes for OpenAI games on flex.
- **The price saving is 30%** (if billed as documented): about $0.10
  instead of $0.15 at list. The bill has not been checked yet.

## What was run

```
gh workflow run eval.yml --ref main \
  -f arena="--set small-v2 --teams openai:gpt-6-luna@high,openai:gpt-6.2-sol@high --max-boards 1 --tier 2h --concurrency 2 --run-id ci-2h-smoke-1"
```

The run used one board (sb-001) in both orientations: 2 games, played at the same time.

## Tier use (`run.json` → `tierUse`)

| Config | Calls | Served by | Fell back | Fastest | Median | 90th pct | Slowest |
|---|---:|---|---:|---:|---:|---:|---:|
| gpt-6.2-sol · high | 29 | 2h 29 | 0 | 313 s | 313 s | 333 s | 334 s |
| gpt-6-luna · high | 23 | 2h 23 | 0 | 313 s | 333 s | 353 s | 454 s |

The call times cluster at about 313, 333 and 353 seconds. That pattern
suggests OpenAI collects window requests and runs them in batches every
few minutes, rather than handling each one when it arrives.

## Tokens and cost

| Config | Input | Cached | Output | List price | At 30% off |
|---|---:|---:|---:|---:|---:|
| gpt-6.2-sol · high | 29,984 | 0 | 8,049 | $0.141 | $0.098 |
| gpt-6-luna · high | 23,853 | 0 | 9,955 | $0.007 | $0.005 |
| **Total** | | | | **$0.148** | **$0.103** |

Prices come from `prices.dart` and are unverified for both models. A v2
request is about 1,000 input tokens, below OpenAI's caching minimum, so no
input was cached. The flex run showed that OpenAI also bills a small
cache-write line, about 10%, which the harness does not count.

## Games

| Game | Red | Blue | Winner | Turns | Minutes |
|---|---|---|---|---:|---:|
| 0001 | gpt-6-luna | gpt-6.2-sol | blue | 7 | 147 |
| 0002 | gpt-6.2-sol | gpt-6-luna | red | 6 | 134 |

Both games ended with a team finding all its agents.

## What this means for long runs

- **A game's calls are sequential, so a window run's time is set by its
  concurrency.** About 25 calls at about 5.5 minutes each makes roughly
  2.3 hours per game, however small the board.
- **A CI job allows 300 minutes, which holds about two rounds of games.** A
  20-game set at `--concurrency 3` would need about 16 hours. It fits in one
  job only if all 20 games run at once (`--concurrency 20`), and only if the
  rate limits allow that.
- **Use flex where it is offered.** Flex is 50% off and roughly as fast as
  standard. The 2h window is 30% off and about 30 times slower. Windows are
  worth it only for models without flex (GPT-6.2 Astra and GPT-6.2 Sol), at
  high concurrency, for runs nobody is waiting on.
- **`auto` is right not to pick a window.** It chooses only between
  standard and flex (PR #12).

## Caveats

- One board on one evening. Queue times may vary with load.
- The `8h` window has still not been played. Its delay is probably the same
  or longer.
- The bill has not been checked. Check that OpenAI's Line items list the
  run's calls at 30% off list.
- Claude was not tested: the windows are OpenAI-only.
