# Reinforcement-learning plan — improving Codenames AI play

A plan for using RL (and RL-adjacent methods) to raise win rate, cut assassin
walk-ins, and improve clue/guess quality — grounded in this repo's existing
game core and eval harness.

## Why Codenames is an unusually good RL environment

- **Verifiable, programmatic reward.** `GameEngine` knows every card's identity,
  so every clue and guess is scored automatically — no human labels, no learned
  reward model (this is RL with *verifiable* rewards, RLVR).
- **Unlimited cheap self-play.** Two agents + the engine generate trajectories at
  will. `eval/bin/run_eval.dart` is already a rollout engine.
- **A fixed held-out benchmark.** `eval/boards.json` is a frozen board set — a
  stable yardstick to measure improvement (and catch regressions) each iteration.
- **Trajectories are already logged.** `traces.jsonl` captures
  (prompt, thinking, action, tokens) per call and `results.json` captures
  per-turn outcomes. Adding a per-step *reward* label is a small delta.

## The learning problem

Two policies:
- **Spymaster** `π_s`: board (with the key) → one clue word + count.
- **Operative** `π_o`: clue + visible board → ordered list of guesses.

They are **cooperative within a team** (they need shared "theory of mind") and
**adversarial across teams**. Clue legality is enforced by the engine, so a
policy cannot reward-hack via illegal moves.

## Reward design

Dense per-step (good credit assignment) blended with a terminal outcome:

- **Operative guess:** own agent `+1`; bystander `-1` (turn ends); opponent
  agent `-2`; assassin `-10` (game lost).
- **Spymaster clue:** scored by **rolling out the operative** — hand the clue to
  `π_o`, apply the guesses, sum that turn's operative reward; add a small
  *efficiency* bonus (agents revealed per turn) and a penalty for any nonzero
  probability mass the rollout puts on the assassin/opponent. This one-step
  simulator lookahead is what makes the spymaster's reward well-defined.
- **Terminal:** `+W` win / `-W` loss, discounted (`γ`) back over the team's turns.

**Shaping priorities** (from the current eval): assassin avoidance — ~37% of
Haiku games end on the assassin — and coverage efficiency (win in fewer turns).

**Guardrails against degenerate policies:** reward *wins* and *efficiency*, not
just safety, or the model learns to stall with weak "safe 1" clues; legality is
already enforced by the engine.

## The constraint that picks the method

Anthropic API models (Haiku/Sonnet/Opus) are **closed-weight** — you cannot run
gradient RL on them. So the plan has two tracks:

- **Track A (no weight updates)** works with *any* model, including the Anthropic
  ones you're evaluating. Start here.
- **Track B (weight-update RL)** targets **open-weight** models (Llama/Qwen/…)
  served through the existing `OpenAiCompatibleProvider` (vLLM/Ollama). Use the
  Anthropic models as strong opponents and as baselines/graders.

## Track A — "RL without training" (works on the Anthropic models today)

1. **Inference-time search (test-time RL).** Per turn, sample N clues (or guess
   sets), score each with the engine reward via an operative rollout, act with
   the best (best-of-N / MCTS-lite). Immediate win-rate gain for extra tokens,
   no training. The eval already measures the payoff.
2. **Prompt-as-policy optimization.** Treat the prompt (`lib/ai/prompts.dart`) as
   the parameters and the eval's win-rate / assassin-rate as the reward;
   optimize with an evolutionary / bandit search over prompt variants
   (DSPy-GEPA-style). This is literally "RL over prompts" and feeds directly into
   the prompt-improvement PR.
3. **Verbal RL / Reflexion memory.** After losses, have the model write a short
   "lesson" (e.g., "clues near CARROT risk the assassin on this board") and
   retrieve relevant lessons into later prompts. Cheap, online, no training.

## Track B — weight-update RL on open-weight models

Pipeline, reusing this repo's infra:

- **Rollout engine:** extend `run_eval` to emit per-step RL records (state,
  action, reward, return) — essentially annotate `traces.jsonl` with rewards.
- **Trainee:** an open-weight model behind `OpenAiCompatibleProvider` (vLLM).
  **Opponents:** fixed baselines + a *league* of past checkpoints (self-play) to
  prevent overfitting/collapse.

Phased:

- **Phase 0 — instrument reward + trajectories** (small change in this repo).
- **Phase 1 — baselines** on the fixed board set (win rate, assassin rate,
  agents/turn).
- **Phase 2 — Rejection-sampling SFT / Expert Iteration (STaR).** Best-of-N per
  turn scored by the engine (operative) or the operative rollout (spymaster);
  SFT on the winners; iterate. Most stable, biggest early ROI (esp. assassin
  avoidance).
- **Phase 3 — DPO from score-ranked pairs** (better clue ≻ worse clue). No reward
  model needed since scores are programmatic; cheaper/stabler than PPO.
- **Phase 4 — Online policy gradient: GRPO or PPO.** GRPO fits naturally — sample
  a *group* of clues per state, advantage = reward − group mean — using the
  simulator reward.
- **Phase 5 — Multi-agent self-play league.** Co-train `π_s` and `π_o`, rotate
  opponents from a checkpoint pool; measure Elo across the config matrix with the
  existing head-to-head machinery.

**Train order:** operative first (immediate, well-defined reward), then spymaster
against the improved operative, then joint self-play.

## Sequencing recommendation

1. **Track A now** — best-of-N + prompt optimization give quick, low-risk wins on
   the models you already use and directly inform the prompt PR.
2. **Stand up Track B** on one open-weight model (operative first) when you want
   gains beyond prompting.
3. Use `eval/boards.json` + the head-to-head report as the fixed benchmark and
   Elo/regression guard between iterations.

## What to build in this repo (small deltas)

- **Reward module:** a pure function over `GameEngine` outcomes (per-step +
  terminal), mirroring the engine's existing authority.
- **Trajectory export:** add rewards/returns to `traces.jsonl` (or a new
  `trajectories.jsonl`).
- **Best-of-N agents** (Track A #1): wrap the existing `SpymasterAgent` /
  `OperativeAgent` with a sampler + engine scorer.
- **Trainee wiring:** an open-weight endpoint via `OpenAiCompatibleProvider`
  (already supported).
- **Prompt-search harness** (Track A #2): mutate prompts, run the eval as the
  fitness function, keep winners.
