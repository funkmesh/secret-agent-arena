# Full small-v2 set on flex: 60 of 60 rated in 72 minutes, but Gemini lost its discount halfway

*2026-12-12 · GitHub Actions run 49005652772, from `main` · run id
`ci-flex-full-1` · harness v2 (`a423e93cf9de…`) · `--tier flex --concurrency 5`
· $16.60 at list prices, about $11.40 estimated after discounts · 72 minutes
wall clock · **not published**.*

This was the first full set played on a discounted tier. It used the three
flex-capable teams from the flex smoke test
(`arena-flex-smoke-2026-12-11.md`). Claude has no flex tier, so it did not
play.

## TL;DR

- **60 of 60 games rated.** None were voided, none were forfeited and there
  were no model faults. 54 games ended with a team finding all its agents,
  and 6 ended on the assassin.
- **OpenAI flex was flawless.** All 1,116 Sol and Luna calls came back with
  `service_tier: "flex"`, and none fell back. Sol's median call took 3 s and
  Luna's 7 s.
- **Gemini gave up flex at game 31 of 60.** Google answered flex calls with
  "high demand" 503s from the first minutes of the run. Most calls got
  through on a retry, but between 18:02 and 18:28 UTC fifteen calls ran out
  of flex attempts and went to standard. When three did so in a row, the
  harness stopped asking for flex for the rest of the run, as designed.
  About half of Gemini's tokens were therefore billed at standard.
- **That rule cost about $3.** The estimated bill is about $11.40. With every
  call on flex it would have been about $8.30, and at list prices it is
  $16.60. Flex was still serving most calls (Gemini's median call took 6 s),
  so a temporary drop would likely have kept much of the discount (see "What
  to change").
- **Standings:** Gemini 4 Hydrogen 30–10, GPT-6 Sol 25–15, GPT-6 Luna 5–35.
  Hydrogen won all 20 of its games against Luna. Hydrogen and Sol finished
  even.

## What was run

```
gh workflow run eval.yml --ref main \
  -f arena="--set small-v2 --teams openai:gpt-6-luna@high,openai:gpt-6-sol@high,google:gemini-4-hydrogen@high --tier flex --concurrency 5 --run-id ci-flex-full-1"
```

The run covered three teams and all 10 boards (sb-001 to sb-010), with each
board played in both orientations: 60 games, five at a time.

## Tier use (`run.json` → `tierUse`)

| Config | Calls | Served by | Fell back | Tier dropped | Median call | 90th pct | Slowest |
|---|---:|---|---:|---|---:|---:|---:|
| gpt-6-sol · high | 578 | flex 578 | 0 | no | 3 s | 13 s | 38 s |
| gpt-6-luna · high | 538 | flex 538 | 0 | no | 7 s | 27 s | 90 s |
| gemini-4-hydrogen · high | 589 | unreported 589 | 15 | **yes, at 18:28** | 6 s | 54 s | 239 s |

Gemini's replies never name a tier, so its calls count as `unreported`. On
the bill, Google lists flex under its own SKUs (`… text flex`). The CI log
had 137 Gemini 503 lines. By ten-minute window they were 11 (17:4x), 19
(17:5x), 34 (18:0x), 24 (18:1x) and 48 (18:2x), so the load rose until the
drop. After the drop there was one, on standard.

## Where Gemini's tokens went

The game records do not mark which calls came after the drop, so this table
splits Gemini's calls by when each game ran:

| Games | Gemini calls | Input | Output | List price | Billed as |
|---|---:|---:|---:|---:|---|
| ended before the drop | 266 | 285,884 | 632,126 | $5.17 | flex, except some of the 15 fallbacks |
| running at the drop | 79 | 85,223 | 253,339 | $2.03 | mixed |
| started after the drop | 244 | 262,622 | 635,001 | $5.16 | standard |

## Tokens and cost

| Config | Input | Cached | Output | List price | Estimated billed |
|---|---:|---:|---:|---:|---:|
| gpt-6-sol · high | 604,298 | 1,111 | 286,781 | $4.08 | about $2.04 (+ about 10% cache writes) |
| gpt-6-luna · high | 567,839 | 1,052 | 232,176 | $0.17 | about $0.09 |
| gemini-4-hydrogen · high | 633,729 | 0 | 1,520,466 | $12.35 | about $9.30 |
| **Total** | | | | **$16.60** | **about $11.40** |

Gemini wrote 2.6 times as many output tokens as Sol and Luna together, which
makes it three-quarters of the list price. That is why losing its discount
mattered more than anything else in this run. Check the estimates on the
bills: OpenAI's Line items, and Google's Hydrogen SKUs for Dec 12 (flex
against standard).

## Results

| # | Team | Elo (this run) | 95% CI | W–L |
|---|---|---:|---|---|
| 1 | gemini-4-hydrogen · high | 1646 | 1578–1750 | 30–10 |
| 2 | gpt-6-sol · high | 1575 | 1482–1685 | 25–15 |
| 3 | gpt-6-luna · high | 1278 | 1126–1357 | 5–35 |

A board's two games (one per orientation) count as one observation. A
**sweep** is the same team winning both.

| Pair | Games | Boards: sweeps | Split boards | Median game |
|---|---|---|---:|---:|
| Hydrogen vs Luna | Hydrogen 20–0 | Hydrogen 10 | 0 | 5.9 min |
| Hydrogen vs Sol | 10–10 | Hydrogen 2, Sol 2 | 6 | 6.2 min |
| Sol vs Luna | Sol 15–5 | Sol 5 | 5 | 3.7 min |

- Hydrogen beat Luna on every board, the clearest result here (sign test
  p = 0.002).
- Hydrogen and Sol are level. Six of ten boards were split, and the four
  sweeps were shared evenly.
- Sol was better than Luna: 5 sweeps to 0 (p = 0.06).
- The first mover won 45% of games between equal teams.

The run is not published. These standings are from one run of 60 games and
show only these three configs.

## Speed

The run took 72 minutes for 60 games at concurrency 5. Unlike the smoke
test, Gemini on flex was not much slower here. Its games took a median of
about 6 minutes, against 3.7 minutes for Sol–Luna. The 503 bursts cost some
time in the first 43 minutes, but the slowest game still took only 16.7
minutes. A full set like this fits comfortably in a CI job.

## What to change

- **Make the tier drop temporary.** Three fallbacks in a row now end flex for
  the rest of the run. Gemini's 503s were rising when the drop came, so it
  was not wrong at that moment. But the drop then kept Gemini at standard
  for the remaining 30 minutes, and only one 503 came after it. A cool-down
  (for example, try flex again after 10 minutes) would probably have
  recovered a good part of the roughly $3 lost, at the cost of more 503
  retries.
- **Mark fallback calls in the trace.** A call that went to standard carries
  no flag, so this report had to estimate the split by game times.

## Caveats

- The costs are estimates until the bills post (OpenAI the same day, Google
  up to a day or more later).
- `prices.dart` is unverified for these three models. The flex smoke test's
  bills agreed with its rates.
- One afternoon's capacity. Flex 503s depend on Google's load at the time.
