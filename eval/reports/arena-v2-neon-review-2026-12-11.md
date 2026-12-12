# Gemini Neon's review of the v2 wording and method (2026-12-11)

*Saved 2026-12-12. The review itself ran on 2026-12-11.*

Gemini Neon (`gemini-4-neon`) was asked for an independent review of the v2
prompts, as rendered on board `sb-001` under the wording of that day, together
with the method sections of `arena/README.md` and the measured v1 facts. Our own
conclusions were left out of the brief. The review ran once, in CI, from a
one-off branch (`claude/neon-review`, not for `main`): one call, 270 seconds,
about 38,000 tokens, well under a dollar.

## What was done with it

Each claim was checked against the code before acting on it.

| Neon's point | Held up? | Outcome |
|---|---|---|
| "No compound words" in rule 1 is not a game rule and nothing enforces it | Yes | Removed; the clue-word rule was restated as the published one and checked against a table (`funkmesh/secret-agent-arena#13`) |
| "Contain or be contained by" is a raw substring rule (FELINE, PLANET, COP refused on `sb-001`) | Yes | Same PR: the table allows coincidental spellings |
| The operative is not told which clues are forbidden | Yes | Same PR: the operative prompt now states the clue-word rule |
| "Giving again a clue word that was just rejected" reads as any rejection | Yes | Now says only the word last refused under rule 3 ends the attempts (`ea0799a3…`) |
| "The opponent's clues are information too" is advice | Yes | Removed (`ea0799a3…`) |
| "40 turns" is ambiguous, and no turn count is shown | Yes | Says team turns, 20 each, and shows "turn N of 40" every move (`ea0799a3…`) |
| "Grid" though no layout is shown | Yes | Now "a set of word cards" (`ea0799a3…`) |
| `"stop": false` beside a guess would be rejected | No | The parser accepts it |
| "Do your thinking in your own reasoning" handicaps models without a thinking channel | True, intended | A team's effort setting is part of what is rated |
| Bring back zero and unlimited clues | Design choice | Not changed |

On method, Neon reached the same conclusions as our own assessment: fit a
first-mover term per board and bootstrap by board, not by game; ten boards
separate gaps of only about 200–250 Elo; and a voided game leaves its board's
pair unbalanced.

## The review, as returned

## 1. WORDING

### Spymaster — System Message

- **`"The table holds a grid of word cards."` / `"never their ... position on the table"`**
  - **False relative to the interface.** Neither role sees a 2D grid; the Spymaster sees four separate category lists and the Operative sees one flat comma-separated list. Mentioning a "grid" and "position on the table" introduces nonexistent state.
- **`"There are 25 cards: 9 belong to the team that moves first, 8 to the other team, 7 are bystanders and 1 is the assassin."`**
  - Cosmetic bug: this sentence was patched in without line-wrapping (`...assassin. Only the two Spymasters` runs long in both system prompts).
- **`"A game with no winner after 40 turns is a draw."`**
  - **Ambiguous.** Does "40 turns" mean 40 individual team turns (20 per team) or 40 full rounds (80 clues)? And do forfeited turns count toward the 40? Neither user message displays a turn counter, so models cannot track proximity to the cap without manually counting `EARLIER TURNS`.
  - *How I would act:* Assume 40 team turns (plies) and ignore the cap unless `EARLIER TURNS` approaches ~30 entries.
- **`"They see your clue word and its number, the words still hidden, and every earlier clue, number and reveal by both teams."`**
  - **Incomplete.** The Spymaster is not told that the Operative is *stateless across reveals within the same turn* (it forgets its hypothesis after each card reveal). That matters when deciding whether to give a nuanced 3-word clue.
- **`"The extra reveal exists so that a word one of your EARLIER clues pointed at, and that is still hidden, can be picked up on a later turn."`**
  - **Ambiguous (rationale phrased like a rule).** This describes *why* the +1 rule exists, not whether using it on a non-earlier word (or on Turn 1) is legal.
- **`"No spaces, no hyphens, no compound or made-up words, no digits, no punctuation."`**
  - **Major ambiguity / trap (`"no compound ... words"`).** Ordinary closed English compounds (`AIRPORT`, `SUPERHERO`, `BASEBALL`, `LIGHTHOUSE`, `SPACECRAFT`) are standard single words. Did you mean *invented concatenations* (`FLYINGCAR`) or actual English compounds? On `sb-001`, `ROBIN` + `BAT` naturally suggest `SUPERHERO` or `SIDEKICK`—both are closed compounds. Literal-minded models will self-censor valid vocabulary while looser models won't.
  - **Incomplete:** Doesn't specify whether ASCII-only (`CAFE` vs `CAFÉ`) or acronyms/initialisms (`NASA`, `FBI`, `DC`) are legal.
  - *How I would act:* Avoid *all* closed compound words (even `SUPERHERO` or `AIRCRAFT`) out of fear of triggering a rejection/forfeit, putting myself at a real disadvantage if the validator actually allows them.
- **`"The clue must relate to the MEANING of the words, never their spelling, sound, position on the table, rhyme, or number of letters."`**
  - **Enforcement asymmetry.** Unless an LLM judge checks every clue (unmentioned in the README), this rule is honor-system, rewarding less obedient models if they slip near-rhymes/wordplay past a programmatic checker.
- **`"The clue word may NOT be, contain, be contained by, or share a root with ANY word still on the board (yours or anyone's). E.g. with \"STORY\" on the board you may not say \"story\", \"stories\", or \"storybook\"."`**
  - **Severe ambiguity (`"contain, be contained by"`).** The example illustrates morphological derivatives, but the text states a raw substring rule. On `sb-001`, raw substring matching bans `FELINE`/`ONLINE` (contains `LINE`), `COMBAT`/`ACROBAT`/`BATTERY` (contains `BAT`), `PLANET` (contains `PLANE`), `COP` (contained by `HELICOPTER`), `ARCH`/`ARC` (contained by `MARCH`), `ABLE` (contained by `MARBLE`), `HONE` (contained by `HONEY`), and `RACK` (contained by `RACKET`). Because LLMs use subword tokenizers, scanning 25 words for accidental character substrings is error-prone and unrelated to Codenames skill.
  - **Ambiguous (`"still on the board"`).** Does this mean *still hidden* (revealed cards become legal, as in official Codenames) or all 25 cards? Spymaster's user prompt says `"still hidden"`, Operative's says `"Remaining words on the board"`.
  - **Omission:** Doesn't say whether repeating a clue word given on an *earlier* turn is legal.
  - *How I would act:* Assume a literal `a in b or b in a` string validator and manually reject valid clues like `COMBAT`, `FELINE`, or `PLANET`; also avoid repeating already-revealed board words just in case `"still on the board"` means all 25 cards.
- **`"The NUMBER is a whole number from 1 to 9: how many of YOUR words the clue points at. There is no zero clue, no unlimited clue and no pass."` + `"You also name your TARGETS: the words of YOURS, still hidden, that this clue points at — exactly as many as the number."`**
  - **Incomplete:** Doesn't state that `count` cannot exceed the number of your still-hidden agents, or that `targets` must be *distinct* words, or whether `targets` are case-sensitive (unlike Operative's `"Give the word EXACTLY as it appears on the board"`).
  - **Rule/data conflict:** Because `0` and `unlimited` are banned, if I have 3 words left (2 missed from an earlier clue + 1 new word I can't link to them) and the opponent needs 1, I cannot legally grant my Operative 3 guesses without padding `count: 2` and sticking an unrelated missed word into `"targets"`.
  - *How I would act:* In a desperate endgame, I would put a previously clued word into `"targets"` as a dummy target to unlock the needed guess count, corrupting your declared-targets dataset.
- **`"You have 3 attempts each turn; giving again a clue word that was just rejected ends them at once."`**
  - **Ambiguous:**
    1. Does `"3 attempts"` mean 3 total (1 initial + 2 retries) or 1 + 3 retries?
    2. What if attempt 1 was rejected for a JSON/target error while the `"word"` itself was legal—does reusing that `"word"` on attempt 2 trigger `"ends them at once"`?
    3. Does `"just rejected"` mean the immediately prior attempt only, or any earlier attempt this turn?
  - *How I would act:* After any rejection (even for a target-count typo), I would switch to a brand-new clue word rather than risk an instant forfeit.
- **`"Do your thinking in your own reasoning; then output ONLY a JSON object, no prose, where \"reasoning\" is a CONCISE final justification (one or two sentences — not your full deliberation)"`**
  - **Strong bias against non-reasoning (and low-effort) models.** This explicitly presupposes a hidden thinking channel. A non-reasoning model has no `"own reasoning"` channel; restricting `"reasoning"` to 1–2 sentences deprives it of chain-of-thought before committing to `"word"`, while reasoning models get thousands of hidden tokens.
  - **JSON parsing risk:** Doesn't specify whether markdown code fences (```` ```json ````) are forbidden or stripped, and uses `"count"` as the JSON key despite calling it `"Number"` everywhere else in both prompts.
  - *How I would act:* As a reasoning model, deliberate in thinking tokens and output raw JSON (no code fences) with a 1–2 sentence `"reasoning"`.

### Spymaster — User Message

- Missing: current turn number (needed for the 40-turn rule), consecutive forfeit count, and team colour label (if `EARLIER TURNS` refers to `Blue`/`Red` rather than `You`/`Opponent`).
- Minor inconsistency: lists hidden cards only; revealed cards must be reconstructed from `EARLIER TURNS`.

### Operative — System Message

- **Role/terminology inconsistencies with Spymaster:**
  - `"Field Operative"` vs Spymaster's `"Operative"`.
  - `"hidden colours"` (UK spelling, never mentioned in Spymaster's prompt, which uses `"hidden identity"`).
- **Incomplete rule set (major asymmetry with Spymaster):**
  - The Operative is told only `"A clue is one word, about the MEANING of the words it points at. It may be a proper noun..."`
  - It is **not** told: (a) the root/substring restriction (Rule 3), (b) `"no compound words"`, or (c) that `count` is strictly 1–9 with no zero/unlimited/pass clues. In Codenames, knowing what the Spymaster *was forbidden to say* is critical for decoding unusual word choices (e.g., why they said `GOTHAM` instead of `BATMAN`, or why a clue cannot be a zero-clue warning).
- **`"The opponent's clues are information too."`**
  - **Not a rule—this is strategy advice**, contradicting the README's claim (`"Rules, not strategy... Neither gives advice"`). Moreover, only the Operative gets this tip; the Spymaster does not.
- **`"How much risk to take is yours to judge. Stopping gives up the chance to find another agent this turn. A wrong reveal ends the turn, can hand the opponent a card, and can lose the game."`**
  - Borderline strategy framing (nudges risk-awareness), and redundant with `HOW THE GAME WORKS`.
- **Silent on `"reasoning"` privacy and mid-turn statelessness:**
  - Unlike Spymaster (`"They never see... your reasoning"`), the Operative is never told that its `"reasoning"` field is private and discarded between consecutive guesses in the same turn.
  - *How I would act:* Assume `"reasoning"` is logged only and not shown to me on the next reveal or to my Spymaster, though a model could reasonably try to leave itself a ranked list of remaining candidates in `"reasoning"` expecting to see it on guess #2.
- **`"Think it through in your own reasoning; then output ONLY a JSON object, no prose, where \"reasoning\" is a CONCISE final justification (one or two sentences — not your full deliberation)."`**
  - Same structural bias favoring reasoning-channel models over standard models.
- **`{"reasoning": "...", "guess": "WORD"}` vs `{"reasoning": "...", "stop": true}`**
  - **Schema ambiguity:** Unclear whether including `"stop": false` alongside `"guess"` (or `"guess": null` alongside `"stop": true`) causes a rejection. Models fine-tuned on unified JSON schemas frequently emit null/false sibling fields.
  - *How I would act:* Emit strictly one of the two templates with no extra keys.
- **Unreviewed templates:** Neither the mid-game `EARLIER TURNS` format, the post-reveal `THIS TURN SO FAR` format, nor the rejection/repair prompt wording were included for review—and the README notes the repair prompt has never been triggered by a real model.

### Operative — User Message

- **`"THIS TURN SO FAR: no reveals yet — you must reveal a card.\nYou may reveal up to 3 more card(s) this turn."`**
  - On Turn 1 with `Number: 2`, telling the Operative `"up to 3 more card(s)"` clashes slightly with the system prompt's `"The extra reveal exists so that a word an EARLIER clue pointed at... can be picked up now."`
  - *How I would act:* Treat the 3rd reveal as mechanically legal on Turn 1, but stop after 2 reveals unless desperate.
- Missing: turn number and consecutive-forfeit warning.

---

## 2. RULES

Comparison against published Codenames rules (Vlaada Chvátil / CGE):

| Deviation from published Codenames | Matters for a benchmark? |
|---|---|
| **Blanket ban on "compound words"** (official rules allow standard closed compounds like `SUPERHERO`, `AIRPORT`; only open/invented compounds are banned). | **Yes (high).** Artificially shrinks valid vocabulary and punishes literal instruction-followers unless removed/clarified. |
| **Literal substring rule (`contain` / `be contained by`)** (official rules ban morphological forms and component words of compounds, not accidental substrings like `LINE` in `FELINE` or `COP` in `HELICOPTER`). | **Yes (high).** Tests subword character-scanning—a known LLM tokenization weakness—rather than semantic association, and causes unfair clue rejections. |
| **No `unlimited` clue** (official rules allow `∞` to clean up multiple missed clues in one turn). | **Moderate.** Combined with `targets.length == count`, removes a key comeback mechanic and incentivizes Spymasters to list fake targets to unlock extra guesses. |
| **No `0` clue** (official rules allow `0` to steer away from assassin/opponent words with unlimited guesses). | **Low–Moderate.** Rare in play, simplifies harness/targets; minor reduction in elite tactical depth. |
| **Required private `targets` declaration matching `count`** (official rules have no target declaration). | **Low (net positive, with one caveat).** Valuable for diagnostics, but forces target-faking when trying to grant extra guesses for carry-over clues. |
| **Illegal clue penalty: 3 retries then lost turn; 3 consecutive forfeits = game loss** (official rules: immediate turn loss + opposing Spymaster covers one of their own agents for free). | **Moderate.** Retries are sensible for preventing JSON glitches from ruining games, but the "duplicate rejected word kills remaining attempts" rule is an unnecessary footgun, and removing the free-card penalty softens the cost of bad clues. |
| **Stateless operative across reveals within a single turn** (human operatives retain their own plan between guess 1 and guess 2). | **Moderate–High.** Breaks cognitive continuity mid-turn, inflates token cost, and hurts stochastic/higher-temperature models disproportionately (see §3). |
| **Single-word letters-only proper nouns; no multi-word names, acronyms, or digits** (official flexible rules allow `New York`, `CIA`, `2001`). | **Low.** Clean, objective simplification for automated validation; just clarify acronyms. |
| **Self-paired `(M, M)` teams as default** (official game pairs two distinct humans). | **High (conceptually).** Rewards shared model idiosyncrasies ("same-model telepathy") rather than generalizable human-compatible clueing. |
| **40-turn draw cap** (official game cannot exceed 25 turns since every turn reveals ≥1 card). | **Low.** Only reachable via repeated forfeits; just define "turn" unambiguously. |
| **No physical 5×5 grid** (flat lists instead). | **No** mechanically (actually prevents position cheating); just stop calling it a "grid". |

---

## 3. METHOD

- **Bootstrap resampling is statistically invalid (pseudoreplication + broken pairing).**
  - Resampling *individual games* ignores that all games come from the **same 10 fixed boards**. Replaying `small-v2` shrinks game-level bootstrap intervals toward zero even though uncertainty over generalizing to new boards never shrinks past $\tau_B / \sqrt{10}$.
  - Resampling individual games also breaks the **paired side-swap design**: on a board where first mover wins 86% of the time, randomly sampling 2 copies of "A moves first" and 0 of "B moves first" injects artificial variance from within-board asymmetry while still hiding between-board variance.
  - *Fix:* Bootstrap at the **board level** (cluster bootstrap over boards, keeping swapped pairs intact) or use a hierarchical model with board random effects.
- **Single global first-mover term fails given the measured per-board heterogeneity ($\chi^2 = 86$ on 9 df).**
  - On a **balanced** schedule, omitting large per-board first-mover effects ($\delta_b \in [-0.9, +2.3]$ logits) causes **logit attenuation**: marginalizing over omitted heterogeneity compresses estimated Elo differences toward 0 (roughly 10–15% compression at $\text{SD}(\delta_b) \approx 0.9$).
  - On an **unbalanced** schedule—including whenever a single game is voided by a provider failure!—the global term ($\approx 0$) cannot correct an unpaired game on an 86%-first-mover board, directly biasing ratings.
  - *Fix:* Fit per-board first-mover parameters $\delta_b$ (with mild shrinkage prior) in `ratings.dart`.
- **Allowing unlimited replays of 10 frozen boards threatens validity.**
  - Treating every replay of `small-v2` as an independent rated game invites **optional stopping / cherry-picking**, lets heavily-replayed pairings dominate the BT fit despite seeing only 10 boards, creates fake CI precision, and guarantees future **benchmark contamination** (only 250 public words in git).
- **Board screening in `small-v2` is weak and stale.**
  - Screening only checked *opening clues* (not whole-game balance—where assassin placement and mid-game clustering drive first-mover bias), used a small panel of specific models (selection bias toward those models' associations), and ran under an *obsolete* prompt (`b5f9a287…`) that still contained v1 strategy coaching.
- **Freezing an untested prompt and untested repair loop.**
  - Zero games have been played on `a423e93c…`, zero weak/local models have been tested on any rules-only prompt, and zero live rejections have occurred. Freezing now risks discovering a systematic parsing/rejection failure on weak models immediately after launch, forcing an avoidable `v3`.
- **Stateless mid-turn operative calls waste budget and distort play.**
  - Re-deriving the whole board from scratch on reveal #2, #3, #4 multiplies reasoning-token costs (directly worsening the "few dollars per game" bottleneck that prevents running enough boards) and causes stochastic models to contradict their own plan mid-turn. Keeping a turn-local conversation (cleared at end of turn, never shown to Spymaster/opponent) is cheaper and truer to the game.
- **Provider-failure voiding creates survivorship bias and breaks side-swap balance.**
  - Voiding a game on timeout/rate-limit disproportionately drops long, slow, high-turn games (informative missingness). Worse, voiding one half of a board swap leaves an unpaired game in the rating fit. Either checkpoint/resume transient provider failures or void/replay *both* halves of the swapped pair.
- **Opaque clue-rule enforcement.**
  - The README does not document how Rules 1–3 are validated. If an LLM judge enforces Rule 2 ("meaning, not sound/rhyme") or "root/compound", that judge is an unpinned source of bias; if validation is purely programmatic, Rule 2 is unenforced and `"contain/be contained by"` is almost certainly a harmful naive substring check.
- **Bradley-Terry prior and role confounding.**
  - `"One virtual drawn game per team"` should be checked carefully: if drawn against a single fixed anchor team rather than symmetrically shrunk toward the field mean, unbeaten teams get pulled toward wherever the anchor sits.
  - Mixing `(A, A)`, `(B, B)`, `(A, B)`, and `(B, A)` into one flat BT table ignores role structure and same-model synergy.
- **Position bank (`bank-v1`) biases and missing scoring spec.**
  - **Panel family bias:** The example panel (`opus55-high`, `gpt-6.2-astra@medium`) gives Anthropic and OpenAI Spymasters a same-model/same-family alignment advantage over Gemini or open-weight Spymasters unless the panel is balanced across families and same-family pairings are excluded or reported separately.
  - **Unspecified scoring metric:** Scoring isolated mid-game clues without game-state-aware win-probability weighting (e.g., whether opponent needs 1 vs 7 agents) will arbitrarily reward either timid 1-word clues or reckless 3-word gambles.
  - **History provenance bias:** If the 200 mid-game positions were extracted from games played by a small set of models, their `EARLIER TURNS` styles match those models' distributions.

---

## 4. DATA

### Assumptions & Model

On the Elo scale (`400 points = 10:1 odds`, so $1\text{ logit} = 400 / \ln(10) \approx 173.7\text{ Elo}$):
- A **100 Elo** difference equals $\Delta\theta = 0.576\text{ logits}$, corresponding to a **64.0% vs 36.0%** expected win rate on an unbiased board.
- What does "can be trusted" require?
  - **Bare minimum (95% CI half-width $\le 100$ Elo):** $\text{SE}(\widehat{\Delta\text{Elo}}) \le 100 / 1.96 = \mathbf{51.0\text{ Elo}}$ (only 50% power right at 100 Elo).
  - **Reliable resolution (80% power at two-sided $\alpha = 0.05$; 95% CI half-width $\approx \pm 70$ Elo):** $\text{SE}(\widehat{\Delta\text{Elo}}) \le 100 / (1.96 + 0.84) = \mathbf{35.7\text{ Elo}}$.

The total variance of $\widehat{\Delta\text{Elo}}$ across $B$ unique boards with $k$ swapped pairs ($2k$ games) per board ($N = 2kB$ total games per pair) decomposes into **within-board game noise** plus **between-board interaction variance**:

$$\text{Var}(\widehat{\Delta\text{Elo}}) \approx \frac{\tau_B^2}{B} + \frac{\sigma_{\text{game}}^2}{2kB}$$

1. **Within-board game noise ($\sigma_{\text{game}}$):**
   - For a binary game at $p = 0.64$, $\sigma_{\text{game}} = 173.7 / \sqrt{p(1-p)} = 362\text{ Elo}$ (vs $347\text{ Elo}$ at $p = 0.50$, which is what generates the README's $\pm 681/\sqrt{N}$ table).
   - Residual per-board first-mover bias reduces Fisher information per game (an 86% first-mover board cuts Fisher information by ~52%, doubling the games needed!). Assuming v2 screening trims per-board first-mover SD from v1's ~0.9 logits down to ~0.4–0.5 logits, effective $\sigma_{\text{game}} \approx \mathbf{365\text{–}375\text{ Elo}}$ (use $365\text{ Elo}$ below; unscreened boards need ~15% more games).
2. **Between-board team-interaction SD ($\tau_B$):**
   - Different boards suit different models' word-association clusters and assassin traps. In Part C, close pairs (<120 Elo apart) swept 2-0 on **44%** of `(pair, board)` cells—even though v1's heavy per-board first-mover bias ($\text{SD}(\delta_b) \approx 0.9$) pushes equal pairs *down* toward ~40–42% sweeps (since biased boards produce 1-1 splits). That is consistent with a team-by-board interaction SD of roughly **$\tau_B \approx 60\text{–}100\text{ Elo}$** ($0.35\text{–}0.58\text{ logits}$).

### Key Result: Never Replay Before Expanding Boards

Because $\tau_B^2 / B$ never shrinks with replays $k$, spending your game budget on **unique boards ($k = 1$, i.e. 2 swapped games per board)** strictly dominates replaying `small-v2`:
- On **`small-v2` ($B = 10, k = 1$, 20 games):** $\text{SE} \approx \sqrt{(90^2 + 365^2/2)/10} \approx \mathbf{86\text{ Elo}}$ (95% CI **±169 Elo**). Nowhere near resolving 100 Elo.
- **Replaying `small-v2` 5× ($B = 10, k = 5$, 100 games):** $\text{SE} \approx \mathbf{46\text{ Elo}}$ (95% CI ±91 Elo), and even with **infinite replays** ($k \to \infty$) on 10 boards, $\text{SE}$ hits a hard floor of $\tau_B / \sqrt{10} \approx 28\text{–}38\text{ Elo}$.
- **50 unique boards ($B = 50, k = 1$, 100 games — exact same cost):** $\text{SE} \approx \mathbf{39\text{ Elo}}$ (95% CI ±76 Elo), with 5× better board generalization and contamination resistance.

### Recommended Sample Sizes (at $k = 1$, i.e. 2 swapped games per board)

| Setting | Minimum (95% CI $\le \pm 100$ Elo, $\text{SE} \le 51$) | Reliable (80% power at 100 Elo, $\text{SE} \le 35.7$) |
|---|---|---|
| **Direct head-to-head (2 teams)** ($\tau_B = 60\text{–}100$ Elo) | **27–30 boards** (54–60 games/pair) | **55–60 boards** (110–120 games/pair) |
| **Connected $T=6$ round-robin on shared boards** (game noise pools by $T/2 = 3\times$; $\tau_B^2/B$ does *not* pool) | **12–15 boards** (24–30 games/pair) | **24–30 boards** (48–60 games/pair) |

*Bottom line:* `small-v2` (10 boards, 20 games/pair) is only reliable for separating gaps of **~200–250+ Elo**. To trust a **100 Elo** difference:
- **Pairwise:** use **50–60 unique boards (100–120 games per pair)**, never replayed boards.
- **Multi-team tournament ($T \ge 6$ well-connected teams):** use **at least 30 unique boards (60 games per pair)**—or **~50 boards** if $\tau_B$ proves closer to 100–120 Elo or you want trustworthy pairwise intervals without relying heavily on transitive graph pooling.

---

## 5. TOP FIVE

1. **Rewrite Legal-Clue Rules 1 & 3 (drop `"no compound"` or narrow it to invented concatenations, define `"contain/be contained by"` to match actual validation without banning accidental substrings like `LINE`/`FELINE`, clarify revealed-word legality, and mirror the clue rules in the Operative prompt).**
   *Reason:* Ambiguous and asymmetric clue rules penalize literal instruction-followers, inject tokenizer-level substring gotchas, and cannot be fixed after `v2` is frozen without forcing `v3`.
2. **Remove the hidden-thinking assumption (`"Do your thinking in your own reasoning"` + 1–2 sentence `"reasoning"` cap), specify `"reasoning"` privacy/statelessness to the Operative, and tighten the Operative JSON schema.**
   *Reason:* The current phrasing structurally handicaps non-reasoning/low-effort models, leaves models guessing whether `"reasoning"` persists across calls, and risks spurious schema rejections on optional keys.
3. **Run live pilot games on the exact candidate wording across frontier AND weak/local models—including deliberately forced live rejections—before freezing.**
   *Reason:* Freezing a prompt fingerprint (`a423e93c…`) that zero models have played and whose repair loop has never run outside unit tests invites an immediate post-launch harness bug.
4. **Keep operative reasoning intact within a single turn (wiped at turn end) and add a turn counter (defining "40 turns" as plies vs rounds).**
   *Reason:* Stateless mid-turn calls waste reasoning tokens (limiting how many boards you can afford) and cause incoherent multi-guess turns, while missing turn counts make the draw rule unplayable.
5. **Add per-board first-mover terms to the BT fit, switch the bootstrap to board-clustered resampling (with intact swapped pairs, and voiding/replaying both halves on provider outage), and ship a 30–60 board v2 set instead of relying on replays of 10 boards.**
   *Reason:* The current game-level bootstrap and global first-mover fit produce overconfident intervals and attenuated/biased Elo ratings on a 10-board set that cannot reliably resolve a 100 Elo gap.