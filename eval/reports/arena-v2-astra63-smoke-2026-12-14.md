# GPT-6.3 Astra smoke test (2026-12-14)

**Run** `v2-astra63-smoke`, CI [49307473379](https://github.com/funkmesh/secret-agent-arena/actions/runs/49307473379).
Harness arena-v2 `ea0799a3`, set small-v2, not published.

```
--set small-v2 --teams openai:gpt-6.3-astra@medium --versus openai:gpt-6.2-astra@medium --max-boards 1 --concurrency 2
```

The point was to check that GPT-6.3 Astra plays the v2 harness cleanly before
it gets a rated block. It does.

| Check | Result |
|---|---|
| Games | 2 of 2 played and rated, 0 voided, 0 failed (board sb-001, each team as red once) |
| Model served | `gpt-6.3-astra` on all 29 calls; 6.2 answered as `gpt-6.2-astra` (27 calls) |
| Tier | standard (auto picks standard for fewer than 20 games) |
| Result | 1–1: blue won both games on agents, 7 turns each |
| Clue table refusals | 0 of 14 clue words |

## Tokens and list cost

| Team | Input tokens | Output tokens | Output tok/game | List $/game |
|---|---:|---:|---:|---:|
| GPT-6.3 Astra · medium | 32,624 | 1,592 | 796 | $0.162 |
| GPT-6.2 Astra · medium | 30,450 | 2,107 | 1,054 | $0.164 |

The run cost **$0.65 at list price** for 63.1k input and 3.7k output tokens.
6.3's price is unverified: it is taken as the same as 6.2's ($8 / $40 per
million) from launch coverage.

Two games say nothing about strength. They do say that 6.3 at medium effort
costs about the same per game as 6.2, so the planned rated block should cost
what was estimated.

## Next

The rated block is `openai:gpt-6.3-astra@medium` against four existing teams
(6.2 Astra medium and high, Neon medium, Hydrogen medium) using `--versus`.
That is 10 boards × 2 colours × 4 opponents = 80 games, auto tier, an
estimated $30 at list price.
