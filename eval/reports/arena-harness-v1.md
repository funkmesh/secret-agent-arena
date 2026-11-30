# Arena harness v1 — what the recorded games say the frozen harness needs

*2026-09-20. An analysis of existing results, not a new eval run. No API spend.*

## TL;DR

Secret Agent Arena ratings are only comparable while the harness under them is
constant, so v1 has to be robust enough not to need tweaking. Before freezing
it I went through every recorded game to find out what actually breaks.

- **The prompt's output contract is not the problem.** Across the 194
  frontier-model turns recorded since invalid-output accounting existed, there
  were **0** invalid outputs.
- **Hosted models lose turns to infrastructure and settings, not formatting**:
  83 of the 87 turns Anthropic models lost were a spend cap, dropped
  connections, or a token ceiling that was too low.
- So v1 keeps the proven strategy wording **verbatim** and changes only what
  the evidence (or an adversarial review against the engine) supports, plus
  uniform request policies across providers. The full list is under
  [Decisions](#decisions-for-harness-v1).
- **Not yet validated by live play.** See [Caveats](#caveats).

## What was analysed

Every `results.json` under two local worktrees' `eval/results/`
(`codenames-ai-eval-runs-c41393`, `happy-bardeen-9d0575`). Two of the 13 result
sets were `--dry-run` pipeline checks (a stub provider that returns nothing, so
every turn "fails") and are **excluded**. That leaves 11 live result sets:
**273 games, 1,673 turns, 1,514 clues**, spanning Haiku 4.5, Sonnet/Opus 4.x,
Sonnet 5, Opus 5, Fable 5.1, and local Gemma / Qwen / GPT-OSS.

## Findings

### 1. Where turns were actually lost

Failed turns in live games, by who was playing:

| Failure | Anthropic | Local | Kind |
|---|---:|---:|---|
| Workspace spend cap reached (HTTP 429) | 69 | 0 | infrastructure |
| Resubmitted a clue that was just rejected (`"???"`, `""`, board words) | 0 | 40 | model output |
| Illegal clue on the final attempt | 2 | 21 | model output |
| No / unparseable JSON | 0 | 18 | model output |
| No valid board words among the guesses | 2 | 13 | model output |
| Connection reset / 5-minute timeout | 8 | 1 | infrastructure (since fixed by streaming, PR #25) |
| `max_tokens (64000)` hit with no output | 6 | 0 | **settings** |

Of the 87 turns Anthropic models lost, **83 were infrastructure or settings**.
The other 4 were genuine rule slips from the Haiku-era runs (for example the
clue `veterinary` with `VET` on the board) — 4 in 651 turns. In the September
frontier runs (Opus 5, Sonnet 5, Fable 5.1), recorded with full invalid-output
accounting, the count of invalid outputs is **zero in 194 turns**.

Output failures are overwhelmingly a small-local-model phenomenon (92 of 96).

### 2. The token ceiling voided real games

Sonnet 5 at `max` effort ran out of a 64k ceiling while still thinking on 6 of
44 calls. The provider raises that as an `LlmException`, the agent layer files
every `LlmException` as an **API** error, and the runner ends the game on any
API error — so 6 of 10 games were voided and the run was unusable.

Running out of budget is the *config's* failure, not an outage. Treating it as
a forfeited turn (the game continues and is rated) is both fairer and more
robust. **That reclassification is scheduled for the next PR**, with the
runner's outcome rules.

### 3. The "0" and "unlimited" clue numbers are an escape hatch, not a strategy

| Clue number | Uses in 1,514 clues |
|---|---:|
| `-1` (unlimited) | **0** |
| `0` (zero) | 8 |

All 8 zero-clues came from small local models, and every one used it to
*refuse*: the clue words were `NOCLUE`, `UNSAFE`, `REJECT`, `none`, `VOID`
(7 of 8 then produced no guesses — a wasted turn). No frontier model used
either convention (max number given: 4).

There was also a hidden asymmetry: the structured-output schema capped the
number at 0–9, so schema-constrained providers could not express `-1` while
prompt-only providers (Anthropic) could.

### 4. Small local models inflate the number

Mean clue number: frontier models 2.3 (max 4); local models 3.1–4.1 (max 9 —
claiming one word links all nine agents, 23 times). This is capability, not
format, and the game already punishes it. No action.

## Decisions for harness v1

| Decision | Evidence |
|---|---|
| Strategy wording kept **verbatim** | Finding 1. Also the Jul 17 four-variant experiment: rewrites did not reduce assassin losses and one significantly cut guess accuracy (p=0.02). |
| Game is **described, not named**; **both** roles get the rules in full; schema names renamed | Traces are public. Also removes reliance on a model's memory of one commercial game, evening the field for models with weaker priors on it. (The first draft gave the rules to the spymaster only — a review caught that the operative had lost the game's name and gained nothing.) |
| Clue number is a whole number **1–9**, **parsed strictly**, client-side, for every provider | Finding 3. Turns a refusal from a *legal move* into a visible forfeit (it cannot make refusing impossible), removes the cross-provider asymmetry, costs strong models nothing. Strict parsing matters: the app quietly reads a missing, `null` or garbled number as 1; here that is a rejected reply with a repair turn. |
| **No server-side schema**, for any provider | Survey of 18 provider APIs: `json_object`-only at some labs, schema mode incompatible with streaming at one host, disables reasoning output at another, "may return invalid JSON" in thinking mode at a fourth. Prompted JSON + client validation + repair retry is the only contract available everywhere — and the only one Anthropic models have ever run under. |
| **No temperature**, for any provider | Rejected (HTTP 400) by several current reasoning models, ignored by others. |
| 3 attempts per action; 40-turn cap, after which the game is a draw | Attempts unchanged from the existing runner (and now exact — a second bad *number* on the same word no longer trips the resubmitted-clue guard early). The turn cap and the draw rule are **policy declared here and wired into the runner in the next PR**; today's `playGame` still defaults to 60 turns and marks an undecided game as errored. |
| Operative is told it **must reveal at least one word**; an empty list gets its own rejection | The engine has always required a guess, but the app prompt only says to stop when unsure. A review demonstrated the consequence: `{"guesses":[]}` burned all 3 attempts and forfeited the turn, with a repair message naming no rule. Possibly the cause of the 2 Anthropic guess rejections in Finding 1. |
| **Max output tokens come from the team's config** and are applied to every call | Finding 2. The app's agents request an escalating 4k/6k/8k ladder per attempt; some providers honour it and some ignore it, so play would differ by provider under one fingerprint. |
| The repair turn and every agent-generated rejection reason are **frozen copies** in the arena prompt set | They are model-facing text. Left in `lib/ai/agents.dart`, an app edit would change what rated models see without moving the fingerprint. Engine word-rule messages are pinned by a golden test instead. |
| The situation label no longer contradicts itself | The app says "BEHIND or tied" on one branch and "AHEAD or even" on the other; a tie always took the second. |

Enforcement: `test/arena_harness_test.dart` pins a SHA-256 fingerprint of the
rendered prompts, schemas and policy, plus behavioural tests for what the
fingerprint cannot see (attempt count, the 1–9 rule, and that the schema and
temperature really are withheld — `HarnessPolicyProvider`).

## Caveats

- **The v1 wording has not been played yet.** Everything above argues from
  games played under the *app* prompt. The strategy text is untouched, but the
  operative prompt did gain a rules paragraph and an explicit must-guess rule,
  so "no regression" is an expectation, not a measurement, until a live A/B
  runs. That needs the arena runner (next PR); the cheapest meaningful check is
  ~10 Haiku-tier games (≈ $1–2) against the same boards under both wordings.
- **Some play-affecting logic is still pinned by nothing.** The fingerprint
  covers every piece of model-facing *text*, and golden tests cover the engine's
  rejection messages, attempt counts and number parsing. Not pinned: the JSON
  extraction heuristics (`Prompts.extractJson`), the engine's word-stemming
  rule, and the runner's consecutive-forfeit limit. Their outputs are validated
  downstream, so drift would show up as behaviour rather than silently — but it
  is a known gap, and the runner's constants get pinned with the runner.
- **Withholding the schema may make small local models unrankable.** A previous
  run found GPT-OSS at high effort never terminated without a schema. The
  arena's uniform contract is designed around hosted APIs; local models may
  need to be listed as unranked.
- **The Haiku "zero invalid outputs" is unmeasured.** Those runs (Jun 30, Jul 4)
  predate invalid-output accounting (Jul 13), so a silently repaired reply
  would not have been counted. What they do show is 4 turns lost in 651.
- **The 13 local guess rejections could not be inspected** — that run's
  `traces.jsonl` was not written (the known local-background-task issue). They
  are attributed to GPT-OSS's known token-garbling under schema decoding. For
  comparison, Haiku hit the same failure twice in 651 turns and the September
  frontier runs never did.
- The provider survey was compiled from vendor docs on 2026-09-20 and several
  entries are unverified; each is re-checked as its provider is implemented.
