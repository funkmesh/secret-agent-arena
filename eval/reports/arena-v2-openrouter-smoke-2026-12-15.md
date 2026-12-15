# OpenRouter smoke test: GLM 5.3 Flash (2026-12-15)

**Run** `v2-openrouter-smoke-1`, CI [49600249580](https://github.com/funkmesh/secret-agent-arena/actions/runs/49600249580).
Set small-v2, board sb-001, not published.

```
--set small-v2 --teams openrouter:z-ai/glm-5.3-flash@high --versus haiku-medium --max-boards 1 --concurrency 2
```

This was the first game played through OpenRouter, run after #31 and #32: a
team is the model and its effort, and OpenRouter picks the host for each call.
The point was to check that an open-weight model plays the v2 harness cleanly
through OpenRouter. It does, so the `openrouter` provider is now marked
verified.

| Check | Result |
|---|---|
| Games | 2 of 2 played and rated, 0 voided, 0 failed calls (board sb-001, each team as red once) |
| Model served | `z-ai/glm-5.3-flash` on all 29 OpenRouter calls; Haiku answered as `claude-haiku-4-5-20251001` (25 calls) |
| Reasoning | returned on 29 of 29 GLM calls (`message.reasoning`), so thinking fidelity `full` holds |
| Effort | `reasoning_effort: high` sent on every call, with `provider.require_parameters` |
| Tier | standard (auto picks standard for fewer than 20 games) |
| Result | GLM 2–0, a sweep: it won as the second mover (6 turns) and as the first mover (9 turns), both on agents |

## Tokens and cost

| Team | Calls | Input tokens | Output tokens | Output tok/game | List $/game (run) |
|---|---:|---:|---:|---:|---:|
| GLM 5.3 Flash · high | 29 | 33,296 | 15,236 | 7,618 | $0.006 |
| Haiku 4.5 · medium | 25 | 30,232 | 9,480 | 4,740 | $0.039 |

The run cost **$0.09 at list price**. GLM was priced at the reference that
main had when the run started ($0.15 / $0.50 per million tokens, the maker's
endpoint): $0.0126 for both games. At the live model-level price adopted in
#33 ($0.074 / $0.24) it comes to about $0.006, roughly a sixth of Haiku's cost
per game while thinking 1.6 times as many output tokens. OpenRouter prices stay
marked unverified, because the host picked per call may charge a different
price.

## What it shows

Two games say nothing about strength, though a sweep against Haiku 4.5 is a
good sign for the cheapest thinking open-weight model on the roster. It does
show:

- The free-routing design works end to end: every call came back from the
  requested model, with reasoning, and with no host refusing the effort field.
- GLM's spymaster calls used 227 to 3,926 output tokens (the largest was late
  in game 2), and its operative calls used 57 to 488. Nothing came near the
  128k cap.
- At these prices a rated open-weight block is cheap. Most of a mixed block's
  cost is the Claude side.

## Next

A rated block for the open-weight roster against existing teams, sized and
priced before it runs.
