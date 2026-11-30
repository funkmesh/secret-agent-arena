# Local-model cross-play tournament — Gemma 12B · Qwen 3.5 9B · GPT-OSS 20B

_Run 2026-07-20 · Apple M4 Max (64 GB) · LM Studio / llama.cpp, all models GPU-resident at 32k context · every config $0 (local inference)._

## TL;DR

- **GPT-OSS-20B at _low_ reasoning effort is the strongest player (62.5% win rate)** — and it beats its own _high_-effort self head-to-head **11–5**. On this task, more reasoning made GPT-OSS *worse*, not better.
- **Qwen 3.5 9B is the fastest by ~7× and a middling player (46.9%)**, but the **riskiest**: it walked into the assassin in **half of its 32 games**.
- **The assassin decides these games.** **37 of 48 games (77%) ended with a team detonating the assassin**, not with anyone finding all their agents. Ranking ≈ inverse of assassin-detonation rate.
- **Gemma-4-12B is not tournament-viable on this hardware**: it is an always-on reasoner that spends **~7,700 output tokens and ~4–5 minutes on a single spymaster clue**. It has no working effort knob (`reasoning_effort` and `enable_thinking:false` are both ignored). A small 4-game slice was run separately; see §5.
- **"Reasoning effort (low vs high)" only exists for GPT-OSS here.** Qwen 3.5 9B and Gemma 4 12B ignore the effort knob entirely, so the low/high axis is a GPT-OSS-only result.

## 1. What was run

| Config | Model | Params / quant | Effort knob | Games |
|---|---|---|---|--:|
| `gpt-oss-20b-low` | openai/gpt-oss-20b | 20B · MXFP4-Q8 | `reasoning_effort=low` | 32 |
| `gpt-oss-20b-high` | openai/gpt-oss-20b | 20B · MXFP4-Q8 | `reasoning_effort=high` | 32 |
| `qwen3.5-9b` | qwen/qwen3.5-9b | 9B · MLX-4bit | none honored | 32 |
| `gemma-4-12b` | google/gemma-4-12b | 12B · GGUF-Q4_K_M | none honored | 4 (slice) |

Main tournament = the 3 fast configs, **round-robin, 8 boards × 2 orientations = 48 games**. Orientation-swap cancels the first-move (9-vs-8) board advantage. Each config controls a whole team (spymaster + operative). Same fixed 10-board set the repo ships. Concurrency 2.

**All 48 games were clean: 0 errored, 0 undecided, 0 API failures.** The harness reuses the app's real `GameEngine`, prompts, and agents, so every clue/guess was validated and applied through the shipped rules.

## 2. Standings (48-game round-robin)

| Rank | Config | Win rate | W–L | Assassin self-detonations | Forfeited turns | Avg turns/game |
|---|---|--:|:--:|--:|--:|--:|
| 1 | **gpt-oss-20b · low** | **62.5%** | 20–12 | 8 / 32 | 19 | 10.0 |
| 2 | qwen3.5-9b | 46.9% | 15–17 | **16 / 32** | 19 | 10.1 |
| 3 | gpt-oss-20b · high | 40.6% | 13–19 | 13 / 32 | 27 | 10.5 |

Head-to-head (row beat column, out of 16 games each):

| | vs qwen | vs oss-low | vs oss-high |
|---|--:|--:|--:|
| **gpt-oss-low** | 9–7 | – | **11–5** |
| **qwen** | – | 7–9 | 8–8 |
| **gpt-oss-high** | 8–8 | 5–11 | – |

> Statistical note: 32 games/config and 16 games/pairing. The low-vs-high 11–5 split is directional (binomial two-sided p≈0.10), not iron-clad. Treat gaps under ~10 points as ties.

## 3. Run time & token use (the "how expensive" answer)

**Model time** = cumulative wall-clock spent *inside* model calls for that config, summed across the two concurrent games — a measure of the model's own speed, independent of how many games ran in parallel. Wall-clock for the whole 48-game run was **2h 19m**.

| Config | API calls | Input tok | Output tok | Model time | Sec / call | Out tok / call |
|---|--:|--:|--:|--:|--:|--:|
| qwen3.5-9b | 391 | 406,862 | 43,013 | **17m 11s** | **2.6 s** | 110 |
| gpt-oss-20b · low | 413 | 441,935 | 25,113 | 2h 06m | 18.4 s | 61 |
| gpt-oss-20b · high | 459 | 496,307 | 31,700 | 2h 14m | 17.6 s | 69 |

- **Qwen is ~7× faster per call** (2.6 s vs ~18 s). Its reasoning is bounded and lands in a few hundred tokens; GPT-OSS spends most of each call in its hidden Harmony "analysis" channel (which is why its *counted* output tokens are low yet its wall-time is high).
- **GPT-OSS high vs low costs almost the same wall-time** (2h14m vs 2h06m) — the effort knob barely moved GPT-OSS's speed, but it *did* move its quality, downward (§4).
- Dollar cost is **$0** for every config (local inference). The value of this table is the **latency/throughput** profile, which is the real cost of running these locally.

## 4. Why these results — mechanisms

**(a) The assassin is the whole game.** 37/48 games (77%) ended on an assassin detonation; only 11 ended by a team finding all its agents. The standings are essentially a ranking of *assassin avoidance*: oss-low detonated 8×, oss-high 13×, qwen 16×. Whoever keeps their operative out of the assassin wins.

**(b) Why more reasoning made GPT-OSS worse.** At *high* effort GPT-OSS gave **bolder clues** (avg clue count 3.9 vs 3.7 at low) and forfeited **more** turns (27 vs 19). Bigger clues ask the operative to guess more words per turn, and each extra guess is another chance to hit the assassin — so the extra deliberation converted into *risk*, not accuracy (guess accuracy was flat: 54.9% vs 55.1%). High effort also produced more rejected outputs, partly a real effect and partly an engine artifact (§6). Net: low effort's tighter, safer play beat high effort's ambition **11–5**.

**(c) Why Qwen is fast but reckless.** Qwen guessed **1.58 words per clue — the most aggressive operative** (vs ~1.2 for GPT-OSS) — and kept guessing into danger, detonating the assassin in half its games. Its clue discipline is also the weakest: 96 of its rejected outputs were *offering a word already on the board as the clue* (see §6) — a sign of shallow board tracking rather than formatting failure.

**(d) Illustrative failures** (verbatim from traces):
- `gpt-oss-low` spymaster clue **"STEM" 7** → operative reasoned _"safest STEM-related words are NEEDLE, IRON, PASTE…"_ and hit the **NEEDLE** assassin. Over-broad clue, over-eager guessing.
- `qwen` clue **"CITY" 3** → _"AZTEC, INDIA, and LONDON are all proper names of cities"_ → guessed **LONDON**, the assassin.
- `gpt-oss-low` clue **"STICK" 1** → _"'Stick' most directly evokes 'carrot' (carrot-stick)"_ → guessed the **CARROT** assassin. The spymaster pointed straight at it.

**(e) Going first was a slight disadvantage.** With board effects cancelled by orientation-swap, the starting team went **20–28**. With assassin-prone models, the team that acts more often detonates more often.

## 5. Gemma-4-12B — measured, not tournament-viable

Gemma-4-12B is a heavy always-on reasoner. On the real Codenames spymaster prompt it produced **~23,000 characters of chain-of-thought and ~7,700 output tokens for a single clue, taking ~4–5 minutes** — even alone on the GPU. Neither `reasoning_effort` nor `chat_template_kwargs.enable_thinking:false` reduced this (both are ignored by the GGUF build in LM Studio). A 4k-token cap makes it truncate mid-thought and return nothing; it needs ~8k.

Consequence: a single Gemma game is ~40–50 min and a full round-robin would be **8–12+ hours**. A **reduced 4-game slice** (Gemma vs Qwen and vs GPT-OSS-low, 1 board × 2 orientations, `@tok8000`, concurrency 1) was run separately to get a directional read.

**Gemma slice results (4 games, 1 board × 2 orientations, directional only):**

| Matchup | Result |
|---|---|
| Gemma vs Qwen | Gemma won (found all agents) |
| Qwen vs Gemma | Qwen won (found all agents) |
| Gemma vs GPT-OSS-low | Gemma won (opponent hit assassin) |
| GPT-OSS-low vs Gemma | **aborted** — a Gemma clue exceeded the 300 s HTTP timeout |

- Gemma went **2–1 in the three decisive games**, beating both Qwen and GPT-OSS-low once. With N=4 this is anecdotal, not a ranking.
- **Gemma had 0 assassin self-detonations** in its games — the only config that never walked into the assassin. Its heavy deliberation may genuinely help the risk-avoidance that decides these games, even as it makes it impractical. Worth a larger, patient run to confirm.
- **Speed, confirmed on the real harness:** Gemma averaged **168 s per model call** (~2.8 min, mixing slow clues with faster guesses) — **~65× Qwen's 2.6 s**. One clue exceeded even the 300 s provider timeout and killed a game outright. That timeout-abort is itself the cleanest statement of the finding.

The durable Gemma finding is the **speed**: on this hardware Gemma-4-12B cannot support a statistically meaningful tournament in a practical window, and occasionally exceeds a 5-minute per-call timeout.

## 6. Data-quality controls (why the numbers are trustworthy)

Not every rejected output is a model mistake. Two categories were separated:

| Config | Total rejected | **Engine garble** (not the model) | **Genuine rule-breaks** | Genuine rate |
|---|--:|--:|--:|--:|
| gpt-oss-20b · high | 170 | 104 | 66 | 13.6% |
| gpt-oss-20b · low | 128 | 64 | 64 | 14.8% |
| qwen3.5-9b | 103 | **0** | 103 | 25.1% |

- **Engine garble** = LM Studio's schema-constrained decoder colliding with GPT-OSS's Harmony control tokens and substituting runs of `?`/`…` into the JSON (`word:"?"`, `"???"`) — a documented `llama.cpp`/LM Studio bug (lmstudio-bug-tracker#1555), **not a reasoning failure**. Counting these against GPT-OSS would defame it, so they're isolated. Qwen has **zero** — schema decoding is clean for it.
- **The standings' raw "invalid %"** (31/26/37%) therefore *over-states* GPT-OSS's error rate. On **genuine** rule-discipline, **Qwen is actually the worst** (25% vs ~14%), almost entirely from offering board words as clues.
- GPT-OSS was **kept on schema-constrained decoding for both efforts** rather than switched to `@noschema`, because without the schema GPT-OSS at high effort *never terminates* (it ran 16k tokens of reasoning and never emitted an answer). Keeping the schema is what forces a landing; the small garble cost is disclosed here rather than hidden.
- Every rejected output was **verified to carry a real answer** (0 empty-answer records after a harness fix; see §7), so "invalid" always means a real, inspectable clue/guess — never a logging gap.

## 7. Harness fixes made for this run

Four eval-harness defects were found and fixed while validating the pipeline (all covered by unit tests):

1. **Per-config latency tracking** added (Anthropic + OpenAI providers) so run time / tokens-per-second can be reported per model — the whole of §3.
2. **Answer stranded in the reasoning channel.** Qwen leaves `content` empty and files its JSON answer under `reasoning_content`; the provider now promotes it, so traces and invalid-output records show the real answer instead of an empty string. (Play was already correct; only reporting was affected.)
3. **Retry-escalation runaway.** The agents escalate their token ask on each repair retry (4k→6k→8k); for a verbose local model that *fills* whatever budget it's given, this hung runs. The provider now **clamps the ask to the config ceiling**, and a new `@tok<N>` spec sets that ceiling per config.
4. **`max_tokens` is a verbosity target, not just a ceiling, for chatty models** — Gemma drew 288 output tokens at a 4k cap and 1,281 at 8k. Documented; the local `max_tokens` is held uniform so the answer budget is never a hidden confound between models.

## 8. Recommendations

- **For local Codenames play, run GPT-OSS-20B at _low_ effort.** It's the strongest and safest here; don't pay for high effort — it plays worse.
- **If latency matters more than win rate, Qwen 3.5 9B** is ~7× faster at a ~16-point win-rate cost, but tune it to be less assassin-happy (cap guesses-per-clue).
- **Don't use Gemma-4-12B for latency-sensitive local play** on comparable hardware; budget ~5 min/move.
- **Biggest available quality lever for all three: assassin avoidance.** A prompt or decoding change that makes operatives stop guessing earlier would move win rates more than any model swap — 77% of losses come from the assassin.
