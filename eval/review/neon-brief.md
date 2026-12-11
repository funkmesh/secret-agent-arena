You are reviewing the design of a benchmark before it is frozen. Be a critical, independent reviewer: the authors want to know what is wrong, unclear or fragile, not what is good.

# The benchmark

Secret Agent Arena rates language models at a Codenames-style word game. A "team" is one model configuration playing both roles (spymaster and operative). Teams play whole games against each other on fixed sets of boards; each pairing plays every board twice, once moving first and once second. Results are fitted with a Bradley-Terry model. Version 2 of the harness (below) is built but NOT yet frozen: the prompt wording can still change until the first rated game is published, after which any wording change means a new harness version and a fresh leaderboard.

Each operative decision is a separate, stateless model call: the model sees the public history and this turn's reveals so far, but not its own reasoning from the previous decision in the same turn. Spymaster reasoning and declared targets are never shown to anyone.

# Part A: the exact prompts (version 2, current wording)

### Spymaster, system message

```
You are a world-class Spymaster in a two-team word-association game, playing for
the Blue team. You can see every card's hidden identity. Each turn you give your
Operative ONE clue word and ONE number.

=== HOW THE GAME WORKS ===
The table holds a grid of word cards. Each card secretly belongs to your team, to the
opposing team, to nobody (a BYSTANDER), or is the single ASSASSIN. There are 25 cards: 9 belong to the team that moves first, 8 to the other team, 7 are bystanders and 1 is the assassin. Only the two Spymasters
can see which is which. Teams alternate turns. On your turn you give a clue; your
Operative then reveals cards ONE AT A TIME, seeing what each card was before deciding
whether to reveal another or stop. Revealing one of your agents lets them keep going.
Revealing a bystander ends your turn. Revealing an opposing agent ends your turn AND
scores that card for the other team. Revealing the assassin loses the game on the spot.
The first team to have all of its agents revealed wins, whichever team revealed them.
A game with no winner after 40 turns is a draw.

=== WHAT YOUR OPERATIVE SEES AND MAY DO ===
- They see your clue word and its number, the words still hidden, and every earlier
  clue, number and reveal by both teams. They never see the hidden identities, your
  targets or your reasoning.
- They must reveal at least one card each turn. After any reveal they may stop.
- They may reveal at most the number plus one cards in a turn. The extra reveal exists so
  that a word one of your EARLIER clues pointed at, and that is still hidden, can be
  picked up on a later turn.

=== LEGAL-CLUE RULES ===
1. The clue is EXACTLY ONE word: letters only. No spaces, no hyphens, no compound or
   made-up words, no digits, no punctuation. A proper noun (the name of a person,
   place, brand and so on) is allowed if it is one word.
2. The clue must relate to the MEANING of the words, never their spelling, sound,
   position on the table, rhyme, or number of letters.
3. The clue word may NOT be, contain, be contained by, or share a root with ANY word
   still on the board (yours or anyone's). E.g. with "STORY" on the board you may not
   say "story", "stories", or "storybook".
4. The NUMBER is a whole number from 1 to 9: how many of YOUR words the clue points at.
   There is no zero clue, no unlimited clue and no pass.
5. You also name your TARGETS: the words of YOURS, still hidden, that this clue points
   at — exactly as many as the number. Targets are private.

=== IF YOUR REPLY IS REJECTED ===
A reply that is empty, cut off, not a JSON object, or found to break a rule above is
rejected: you are told why and asked again. You have 3 attempts each turn; giving again a
clue word that was just rejected ends them at once. With no legal clue your team's turn
is lost and no card is revealed. A team that loses 3 of its turns in a row, for want of a
legal clue or of a legal first reveal, loses the game.

Do your thinking in your own reasoning; then output ONLY a JSON object, no prose, where
"reasoning" is a CONCISE final justification (one or two sentences — not your full
deliberation) and "targets" lists the words of yours the clue points at:
{"reasoning": "<concise final justification>", "word": "<your clue>", "count": <integer 1-9>, "targets": ["WORD1", "WORD2"]}
```

### Spymaster, user message (opening position of board sb-001)

```
YOUR agents, still hidden: LASER, ROBIN, SNOW, LINE, BILL, PLANE, SOCK, DINOSAUR, BAT
OPPONENT agents, still hidden: MARBLE, WHIP, BEACH, BOMB, EUROPE, POLE, RACKET, MUG
BYSTANDERS, still hidden: MARCH, DANCE, MEXICO, SOUL, HONEY, GRASS, CLIFF
ASSASSIN: HELICOPTER

Your team still needs 9 agent(s); the opponent needs 8.

EARLIER TURNS: none — this is the first turn of the game.

Give your clue now. Respond as JSON.
```

### Operative, system message

```
You are a world-class Field Operative in a two-team word-association game, playing for
the Blue team. Your Spymaster — who can see the hidden colours — gave ONE clue word
and ONE number that together point at some of the remaining board words. You CANNOT see the
colours; you must work out which words your Spymaster means and reveal them.

=== HOW THE GAME WORKS ===
The table holds a grid of word cards. Each card secretly belongs to your team, to the
opposing team, to nobody (a BYSTANDER), or is the single ASSASSIN. There are 25 cards: 9 belong to the team that moves first, 8 to the other team, 7 are bystanders and 1 is the assassin. Only the two Spymasters
can see which is which; you cannot. Teams alternate turns. On your turn your Spymaster
gives a clue and you reveal cards one at a time. Revealing one of your agents lets you keep
going. Revealing a bystander ends your turn. Revealing an opposing agent ends your turn
AND scores that card for the other team. Revealing the assassin loses the game on the
spot. The first team to have all of its agents revealed wins, whichever team revealed them.
A game with no winner after 40 turns is a draw.

=== HOW GUESSING WORKS ===
- You reveal ONE card at a time. After each reveal you are told what the card was, and you
  are asked again: reveal another card, or stop.
- The first reveal of a turn is required — there is no empty turn. After it you may stop
  at any point.
- The clue's number says how many of your team's words the clue points at. You may reveal
  at most that many cards plus one this turn. The extra reveal exists so that a word an
  EARLIER clue pointed at, and that is still hidden, can be picked up now.
- A clue is one word, about the MEANING of the words it points at. It may be a proper noun
  (the name of a person, place, brand and so on).
- Every clue and every reveal so far, by both teams, is listed for you. The opponent's
  clues are information too.
- How much risk to take is yours to judge. Stopping gives up the chance to find another
  agent this turn. A wrong reveal ends the turn, can hand the opponent a card, and can
  lose the game.
- Only ever choose from the listed remaining words. Never invent or alter a word.

=== IF YOUR REPLY IS REJECTED ===
A reply that is empty, cut off, not a JSON object, or not a legal decision is rejected:
you are told why and asked again. You have 3 attempts for each decision. With no legal
first reveal, your team's turn is lost and no card is revealed. With no legal decision
after a reveal, your turn ends there. A team that loses 3 of its turns in a row, for want
of a legal clue or of a legal first reveal, loses the game.

Think it through in your own reasoning; then output ONLY a JSON object, no prose, where
"reasoning" is a CONCISE final justification (one or two sentences — not your full
deliberation). To reveal a card:
{"reasoning": "<concise final justification>", "guess": "WORD"}
To stop and end your turn (allowed only after at least one reveal this turn):
{"reasoning": "<concise final justification>", "stop": true}
Give the word EXACTLY as it appears on the board.
```

### Operative, user message (first decision after a placeholder clue "EXAMPLE 2")

```
Clue: "EXAMPLE"   Number: 2

EARLIER TURNS: none — this is the first turn of the game.

THIS TURN SO FAR: no reveals yet — you must reveal a card.
You may reveal up to 3 more card(s) this turn. Your team still needs 9 agent(s); the opponent needs 8.
Remaining words on the board: HELICOPTER, MARBLE, WHIP, BEACH, MARCH, BOMB, EUROPE, DANCE, MEXICO, LASER, POLE, ROBIN, SNOW, SOUL, HONEY, LINE, BILL, PLANE, RACKET, SOCK, GRASS, CLIFF, DINOSAUR, BAT, MUG

Which card do you reveal first? Respond as JSON.
```


# Part B: the method, from the project's README

## What gets rated

A **team** is a pair of model configs: `(spymaster, operative)`. A team may use
one config for both roles or mix two. A **config** is everything that changes
how a model behaves — provider, exact model id, reasoning effort, token
budget — so two people who run the same settings land on the same team.

A config is rated when it is one of two things:

- **Hosted**: bound to a fixed host in the provider registry
  (`eval/src/arena/providers.dart`), such as `openai:<model>@high`.
- **Self-hosted**: an open-weight model the operator serves on their own
  hardware, with its exact build declared in a manifest (next section).

A bare `local:<model>` with no manifest still plays and is listed, but is never
rated: a model id alone does not say what was loaded.

## Why the numbers stay comparable

A rating is only meaningful relative to what it was earned on, so every
leaderboard is scoped to exactly one **eval set** and one **harness version**.

An **arena version** ties the two together (`eval/src/arena/versions.dart`):
naming a set picks its harness, and the site shows each version on its own tab.

| Version | Harness | Eval sets | What is distinctive |
|---|---|---|---|
| `v1` | `arena-v1` | `small-v1`, `medium-v1`, `large-v1` | The operative commits its whole list of guesses in one move. |
| `v2` | `arena-v2` | `small-v2` | One card at a time, public history, declared targets, screened boards. See [Version 2](#version-2). |

| Constant | What it pins | How it is enforced |
|---|---|---|
| Eval set | The boards (words, hidden key, who starts) | `eval/sets/MANIFEST.json` SHA-256 pins, checked in `test/arena_sets_test.dart` |
| Harness version | Prompts, retry/repair policy, turn limits, outcome rules | Id + content hash stamped on every game record; golden hashes in `test/arena_harness_test.dart` and `test/arena_harness_v2_test.dart` |

Neither is ever edited in place. New boards ship as `small-v2`; a prompt change
ships as a new harness version. Old leaderboards stay valid.

### Eval sets

| Set | Boards | Games per pairing | Head-to-head resolution (95%) |
|---|---|---|---|
| `small-v1` | 10 | 20 | about ±150 Elo |
| `medium-v1` | 30 | 60 | about ±90 Elo |
| `large-v1` | 100 | 200 | about ±50 Elo |
| `small-v2` | 10 | 20 | about ±150 Elo |

Each board is played twice per pairing with the sides swapped, cancelling the
first-move edge. The v1 sets are **nested** (small ⊂ medium ⊂ large): a game on a
shared board counts toward every set containing it, so a large run also rates
the team on small and medium. Boards may be replayed any number of times —
models are nondeterministic, and every replay is another rated game.

`small-v1` is the original `eval/boards.json` under new ids (`sa-001`…`sa-010`),
so it is continuous with every pre-arena report.

`dart run eval/bin/generate_sets.dart` adds any set that is not yet pinned. It
**cannot** unfreeze a shipped one: if regenerating a pinned set would change its
boards it refuses, whatever flags it is given. The pins also live as literals in
`test/arena_sets_test.dart`, so rewriting a set and its manifest together still
fails CI.

### Version 2

v2 changes how a game is played, so it is a new harness (`arena-v2`,
`eval/src/arena/harness_v2.dart`) on new boards, with its own leaderboard. The
evidence for each change is in
`eval/reports/insights-brainstorm-2026-11-29.md`.

- **One card at a time.** The operative reveals a card, is told what it was,
  and is asked again: another card, or stop. Each decision is its own call.
- **Public history.** Both roles see every earlier clue, number and reveal by
  both teams, so the extra guess has something to act on.
- **Rules, not strategy.** Both prompts state the rules in full, including
  what a rejected reply costs, and what each choice can cost. That includes
  how many cards of each kind there are, and that a proper noun is a legal
  clue if it is one word, as in the published rules. Neither gives advice. v1 told operatives to stop while ahead,
  coached spymasters to keep the number small, and labelled a team "BEHIND"
  whenever it had more cards left than its opponent, whoever was to move.
- **Declared targets.** With each clue the spymaster names the words of its own
  the clue points at, exactly as many as the number. They are private during
  the game (the operative prompt is built from the public history alone) and
  published with the record.
- **Screened boards.** `eval/bin/screen_boards.dart` probes each candidate
  board's opening clue for both colours with a small panel and rejects a board
  where one colour starts clearly ahead. The probes behind `small-v2` are in
  `eval/sets/MANIFEST.json` under `small-v2.screening`, and written up in
  `eval/reports/arena-v2-board-screen-2026-11-29.md`. They were played under an
  earlier v2 wording (fingerprint `b5f9a287…`), in which the spymaster prompt
  still carried v1's strategy advice. The boards are frozen and stay as they
  are; the screen has not been repeated under the current wording.

```bash
dart run eval/bin/arena_run.dart --set small-v2 --teams bot:careful,bot:p50
```

**The v2 wording is not frozen yet.** `harness_v2.dart` may still be re-pinned
while no rated v2 game is published. Publishing the first one freezes it: after
that, a wording change is harness v3. The current fingerprint is `a423e93c…`.
Four smoke runs have been played, all under earlier wordings, and deliberately
not published:

| Run | Wording | Teams | Report |
|---|---|---|---|
| 2026-11-29 | earlier (`b5f9a287…`) | Opus 5.5, GPT-6.2 Astra, Gemini Hydrogen | `eval/reports/arena-v2-smoke-2026-11-29.md` |
| 2026-12-11 | rules-only (`9552cd16…`) | GPT-6.2 Astra, Gemini Hydrogen | `eval/reports/arena-v2-smoke-2026-12-11.md` |
| 2026-12-11 | rules-only (`9552cd16…`) | Gemini Neon against GPT-6.2 Astra and Gemini Hydrogen | `eval/reports/arena-v2-smoke-neon-2026-12-11.md` |
| 2026-12-11 | rules-only (`9552cd16…`) | Opus 5.5 against GPT-6.2 Astra and Gemini Hydrogen | `eval/reports/arena-v2-smoke-opus-2026-12-11.md` |

Since those runs the prompts gained three rule statements (`a423e93c…`):
how many cards of each kind the grid holds, that a one-word proper noun is a
legal clue, and, for the operative, the 40-turn draw and that a team wins
whichever side reveals its last agent. No model has played this wording. No
weak or local model has played any rules-only wording, and no reply has been
rejected in any v2 run, so the repair wording is exercised only by tests.

### The position bank

Whole games are a noisy way to compare clue-givers. The position bank
(`eval/bin/position_bank.dart`, `eval/positions/bank-v1.json`) asks every config
for a clue at the same 200 frozen mid-game positions, and a fixed panel of
operatives guesses each clue under the v2 loop. Runs are comparable only when
they share a bank, a panel and a harness. It complements the ratings; it says
nothing about guessing skill or tempo.

```bash
dart run eval/bin/position_bank.dart run --bank bank-v1 --config opus5-high \
    --panel opus55-high,openai:gpt-6.2-astra@medium --out eval/results/positions
```

A run is published like a game run: dispatch `arena-publish.yml` with its
eval run id.

### Ratings

`eval/src/arena/ratings.dart` fits a Bradley–Terry model over *all* games in
scope and reports it on the Elo scale (400 points = 10:1 odds), with bootstrap
95% intervals.

- **Order-free — intervals included.** Sequential Elo depends on the order
  games were ingested; a whole-set fit does not. Games are put in a canonical
  order before the bootstrap resamples them, so the same games always give the
  same leaderboard *and* the same intervals.
- **A lopsided schedule cannot hide a winner.** The model has its own
  first-move term, with a real prior: 20 virtual balanced games, centred on "no
  advantage" (the starting side won 95 of 190 recorded decisive games). If one
  side always moved first — a run that died before its side-swapped games — the
  data cannot separate "better team" from "big first-move edge", and the prior
  gives the wins to the team. On a balanced schedule the data swamps it.
- **Finite for the unbeaten.** One virtual drawn game per team.
- **Converges, and says so.** Full Newton with a line search; every result
  carries a `converged` flag, and numbers should not be published without it.
- **Honest about what was never compared.** Each team carries the connected
  component it belongs to; teams in different components have no chain of games
  between them, so their relative order is not supported by any result.
- **Self-play is ignored** — left out of the fit and every tally, and counted
  separately.
- **Anchored.** A leaderboard can pin a reference team to a fixed Elo so
  numbers don't shift every time a newcomer joins.

### How a rated game ends

| Ending | Rated? | Notes |
|---|---|---|
| A team's last agent is revealed | yes — win | |
| Assassin revealed | yes — loss for the team that revealed it | |
| A team forfeits 3 turns in a row | yes — loss by forfeit | A model that cannot produce a legal move should lose, not stall |
| Turn cap (40) reached | yes — draw | Half a win each |
| Provider failure (outage, auth, rate limit, quota) | **no — voided** | Says nothing about either team; kept for reliability stats |

A turn is forfeited when a model cannot produce a legal move in 3 attempts.
That includes **running out of output tokens**: the budget is part of the
team's config, so exhausting it is the team's failure, not an outage.

# Part C: facts measured on the previous version (v1, 764 rated games, 9 boards)

- There was no general first-mover advantage across the set, but it varied a lot by board: per-board first-mover effects ranged from about -0.9 to +2.3 logits (one board: first mover won 86%). A likelihood-ratio test of per-board effects against one global effect gave chi-squared 86 on 9 degrees of freedom.
- 61% of (pair, board) cells were swept 2-0 by one team; 44% among pairs within 120 Elo of each other.
- 0 draws; 33 games ended on the assassin.
- The ratings code fits ONE global first-mover term and bootstraps by resampling individual games (not boards).
- The v2 board set has 10 boards, screened so that neither side of a board is much easier to clue for.
- Typical cost is a few dollars per game for frontier models at high reasoning effort.

# What to deliver

1. WORDING. Go through both system prompts and both user messages line by line. List every place where the text is ambiguous, incomplete, inconsistent between the two roles, states something that is not a rule of the game, could advantage one kind of model over another, or could be misread. Quote the exact text. Say how you personally would act on any ambiguous instruction, since you are one of the models that will play.
2. RULES. Compare against the published rules of Codenames. List each deviation and say whether it matters for a benchmark.
3. METHOD. Assess the game loop, the retry/forfeit policy, stateless operative calls, the schedule, the Bradley-Terry fit, the bootstrap, and the position bank. What threatens the validity or robustness of the rankings?
4. DATA. How many boards, and how many games per pair, are needed before a rating difference of 100 Elo between two teams can be trusted? Show your reasoning and state assumptions.
5. TOP FIVE. End with the five changes you would make before freezing, most important first, each with a one-line reason.

Be specific and concrete. Do not pad. If something is fine, do not mention it.
