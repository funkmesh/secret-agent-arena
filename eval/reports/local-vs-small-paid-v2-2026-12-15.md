# Arena v2: local open-weight models vs the smallest paid models

**Set:** `small-v2` · **Harness:** `arena-v2`, fingerprint `ea0799a3…` · **Dates:**
2026-12-13 21:05Z to 2026-12-15 18:08Z · **Not published.**

## TL;DR

- **One local model now holds its own against a paid model.** Gemma 4 31B (4-bit MLX)
  beat Haiku 5.5 · medium 5–1 on three boards, with no assassin losses and
  38 of 41 guesses right. Qwen3.6-27B went 3–3 at a 32k reply cap and 3–2
  once the cap was raised to 64k, about even with Haiku 5.5. All three samples
  are small (three boards each), and their 95% intervals overlap Haiku 5.5's.
- **gpt-oss-20b still cannot play.** It lost to Haiku 5.5 4–16 at low effort and
  6–14 at medium. It ended 9 of 20 games on the assassin at each effort level.
- **Among the paid models, Gemini 4 Hydrogen · medium is far ahead.** It beat
  Haiku 5.5 19–1 (9 boards won both ways) and is the only team to beat the
  careful bot (12–8). GPT-6 Luna · medium edges Haiku 5.5 12–8. Haiku 5.5 beat
  Haiku 4.5 15–5.
- **Cost:** the paid games are very cheap at list price. Haiku 5.5 is about
  $0.007 a game and Luna about $0.004 (unverified price), while Hydrogen is about
  $0.15. Hosted on OpenRouter, the open models would cost about $0.001 (gpt-oss
  low) to $0.014 (Gemma) a game, but Qwen about $0.20–0.45, more than Hydrogen,
  because it thinks so long. Run locally they cost nothing per game but are slow
  on this Mac:
  Gemma takes about 35 minutes a game and Qwen 2 to 5 hours (setup and
  timings in "Time spent on the open-weight models").

## What was run

Haiku 5.5 · medium is the hub: every model played it on the same boards in both
colours. Local runs played on an M4 Max (64 GB) under LM Studio 0.4.28+2 with
the MLX engine 1.14.0, one model loaded at a time with `--parallel 1`. Each local
team played with a build manifest, so its games are rated. Paid models other
than Claude ran in CI from `main`. Claude played locally with the delegated
`anthropic-lobster` key.

| Run | Where | Teams | Boards | Rated / played | Notes |
|---|---|---|---:|---|---|
| `local-v2-haiku-smoke` | local | Haiku 5.5, Haiku 4.5 vs careful bot | 1 | 4/4 | smoke |
| `local-v2-oss-smoke` | local | gpt-oss-20b low vs Haiku 5.5 | 1 | 2/2 | smoke |
| `local-v2-paid-1` | local | Haiku 5.5, Haiku 4.5, careful bot (round robin) | 10 | 60/60 | |
| `v2-small-paid-1` | CI 49164900886 | Luna, Hydrogen vs Haiku 5.5, bot | — | 0/6 | voided: OpenAI and Gemini out of credit |
| `v2-small-paid-2` | CI 49165395586 | Luna, Hydrogen vs Haiku 5.5, bot | 10 | 80/80 | rerun after top-up |
| `local-v2-oss-low` | local | gpt-oss-20b `@low@tok16000` vs Haiku 5.5 | 10 | 20/20 | 35 min |
| `local-v2-oss-med` | local | gpt-oss-20b `@medium@tok16000` vs Haiku 5.5 | 10 | 20/20 | 2 h 40 min |
| `local-v2-gemma31` | local | Gemma 4 31B `@tok16000` vs Haiku 5.5 | 3 | 6/6 | 3 h 28 min, context 32k |
| `local-v2-qwen27` | local | Qwen3.6-27B `@tok32000` vs Haiku 5.5 | 3 | 6/6 | 12 h 9 min, context 48k |
| `local-v2-qwen27-tok64k` | local | Qwen3.6-27B `@tok64000`, games 2–6 only | 3 | 4/5 | 21 h 9 min, context 72k; game 4 voided |
| `local-v2-qwen27-tok64k-g4` | local | Qwen3.6-27B `@tok64000`, game 4 replayed | 1 | 1/1 | 4 h 55 min, context 72k, 2-hour call timeout |

The gemma and Qwen runs used three boards because each game takes hours.

## Standings

Combined ratings over every rated game above (`arena_site.dart`), 119 games.
Games against the careful bot are left out because the bot can see the key.
Bradley–Terry with a first-move term; 95% bootstrap intervals. This is a
separate pool from the 556-game round robin in
`arena-v2-rated-small-v2-2026-12-14.md`, so the Elo numbers cannot be compared
across the two reports.

| # | Team | Elo | 95% interval | W–L | Assassin losses | Output tok/game | List $/game |
|---:|---|---:|---|---|---:|---:|---:|
| 1 | Gemini 4 Hydrogen · medium | 1920 | 1752–2177 | 19–1 | 0 | 16,795 | $0.1515 (unverified) |
| 2 | Gemma 4 31B (local) | 1702 | 1468–1973 | 5–1 | 0 | 31,750 | ~$0.014 (OpenRouter est.) |
| 3 | GPT-6 Luna · medium | 1541 | 1410–1701 | 12–8 | 1 | 5,145 | $0.0043 (unverified) |
| 4 | Qwen3.6-27B @tok64000 (local) | 1532 | 1215–1830 | 3–2 | 0 | 67,704 | ~$0.21 (OpenRouter est.) |
| 5 | Qwen3.6-27B @tok32000 (local) | 1476 | 1143–1776 | 3–3 | 0 | — | ~$0.20 (OpenRouter est.) |
| 6 | Haiku 5.5 · medium | 1473 | 1391–1545 | 62–57 | 14 | 8,796 | $0.0065 |
| 7 | gpt-oss-20b medium (local) | 1334 | 1128–1474 | 6–14 | 9 | 32,418 | ~$0.005 (OpenRouter est.) |
| 8 | Haiku 4.5 · medium | 1294 | 1091–1433 | 5–15 | 4 | 5,346 | $0.0416 |
| 9 | gpt-oss-20b low (local) | 1228 | 988–1371 | 4–18 (incl. smoke) | 11 | 4,814 | ~$0.001 (OpenRouter est.) |

First-move win probability between equal teams: 0.52. Only Hydrogen sits
clearly above Haiku 5.5; everything from Gemma down to gpt-oss medium overlaps
it. The Qwen 32k team has no token figure because its cut-off replies leave
gaps in the count.

"List $/game" is one team's share of a game at list price. Prices for models
other than Claude are unverified (`prices.dart`). The local models were free to
run; their figures are estimates of what the same tokens would cost on
OpenRouter (see "Cost").

## Head to head with Haiku 5.5

A board pair is both orientations of one board. Winning both is real
information; when the same colour wins both games, the board decided it.

| Opponent | Games (opp–Haiku 5.5) | Opp won both | Haiku won both | Split | Opp assassin losses |
|---|---|---:|---:|---:|---:|
| Gemini 4 Hydrogen · medium | 19–1 | 9 | 0 | 1 | 0 |
| Gemma 4 31B (local) | 5–1 | 2 | 0 | 1 | 0 |
| Qwen3.6-27B @tok64000 (local) | 3–2 | 1 | 1 | 0 | 0 |
| Qwen3.6-27B @tok32000 (local) | 3–3 | 1 | 1 | 1 | 0 |
| GPT-6 Luna · medium | 12–8 | 3 | 1 | 6 | 1 |
| Haiku 4.5 | 5–15 | 0 | 5 | 5 | 4 |
| gpt-oss-20b medium (local) | 6–14 | 0 | 4 | 6 | 9 |
| gpt-oss-20b low (local) | 4–16 | 0 | 6 | 4 | 9 |

Against the careful bot (which never misses): Hydrogen won 12–8, Haiku 5.5
won 1–19 in `local-v2-paid-1`, Luna won 1–19 and Haiku 4.5 won 0–20.

## How they play

| Team | Words per clue | Guesses right | Output tok/call | Model time |
|---|---:|---:|---:|---:|
| Hydrogen · medium | 2.01 | 304/317 (96%) | 1,238 | 105 min / 40 games |
| Gemma 4 31B | 1.86 | 38/41 (93%) | 2,035 | 204 min / 6 games |
| Qwen3.6-27B @tok64000 | 2.05 | 37/45 (82%) | 3,646 | 1,234 min / 5 games |
| Qwen3.6-27B @tok32000 | 2.33 | 35/44 (80%) | 2,747 | 723 min / 6 games |
| Luna · medium | 1.75 | 257/289 (89%) | 347 | 47 min / 40 games |
| Haiku 5.5 · medium (paid-1) | 1.83 | 221/265 (83%) | 749 | 33 min / 40 games |
| Haiku 4.5 | 2.47 | 193/269 (72%) | 446 | 40 min / 40 games |
| gpt-oss-20b medium | 2.95 | 85/134 (63%) | 3,026 | 146 min / 20 games |
| gpt-oss-20b low | 3.28 | 69/118 (58%) | — | 20 min / 20 games |

- **The weak teams ask for too much.** gpt-oss and Haiku 4.5 ask for 2.5–3.3
  words a clue and are wrong on a third or more of their guesses. Every strong
  team asks for about two.
- **Care beats volume.** Gemma thinks about 2,000 tokens a call and has the
  best guess accuracy of any local team. Hydrogen is careful too: 13 wrong
  guesses in 40 games.
- **Effort barely moves gpt-oss.** Medium thinks about 4× as long as low,
  spends 7× the model time, and wins 6 games instead of 4. Its assassin losses
  stay at 9.

## Time spent on the open-weight models

### Machine and inference setup

- **Machine:** MacBook Pro (Mac16,6), Apple M4 Max with a 16-core CPU (12
  performance, 4 efficiency) and a 40-core GPU, 64 GB unified memory. macOS 27.2.1,
  on AC power. It was not a dedicated benchmark box: it stayed in normal use,
  and this Claude Code session ran on it. Haiku 5.5's turns went over the network
  to the Claude API from the same machine.
- **Runtime:** LM Studio 0.4.28+2 serving its OpenAI-compatible API on
  `127.0.0.1:1234`, MLX engine `mlx-llm-mac-arm64-apple-metal-advsimd` 1.14.0, all
  on the GPU. One model was loaded at a time with `lms load --parallel 1`, and
  the harness played one game at a time (`--concurrency 1`), so each request had
  the model to itself.
- **Client:** the arena's local client (`EVAL_LOCAL_BASE_URL`) with a 40-minute
  timeout per call (`EVAL_LOCAL_TIMEOUT_SEC=2400`) and up to 6 attempts. A game
  is voided when a call fails 6 times. The game 4 replay uses a 2-hour timeout.
- **Prompts:** each call sends about 1,200 input tokens (at most 1,471), so
  nearly all the time goes on generating the reply, reasoning included.

| Model | Weights (exact build in `eval/local-builds/`) | Size in memory | Context | Reply cap | Sampling (LM Studio catalog default) | Generation speed (median, p10–p90) |
|---|---|---:|---:|---:|---|---:|
| gpt-oss-20b (mixture of experts, about 3.6B active) | `mlx-community/gpt-oss-20b-MXFP4-Q8` | 12.1 GB | 32k | 16,000 | temp 0.8, top-k 40, top-p 0.8, min-p 0.05, repeat 1.1; `reasoning_effort` low or medium | 77 tok/s (52–90) |
| Gemma 4 31B (dense) | `lmstudio-community/gemma-4-31B-it-MLX-4bit` | 18.4 GB | 32k | 16,000 | temp 1.0, top-k 64, top-p 0.95; thinking on | 13 tok/s (12–14) |
| Qwen3.6-27B (dense) | `lmstudio-community/Qwen3.6-27B-MLX-4bit` | 16.1 GB | 48k at `@tok32000`, 72k at `@tok64000` | 32,000 / 64,000 | temp 0.6, top-k 20, top-p 0.95; thinking on | 19–20 tok/s (18–21) |

Generation speed is output tokens divided by the call's time, over the calls
that returned an answer. It includes the short prompt processing. At about 19
tokens a second, a 39,000-token Qwen reply takes about 34 minutes, and a reply
that used the whole 64k cap would take about 55 minutes. That is why the
40-minute timeout, not the token cap, became Qwen's limit at 64k. gpt-oss is
fast because only a small part of the model is used for each token. Gemma and
Qwen are dense models, so every token uses all of the weights.

### Time per run

All local runs used the machine above, so wall time is machine time.
Wall time runs from the first game's start to the last game's end. Model time
is the time spent waiting on the local model, and the rest is Haiku 5.5's turns
and harness overhead. Wasted time is attempts that were thrown away: replies cut
off at the token cap, and calls that hit the 40-minute client timeout. The
timeouts come from the run log, because the game record keeps only a call's
total time.

| Run | Model | Games | Wall time | Model time | Wasted | Minutes a game (median / max) | Seconds a call (median) |
|---|---|---:|---:|---:|---:|---:|---:|
| `local-v2-oss-low` | gpt-oss-20b low | 20 | 34 min | 20 min | 0 | 2 / 3 | 5 |
| `local-v2-oss-med` | gpt-oss-20b medium | 20 | 2 h 41 min | 147 min | 4 min (1 cut-off reply) | 8 / 14 | 30 |
| `local-v2-gemma31` | Gemma 4 31B | 6 | 3 h 28 min | 204 min | 0 | 36 / 61 | 71 |
| `local-v2-qwen27` | Qwen3.6-27B @tok32000 | 6 | 12 h 9 min | 724 min | 425 min (15 cut-off replies) | 111 / 258 | 172 |
| `local-v2-qwen27-tok64k` | Qwen3.6-27B @tok64000 | 5 (1 voided) | 21 h 9 min | 1,264 min | 840 min (21 timeouts) | 242 / 436 | 171 |
| `local-v2-qwen27-tok64k-g4` | Qwen3.6-27B @tok64000, game 4 | 1 | 4 h 55 min | 294 min | 253 min (4 cut-off replies) | 295 / 295 | 113 |

In all that is 45 hours of machine time for 58 games, and about 25 of those
hours went on attempts that were thrown away, almost all of them Qwen's. Qwen's
useful model time was about 5 hours at 32k and about 8 hours at 64k (including
the replay). The voided game 4 attempt alone used 5 h 25 min. The smoke run (2 gpt-oss games) took about a minute. For scale,
Haiku 5.5's 40 games in `local-v2-paid-1` used 33 minutes of model time in all,
and Hydrogen's 40 games used 105 minutes.

The longest single reply that was kept took 36 minutes (Qwen at 64k, 39,127
tokens). Gemma's longest took 9 minutes and gpt-oss medium's 2.5 minutes.

## Qwen and the reply cap

At `@tok32000`, 15 of Qwen's replies ran out of output tokens before an answer.
Each took about 28 minutes and was thrown away, then the turn was retried. That
cost no games, but it made the run 12 hours long. The harness does not keep the
reasoning of a cut-off reply, so it is unknown whether these were loops.

The user asked to raise the cap and replay only the games where a reply hit it:
games 2–6. At `@tok64000` (context 72k, manifest
`qwen3.6-27b-mlx-4bit-ctx72k.json`) no reply in games 2–6 reached the cap. The
longest successful reply was 39,127 tokens (27,463 at 32k). But long replies ran
into the local client's 40-minute call timeout (`EVAL_LOCAL_TIMEOUT_SEC=2400`):
21 attempts timed out (840 minutes, 14 of the run's 21 hours). Fifteen of them
were retried successfully, and game 4 failed six times in a row and was voided.

Game 4 was replayed on its own (`local-v2-qwen27-tok64k-g4`, same board sb-002
and colours) with a 2-hour call timeout (`EVAL_LOCAL_TIMEOUT_SEC=7200`). Nothing
timed out, but 4 replies used the whole 64k cap without an answer, about an hour
each (253 minutes in all), before retries succeeded. Haiku 5.5 won in 9 turns, so
it took sb-002 in both colours. Even 64k tokens is not always enough for Qwen to
finish thinking.

Qwen at 64k played about as well as at 32k (82% of guesses right against 80%,
and slightly fewer words asked per clue; 3–2 against 3–3), and it is far too
slow for a full set on this machine: about 4 to 5 hours a game.

## Cost

- **Paid, list price:** Haiku 5.5 about $0.007 a game and Haiku 4.5 $0.04 (both
  verified Claude prices). Luna about $0.004 and Hydrogen $0.15 (unverified). The
  CI run played at flex, so the Gemini bill is about half of list.
- **Claude spend for this report:** about 146 Haiku 5.5 games and 44 Haiku 4.5
  games, about $1 and $2 at list price. It was billed to the delegated
  `anthropic-lobster` key for the local runs and to the CI workload identity for
  `v2-small-paid-2`.
- **Open models if hosted (estimate):** what the tokens these games actually
  used would cost at OpenRouter's model-level list prices, read from
  `openrouter.ai/api/v1/models` on 2026-12-15 (unverified, the same source as
  `prices.dart`'s OpenRouter entries). Each figure is one team's share of a
  game, like the paid column. "Kept" counts only the replies that returned an
  answer. "With cut-offs" also charges each reply that hit the token cap at the
  full cap, since a host would bill those tokens too. Timeouts are left out: a
  hosted model would not run at this Mac's speed.

  | Model | OpenRouter $/M in / out | Input tok/game | Output tok/game (kept) | $/game, kept | $/game, with cut-offs | Total for these games |
  |---|---|---:|---:|---:|---:|---:|
  | gpt-oss-20b low | $0.03 / $0.13 | 11,656 | 4,982 | $0.0010 | $0.0010 | $0.02 (20 games) |
  | gpt-oss-20b medium | $0.03 / $0.13 | 12,922 | 32,958 | $0.0047 | $0.0048 | $0.10 (20 games) |
  | Gemma 4 31B | $0.20 / $0.40 | 15,130 | 26,458 | $0.0136 | $0.0136 | $0.08 (6 games) |
  | Qwen3.6-27B @tok32000 | $0.32 / $3.20 | 14,871 | 59,646 | $0.196 | $0.453 (15 cut-offs) | $2.72 (6 games) |
  | Qwen3.6-27B @tok64000 | $0.32 / $3.20 | 18,484 | 63,913 | $0.210 | $0.375 (4 cut-offs) | $1.87 (5 games) |

  Gemma would cost about twice what Haiku 5.5 does per game ($0.0065) and a
  tenth of Hydrogen ($0.15), for the second-best record here. Qwen is the
  surprise: its output price is 8× Gemma's and it writes more than twice the
  tokens, so it would cost more per game than Hydrogen while playing far
  worse. Caveats: a host may serve a different build (precision, sampling) and
  so use a different number of tokens; OpenRouter routes each request to one of
  several endpoints whose prices differ; and the output counts here include the
  reasoning, which OpenRouter bills as output. The output tokens per game in
  the standings come from `arena_site.dart` and count slightly differently
  (Gemma 31,750 there against 26,458 kept here).
- **Local:** no per-game charge. Machine time is the cost: about 45 hours for
  58 games, more than half of it on discarded attempts (see
  "Time spent on the open-weight models").

## Caveats and statistics

- **Three boards for Gemma and Qwen.** Gemma's 5–1 is encouraging, but each
  interval spans more than 450 Elo. Two of Gemma's boards were won both ways.
  Qwen at 64k won one board both ways and lost one both ways.
- **sb-001 is a trap for Haiku 5.5 as blue.** On its first turn it clued an
  aviation word (FLY 2, WING 3, WINGS 3), its operative found PLANE and then
  picked HELICOPTER, the assassin. That happened against the bot, against Gemma
  and against Qwen at 32k. One of Gemma's five wins and one of Qwen's three came
  from it.
- **The Qwen 64k team is a separate team** with its own fingerprint, rated on
  games 2–6 only (game 4 from the replay). Its game 1 at 32k never reached either cap, so it is the same
  play either way, but it is rated under the 32k team.
- **Hydrogen here is medium effort.** In the 556-game round robin, Hydrogen
  medium was 6th of 8, above only Opus 5.5. So Haiku 5.5 is not a strong
  opponent, and beating it does not put a local model near the top of v2.
- **Prices for Luna and Hydrogen are unverified** (`prices.dart`).
- Nothing was published.
