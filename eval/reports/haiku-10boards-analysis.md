# Performance analysis — Haiku medium vs max, 10-board eval

Source: 60 games (`haiku-medium` + `haiku-max`, all pairs incl. self-play, 10
boards × 2 orientations), analysed from `results.json` + `traces.jsonl`
(893 API-call traces).

## Headline

| Config | Win rate | Assassin losses | Avg turns | Fallbacks |
|---|--:|--:|--:|--:|
| haiku-max | 58.3% (35–25) | 9 | 7.3 | 0 |
| haiku-medium | 41.7% (25–35) | 18 | 7.4 | 3 |

Extended thinking (max) roughly **halves** assassin deaths and wins the
head-to-head — but the dominant story is a failure mode that hits *both*:

> **27 of 60 games (45%) ended by revealing the assassin.**

Guess-level accuracy is otherwise decent — 85% of all guesses (671/786) were own
agents; the losses are 88 bystanders and 27 assassins. But the assassin ones are
game-enders, so that 3.4% is where the games are decided.

## Root cause — who walks into the assassin, and how

**The assassin is almost never the first guess.** Position of the fatal guess:

| Fatal guess position | Count |
|---|--:|
| 1st guess | 5 |
| 2nd guess | 16 |
| 3rd guess | 6 |

**22 of 27 (81%) assassin deaths happen on a *later* guess** — the team had
already revealed ≥1 correct agent that turn, then reached for one more and hit
the assassin. Notably, **0 of 27 were on the bonus guess** — the operative dies
*within* the clue's announced number, filling the quota with a lower-confidence
pick. The clue count on fatal turns skews high (2: 13, 3: 11, 4: 2), and higher
counts force more guesses and more chances to die.

Two compounding causes, both visible in the reasoning traces:

### 1. Spymaster rationalizes danger instead of ranking it (clue side)

The spymaster's reasoning mentions the assassin in **372/442 turns (84%)** — it
is *aware* of it — yet still ships lethal clues, because it argues the danger
away rather than honestly modelling how the operative will read the clue:

- `music 2` → intended BAND + NET, but the assassin SWING is "both a music genre
  (swing jazz) and a dance style." The spymaster wrote *"SWING is the assassin
  and while it relates to music…"* and gave `music` anyway. Operative guessed
  BAND ✓ then SWING ✗.
- `green 2` → spymaster: *"CARROT is explicitly orange/red, not green, so the
  assassin is safely avoided."* Operative's **first** guess: *"CARROT is the most
  direct match — it's literally green."* They disagreed, and the operative was
  the one holding the game.
- `tall 3` → SKYSCRAPER ✓ TOWER ✓ then NEEDLE ✗ (assassin) — the count of 3
  forced a third "tall" word, and NEEDLE was the best one left.

### 2. Operative has no danger awareness and treats the count as a quota (guess side)

The operative's reasoning mentions the assassin in only **27/440 turns (6%)**. It
ranks words by raw semantic match to the clue and guesses up to the number, even
when the extra pick rests on a stretch:

- `dental 2` → MINT ✓ then CARROT ✗: *"carrots promote dental health."*
- `label 2` → TAG ✓ then CHECK ✗: *"a check mark is a label."*
- `fruit 2` → KIWI ✓ then MINT ✗: *"mint is a fruit-bearing plant."*

Each fatal second guess is a secondary/metaphorical association the operative
should have declined. Because 81% of deaths are non-first guesses that were
already "ahead," **stopping one guess earlier would have prevented the large
majority of assassin losses.**

## Prompt changes (this PR)

Targeted at exactly the two causes above (`lib/ai/prompts.dart`):

- **Spymaster** — replace "scan the board / avoid the assassin's neighbourhood"
  with a forced *simulate-the-operative* step: rank the top (number+1) words an
  operative would guess across the whole board, including decoys; if the assassin
  or an opponent appears in that list, discard the clue. Add explicit
  anti-rationalization ("do not argue a dangerous match away") and count
  discipline (only raise the number when the next target is a *cleaner* match than
  every decoy). The reasoning field now must show that ranking.
- **Operative** — reframe the number as a **ceiling, not a quota**; add a
  mandatory danger check before every guess (a word is guessable only if it is the
  *single dominant* match); raise the confidence bar on each successive guess; and
  "stop on any stretch," with the exact stretch patterns seen above called out. The
  reasoning field now must include the danger check.

These are general Codenames-strategy improvements (not Haiku-specific) and should
carry to Sonnet/Opus.

## Validation

A/B on the same 10 boards with the new prompts is run separately; the metric to
watch is the **share of games ending on the assassin** (baseline: 45%), plus
own-agent guess accuracy and win/turn efficiency.
