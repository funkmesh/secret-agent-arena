# Local reasoners smoke test: only Gemma 4 31B finishes its thinking, and it wins slowly

*2026-09-27 · Apple M4 Max (64 GB), macOS 27 · LM Studio, one model loaded at
a time · small-v1 board sa-001 · harness v1 (`bd69f228fce3…`) · every config
$0 (local inference).*

This run tests the three thinking models picked for this Mac: Qwen3.6-35B-A3B,
GLM-4.7-Flash and Gemma 4 31B. Each was set up and tested with
`scripts/setup-local-reasoners.sh` (PR #54). Each model got two steps. First,
one real spymaster prompt was replayed at a larger budget. Then, only if that
single call finished, the model played two games (one board, both
orientations) against `bot:careful`.

| Model | LM Studio build | Size | Single 16k call | Games vs `bot:careful` |
|---|---|--:|---|---|
| `qwen/qwen3.6-35b-a3b` | MLX 4-bit (downloaded today) | 20.4 GB | **Looped**, cut off at 16k and at 32k | 0–2, both by forfeit (at 8k) |
| `zai-org/glm-4.7-flash` | MLX 6-bit (already on disk) | 24.4 GB | 1 of 2 finished; ran past its end token | not played at 16k |
| `google/gemma-4-31b` | GGUF (already on disk) | 19.9 GB | **Finished**: 5,840 tokens, `finish=stop` | **2–0**, both by finding all agents |

## TL;DR

- **Gemma 4 31B is the only one of the three that can play.** It finished every
  one of its 25 calls: 0 faults, 0 forfeits, reasoning on 25/25. It beat the
  bot in both orientations, 14 and 9 turns, finding 17 of 18 guesses. It asked
  for 1.5 words per clue and found 1.42 per clue. Its only miss was an
  opponent agent (PENGUIN, from PAPERBACK). It never hit a bystander or the
  assassin.
- **Gemma is very slow.** A spymaster call averages **570 s and 5.6k output
  tokens** at ~10 tok/s. An operative call averages 142 s. The two games took
  **2 h 32 m** of wall time. A 16-game round-robin would take about a day.
- **Qwen3.6 does not converge on real arena prompts.** At the 8k default, all
  18 spymaster calls in its two games were cut off (~110 s each), and it lost
  both games by forfeit. Replaying one of those prompts at 16k and at 32k gave
  the same result. The 32k trace ends in a pure repetition loop (`"FRESH"
  might hit ...?` over and over). Qwen's recommended thinking-mode sampling
  (temperature 1.0, presence_penalty 1.5) sent in the request did not help
  either.
- **GLM-4.7-Flash is unreliable and slow.** On the first 16k replay it wrote a
  complete answer, then kept going past it (`<|user|>thought …`) to the token
  cap, taking 436 s. The provider would have accepted that reply, but the clue was
  ENGLAND, a word on the board, so the rules check would have rejected it
  and forced a retry. On the second replay it
  was still on "Idea 124" when the 16k cap hit. It ran at 37–38 tok/s once
  loaded at 48k context.
- **The toy probe did not predict any of this.** On the probe board Qwen
  answered in 1,664 tokens. It then ran out of 8k, 16k and 32k on the real
  prompt. The script's schema-on probe was also measuring the wrong thing:
  harness v1 never sends a JSON schema (`sendsSchema: false`).

## 1. What was run

| Step | What | Result |
|---|---|---|
| Probe (`--probe-only`) | Downloaded Qwen3.6 (20.4 GB, ~7 min at 46 MB/s), then loaded each model and sent the toy clue prompt with the schema on and off | All three loaded and returned reasoning in `reasoning_content`, never inside `content` |
| Default games (`@tok8000`) | Qwen3.6 played 2 games, then GLM started | Qwen lost 0–2 by forfeit (`truncated:18`). GLM's first game was still running after 12 min, and the run was stopped to try larger budgets |
| Single-call replays | One real spymaster prompt from Qwen's game (sa-001, red, 8 agents), schema off, at 16k (and 32k for Qwen). Context loaded at 48k | See the table above and §3 |
| Gemma games (`@tok16000`) | `local:google/gemma-4-31b@tok16000` vs `bot:careful`, 1 board × 2 orientations, `EVAL_LOCAL_TIMEOUT_SEC=2400` | 2–0 |

## 2. Gemma 4 31B at 16k

| Game | Gemma side | Result | Turns | Gemma's clues (count) |
|---|---|---|--:|---|
| sa-001 #1 | red, second mover (8 agents) | **Win**, all agents found | 14 | ROBBERY 3, PAPERBACK 1, HOOD 1, medical 1, hardcover 1, SKILLET 1, island 1 |
| sa-001 #2 | blue, first mover (9 agents) | **Win**, all agents found | 9 | SLEEPER 3, WEAVE 2, TUXEDO 1, BUILDING 1, STREAM 2 |

| Role | Calls | Avg s | Max s | Avg out tok | Max out tok | Model time |
|---|--:|--:|--:|--:|--:|--:|
| Spymaster | 13 | 570 | 720 | 5,557 | 7,182 | 124 min |
| Operative | 12 | 142 | 424 | 1,309 | 4,026 | 28 min |

- **Rejected outputs: 1.** Its first try, "COOKWARE", was ruled too close to
  the board word WAR. The retry, SKILLET 1, was legal. No turn was forfeited.
- **Clues were legal and on target.** Only one guess missed (PAPERBACK →
  PENGUIN, an opponent word, which cost the turn). No bystander or assassin
  was hit.
- **Largest output was 7.2k tokens, under the 16k cap.** At ~10 tok/s, a 16k
  call can take up to ~27 min, which is why the script's timeout is now 2400 s.
- **The GGUF build thinks without being told to.** The earlier README expected
  Gemma to play without thinking, because the harness never sends its
  `<|think|>` switch. On LM Studio's GGUF build it reasoned on every call
  anyway.
- **Caveat: two games against a rule bot measure viability, not strength.**
  `bot:careful` gives one word per turn. The only signal here is that Gemma
  finishes its turns, stays legal and avoids the assassin.

## 3. Why Qwen and GLM failed

**Qwen3.6-35B-A3B loops.** The same real prompt produced:

| Budget | Sampling | Time | Output | Ending |
|---|---|--:|--:|---|
| 16k, schema on (not the arena's shape) | LM Studio default | 4 s | 123 tok | JSON straight into `reasoning_content`, **no thinking** (BOOK 8) |
| 16k | LM Studio default (temp 0.6, no penalties) | 195 s | 16,000 | Cut off, cycling "Could it be PLOT? … No." |
| 32k | LM Studio default | 438 s | 32,000 | Cut off in a pure repetition loop |
| 16k | temp 1.0, presence_penalty 1.5 (Qwen's recommendation) | 200 s | 16,000 | Cut off, repetition loop ("CUP" → "CUP" …) |

The loop is a model/runtime problem, not a budget problem. Budgets beyond 32k
are not worth trying on this board. The MLX engine may also be ignoring
`presence_penalty`. The GGUF build under llama.cpp, which does honor it, is the
one untested route left.

**GLM-4.7-Flash** answered once in two tries. Its successful reply did not
stop at its end-of-turn token, so every call runs to the cap. At ~38 tok/s,
that is 7 minutes per call. Sending `<|user|>` and `<|observation|>` as stop
strings did not change that try: it never reached an answer. Its clue on the
successful try was ENGLAND, a word on the board itself.

## 4. Is LM Studio the right tool?

For Gemma, yes. `lms get`, `lms load` and the server worked unattended. It
kept reasoning out of `content` for all three models, and the arena needed no
changes. The two failures are the models, not LM Studio:

- The Qwen loop survived the model's own recommended sampling.
- LM Studio applies the harness's no-temperature policy by using its own
  per-model defaults. For Qwen3.6 those are temperature 0.6 with both
  penalties off. If you retry Qwen, set sampling in LM Studio's per-model
  settings, because the harness never sends it.

## 5. Script changes made from this run

`scripts/setup-local-reasoners.sh` (PR #54) now:

- defaults to `@tok16000`, since the old 8k default cut off Qwen on every
  real prompt;
- sets `EVAL_LOCAL_TIMEOUT_SEC` to 2400 s, since 900 s is shorter than one full
  16k Gemma call;
- probes once without a schema, matching harness v1.

## 6. A faster engine for Gemma 4 31B (follow-up, same day)

Same real spymaster prompt, 32k context, full GPU offload, one model loaded.
"Decode" is LM Studio's own tok/s over the first 1,500 tokens.

| Build / engine | Decode tok/s | Notes |
|---|--:|---|
| GGUF Q4_K_M, llama.cpp (the games above) | 15.6 | baseline |
| GGUF QAT Q4_0, llama.cpp | 18.7 | +20% |
| GGUF QAT Q4_0 + Gemma 4 E2B QAT draft (speculative) | 10.8 | **slower**: a temperature-1.0 thinking stream rejects most drafted tokens |
| GGUF Q4_K_M + Draft MTP | — | refused: this GGUF has no MTP head |
| **MLX 4-bit, 4 parallel slots (default)** | 21.1 | +35% |
| **MLX 4-bit, `--parallel 1`** | **22.3** | **+43%**, the fastest |
| MLX 4-bit + E2B draft | — | refused: "not supported for batched MLX models", even at `--parallel 1` |

End to end, the full clue took **445 s for 6,952 tokens (16 tok/s)** on MLX,
versus 595 s for 5,840 tokens (10 tok/s) on the GGUF. That is ~1.6× faster
per token, with legal output (OUTLAW 2) and the reasoning split out.

**Catch: the raw MLX download does not think.** Gemma's template defaults
`enable_thinking` to false. LM Studio's catalog entry `google/gemma-4-31b`
turns it on and parses `<|channel>thought … <channel|>` into
`reasoning_content`, but that entry only lists the GGUF. Loaded straight from
Hugging Face, the MLX build answered in 67 tokens with no reasoning. The fix
used here is a local hub entry, `~/.lmstudio/hub/models/local/gemma-4-31b-mlx/`
(`model.yaml` + `manifest.json`), copied from the catalog entry and pointed at
`lmstudio-community/gemma-4-31b-it-mlx-4bit`. Play it as
`local:local/gemma-4-31b-mlx@tok16000`, loaded with `--parallel 1`.

**Gemma 4 26B-A4B (tested 2026-10-05): very fast, but it never finishes.**
This mixture-of-experts model (~4B active parameters per token) has an LM
Studio catalog entry, `google/gemma-4-26b-a4b`, that includes MLX builds and
turns thinking on, so no hand-made hub entry is needed. MLX 4-bit (15.6 GB) at
`--parallel 1` decodes **101 tok/s** with a 1.3 s time-to-first-token: 4.5×
the 31B on MLX and 6.5× the GGUF the games used. It failed the single-call
check on the same real prompt:

| Budget | Time | Ending |
|---|--:|---|
| 16k | 185 s (87 tok/s) | Cut off while second-guessing: "Okay, I'm done. Let me write the JSON. *Wait!* …" |
| 32k | 494 s (65 tok/s) | Cut off in a loop that restates the final answer inside the thinking channel: `{… "word": "STORY", "count": 2} (Final!) Wait, I'll check … (Okay, done!)` and again. The trace has 389 "Wait"s, and its last 4,000 characters contain only 11 distinct 200-character chunks |

It has an answer, but it never closes the thinking channel. The provider
deliberately treats JSON inside a cut-off reasoning trace as a draft rather
than a move, so every turn would forfeit. No games were played. For the arena,
the dense 31B is the only Gemma 4 that finishes.

## 7. Caveats

- Each replay is one sample, and the models are non-deterministic: Qwen's
  schema-off toy probe finished in stage 1 and truncated in stage 2. "Failed"
  means "failed the one-call check the user asked for before playing games",
  not "can never answer".
- Gemma ran as GGUF and GLM as MLX 6-bit, because that is what was already on
  disk. MLX 4-bit builds of either might be faster, but were not tested.

Artifacts (gitignored, local): `eval/results/local-reasoner-replays-20261005/` (26B-A4B replays), `eval/results/local-smoke-20260927-152339/` (probe),
`eval/results/local-smoke-20260927-153659/` (8k games),
`eval/results/local-reasoner-replays-20260927/` (replays, prompt, replay script, logs),
`eval/results/local-smoke-16k-20260927-170722/` (Gemma games + SUMMARY.md).
