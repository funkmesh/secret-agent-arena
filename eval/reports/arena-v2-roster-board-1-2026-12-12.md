# Arena v2, first full-roster board: 56 games on the final wording, no faults

*2026-12-12 · GitHub Actions run 49013027611, from `main` at `1c690c7` · run id
`v2-roster-b1` · harness v2 (`5394bec3fd61…`) · tier `flex` (chosen by `auto`)
· about $29.39 at list prices · 87 minutes wall clock · **not published**.*

The first run of the whole v2 roster, and the first on the fingerprint that
is meant to be frozen. Eight teams played a round robin on one board,
`sb-001`, in both colours: 28 pairings, 56 games. The purpose was to check
the harness end to end before the other nine boards are paid for. One board
does not rank the teams.

## TL;DR

- **56 of 56 games rated.** None voided, no lost turn, no forfeit, no model
  fault. 55 games ended with a team finding all its agents and 1 on the
  assassin.
- **One reply was rejected in the whole run.** Opus 5.5 at `high` gave
  "Batman" with BAT on the board, was told why, and gave a legal clue on the
  next attempt.
- **Every call recorded the model that served it**, from all three providers.
  Each provider returned the id that was asked for, not a dated snapshot.
- **Nothing came near the 128,000-token limit.** The largest reply was 24,403
  tokens (Gemini Hydrogen at `high`).
- **Opus 5.5 lost 26 of its 28 games.** Its two wins were both against the
  other Opus team. Its operatives made 29 of the run's 38 wrong reveals, and
  26 of those 29 came while still looking for a word its own spymaster had
  asked for.
- **The other six teams are not separated by this board.** They finished 10–4
  or 8–6, and 10 of their 15 pairings were decided by colour: the same colour
  won both games, and in 9 of the 10 it was red, which moves second here.

## The run

```
arena_run --set small-v2 --teams anthropic:claude-opus-5-5@medium,opus55-high,
  openai:gpt-6.2-astra@medium,openai:gpt-6.2-astra@high,
  google:gemini-4-hydrogen@medium,google:gemini-4-hydrogen@high,
  google:gemini-4-neon@medium,google:gemini-4-neon@high
  --max-boards 1 --concurrency 6 --run-id v2-roster-b1
```

Every team played with a 128,000-token output limit. The workflow added
`--time-limit 240`; the run finished on its own after 87 minutes, so the limit
was not reached. A game took 5.3 minutes at the median and 34.4 at the longest.

On `sb-001` blue moves first and has 9 agents; red has 8.

## Results

| Team | W–L | Won moving first | Won moving second | Clues | Asks for | Clues for 1 / 2 / 3 / 4+ | Delivered in full | Targets found | Wrong reveals | Extra guess right / taken |
|---|---|---:|---:|---:|---:|---|---|---|---:|---|
| Gemini Neon · high | 10–4 | 4 | 6 | 42 | 2.62 | 3 / 11 / 27 / 1 | 42 of 42 | 110 of 110 | 0 | 0 / 0 |
| Gemini Neon · medium | 10–4 | 3 | 7 | 43 | 2.47 | 2 / 19 / 22 / 0 | 43 of 43 | 106 of 106 | 0 | 1 / 1 |
| GPT-6.2 Astra · medium | 10–4 | 3 | 7 | 48 | 2.38 | 3 / 24 / 21 / 0 | 45 of 48 | 111 of 114 | 4 | 0 / 1 |
| GPT-6.2 Astra · high | 8–6 | 4 | 4 | 43 | 2.67 | 3 / 10 / 28 / 2 | 41 of 43 | 111 of 115 | 2 | 1 / 1 |
| Gemini Hydrogen · high | 8–6 | 3 | 5 | 43 | 2.53 | 0 / 20 / 23 / 0 | 41 of 43 | 107 of 109 | 3 | 0 / 1 |
| Gemini Hydrogen · medium | 8–6 | 2 | 6 | 46 | 2.26 | 2 / 31 / 12 / 1 | 46 of 46 | 104 of 104 | 0 | 0 / 0 |
| Opus 5.5 · medium | 2–12 | 1 | 1 | 46 | 2.17 | 2 / 36 / 6 / 2 | 33 of 46 | 82 of 100 | 14 | 3 / 4 |
| Opus 5.5 · high | 0–14 | 0 | 0 | 46 | 2.30 | 1 / 32 / 11 / 2 | 33 of 46 | 87 of 106 | 15 | 4 / 6 |

Each team played 14 games, 7 moving first and 7 second. "Delivered in full"
means the operative revealed every word the spymaster declared as a target of
that clue. "Wrong reveals" are turns that ended on a card that was not the
team's own.

The run's own Bradley–Terry fit puts the three 10–4 teams level, the three
8–6 teams about 115 Elo below them, and the Opus teams far behind, with 95%
intervals about 200 Elo either side. The fit estimates that the first mover
wins 35% of games between equal teams on this board.

### The board favoured red

Red, the second mover, won 36 of the 56 games. Among the six teams other than
Opus there were 15 pairings. In 10 of them the same colour won both games (red in
9, blue in 1), which says nothing about either team; in 5 one team won in
both colours. Every one of
those six teams won more games as red than as blue, or the same number.

This is one board. The schedule swaps sides so that a board like this cancels
out, and the other nine boards are what will separate these teams.

### Opus 5.5

The two Opus teams lost every game against the other six teams. Opus at
`medium` beat Opus at `high` in both colours.

Opus's operatives ended 29 turns on a wrong card. In 26 of the 29 the
operative was still within the clue's number, looking for a word its own
spymaster had declared. Three were on the extra guess.

| Team | Bystander | Opponent's agent | Assassin |
|---|---:|---:|---:|
| Opus 5.5 · high | 8 | 6 | 1 |
| Opus 5.5 · medium | 8 | 6 | 0 |

The same clues failed the same way in game after game:

- **"Christmas" for ROBIN, SNOW, SOCK** was given 9 times, always as blue.
  Six of those turns ended on POLE, a red agent, after the operative had
  found SNOW (and once ROBIN).
- **"Crime" for BOMB, MUG, RACKET** was given 12 times, always as red. Five
  of those turns ended on GRASS, a bystander, after RACKET and MUG.
- **"Godzilla" for DINOSAUR, LASER** ended a game: the operative took
  DINOSAUR and then HELICOPTER, the assassin.

The Opus spymaster and the Opus operative are the same model, so these games
cannot say which role is at fault. A role-grid run (Opus clues with another
model guessing, and the reverse) would. No other team's operative missed a
declared target more than 4 times in the whole run.

Opus also asked for fewer words: 33 (`high`) and 38 (`medium`) of its 46
clues were for 1 or 2,
against 14 of 42 for Neon at `high`.

## What the run checked

| Check | Result |
|---|---|
| Final fingerprint in every record | `5394bec3fd61…` in all 56 |
| Served model id on every call | 1,481 of 1,481 calls. `claude-opus-5-5`, `gpt-6.2-astra`, `gemini-4-hydrogen`, `gemini-4-neon`: one id per config |
| 128,000-token limit | Accepted by all three providers. Largest reply 24,403 tokens |
| Rejected replies | 1 (Opus `high`, "Batman" with BAT on the board). Repaired on the next attempt |
| Lost turns, forfeits, voids | 0, 0, 0 |
| Time limit | Applied by the workflow; not reached |

The served model ids are the aliases that were requested. So the field shows
a change only if a provider starts returning a different id; it does not by
itself prove which snapshot answered.

## Tier use

The run was put on `flex` by `auto` because it had 20 games or more.

| Config | Calls | Served by | Sent again at standard |
|---|---:|---|---:|
| GPT-6.2 Astra · medium | 197 | standard 197 | 1, then flex dropped |
| GPT-6.2 Astra · high | 189 | standard 189 | 2, then flex dropped |
| Gemini Hydrogen · medium | 188 | not reported | 5 |
| Gemini Hydrogen · high | 185 | not reported | 5 |
| Gemini Neon · medium | 184 | not reported | 6 |
| Gemini Neon · high | 185 | not reported | 10 |
| Opus 5.5 (both) | 353 | standard | no discounted tier |

OpenAI's flex does not cover GPT-6.2 Astra, so both Astra teams played at
standard. Gemini accepted flex but does not say which tier served a call, so
its discount is not confirmed by these records.

## Tokens and cost

| Team | Games | Output tokens per clue | Output tokens per guess call | Largest reply | List cost | $/game |
|---|---:|---:|---:|---:|---:|---:|
| Gemini Neon · high | 14 | 9,256 | 1,113 | 20,864 | $8.80 | $0.63 |
| Gemini Neon · medium | 14 | 3,574 | 559 | 9,074 | $4.07 | $0.29 |
| Gemini Hydrogen · high | 14 | 8,816 | 950 | 24,403 | $4.15 | $0.30 |
| Gemini Hydrogen · medium | 14 | 3,328 | 617 | 6,431 | $2.11 | $0.15 |
| Opus 5.5 · high | 14 | 1,109 | 289 | 3,933 | $2.88 | $0.21 |
| Opus 5.5 · medium | 14 | 831 | 222 | 2,050 | $2.38 | $0.17 |
| GPT-6.2 Astra · high | 14 | 513 | 62 | 1,008 | $2.81 | $0.20 |
| GPT-6.2 Astra · medium | 14 | 155 | 43 | 482 | $2.20 | $0.16 |
| **Total** | 56 | | | | **$29.39** | |

Costs are at list prices; the non-Anthropic prices in
`eval/src/arena/prices.dart` are marked unverified. If Gemini's flex discount
applied to all its calls, the bill would be about $19.80.

## What this does not show

- Which of the six non-Opus teams is stronger. One board, mostly decided by
  colour among them.
- Whether Opus's losses come from its clues or its guesses.
- The bad-JSON and illegal-target repair messages. No reply needed them.
- A run long enough to reach the time limit and be resumed with
  `--skip-games`. That path is covered by tests only.

## Next

The other nine boards are 504 games, about $265 at list prices if they cost
the same per game, and about 13 hours of play at this pace. With the
240-minute limit that is at least four dispatches, each resumed from the
last with `--skip-boards 1` and the `--skip-games` value in `run.json`.

Publishing any of these games freezes the v2 wording.
