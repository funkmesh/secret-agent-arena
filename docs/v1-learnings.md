# What arena v1 taught us

*Written 2026-12-11, and as of that date except sections 5 and 6, which were
brought up to date on 2026-12-22, after v2 was published.*

This is the record of what building and running the first version of Secret
Agent Arena taught us, written so that someone starting on v2 does not repeat
it. It covers what happened as well as what we concluded.

Each lesson has four parts: **what happened**, **what we concluded**, **what to
do differently**, and a **source**. Each also carries one of three status words:

- **Measured**: the figure comes from recorded games or a run report.
- **Judgement**: our reading of what happened. Reasonable people could differ.
- **Not verified**: we believe it but never checked it.

Issue and pull request numbers written as `funkmesh/codenames-ai#N` are in the
old repository, where v1 was built. That repository is private, so those
numbers are references for the maintainers, not links a reader can follow. This repository began on 2026-11-30 as one
fresh commit, so the old repository still holds the history, the pull requests
and the issues. Run reports are in [`eval/reports/`](../eval/reports/).

## If you read nothing else

1. **v1 did not play the real game.** The operative committed its whole list of
   guesses in one move. In the real game it reveals one card, sees the result,
   and decides again. Every v1 figure about stopping early or the extra guess
   measures the harness, not the models. ([1.1](#11-the-operative-committed-every-guess-at-once))
2. **A few lines of prompt advice shaped play more than the models did.** v2
   prompts state the rules and give no strategy. ([1.2](#12-prompt-advice-shaped-play-more-than-the-models-did))
3. **Between closely matched teams, about half the boards were decided by
   colour, not by the teams.** Twenty games between two such teams gave three
   to five useful observations. Most head-to-head results in v1 are not
   significant. ([1.3](#13-between-close-teams-board-colour-decided-about-half-the-boards),
   [1.4](#14-twenty-games-a-pairing-settle-very-little))
4. **Early conclusions kept changing as games were added.** Do not publish a
   finding from one run. ([2.6](#26-conclusions-that-were-later-weakened-or-overturned))
5. **A provider spending limit cut runs short five separate times, and a run
   that loses games this way still goes green in CI.** A written rule to check
   first did not stop it. ([3.1](#31-a-spending-limit-cut-runs-short-five-times))
6. **Publishing the first rated game freezes the prompt wording for good.**
   The v2 wording is still unfrozen, and no rated v2 game has been played.
   ([1.8](#18-publishing-the-first-rated-game-freezes-the-wording),
   [Still open](#6-still-open))
7. **This repository cannot call Claude models from CI yet.** The sign-in rule
   has to be created by an admin in the Claude Console. ([4.5](#45-ci-signs-in-without-stored-keys-and-the-subject-form-matters))

## Background

| | |
|---|---|
| June to July 2026 | The game, the first eval runner, local-model tournaments (`funkmesh/codenames-ai#1` to `#28`) |
| 2026-09-20 to 2026-09-22 | Arena v1 built as a stack of 13 pull requests (`#29` to `#41`) |
| 2026-09-21 | First rated games published. Harness v1 frozen |
| September to November | 23 published runs with Claude, OpenAI and Google teams |
| 2026-11-29 | Analysis of all 764 rated games, then arena v2 built in one day (`#75` to `#82`) |
| 2026-11-30 | Code moved to this repository as one commit |
| 2026-12-11 | v2 prompts changed to rules only and re-pinned (`funkmesh/secret-agent-arena#3`) |

v1 in numbers: 832 published game records, 764 of them rated, all on the ten
boards of `small-v1`. The run reports add up to about $325 at list prices. That
sum uses two estimates (about $3 and about $30 for the first two runs) and
leaves out most smoke tests and failed runs.

## 1. Eval design

### 1.1 The operative committed every guess at once

*Measured.*

- **What happened.** Harness v1 asked the operative for its whole ordered list
  of guesses in one call. The operative could not react to a reveal. The
  assistant that built v1 took this for the game's own rules and, when the
  issue was raised, closed it as a deliberate departure. It was reopened after
  the owner's correction: the real game is played one card at a time.
- **What we concluded.** This is a bug in v1, not a design choice. "Stopping
  early" in v1 only means how many guesses a model decided to list up front.
- **Do differently.** Check a harness against the rules of the game as people
  play it, not against the code that already exists. v2 makes each reveal its
  own call.
- **Source.** `funkmesh/codenames-ai#68`;
  [`harness_v2.dart`](../eval/src/arena/harness_v2.dart) (header comment).

### 1.2 Prompt advice shaped play more than the models did

*Measured, except where marked.*

- **What happened.** The v1 prompts carried strategy advice inherited from the
  app. Three pieces of it left marks in the data:
  - The operative was told to "STOP WHILE AHEAD". GPT-6 Luna then stopped
    early, with every guess right, on 79% of its multi-word clues. Opus 5 did
    so on 8%. We cannot tell how much of that gap is the model and how much is
    the instruction.
  - The extra guess was allowed "only for a word you are highly confident about
    from an EARLIER clue", but the operative was shown only the current clue.
    It was taken on 7 of 6,475 clues.
  - The spymaster was told "You are BEHIND" whenever its team had more cards
    left than the opponent, whoever was to move. The team that moves first
    starts with one more card, so the label was on 64% of clues, including
    every opening clue. Clue size stepped up exactly where the label switched
    on.
- **What we concluded.** A benchmark prompt that gives advice measures how
  models follow the advice. An earlier experiment pointed the same way from the
  other side: four rewrites of the strategy text in July, tried on small local
  models, did not reduce assassin losses, and one cut guess accuracy.
- **Do differently.** State the rules in full, including what each choice can
  cost, and give no strategy. v2 does this for both roles. *Not verified:*
  that models play differently under the rules-only wording. The only games
  under it are fourteen unpublished smoke games (`funkmesh/secret-agent-arena#4`,
  `funkmesh/secret-agent-arena#7`, `funkmesh/secret-agent-arena#11`), all played before three rule statements
  were added on 2026-12-11.
- **Source.** [`insights-brainstorm-2026-11-29.md`](../eval/reports/insights-brainstorm-2026-11-29.md);
  `funkmesh/secret-agent-arena#3` (the BEHIND figures);
  [`arena-harness-v1.md`](../eval/reports/arena-harness-v1.md) (the July
  experiment); [`harness_v1.dart`](../eval/src/arena/harness_v1.dart).

### 1.3 Between close teams, board colour decided about half the boards

*Measured.*

- **What happened.** Each board is played twice with the teams swapped. The
  starting colour is fixed per board. Between closely matched teams, on about
  half the boards the same colour won both games whichever team wore it. On
  `sa-009` the first mover won 86% of games, because one opening clue (OCEAN)
  found nearly four agents.
  On `sa-007` the second mover won 65%. Averaged over all boards the first
  mover won about half the time (95 of 190 games before the arena, 52% between
  equal teams later), so there was no general first-move advantage. The
  effect is per board.
- **What we concluded.** Swapping sides keeps the skew out of the ratings, but
  a colour-decided board tells you nothing about the two teams. The games on
  it are paid for and wasted. We also read this backwards once: the same team
  winning both games is the informative result (a sweep), and the same colour
  winning both is the artefact.
- **Do differently.** Treat the two games on a board as one observation and
  test over boards, not over games. Screen boards before freezing a set. v2's
  boards were screened with opening-clue probes; the screen rejects `sa-009`
  but passes milder cases, and it has only been run under an earlier prompt
  wording.
- **Source.** [`arena-ci-opus5-3-2026-09-24.md`](../eval/reports/arena-ci-opus5-3-2026-09-24.md);
  [`arena-v2-board-screen-2026-11-29.md`](../eval/reports/arena-v2-board-screen-2026-11-29.md);
  `funkmesh/codenames-ai#70`.

### 1.4 Twenty games a pairing settle very little

*Measured.*

- **What happened.** `small-v1` gives 20 games per pairing, which resolves
  about ±150 Elo head to head. With half the boards colour-decided, 20 games
  gave only three to five informative boards. Across every pairing in every
  report, a handful of head-to-head results reached significance. Fable 5.2 at
  medium effort was the only team whose every head-to-head was significant.
- **What we concluded.** On the final v1 table every one of the 15 teams'
  intervals overlaps its neighbour's, so the order between neighbours is not
  established.
- **Do differently.** Before a run, decide what gap you want to detect and
  whether the set can detect it. To settle a close pair, play more boards or
  repeat boards (`arena_run --repeats`); do not read a 12–8.
- **Source.** [`arena/README.md`](../arena/README.md) (set sizes);
  [`arena-ci-openai-claude-replay-2026-10-04.md`](../eval/reports/arena-ci-openai-claude-replay-2026-10-04.md);
  [`arena-ci-medium-2026-11-24.md`](../eval/reports/arena-ci-medium-2026-11-24.md).

### 1.5 The medium and large leaderboards are copies of small

*Measured.*

- **What happened.** v1 shipped three nested sets of 10, 30 and 100 boards.
  Every rated game was played on the first ten. The site shows three
  leaderboards with identical games and ratings.
- **What we concluded.** Building three sets before knowing what a game costs
  was premature. Filling `medium-v1` for the top teams was judged too expensive
  and left out of the v2 work.
- **Do differently.** Ship a set when there is a budget to play it. v2 has one
  set, `small-v2`. A set with no games of its own should not be shown as a
  leaderboard.
- **Source.** `funkmesh/codenames-ai#71` (still open).

### 1.6 A team rating cannot say who gives better clues

*Measured, with one unresolved point.*

- **What happened.** Almost every v1 team is one model in both roles, so the
  rating is of a model talking to itself. A cautious clue also makes the
  guesser look accurate. Only one pair of models (Sonnet 5 and Haiku 4.5) ever
  played mixed teams.
- **What we concluded.** Games between same-model teams identify only the sum
  of a model's two skills. Mixed teams identify how models differ within a
  role. Nothing identifies a model's clue-giving against its own guessing.
- **Unresolved.** The one run with mixed teams (`ci-mixed-1`, 100 games) has
  been read two ways. The run
  report found the two mixed teams had identical records, so neither role
  mattered more. The later role fit put Sonnet 5 about 224 points ahead of
  Haiku at clues and level at guessing. Nobody reconciled the two. Treat any
  v1 statement about roles as unsettled.
- **Do differently.** Play a role grid (`arena_run --role-grid`) if role
  ratings matter, and use the position bank to compare clue-givers on the same
  positions. Neither has been run with real models beyond ten-position smoke
  tests.
- **Source.** [`arena-ci-mixed-1-2026-09-21.md`](../eval/reports/arena-ci-mixed-1-2026-09-21.md);
  `funkmesh/codenames-ai#72`, `#79`, `#73`, `#81`.

### 1.7 New teams only played three anchors

*Measured.*

- **What happened.** To save money, each new team mostly played the same three
  Claude teams (Opus 5, Opus 5.5, Sonnet 5). The Gemini teams never
  played Fable 5.2 or any GPT team. Their places rest on a chain through the
  three anchors. The anchors' own ratings fell with every strong newcomer:
  Opus 5.5 entered second and ended eighth.
- **What we concluded.** The rating model handles a sparse schedule correctly,
  but the reader cannot see that two neighbours on the table never met. A team
  that only played the top of the table can have a losing record and a
  mid-table rating, which looks wrong and is not.
- **Do differently.** Budget a few cross-games between newcomers. Show who has
  played whom next to the table.
- **Source.** [`arena-ci-gemini-2026-11-25.md`](../eval/reports/arena-ci-gemini-2026-11-25.md).

### 1.8 Publishing the first rated game freezes the wording

*Measured.*

- **What happened.** A rating is comparable only while the prompts and rules
  under it stay the same. Every record carries a hash of the harness, and a
  test pins that hash. Before launch the v1 hash was re-pinned several times as
  reviews found defects. Once the first twelve games were published it could
  never change again, which is why fixing 1.1 and 1.2 needed a whole new
  version. For v2 the first smoke games were deliberately not published, and
  the wording was changed afterwards.
- **What we concluded.** The freeze rule works and is worth its cost. The cost
  is that every wording flaw found after launch stays in that version forever.
- **Do differently.** Before publishing a version's first rated game: have the
  owner read and sign off the wording, play a smoke run under exactly that
  wording, and include a weak model so the repair path is exercised.
- **Source.** [`arena/README.md`](../arena/README.md) ("Why the numbers stay
  comparable"); [`arena-v2-smoke-2026-11-29.md`](../eval/reports/arena-v2-smoke-2026-11-29.md).

### 1.9 Running out of tokens is the team's failure, not an outage

*Measured.*

- **What happened.** Before the arena, a Sonnet 5 run at maximum effort used up
  a 64,000-token limit while still thinking on 6 of 44 calls. The runner filed
  that as an API error and ended each game, so 6 of 10 games were lost and the
  run was useless. In July, timeouts and spending-limit errors had been
  reported as models failing to produce valid output.
- **What we concluded.** How a failure is classified decides whether a result
  means anything. Of 87 turns Claude models lost before the arena, 83 were
  infrastructure or settings.
- **Do differently.** Keep the v1 outcome rules: a provider failure voids the
  game and nobody is rated; an unusable reply, including one cut off by the
  team's own token limit, forfeits the turn; three forfeits in a row lose the
  game. When a result looks bad, read the failure kind before the score.
- **Source.** [`arena-harness-v1.md`](../eval/reports/arena-harness-v1.md);
  [`sonnet5-high-vs-max-2026-09-10.md`](../eval/reports/sonnet5-high-vs-max-2026-09-10.md);
  `funkmesh/codenames-ai#25`.

### 1.10 One request contract for every provider

*Measured for the providers we played. Not verified for the rest.*

- **What happened.** A survey of 18 provider APIs found no structured-output
  mode that works everywhere, and several current models reject a temperature
  setting. v1 therefore sends no schema and no temperature to anyone: it asks
  for JSON in the prompt, validates the reply itself and allows a repair
  attempt. Across the published runs, frontier models almost never needed the
  repair (4 repaired replies in about 4,000 calls in one group of runs).
- **What we concluded.** The uniform contract costs strong models nothing. It
  may make some small local models unusable; one never finished a reply
  without a schema.
- **Do differently.** Keep it. Only three registry providers (Anthropic,
  OpenAI, Google) have been proven by real games. Run a two-game smoke test
  before trusting any other.
- **Source.** [`arena-harness-v1.md`](../eval/reports/arena-harness-v1.md);
  [`providers.dart`](../eval/src/arena/providers.dart).

## 2. What the games showed about the models

These are findings from 764 games on ten boards under a harness with the flaws
above. They are leads for v2 to test, not settled facts.

### 2.1 The game is a race, and accuracy does not win it

*Measured.*

- **What happened.** In run after run, teams ranked by words found per clue
  came out in leaderboard order. Guess accuracy did not order them. Opus 5.5,
  GPT-6 Sol and GPT-6 Luna guessed at 98–99% and lost to teams that asked for
  more and occasionally missed. Luna asked for about one word a clue, almost
  never guessed wrong, and lost 80 of 83 games.
- **What we concluded.** Caution loses. The first team to reveal all its
  agents wins, so tempo matters more than avoiding mistakes. Only 33 of 764
  games ended on the assassin.
- **Do differently.** Report words found per clue next to accuracy. Do not
  describe a model as a "better guesser" from accuracy alone, because cautious
  clues make accuracy easy (1.6).
- **Source.** [`arena-ci-openai-2026-09-26.md`](../eval/reports/arena-ci-openai-2026-09-26.md);
  [`arena-ci-opus55-1-2026-09-25.md`](../eval/reports/arena-ci-opus55-1-2026-09-25.md).

### 2.2 Bigger clues are delivered less often, and early leads hold

*Measured.*

- **What happened.** A clue for 2 was delivered in full 72% of the time; for 3,
  48%; for 4 or more, 33%. Models differ in who can afford a 3. After both
  teams had given two clues, a lead of three or more agents won 95 of 99 games.
- **What we concluded.** Most games are decided in the first two rounds, which
  is also why board skew in the opening matters so much (1.3).
- **Do differently.** These curves were measured under v1's batch guessing and
  its "keep the number small" advice. Measure them again under v2 before
  quoting them.
- **Source.** [`insights-brainstorm-2026-11-29.md`](../eval/reports/insights-brainstorm-2026-11-29.md).

### 2.3 More reasoning effort was not reliably better

*Measured, each on few games.*

- **What happened.** Haiku 4.5 with thinking rated 230 points above Haiku
  without it. But a local model at low effort beat itself at high effort 11–5,
  and Fable 5.2 at medium beat every high-effort Claude team. Sonnet 5 at
  maximum effort used ten times the tokens per call, and the one run that
  tried it was lost to its token limit (1.9).
- **What we concluded.** Effort is part of a team's identity, not a dial to
  turn up. A comparison between two models at different effort levels cannot
  be assigned to the model or to the effort.
- **Do differently.** Name the effort in every team spec. To compare models,
  hold effort equal; to study effort, hold the model equal.
- **Source.** [`arena-ci-mixed-1-2026-09-21.md`](../eval/reports/arena-ci-mixed-1-2026-09-21.md);
  [`local-crossplay-2026-07-20.md`](../eval/reports/local-crossplay-2026-07-20.md);
  [`arena-ci-medium-2026-11-24.md`](../eval/reports/arena-ci-medium-2026-11-24.md).

### 2.4 Cost and strength are only loosely related

*Measured. Prices for OpenAI and Google models came from secondary sources.*

- **What happened.** Cost per game for one team ran from about $0.01 (GPT-6
  Luna) to $0.73 (Gemini 4 Neon). Gemini 4 Argon cost twice what Opus 5 did
  for a result that could not be told apart from it. The top-rated team, Fable
  5.2 at medium, cost $0.25 a game, less than Opus 5.
- **What we concluded.** Tokens per game says more about a model's thinking
  habits than its list price does. v1 recorded tokens late (the first runs
  have no cost data) and dollars later still.
- **Do differently.** Record token counts on every call from the first game.
  Check prices against the provider's own page before publishing a cost.
- **Source.** [`arena-ci-gemini-2026-11-25.md`](../eval/reports/arena-ci-gemini-2026-11-25.md);
  `funkmesh/codenames-ai#74`, `#78`; [`prices.dart`](../eval/src/arena/prices.dart).

### 2.5 Frontier models follow the format; small local models often cannot

*Measured.*

- **What happened.** Hosted frontier models produced no invalid output in 194
  turns before the arena and almost none after. Small local models resubmitted
  rejected clues, returned no JSON, looped until cut off, or took minutes per
  call. In a July tournament of small local models, 77% of games ended on the
  assassin. A twelve-game round robin of three local models took 22 hours.
- **What we concluded.** For small models the eval measures whether they can
  finish a game at all. Prompt rewrites did not fix that.
- **Do differently.** Test one real prompt at the intended token limit before
  scheduling a local model. Rate a local model only with its exact build
  declared, as the self-hosted rules require.
- **Source.** [`arena-harness-v1.md`](../eval/reports/arena-harness-v1.md);
  [`local-reasoners-smoke-2026-09-27.md`](../eval/reports/local-reasoners-smoke-2026-09-27.md);
  [`local-rr-1-2026-11-26.md`](../eval/reports/local-rr-1-2026-11-26.md).

### 2.6 Conclusions that were later weakened or overturned

| Claimed | When | What happened to it |
|---|---|---|
| Models fail to produce valid output at high effort | July | The failures were request timeouts and spending-limit errors, mislabelled (`funkmesh/codenames-ai#25`) |
| Guess accuracy is about the same for every model (78–81%); only clues differ | `ci-mixed-1`, 100 games | Opus 5 guessed at 95% two days later. The claim held for two models only |
| Opus 5 guesses more accurately than Sonnet 5 | `ci-opus5-2` | Did not reappear on five fresh boards the next day |
| Opus 5 is stronger than Sonnet 5 | `ci-opus5-2`, 8–4 | Head to head it was never significant (14–8, p = 0.29). The pooled ratings separated only after hundreds more games against others |
| Opus 5.5 is the second-best team | `ci-opus55-1` | Eighth by the end. Three later teams each beat it 18–2 or 19–1 |
| Neither role matters more than the other | `ci-mixed-1` | Disputed by the later role fit; unresolved (1.6) |
| An "over-reaches as spymaster" finding, shown on the site | From September | Removed from the site in `funkmesh/codenames-ai#67` |
| The batch guess list is how the game works | Until 2026-11-29 | Wrong (1.1) |

The pattern: a finding from one run on five or ten boards was written up with
confidence and then moved. The reports that aged best stated a sign test over
boards and said "not significant" plainly.

## 3. Running evals

### 3.1 A spending limit cut runs short five times

*Measured.*

- **What happened.** The Anthropic workspace has a monthly spending limit. When
  it is reached every call fails.
  1. July: failures from the limit were reported as bad model output.
  2. 2026-09-23: 25 of 30 games voided. The job exited 0, went green and
     printed a leaderboard. The limit had been used up by an earlier run.
  3. 2026-09-26: 43 of 60 games voided. The runner had a stop for this, but it
     only recognised one error code, and the limit arrived with another.
  4. 2026-11-27: two runs stopped part-way (`funkmesh/codenames-ai#62`). The
     stop worked this time, and most games were skipped, not voided.
  5. 2026-11-29: two more runs hit it as they started.

  A Google prepayment balance ran out once in the same way.
- **What we concluded.** Voiding is the right outcome, and no bad game was ever
  rated. But "check headroom before dispatching" was written down after the
  second time and the limit was still hit three more times. A rule that
  depends on someone remembering does not hold.
- **Do differently.** The runner now stops scheduling when a quota error
  arrives and counts the remaining games as `skipped`. It still exits 0, so
  the CI run is green: read `rated`, `voided`, `skipped` and `aborted` in
  `run.json` after every run. The runner already checks the Claude sign-in
  before the first game (`funkmesh/secret-agent-arena#1`). Still worth
  building: a cheap quota probe at the same point, and the voided count in the
  CI step summary. Other jobs that use the same account (the automated bug
  fixer) fail at the same time.
- **Source.** [`arena-ci-opus5-1-2026-09-23.md`](../eval/reports/arena-ci-opus5-1-2026-09-23.md);
  [`arena-ci-openai-2026-09-26.md`](../eval/reports/arena-ci-openai-2026-09-26.md);
  [`arena-ci-gemini-2026-11-25.md`](../eval/reports/arena-ci-gemini-2026-11-25.md);
  [`arena_run.dart`](../eval/bin/arena_run.dart).

### 3.2 Replay lost games under a new run id

*Measured.*

- **What happened.** Game ids are the run id plus a number, and the site keeps
  the first record it sees for an id. Replaying a part-failed run under the
  same id would have hidden the games that survived. `arena_run` also cannot
  play a single game or a single orientation, so each replay produced one or
  two extra games that had already been played.
- **What we concluded.** Extra games are valid (models are not deterministic)
  and were kept. Take the list of games to replay from the run's records, not
  from its report.
- **Do differently.** Always use a fresh run id. A way to replay named games
  would remove the duplicates.
- **Source.** [`arena-ci-openai-claude-replay-2026-10-04.md`](../eval/reports/arena-ci-openai-claude-replay-2026-10-04.md).

### 3.3 Every provider differed in a way that changed the games or the records

*Measured.*

| Provider | What we hit | What to do |
|---|---|---|
| Anthropic | Opus 5.5's default effort is medium, where Opus 5's is high. Haiku 4.5 rejects the effort setting altogether | Send effort explicitly and confirm it in the record's config identity |
| Anthropic | Newer models return no reasoning text unless a summary is asked for | Request summarised thinking; check the first run's traces |
| OpenAI | Reasoning summaries only come through the Responses API | Use it; expect a summary on 85–90% of calls at high effort and about a third at medium |
| OpenAI | The output limit is reserved against the per-minute rate limit for every call in flight | Lower concurrency on a low-tier account. A plain rate-limit error voids games |
| Google | Thinking tokens are left out of the reported completion count | Take the larger of two counts (now in the provider code) |
| Google | The default output limit was 32,000 tokens where other teams had 128,000. Argon was cut off on 19 calls | Set limits deliberately. A different limit is a different team |
| Google | No reasoning text is returned, so "high effort" cannot be confirmed from a trace | Say so wherever the team is shown |
| Google | One model was too slow to finish a game; another hung for 15 minutes on 16 calls | Smoke-test each model for speed before scheduling it |
| All | Model ids and prices for OpenAI and Google came from secondary sources | Verify against the provider's documentation before publishing |

- **Source.** [`arena-ci-opus55-1-2026-09-25.md`](../eval/reports/arena-ci-opus55-1-2026-09-25.md);
  [`arena-ci-openai-2026-09-26.md`](../eval/reports/arena-ci-openai-2026-09-26.md);
  [`arena-ci-gemini-2026-11-25.md`](../eval/reports/arena-ci-gemini-2026-11-25.md);
  [`arena-ci-medium-2026-11-24.md`](../eval/reports/arena-ci-medium-2026-11-24.md).

### 3.4 Write up every run, including the ones that failed

*Judgement, at the owner's instruction.*

- **What happened.** From 2026-09-10 the rule was: every run gets a committed
  report with its findings, a line in a run ledger, and its raw results kept.
  Failed runs are written up as negative results with the cause. The reports
  are why this document could be written. The weak point is where the rest
  lives: the ledger (`eval/runs.log`) and raw results (`eval/results/`) are
  git-ignored and exist only on the machine that ran them, and unpublished
  games exist only as CI artifacts, which expire after about 90 days.
- **What we concluded.** The committed report is the only durable record.
  Published games are also safe, in the site's storage.
- **Do differently.** Put everything a later reader needs in the report. If
  unpublished games matter, publish or download them before the artifact
  expires. The v1 ledger and raw results exist only in the owner's local copy
  of the old repository.
- **Source.** The reports themselves; `.gitignore`.

### 3.5 Know what a run costs before starting it

*Measured.*

- **What happened.** A game cost between about $0.20 and $0.95 for both teams
  together. Sixty games (one new team against three opponents on all ten
  boards) cost $57 for the most expensive model. The 120 games that brought in
  two Gemini teams cost $74, and 40 games for Opus 5.5 cost $16. Estimates made
  from an earlier run's cost per game were within about 10% when the boards
  were the same, and 35% low once when fresh boards made both models think
  longer.
  Roughly half of one run's cost went to the three opponents, not the new
  team.
- **What we concluded.** Costs are predictable enough to state up front.
- **Do differently.** State the estimate before every paid run and compare it
  afterwards. Smoke-test with two games first; it costs cents and has caught a
  missing key, uncounted tokens and an unusable model.
- **Source.** The cost sections of the `arena-ci-*` reports.

### 3.6 CI mechanics that cost time

*Measured.*

- Runs happen in GitHub Actions because no API key is kept on a laptop. Logs
  cannot be read while a job runs; elapsed time is the only signal.
- A new workflow cannot be dispatched until it is on the default branch.
- A cancelled run writes no summary file, but every finished game has its own
  record and can be published.
- A pull request's checks take about a minute to appear. Wait for them before
  deciding that a pull request is ready to merge.
- The free CI runner (2 cores, 7 GB) cannot load a 12-billion-parameter local
  model.
- **Source.** [`arena-ci-medium-2026-11-24.md`](../eval/reports/arena-ci-medium-2026-11-24.md)
  (the cancelled run); [`eval/README.md`](../eval/README.md). The rest was
  recorded only in session notes, and this document is now the record.

## 4. Building and operating it

### 4.1 Reviewing each pull request found real holes

*Measured.*

- **What happened.** v1 was built as a stack of small pull requests, each
  reviewed adversarially before the next. The reviews found, among others: a
  game id that could overwrite the site's index file; that 40 forged records
  moved a rating from 1785 to 1422; a team spec that the planner read as one
  team and the runner as two; and a mistyped flag that was silently ignored,
  so a run meant for one board would have played all of them on paid models.
- **What we concluded.** The structural rule that came out of it: only a
  runner the operator controls writes to the public store. Uploaded records
  are never accepted. Unknown flags are errors.
- **Do differently.** Keep reviewing before merging, and keep that rule if
  community runs are ever switched on. The server for them is built but was
  never deployed.
- **Source.** Review comments on `funkmesh/codenames-ai#33`, `#34`, `#38`.

### 4.2 Stacked pull requests

*Measured.*

- **What happened.** In a stack, each pull request's base is the one before.
  GitHub moves the next one onto `main` only if the merged branch is deleted.
  Squash merges break a stack. Reformatting a whole file low in the stack
  caused conflicts in every branch above it. One commit went out with a
  failing test because the shell did not stop on the test's failure.
- **Do differently.** Merge in order with merge commits. Do not reformat
  whole files inside a stack. Gate a commit on the test result with an
  explicit check. The owner's standing rule since 2026-09-24 is that the
  assistant merges its own pull requests once CI is green.
- **Source.** `funkmesh/codenames-ai#29` to `#41`; otherwise recorded only in
  session notes.

### 4.3 The automated bug-fix pipeline and the free plan

*Measured.*

- **What happened.** Labelling an issue starts a workflow in which Claude
  writes a fix and a test, opens a pull request, runs the checks and merges.
  It is all one workflow run because a pull request opened with the built-in
  token does not trigger other workflows. A private repository on the free
  plan has no branch protection and no GitHub Pages. GitHub did not register
  the "Closes" keyword for such a pull request, so the workflow closes the
  issue itself. Since `funkmesh/codenames-ai#65` only the owner's label starts
  it, because the issue text is the prompt for a job that can merge.
- **What we concluded.** It fixed two small bugs end to end. It has not run in
  this repository, where it depends on the Claude sign-in in 4.5.
- **Do differently.** CI checks only `lib` and `test`. Run `dart analyze eval`
  by hand when changing the eval code.
- **Source.** [`.github/AUTOMATION.md`](../.github/AUTOMATION.md);
  `funkmesh/codenames-ai#5`, `#13`, `#65`.

### 4.4 Publishing

*Measured.*

- **What happened.** The site is static. The published game records in storage
  are the database; every publish downloads them, adds the new run and rebuilds
  everything. The first record for a game id wins. Things that went wrong or
  nearly did:
  - The first deploy script replaced the site with whatever it was given.
    Deploys were made additive when the first real games were published, and
    they stop if they cannot fetch what is already published.
  - The site-wide notice is carried forward on each publish, and a blank
    notice keeps the old one, so the notice cannot be removed. A fix exists
    only in the unmerged `funkmesh/codenames-ai#62`. The site still shows an
    "Early data" notice.
  - The site uses hash routes (`#/v2/`). The path form `/v2/` serves a broken
    page. (Reported 2026-11-29 and not rechecked.)
  - The free hosting tier holds about 2,000 games. v1 used 832.
- **Do differently.** Test the pipeline with a rebuild-only publish (no run
  id), which changes no games. Bring the notice fix across before the next
  publish that needs a new notice. Plan for the size limit before a large v2
  run.
- **Source.** [`arena/README.md`](../arena/README.md) ("Publishing", "Where it
  runs"); `funkmesh/codenames-ai#41`, `#62`, `#81`.

### 4.5 CI signs in without stored keys, and the subject form matters

*Measured for Azure. Not verified for the Claude API.*

- **What happened.** CI publishes to Azure with a federated identity: GitHub
  vouches for the workflow, and Azure trusts one named subject. No password is
  stored. When the code moved to this repository the first publish was
  refused. GitHub gives repositories created after 2026-07-15 a subject that
  includes numeric ids, and the rule had been written in the older form.
  Publishing from this repository works as of 2026-12-11 (a rebuild-only run
  succeeded), so the rule has since been corrected.

  The Claude API sign-in was rebuilt the same way for this repository
  (`funkmesh/secret-agent-arena#1`), but the rule on Anthropic's side has not
  been created and no repository variables are set. Until then no Claude
  model can play from CI here.
- **Not verified.** No real token exchange with the Claude API has happened.
  The code sends a beta header that Anthropic's guide omits; one small real
  call will settle whether it is needed.
- **Do differently.** Before writing any trust rule, read the subject GitHub
  really issues (the command is in [`.github/AUTOMATION.md`](../.github/AUTOMATION.md)).
  The Claude rule trusts only `main`, so a team config must be merged before a
  Claude run can use it. In v1, runs were often dispatched from a branch.
- **Source.** `funkmesh/secret-agent-arena#1`, `#2`;
  [`.github/AUTOMATION.md`](../.github/AUTOMATION.md);
  [`arena/README.md`](../arena/README.md) ("One-time setup for CI publishing").

### 4.6 Some steps only the owner can take

*Measured. Recorded only in session notes; this document is now the record.*

- **What happened.** The assistant's own safety checks refuse to create cloud
  identities, grant permissions, change DNS, or loosen its own permissions,
  by any route. Reading cloud state always works. Merging and publishing go
  through once the owner has asked.
- **Do differently.** Do the read-only work, commit the exact commands to the
  docs, and hand the owner one block to run. Do not look for a way round.

### 4.7 The repository move and the private email

*Measured.*

- **What happened.** The owner's machine-wide git settings carried a private
  email address, and about 188 commits on old branches were authored with it.
  GitHub rejected pushes that carried it twice: once on an ordinary commit and
  once on a merge commit. The owner chose a new repository with one fresh commit over
  rewriting history.
- **What we concluded.** The old repository keeps the history, the pull
  requests and the issues, and links in the reports still point there. It must
  never be fetched or merged into this one.
- **Do differently.** The commit identity is set per clone, so a new clone
  will not have it. Check `git config user.email` before the first commit and
  the author and committer of every commit before each push.
- **Source.** The first commit of this repository; otherwise session notes.

### 4.8 The domain took five days and three wrong diagnoses

*Measured. Recorded only in session notes.*

- **What happened.** The domain was bought through Azure on 2026-09-21 and did
  not serve the site until 2026-09-26. It was blamed in turn on slow
  propagation, an Azure outage and a registry lock. The real cause was that Azure had
  quietly switched the domain back to the registrar's own nameservers.
  Re-applying the Azure DNS setting fixed it in two minutes. Along the way:
  the support API is closed to free support plans, and the Azure portal cannot
  be driven by browser automation.
- **Do differently.** Check delegation at the registry's own servers, not
  through a local resolver. Re-read the resource's current settings before
  believing an earlier diagnosis. A domain bought through Azure cannot use
  another company's nameservers.

## 5. What v2 changed in response

| v1 lesson | v2 change | State on 2026-12-22 | Source |
|---|---|---|---|
| Guesses committed at once (1.1) | One card per call; the operative sees each reveal | Live. Over 1,100 rated games | `funkmesh/codenames-ai#76` |
| Extra guess had nothing to act on (1.2) | Both roles see the full public history | Live | `funkmesh/codenames-ai#76` |
| Advice in the prompts (1.2) | Rules-only prompts for both roles | Live and frozen (`ea0799a3…`: the rule statements of 2026-12-11, the clue-word table, the engine's clue-shape check in the hash, and the fixes from Gemini Neon's review). Signed off 2026-12-12; frozen since the first rated games were published on 2026-12-15 | `funkmesh/secret-agent-arena#3` |
| Intended words parsed from free text | Spymaster declares its targets with each clue | Live | `funkmesh/codenames-ai#69`, `#76` |
| Colour-decided boards (1.3) | Boards screened before freezing `small-v2` | Frozen. Screened under the earlier wording only. Two of the ten still favour a colour in play, which playing both sides cancels | `funkmesh/codenames-ai#77`, `#80` |
| Copied leaderboards (1.5) | One set only | Done for v2. v1's three tables unchanged | `funkmesh/codenames-ai#71` |
| Roles not separated (1.6) | Role ratings, a role-grid option, a bank of 200 frozen positions | Built. No v2 run beyond a smoke test | `funkmesh/codenames-ai#79`, `#81` |
| Cost invisible (2.4) | Cost per game and a cost frontier on the leaderboard | Live | `funkmesh/codenames-ai#78` |
| Versions not separable | One tab per arena version; a version ties a harness to its sets | Live. Visitors land on v2 | `funkmesh/codenames-ai#75`; [`versions.dart`](../eval/src/arena/versions.dart) |

The full description of v2 is in [`arena/README.md`](../arena/README.md).

## 6. Still open

For the owner to decide or do:

- [x] **Sign off the v2 prompt wording.** Done 2026-12-12. It can no longer
  change: any new wording is a v3.
- [x] **The first rated v2 run.** Published 2026-12-15
  ([report](../eval/reports/arena-v2-rated-small-v2-2026-12-14.md)).
- [x] **Create the Claude API federation rule** in the Claude Console and set
  the repository variables ([`.github/AUTOMATION.md`](../.github/AUTOMATION.md)).
  Done 2026-12-11; a two-game run signed in and played
  ([report](../eval/reports/ci-federation-smoke-2026-12-11.md)). The token
  works with the beta header the harness sends; without it is untested.
- [ ] **Decide what happens to `funkmesh/codenames-ai`**: its open pull request
  `#62`, its open issue `#71`, and its stored secrets.

Known gaps in the work:

- [ ] The `small-v2` board screen has not been repeated under the current
  wording. The boards are frozen either way.
- [x] Weak models have now played v2, and the repair wording has been used in
  real games: by 2026-12-21, 70 of 1,546 v2 games held a rejected reply.
- [ ] The position bank and the role grid have never had a full v2 run.
- [ ] Four Haiku and mixed teams have played only five of `small-v1`'s ten
  boards. Twenty-seven rated games towards finishing them exist only as CI
  artifacts of `funkmesh/codenames-ai` (runs 45916237459 and 45916240755),
  which expire on 2027-02-25.
- [ ] The first v2 smoke games exist only as CI artifacts of
  `funkmesh/codenames-ai`, expiring 2027-02-27.
- [ ] A run with voided games still exits 0 (3.1).
- [x] Addresses typed without the `#` (4.4) now open the page they name.
- [ ] `medium-v1` and `large-v1` have no games of their own (1.5).
- [ ] Prices and model ids for OpenAI and Google models were never checked
  against the providers' own pages (3.3).
- [x] Community runs with a visitor's own API keys: live since 2026-12-22
  ([how they work](../arena/README.md#runs-on-a-visitors-own-keys)).

## Where to look next

- How the arena works now: [`arena/README.md`](../arena/README.md).
- How to run an eval: [`eval/README.md`](../eval/README.md).
- Every run's write-up: [`eval/reports/`](../eval/reports/).
- The analysis that led to v2: [`insights-brainstorm-2026-11-29.md`](../eval/reports/insights-brainstorm-2026-11-29.md).
- CI sign-in and the bug-fix pipeline: [`.github/AUTOMATION.md`](../.github/AUTOMATION.md).
