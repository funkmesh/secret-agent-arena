# New insight candidates from the 764 rated small-v1 games (2026-11-29)

Computed from every published trace on secretagentarena.com (in scope, rated,
harness v1, decisive; 6,475 clues). Scripts are in
[`insights-brainstorm-2026-11-29/`](insights-brainstorm-2026-11-29/):
`flat.py SITE_DIR OUT.pkl` flattens the traces (SITE_DIR holds `index.json` and
`traces/`), then `a1.py`–`a4.py` read the pickle. The candidates are for
`eval/src/arena/insights.dart`, which today emits only five findings.

**Shipped to the Insights page:** #1, #2, #4, #5 and #6 below, computed by
`eval/src/arena/insights.dart` on every publish. The "over-reaches as
spymaster" finding and the unsettled mixed-team sentences were removed in the
same change.

Ranked by how solid each one is.

## Solid

### 1. The clue-size cost curve

| Number | Clues | Found/clue | Delivered in full | Turn ended on a miss |
|---|---:|---:|---:|---:|
| 1 | 1304 | 1.00 | 100% | 0.1% (1 clue) |
| 2 | 3505 | 1.70 | 72% | 10% |
| 3 | 1370 | 2.21 | 48% | 23% |
| 4+ | 296 | 2.68 | 33% | 38% |

Who can afford a 3: Astra delivers 83% of its 3+ clues but gives them on only
8% of its clues. Hydrogen delivers 75%, Fable 5.2, Opus 5 and Neon 62–65%,
Argon 40%, Haiku medium 10%.

### 2. GPT-6 Luna stops after one correct guess

On 79% of Luna's multi-word clues the operative stopped early with every guess
right, leaving 0.93 words per clue unguessed. The next highest are Haiku medium
and GPT-6.2 Sol (46%), then Argon (29%); Opus 5 is lowest at 8%. On Luna's 3+
clues it finds 1.32 words. That is an operative problem, not a clue problem.

The harness tells operatives to "STOP WHILE AHEAD", and the operative commits
its whole guess list in one call. So this measures how many guesses a model
decides to make up front under that instruction, not stopping mid-turn.

### 3. sa-009's colour skew comes from one obvious opener

On sa-009 the first clue finds 3.79 agents on average (OCEAN, given by 8 of 11
models). The second team's first clue finds 1.97. The first mover wins 86%.

Where the second team's first clue outscores the opener, the second mover wins
more:

| Board | Reply minus opener | First mover wins |
|---|---:|---:|
| sa-003 | +0.56 | 38% |
| sa-007 | +0.16 | 35% |

The pattern breaks on sa-001 (opener +0.55 ahead, yet the first mover wins 45%)
and sa-010 (reply +0.53 ahead, 53%). Claim sa-009 only.

### 4. The bonus guess goes unused

The harness allows the number + 1. Across 6,475 clues it was taken 7 times
(Opus 5.5 3, Sonnet 5 4), and right once. The operative prompt limits it to
"a word you are highly confident about from an EARLIER clue". This is a harness
finding as much as a model one, and worth asking whether v2 should keep that
wording.

## Good, with stated limits

### 5. Mind-reading: does the operative pick the words the spymaster meant?

Spymasters name their targets in `statedReasoning`. This uses only clues where
the named own-agent words equal the clue number, and same-model teams only.
Precision is the share of guesses made that landed on intended words; recall
is the share of intended words found.

| Model | Clues | Precision | Recall |
|---|---:|---:|---:|
| Hydrogen / Neon | 210 / 194 | 100% | 94% / 96% |
| Astra | 418 | 99% | 95% |
| Opus 5.5 | 788 | 98% | 91% |
| Luna | 364 | 98% | **70%** |
| Fable 5.2 | 330 | 96% | 91% |
| Opus 5 | 836 | 93% | 89% |
| Sonnet 5 | 984 | 87% | 80% |
| Haiku high / medium | 205 / 234 | 75% / 73% | 59% / 44% |

Luna's low recall is its stopping (#2), not misreading. The mixed teams test
the "a model reading itself" caveat: precision follows the **clue-giver**.
Haiku reading Sonnet's clues scores 87%, which is Sonnet's own figure. Sonnet
reading Haiku's clues scores 70%, about Haiku's own.

### 6. Early leads hold, even for the weaker team

After both teams have given two clues, a 3+ agent lead won 95 of 99 games where
the ratings differ. When the leader was the lower-rated team it still won 9 of
11. A 2-agent lead held 83% for the higher-rated leader and 53% for the
lower-rated one. Only 33 of 764 games ended on the assassin.

### 7. Who hands agents to the opponent

As a share of each operative's misses, opponent agents (rather than
bystanders) were 38% for Sonnet 5 (14 assassins), 34–40% for Haiku and 17% for
Opus 5. Opus 5.5 and Fable 5.2 are at 7%. The other models have 1–10 misses
each, which is too few to say. This is a per-model trait, not a provider one.

## Needs more work before publishing

### 8. Longer thought goes with fewer words found

Within each model and each "own words left" bucket, the clues with more
spymaster output tokens found fewer words, for all 13 models (−0.07 to −0.37
per clue). The likely reading is that long thinking marks a hard position, not
that thinking hurts. A board-difficulty control (for example the same
position across models) is needed before saying more.

### 9. Opening consistency

This is the chance that two games by the same model from the identical opening
start with the same clue:

| Model | Match rate |
|---|---:|
| Fable 5.2 | 56% |
| Opus 5.5, Astra, Hydrogen | 52–53% |
| Neon | 47% |
| Opus 5 | 34% |
| Argon | 30% |
| Sonnet 5, GPT-6 Sol | 22% |
| Haiku, GPT-6.2 Sol | 9–12% |
| Luna | 6% |

This does not track rating: Opus 5 and Argon are rated high but low here. The
Gemini figures rest on 30 pairs.
