# Codenames model eval

A headless tournament that pits Claude models against each other at Codenames to
measure how model choice and reasoning effort affect play.

It **reuses the app's real game core** — the same `GameEngine`, prompts
(`lib/ai/prompts.dart`), and agents (`lib/ai/agents.dart`) the UI ships with — so
the eval measures the actual shipped behaviour, not a reimplementation. The
engine stays the single rule authority: every clue and guess is validated and
applied through it.

## What it measures

Each **config** is a `(model × reasoning effort)` pair. The default pool:

| Config | Model | Effort | How effort is applied |
|---|---|---|---|
| `haiku-medium` | `claude-haiku-4-5` | medium | no extended thinking |
| `haiku-high` | `claude-haiku-4-5` | high | extended thinking, `budget_tokens` |
| `sonnet-medium` | `claude-sonnet-4-6` | medium | adaptive thinking + `output_config.effort="medium"` |
| `sonnet-high` | `claude-sonnet-4-6` | high | adaptive thinking + `output_config.effort="high"` |
| `opus-medium` | `claude-opus-4-8` | medium | adaptive thinking + `output_config.effort="medium"` |
| `opus-high` | `claude-opus-4-8` | high | adaptive thinking + `output_config.effort="high"` |

> **Effort tops out at `high`, not `max`.** `max` effort with a small
> `max_tokens` makes the model spend its whole token budget thinking and
> truncate the JSON answer — the agents then reject it as a fallback, so every
> max-effort config scored 0% in the first tournament. Each reasoning config now
> carries a generous `max_tokens` (32k for Sonnet/Opus, 16k for Haiku) so the
> tiny clue/guess JSON always survives.
>
> **Why effort is applied differently per model:** Haiku 4.5 rejects the
> `output_config.effort` parameter and has no adaptive thinking, so its
> medium/high tiers differ by *extended-thinking budget* instead. Sonnet 4.6 and
> Opus 4.8 use `output_config.effort` (valid values `low`/`medium`/`high`/`max`;
> Opus 4.8 also accepts `xhigh`). Opus 4.8 also rejects `temperature`, so the
> eval provider never sends it. This asymmetry is intrinsic to the models and is
> printed in every report's legend.

A **match** pits two configs head-to-head — each config controls one full team
(its spymaster *and* operative). Every unordered pair plays all 10 boards; with
`--orientations 2` each board is played twice with teams swapped, cancelling the
first-move (9-vs-8) advantage.

The report gives per-config win rate, assassin losses, fallback counts (a model
that returns unparseable output forces a safe fallback — a quality signal), avg
game length, a head-to-head matrix, token/cost totals, clue/guess quality
metrics (avg clue count, guess accuracy, cost per win), and an auto-written
**Insights** section that calls out the leader, the effect of effort per model,
assassin risk, reliability, and cost-effectiveness.

## The board set is fixed

`eval/boards.json` holds 10 boards generated from fixed seeds and committed to the
repo, so every run — local or CI — plays identical boards. Regenerate with:

```bash
dart run eval/bin/generate_boards.dart --count 10
```

## Running it

The eval needs the Flutter/Dart SDK (it's part of the Flutter project):

```bash
flutter pub get

# No-cost pipeline check (agents fall back; no API calls):
dart run eval/bin/run_eval.dart --dry-run --max-boards 2

# A cheap real run: one pair, a couple boards
ANTHROPIC_API_KEY=sk-ant-... \
  dart run eval/bin/run_eval.dart \
  --models haiku-medium,sonnet-medium --max-boards 2 --orientations 1

# Full default tournament (all 6 configs, 10 boards):
ANTHROPIC_API_KEY=sk-ant-... dart run eval/bin/run_eval.dart
```

Outputs land in `eval/results/` (git-ignored):

* `results.json` — every game with the raw clue/guess log (including each
  clue/guess's `clueReasoning` / `guessReasoning` — the model's stated
  justification), plus derived per-config quality metrics and insights;
* `report.md` — the Markdown leaderboard + insights;
* `dashboard.html` — a **self-contained interactive dashboard** (no network,
  no CDN — open the file anywhere, including straight from a CI artifact).
  Standings bars, head-to-head heatmap, cost-vs-strength scatter, clue/guess
  quality charts, and an expandable turn-by-turn log of every game. Light and
  dark mode follow the OS.
* `traces.jsonl` (live runs) — the **full thought process**: one line per API
  call with the prompt, the model's chain-of-thought, and its answer, tagged by
  `gameId` / `turn` / `role`. Join to `results.json` on those keys to see why a
  model made any given move. (These are the extended-thinking blocks the API
  returns — otherwise shown only in the app's debug mode.)
* `run.log` (transcript) + `run.json` (summary); plus an append-only ledger at
  `eval/runs.log` — one JSON line per run (`--log` to change).

Rebuild the dashboard (and optionally the report) from any saved results file
without re-running games:

```bash
dart run eval/bin/build_dashboard.dart --in eval/results/results.json [--report]
```

### Flags

`--models a,b,c` · `--boards PATH` · `--max-boards N` · `--orientations 1|2` ·
`--self-play` · `--concurrency N` · `--limit-games N` · `--out DIR` · `--verbose`
· `--dry-run`. Run `dart run eval/bin/run_eval.dart --help` for details.

### Cost & scale — read this before a big run

Games = `pairs × boards × orientations`. The full default pool is
C(6,2)=15 pairs × 10 boards × 2 orientations = **300 games**.

Games are **latency-bound**: each spymaster/operative call waits on the model's
thinking, and a game is dozens of sequential calls. Measured wall-clock per game:

| Matchup | ~Time / game | ~Cost / game |
|---|---|---|
| Haiku (no/low thinking) | 3–5 min | ~$0.12 |
| Sonnet / Opus · medium | 10–20 min | ~$0.50–2 |
| Sonnet / Opus · max | 20–50 min | ~$2–5 |

So the full 300-game default would take **days and cost well into the hundreds of
dollars** — don't launch it blindly. Recommended first runs:

```bash
# Cheap sanity tournament (Haiku only, ~minutes):
dart run eval/bin/run_eval.dart --models haiku-medium,haiku-max

# A medium-effort slice across all models, few boards:
dart run eval/bin/run_eval.dart --max-boards 2 --orientations 1 --concurrency 6
```

Raise `--concurrency` to absorb per-call latency (watch your rate-limit tier).
The report prints exact token usage and an estimated dollar cost per config, so
calibrate on a small run before scaling.

## Running remotely (GitHub Actions)

`.github/workflows/eval.yml` runs the eval in CI on manual dispatch only (never on
push — it spends money). It signs in to the Claude API by workload identity
federation, so no Anthropic key is stored anywhere: see "Claude API sign-in" in
[`.github/AUTOMATION.md`](../.github/AUTOMATION.md) for the one-time setup. An
`ANTHROPIC_API_KEY` repository secret, if set, is used instead.

Federation trusts only the default branch, so a run dispatched from another
branch cannot call Claude models unless a rule is added for that branch.

```bash
# dispatch a run (UI button appears once the workflow is on the default branch):
gh workflow run eval.yml \
  -f models=all -f max_boards=10 -f orientations=1 -f concurrency=4
# or target a non-default branch:
gh workflow run eval.yml --ref <branch> -f max_boards=3
```

Results are uploaded as the `eval-results` artifact and the leaderboard is written
to the run's Step Summary.

## Local models (LM Studio / llama.cpp / Ollama): `gemma-local`

The `gemma-local` config drives any **OpenAI-compatible** endpoint through the
same agents and prompts. It is not part of `all` — name it explicitly. The
endpoint and model id come from the environment (defaults match LM Studio):

```bash
# LM Studio running locally with a Gemma model loaded:
scripts/start-lmstudio.sh --model google/gemma-3-12b
EVAL_LOCAL_MODEL=google/gemma-3-12b \
  dart run eval/bin/run_eval.dart --models gemma-local --self-play --max-boards 1

# Gemma vs a Claude config (needs ANTHROPIC_API_KEY for the Claude side):
ANTHROPIC_API_KEY=sk-ant-... EVAL_LOCAL_MODEL=google/gemma-3-12b \
  dart run eval/bin/run_eval.dart --models gemma-local,haiku-medium --orientations 1
```

`EVAL_LOCAL_BASE_URL` (default `http://127.0.0.1:1234/v1`) points anywhere
OpenAI-compatible — Ollama's `http://localhost:11434/v1`, a llama-server, etc.
Local usage is tracked from the server's `usage` fields and costed at $0.

In CI, the `local_model` workflow input (an HF GGUF path like
`bartowski/google_gemma-3-4b-it-GGUF/google_gemma-3-4b-it-Q4_K_M.gguf`)
bootstraps a llama-server inside the job on port 1234 — the same API LM Studio
exposes — so `gemma-local` can play there. CPU inference is slow; keep the game
count tiny.

**Getting a local model rated on the arena.** A bare `local:` team plays arena
games but is never rated. Declare its exact build in a manifest and pass it
with `--local-build`, and it is rated as a self-hosted team; see "Self-hosted
teams" in [`arena/README.md`](../arena/README.md).

## Mixed vs homogeneous teams (`--roles-matrix`)

By default a config controls a whole team (its spymaster *and* operative). Pass
`--roles-matrix` to instead treat every `(spymaster × operative)` pairing as a
competitor: for N models it builds N² **lineups** — N homogeneous (same model
both roles) and N·(N−1) **mixed** — and round-robins them. The report gains a
mixed-vs-homogeneous comparison and a per-model "matters more as spymaster or
operative?" breakdown.

```bash
# Does a Gemma-spymaster / Haiku-operative team beat single-model teams?
ANTHROPIC_API_KEY=sk-ant-... EVAL_LOCAL_MODEL=google/gemma-3-12b \
  dart run eval/bin/run_eval.dart --models gemma-local,haiku-medium \
  --roles-matrix --max-boards 2 --orientations 1 --concurrency 1
```

## Local reasoning models & effort (`qwen-local`)

`qwen-local` mirrors `gemma-local` but on port **1235** (`EVAL_QWEN_MODEL` /
`EVAL_QWEN_BASE_URL`), so a thinking model can run alongside Gemma. Set
`EVAL_QWEN_EFFORT=low|medium|high` to send `reasoning_effort` with each request
— the effort knob GPT-OSS accepts (ignored harmlessly by models that don't).
In CI, the `local_model2` workflow input bootstraps the second server and
`qwen_effort` sets the effort; `roles_matrix` and `limit_games` inputs mirror
the CLI flags (the latter caps games so a slow CPU run fits the 5h job limit).

**GPT-OSS-20B at low effort works without a JSON schema.** On the arena
(harness v1 never sends one), `local:openai/gpt-oss-20b@low@tok8000` played two
games against `bot:careful` on 2026-09-21: 32 of 32 actions legal, 0 forfeits,
0 retries, no garbled JSON, median 8.7 s per call. It lost both games (9 of 18
guesses correct), so this shows it completes games, not that it plays well.
Dropping the schema also removes the `???` garbling that schema-constrained
decoding causes with its Harmony tokens. This holds for low effort only:
without a schema, medium returned an empty answer 29 of 30 times and high
never terminated. Details are in
[the smoke-test comment on PR 33](https://github.com/funkmesh/codenames-ai/pull/33#issuecomment-5753702519).

## Next-gen local reasoners on an M4 Max: `setup-local-reasoners.sh`

`scripts/setup-local-reasoners.sh` sets up and smoke-tests thinking models the
2026-07-20 tournament did not cover, one at a time through LM Studio. The
defaults are the two dense thinkers that finished real spymaster prompts on a
64 GB M4 Max:

| LM Studio key | Model | Build `lms get` resolved |
|---|---|--:|
| `qwen/qwen3.6-27b` | Qwen3.6 27B dense, hybrid thinking | MLX 4-bit, 16.1 GB (2026-11-24) |
| `google/gemma-4-31b` | Gemma 4 31B dense, thinking on | GGUF, 19.9 GB (2026-09-27) |

Three MoE thinkers were tried and dropped from the defaults because they never
closed their thinking on real prompts: `qwen/qwen3.6-35b-a3b`,
`zai-org/glm-4.7-flash` and `google/gemma-4-26b-a4b`. Pass any of them with
`--models` to retry.

```
scripts/setup-local-reasoners.sh              # both defaults
scripts/setup-local-reasoners.sh --models google/gemma-4-31b
scripts/setup-local-reasoners.sh --probe-only # download + load + probe, no games
```

For each model it downloads the build (`lms get --mlx`, falling back to the
default), loads it alone at 32k context with `--parallel 1`, sends one probe the way the arena does
(no JSON schema: harness v1 never sends one), then plays
`local:<key>@tok16000` against `bot:careful` on one board in both orientations.
`EVAL_LOCAL_TIMEOUT_SEC` defaults to 2400 for the run, because Gemma 4 31B
generates ~10 tok/s and a full 16k call takes ~27 min. It ends with
`eval/results/local-smoke-<stamp>/SUMMARY.md`: outcomes, sec/call, output
tokens/call, how many calls carried reasoning, forfeits, rejected outputs and
faults.

**First real run (2026-09-27):** only Gemma 4 31B finished its spymaster
prompts. Qwen3.6 and GLM-4.7-Flash lost every game by forfeit because their
thinking did not converge. See
`eval/reports/local-reasoners-smoke-2026-09-27.md`.

**Qwen3.6-27B (2026-11-24):** the dense Qwen finished every call and beat
`bot:careful` 2–0 in 76 min for both games (~320 s per clue, ~23 tok/s on
MLX), about twice as fast as Gemma 4 31B on GGUF. See
`eval/reports/local-qwen3.6-27b-smoke-2026-11-24.md`.

**Local round-robin 1 (2026-11-27):** with build manifests from
`eval/local-builds/` passed as `--local-build`, local-vs-local games are
rated. Over 12 games on 2 boards, Gemma 4 31B MLX went 7–1, Qwen3.6-27B 4–4
and GPT-OSS-20B low 1–7. Qwen hit the 16k output cap on a quarter of its
calls, so `@tok16000` is too low for it over many games. See
`eval/reports/local-rr-1-2026-11-26.md`.

**Faster Gemma:** the MLX 4-bit build decodes ~1.4× faster than the GGUF the
script loads (22 vs 16 tok/s), but it only thinks when loaded through a hub
entry that sets `enable_thinking`. See §6 of that report for the setup.

What to read in the summary:

- **Faults `truncated`**: the model did not finish inside the budget. Before
  raising `--tok`, open the thinking in a replay. If it is looping (the same
  candidates over and over), more tokens will not help: Qwen3.6 looped at 16k
  and at 32k.
- **The probe says little about the games.** The probe board is a toy. Qwen3.6
  answered it in 1.7k tokens, then ran out on all 18 arena calls at 8k and on
  the replayed real prompt at 16k and 32k.
- **`<think>` leaked into content**: LM Studio is not separating reasoning.
  Turn on LM Studio's Developer setting that separates `reasoning_content`
  from `content` in API responses.

## Adding Gemini / OpenAI later

The eval drives any `LlmProvider` (`lib/ai/provider.dart`). To add a provider:

1. Implement a provider (model id + effort mapping + usage tracking), mirroring
   `eval/src/eval_anthropic_provider.dart`.
2. Add `EvalConfig`s for it in `eval/src/eval_config.dart` and wire provider
   construction in `eval/bin/run_eval.dart`.

The engine, runner, board set, matchups, and reporting are all provider-agnostic
and need no changes.
