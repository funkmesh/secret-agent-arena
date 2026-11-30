# Arena runs `ci-openai-*`: GPT-6 Sol plays at Sonnet 5's level, GPT-6 Luna loses 60 of 63

*2026-09-25/26 · five GitHub Actions runs · small-v1 · harness v1
(`bd69f228fce3…`) · 144 games, 101 rated, 43 voided · $31.89.*

> **Update 2026-10-04:** the 43 voided games were replayed as
> `ci-openai-claude-3/4/5`, all rated. See
> `arena-ci-openai-claude-replay-2026-10-04.md`.

The first OpenAI teams in the arena: `openai:gpt-6-sol@high` and
`openai:gpt-6-luna@high`, played through the Responses API
(`reasoning: {effort: "high", summary: "auto"}`, 128k `max_output_tokens`) so
their traces carry OpenAI's reasoning summaries. The recorded config identity
shows `"reasoningEffort": "high"` for both.

| Run | Actions run | Teams | Boards | Games | Rated | Voided | Cost |
|---|---|---|---|---:|---:|---:|---:|
| `ci-openai-smoke-1` | 36085337546 | Sol, Luna vs Haiku 4.5 · medium | sa-001 | 4 | 4 | 0 | $0.61 |
| `ci-openai-sol-luna-1` | 36086821842 | Sol vs Luna | sa-001–005 | 10 | 10 | 0 | $2.09 |
| `ci-openai-claude-1` | 36086824300 | Sol, Luna vs Opus 5.5, Opus 5, Sonnet 5 (all high) | sa-001–005 | 60 | 60 | 0 | $18.84 |
| `ci-openai-sol-luna-2` | 36270667019 | Sol vs Luna | sa-006–010 | 10 | 10 | 0 | $2.20 |
| `ci-openai-claude-2` | 36270668949 | Sol, Luna vs Opus 5.5, Opus 5, Sonnet 5 | sa-006–010 | 60 | 17 | **43** | $8.15 |

## TL;DR

- **Sol is a Sonnet-class player.** It went 15–21 against the three Claude
  teams: 6–6 against Opus 5.5, 6–6 against Sonnet 5, 3–9 against Opus 5. On
  the combined 298-game leaderboard it enters **4th at 1634 Elo**, behind
  Sonnet 5 (1665) with overlapping intervals. Only Opus 5's edge over it
  looks real, and even that is not significant (0 sweeps to 3, p = 0.25).
- **Luna is far weaker.** 3–60 overall: 0–41 against Claude, 2–18 against
  Sol (8 Sol sweeps to 0, sign test p = 0.01), and 1–1 against Haiku medium.
  It enters last at 1142.
- **Both OpenAI models play the cautious game Opus 5.5 plays, and Luna takes
  it to an extreme.** Sol asks for 1.80 words per clue and finds 1.57; Luna
  asks for 1.55 and finds 1.09. Both guess at ~99% accuracy with every first
  guess right. As in `ci-opus55-1`, accuracy is not what separates the teams.
  Words found per clue is, and Luna's games are the longest on record
  (10.9 turns on average).
- **The Responses API path works.** 0 model faults, 0 refusals, 0 forfeits,
  token counts on every call. Reasoning summaries came back on 86% of Sol
  calls and 91% of Luna calls, recorded as `thinkingFidelity: summarized`.
- **Sol is cheap for its strength:** $0.193 per game, the same as Sonnet 5
  ($0.211) and below both Opus models, at ~17k output tokens per game. Luna
  costs a cent a game.
- **The Anthropic workspace hit its usage limit** 17 games into
  `ci-openai-claude-2`. The runner should have stopped there; it voided the
  remaining 43 games one by one instead. That bug is fixed in the same PR as
  this report. GPT-6 vs Claude on boards sa-007–010 is still unplayed.

## Sol vs everyone, board by board

Each board is played twice with the colours swapped. W/L is Sol's result as
red, then as blue. `WW` is a Sol sweep, `LL` an opponent sweep; a split means
the same colour won both games, so the board decided it. `··` = not played
(voided by the usage limit).

| Board | vs Opus 5 | vs Opus 5.5 | vs Sonnet 5 | vs Luna |
|---|---|---|---|---|
| sa-001 | **LL** | **LL** | WL | **WW** |
| sa-002 | **LL** | LW | WL | **WW** |
| sa-003 | **LL** | WL | **LL** | **WW** |
| sa-004 | LW | LW | LW | **WW** |
| sa-005 | WL | WL | **WW** | **WW** |
| sa-006 | WL | **WW** | WL | **WW** |
| sa-007 | ·· | ·· | ·· | WL |
| sa-008 | ·· | ·· | ·· | **WW** |
| sa-009 | ·· | ·· | ·· | LW |
| sa-010 | ·· | ·· | ·· | **WW** |

| Opponent | Sol W–L | Sol sweeps | Opponent sweeps | Colour-decided | Sign test p |
|---|---|---:|---:|---:|---:|
| Opus 5 · high | 3–9 | 0 | 3 | 3 | 0.25 |
| Opus 5.5 · high | 6–6 | 1 | 1 | 4 | 1.00 |
| Sonnet 5 · high | 6–6 | 1 | 1 | 4 | 1.00 |
| GPT-6 Luna · high | 18–2 | 8 | 0 | 2 | 0.01 |

Luna swept no board against anyone. Against each Claude team it lost every
completed board in both colours: 7 sweeps each against the two Opus models
and 6 against Sonnet 5.

## By role

All rated games involving these teams in the five runs (Claude columns cover
only their games against the OpenAI teams).

| Config | Games | W–L | Asks for | Found per clue | Guess accuracy | First guess right | Assassin hits | Reasoning returned | Out tok/game | $/game |
|---|---:|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Opus 5 · high | 26 | 23–3 | 2.07 | **1.90** | 95.6% | 99% | 1 | 97% | 8,114 | $0.275 |
| Opus 5.5 · high | 26 | 20–6 | 1.62 | 1.45 | **99.1%** | 99% | 0 | 97% | 7,836 | $0.231 |
| Sonnet 5 · high | 25 | 19–6 | 1.98 | 1.64 | 89.8% | 97% | 0 | 92% | 17,867 | $0.211 |
| **GPT-6 Sol · high** | 58 | 35–23 | 1.80 | 1.57 | 98.9% | 100% | 0 | 86% | 17,127 | $0.193 |
| **GPT-6 Luna · high** | 63 | 3–60 | 1.55 | 1.09 | 98.6% | 99% | 0 | 91% | 16,953 | $0.010 |

Ranked by words found per clue (Opus 5, Sonnet 5, Sol, Opus 5.5, Luna), the
teams come out in leaderboard order except for Opus 5.5, whose accuracy lifts
it above where its clue size alone would put it. Luna is the clearest case the arena has
recorded: its operative almost never guesses wrong, but its spymaster asks for
about one word at a time. At ~1.1 agents per turn it needs eight or nine turns
to find nine agents, and every opponent here finishes first. The one assassin
hit was Opus 5's, against Sol on sa-004; Sol won that game.

The same caveat as `ci-opus55-1` applies: in a single-model team the operative
reads its own model's clues, so cautious clues also *make* high accuracy
easier. Mixed Sol/Claude teams would separate the roles.

## Combined leaderboard: all 298 rated games on small-v1

As published after these runs (rebuilt locally from every record with
`eval/bin/arena_site.dart` and checked against the publish job's totals).

| # | Team | Elo | 95% CI | W–L | Boards | Out tok/game |
|---|---|---:|---|---|---:|---:|
| 1 | Opus 5 · high | 1778 | 1706–1887 | 70–21 | 10 / 10 | 7,514 |
| 2 | Opus 5.5 · high | 1692 | 1594–1815 | 39–27 | 10 / 10 | 6,844 |
| 3 | Sonnet 5 · high | 1665 | 1604–1751 | 75–40 | 10 / 10 | 15,472 |
| 4 | **GPT-6 Sol · high** | **1634** | 1525–1771 | 35–23 | 10 / 10 | 17,127 |
| 5 | Haiku 4.5 · high | 1484 | 1371–1599 | 28–31 | 5 / 10 | 26,769 |
| 6= | Haiku-medium clues + Sonnet guesses | 1437 | 1292–1545 | 19–21 | 5 / 10 | 5,793 |
| 6= | Sonnet clues + Haiku-medium guesses | 1437 | 1327–1548 | 19–21 | 5 / 10 | 16,972 |
| 8 | Haiku 4.5 · medium | 1231 | 1097–1333 | 10–54 | 5 / 10 | 6,023 |
| 9 | **GPT-6 Luna · high** | **1142** | 842–1274 | 3–60 | 10 / 10 | 16,953 |

Sol's and Luna's 10/10 board coverage comes from their games against each
other. Against Claude they have played sa-001–006 only.

## Reasoning traces

This is the first run through the Responses API provider
(`eval/src/eval_openai_responses_provider.dart`). Each call's `thinking` field
holds the reasoning summary OpenAI returns for `reasoning.summary: "auto"`. It
is a summary written by OpenAI, not the raw chain of thought, which is the
same fidelity the arena records for Claude. Summaries were missing on 14% of
Sol calls and 9% of Luna calls. These are calls where the model returned no
summary, not errors: all 140 of them still have an answer and token counts.

An excerpt from Sol as spymaster on sa-006 (it gave `Cookware 2` and won):

> **Analyzing clues carefully** — I need to think carefully about the
> connections between these items. I'm looking for two or three high coverage
> areas … Then there's "Copper" and "Pan," which relate to cookware—like
> copper pans.

## Cost

| Config | Cost |
|---|---:|
| GPT-6 Sol · high | $12.16 |
| GPT-6 Luna · high | $0.62 |
| Opus 5 · high | $7.22 |
| Opus 5.5 · high | $6.19 |
| Sonnet 5 · high | $5.46 |
| Haiku 4.5 · medium | $0.23 |
| **Total** | **$31.89** |

Totals include the calls made in voided games.

List prices per MTok: Sol $2 / $10, Luna $0.10 / $0.50, Opus 5.5 $4 / $20,
Opus 5 $5 / $25, Sonnet 5 $2 / $10, Haiku 4.5 $1 / $5. Boards sa-001–005 were
estimated at ~$20 before dispatch and came in at $20.93. The voided games cost
little, because each ended after one or two calls.

## The usage-limit incident

At 21:21 UTC on 2026-09-26, 17 games into `ci-openai-claude-2`, every
Anthropic call began failing with:

> You have reached your specified workspace API usage limits. You will regain
> access on 2026-10-01 at 00:00 UTC.

`arena_run` has a quota abort for exactly this: the Anthropic provider raises
a flag and the runner stops scheduling games, counting them as skipped rather
than voided. The flag was only raised when the error came with HTTP 429.
This one did not, so all 43 remaining games were started and voided. Nothing
wrong was rated. The fix in this PR matches the usage-limit message on any
4xx, with a test for the non-429 case.

Until the limit resets on 2026-10-01 (or is raised in the Anthropic console),
no Claude team can play, and **`claude-fix.yml` will also fail**, because it
uses the same key.

## Caveats

- **Not significant against Claude.** Sol's 15–21 is consistent with anything
  from "slightly weaker than Sonnet 5" to "Opus 5.5's equal". Boards
  sa-007–010 against Claude are still to play: 48 games, about $17 at these
  rates.
- **One effort level.** Both models played at `high`. Sol's API default is
  `medium`, and `xhigh`/`max` exist.
- **No mixed teams**, so clue-giving and guessing are not separated.
- **Luna's reasoning is summarized, like everyone's.** Why it plays so
  cautiously can only be read from the summaries, which do not include the
  raw reasoning.

## Publishing

All five runs are published: the four earlier ones between 2026-09-25 and
2026-09-26, and `ci-openai-sol-luna-2` / `ci-openai-claude-2` with this
report. The site holds 366 records; 298 are rated on small-v1. The banner now
names Sol and Luna among the teams with all 10 boards and notes the pending
Claude games.
