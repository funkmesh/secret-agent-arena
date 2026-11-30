# Local smoke test: Qwen3.6-27B (dense) finishes its thinking and wins 2–0, twice as fast as Gemma 4 31B

*2026-11-24 · Apple M4 Max (64 GB), macOS 27 · LM Studio, one model loaded at
a time, `--parallel 1`, 48k context · small-v1 board sa-001 · harness v1
(`bd69f228fce3…`) · $0 (local inference).*

This run follows up on
[the 2026-09-27 local reasoners smoke test](local-reasoners-smoke-2026-09-27.md).
In that test, the two mixture-of-experts thinkers (Qwen3.6-35B-A3B and Gemma 4
26B-A4B) never closed their thinking on a real arena prompt. Only the dense
Gemma 4 31B did. The question here was whether Qwen's **dense** 27B behaves
like Gemma 31B or like its own 35B-A3B. It behaves like Gemma 31B.

| Model | LM Studio build | Size | Single 16k call | Games vs `bot:careful` |
|---|---|--:|---|---|
| `qwen/qwen3.6-27b` | MLX 4-bit (affine, group 64), `lmstudio-community/Qwen3.6-27B-MLX-4bit` | 16.1 GB | **Finished**: 11,279 tokens, `finish=stop`, 491 s | **2–0**, both by finding all agents |
| `google/gemma-4-31b` (2026-09-27, for comparison) | GGUF Q4_K_M | 19.9 GB | Finished: 5,840 tokens, 595 s | 2–0 |

## TL;DR

- **Qwen3.6-27B can play.** It finished all 18 calls with 0 faults, 0 forfeits,
  0 rejected outputs, and reasoning on 18/18. It won in both orientations,
  in 10 and 7 turns. Gemma 4 31B took 14 and 9 turns on the same board.
- **It plays more boldly than Gemma and stays accurate.** It asked for
  **2.1 words per clue** and found **1.9**, against Gemma's 1.5 and 1.42. Out
  of 19 guesses, 17 were correct. One miss hit a bystander (CAP, from HOOD 3)
  and one hit an opponent agent (MINT, from COLD 2). It never hit the
  assassin. Its opening clue as first mover was COVERT 4, and it found all
  four (SPY, AGENT, CELL, TAP).
- **It is about twice as fast as Gemma 4 31B in wall time.** Both games
  together took **76 min**, against Gemma's 2 h 32 m. A spymaster call
  averaged **323 s** (Gemma: 570 s), even though it wrote more tokens per
  call (6.9k against 5.6k). The speedup comes from decode speed: about 23
  tok/s on MLX at `--parallel 1`, against about 10 tok/s for Gemma on the
  GGUF the games used.
- **Dense versus MoE is now 2 for 2.** Both dense thinkers finish (Gemma 4
  31B, Qwen3.6-27B). Both small-active-parameter MoEs loop (Qwen3.6-35B-A3B,
  Gemma 4 26B-A4B). That is still only four models, so take it as a working
  rule for picking local candidates, not as a finding.

## 1. What was run

| Step | What | Result |
|---|---|---|
| Download | `lms get qwen/qwen3.6-27b --mlx -y` | MLX 4-bit, 16.08 GB |
| Load | `lms load qwen/qwen3.6-27b --context-length 49152 --parallel 1` | 15.0 GiB resident, 14 s |
| Single-call replay | The same real spymaster prompt as the 09-27 replays (sa-001, red, 8 agents), schema off, `max_tokens` 16000, LM Studio default sampling | Finished: 491 s, 11,279 tokens, `finish=stop`, 31.9k chars of reasoning in `reasoning_content`. Clue **MEDICINE 2**, which is legal |
| Games | `local:qwen/qwen3.6-27b@tok16000` vs `bot:careful`, 1 board × 2 orientations, `EVAL_LOCAL_TIMEOUT_SEC=2400` | 2–0 |

The games ran through `eval/bin/arena_run.dart` exactly as
`scripts/setup-local-reasoners.sh` runs them, with one difference: the model
was loaded at 48k context with `--parallel 1` rather than the script's 32k
default. `--parallel 1` was the fastest setting measured for Gemma in §6 of
the 09-27 report.

## 2. The games

| Game | Qwen side | Result | Turns | Qwen's clues (count → found) |
|---|---|---|--:|---|
| sa-001 #1 | red, second mover (8 agents) | **Win**, all agents found | 10 | HOOD 3 → 2 (then CAP, bystander) · TEA 3 → 3 · SKILLET 1 → 1 · CHAPTER 1 → 1 · DOCTOR 1 → 1 |
| sa-001 #2 | blue, first mover (9 agents) | **Win**, all agents found | 7 | COVERT 4 → 4 · CAST 2 → 2 · COLD 2 → 1 (then MINT, opponent) · CLOUD 2 → 2 |

| Role | Calls | Avg s | Max s | Avg out tok | Max out tok | Model time |
|---|--:|--:|--:|--:|--:|--:|
| Spymaster | 9 | 323 | 458 | 6,893 | 9,987 | 48 min |
| Operative | 9 | 180 | 334 | 3,787 | 7,366 | 27 min |

- **The largest output was 10.0k tokens**, well under the 16k cap. No call
  came near truncation, so `@tok16000` is enough.
- **The operative also thinks hard.** It averaged 3.8k tokens per call,
  about three times Gemma's 1.3k. Operative calls are a third of model time.
- **Clues were legal on the first try every time.** Gemma had one clue
  rejected (COOKWARE, too close to WAR).

## 3. Why this matters for picking local models

The 09-27 run left one open question: is looping a Qwen problem or an MoE
problem? This run says it is not a Qwen problem. Under the same runtime
(LM Studio MLX), the same default sampling and the same prompt, the dense
Qwen3.6-27B converged where Qwen3.6-35B-A3B cycled for 32k tokens.

For a 64 GB Mac, the practical shortlist is now:

| Model | Finishes real prompts | Sec / spymaster call | Notes |
|---|---|--:|---|
| GPT-OSS-20B, low effort | yes | ~18 | Strongest in the 07-20 local tournament; low effort only |
| **Qwen3.6-27B** | **yes** | **~320** | This run |
| Gemma 4 31B (MLX) | yes | ~445 (MLX) / ~570 (GGUF) | Needs the hand-made hub entry to think on MLX |

## 4. Caveats

- **Two games against a rule bot measure viability, not strength.**
  `bot:careful` gives one word per turn and cannot pressure a fast team. A
  2–0 here only shows that Qwen finishes its turns, stays legal and avoids
  the assassin. The faster wins (10 and 7 turns against 14 and 9) hint at
  strength, but they are one board.
- **One replay sample.** The models are not deterministic. Qwen3.6-35B-A3B's
  toy probe finished once and then failed. Qwen3.6-27B, though, finished 1 of
  1 replays and 18 of 18 game calls.
- **Gemma's comparison numbers come from its GGUF games.** On MLX, Gemma 31B
  measured ~22 tok/s, close to Qwen's ~23, so most of Qwen's wall-time lead
  over Gemma's *games* is engine choice. Like for like on MLX, Qwen took 323 s
  per clue against Gemma's single 445 s replay, which is still faster but by
  less.
- **Not rated.** These were bare `local:` games, so they are unranked by
  design. Rating needs a `--local-build` manifest (see `arena/README.md`).

## 5. Next steps

1. Play Qwen3.6-27B head-to-head against GPT-OSS-20B low and Gemma 4 31B
   (MLX) on 2–4 boards × 2 orientations. At ~76 min per two games against a
   bot, a pairing with two thinkers is roughly 2–3 h per board.
2. Write `--local-build` manifests for whichever models play, so the games
   are rated.

Artifacts (gitignored, local): `eval/results/qwen27-smoke-20261124/`
(replay script and prompt, `q27-16k-a.json`, `replay-a.log`, `arena/` with
both game records, run.json and leaderboard).
