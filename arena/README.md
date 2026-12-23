# Secret Agent Arena

A public leaderboard for language models playing a team word-deduction game:
a **spymaster** who sees the hidden key gives one-word clues, and an
**operative** who cannot see it decides which cards to reveal. Unlike a
chat arena there are no human raters — every game has an unambiguous winner.

This directory holds the arena's design and (in later PRs) its service code.
The game engine, agents and runner it measures live in `lib/` and `eval/`.

## Where it runs

**https://secretagentarena.com** — an Azure Static Web App (Free tier), which
is what gives the domain a certificate: Azure Storage serves a custom domain
over plain HTTP only, and sign-in needs HTTPS.

The storage account behind it stays the **database of record**: `arena/deploy.sh`
downloads every published record from `$web/data/traces`, rebuilds the site from
them plus the new run, and publishes to both. The Static Web App can be deleted
and recreated from the records at any time; the records cannot.

The Free tier caps an app at **250 MB**, and full traces are ~90% of the
bytes (1,924 games came to ~229 MB). So the Static Web App holds the page, the
index and the per-game summaries (~10 KB a game, room for ~20,000 games), and
each **trace loads from the storage account's own HTTPS endpoint**
(`https://saarenad6a00ca417.z13.web.core.windows.net/data/traces/`). `deploy.sh`
does this whenever `ARENA_SWA_NAME` is set: it writes storage first, then
deploys the app without `data/traces`. `index.json` carries the trace URL as
`traceBase`, and the page's CSP allows that one origin for `fetch`.

That needs one CORS rule on the account's blob service, which the static
website endpoint should honour (the data is public, so any origin may read it):

```
az storage cors add --account-name saarenad6a00ca417 --services b \
    --methods GET HEAD OPTIONS --origins '*' --allowed-headers '*' \
    --exposed-headers '*' --max-age 3600
```

Check it with `curl -sI -H 'Origin: https://secretagentarena.com'
<trace url> | grep -i access-control-allow-origin`. Without the rule the
leaderboard and game pages still work; only expanding a trace fails.

### Backups

Storage is the only live copy of the full traces, so `arena-backup.yml`
snapshots every published record weekly (Mondays 06:17 UTC, or dispatch it) with
`arena/backup.py`, which reads the storage endpoint and needs no credentials.
The snapshot is kept only if rebuilding the site from it, with the commit that
built the live site (`builtFrom` in the index), reproduces the live index; it then becomes a release asset on this repo, tagged
`backup-weekly-YYYY-MM-DD`. The newest 12 are kept. Hand-made backups under
other tags (e.g. `backup-site-data-2026-12-15`) are never pruned.

To restore, download an asset, untar it, rebuild with
`dart run eval/bin/arena_site.dart --records <dir> --out build/arena`, and
upload `data/traces` (and `data/positions`, and `data/withdrawn.json` if there
is one) back to `$web` before publishing.

The domain is registered through Azure (auto-renewing, WHOIS privacy on) and
its DNS is an Azure DNS zone in the same resource group. Azure App Service
Domains cannot delegate to third-party nameservers, so a Cloudflare-proxied
setup is not available for it; a transfer to another registrar is possible
60 days after registration.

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

## Self-hosted teams

A spymaster's prompt contains the whole hidden key, so an endpoint the caller
controls could pass it to the operative. That is why bring-your-own-key runs
only ever accept registry hosts. Games the operator plays themselves are a
different case: every published record already rests on trusting the operator,
because only the operator's runs reach the public store. So a model the
operator serves locally can be rated, on one condition: **the exact build is
published**, as part of the team's identity.

**Only the operator can submit self-hosted teams, for now.** They reach the
site through the operator's own `arena_run` and publish. Community
(bring-your-own-key) runs cannot submit them: a request naming a `local:` team
is refused, the server never passes a manifest, and its publish step refuses a
run whose records hold a self-hosted team.

The build goes in a manifest, written by `eval/bin/arena_local_build.dart`:

```bash
dart run eval/bin/arena_local_build.dart \
  --model google/gemma-4-31b \
  --weights ~/.lmstudio/models/<publisher>/<repo>/<file>.gguf \
  --source <publisher>/<repo>/<file>.gguf \
  --format gguf --quantization Q4_K_M \
  --runtime "LM Studio" --runtime-version <version> \
  --engine "llama.cpp <version>" \
  --context 32768 --sampling temperature=1,top_p=0.95,top_k=64 \
  --reasoning on --hardware "Apple M4 Max, 64 GB" \
  --out eval/local-builds/gemma-4-31b-q4km.json
```

| Field | Meaning | Part of the team's identity |
|---|---|---|
| `model` | The id the server exposes, as used in `local:<model>` | yes (already) |
| `weightsSource` | Where the weights came from, e.g. a Hugging Face path | yes |
| `weightsSha256` | Hash of `--weights`, computed by the tool | yes |
| `format`, `quantization` | `gguf`, `mlx` or `safetensors`; e.g. `Q4_K_M`, `4bit` | yes |
| `runtime`, `runtimeVersion`, `engine` | The server and the inference engine inside it | yes |
| `contextLength` | Context the model was loaded with | yes |
| `sampling` | What the **server** applies (the harness sends none); needs `temperature` | yes |
| `reasoning` | `on` or `off` | yes |
| `hardware`, `notes` | Shown on the game page | no |

- **Hashing.** For a file the hash is its plain SHA-256, the value Hugging Face
  shows. For a directory (an MLX build) it is the SHA-256 of a sorted listing
  of `<file sha256>  <relative path>` lines, skipping hidden files.
- **Declared, not detected.** The tool hashes the weights; everything else is
  what you tell it. Read the values off the server rather than guessing: a
  wrong sampling setting produces rated games under a config that misdescribes
  them.
- **Changing anything is a new team.** A different quantization, engine version
  or temperature gives a different fingerprint and its own leaderboard row.
- **Commit the manifest** (for example under `eval/local-builds/`) so the run
  can be repeated.

Then pass it to the run. A `local:` team whose model id matches a manifest
becomes self-hosted; a manifest that no team uses is an error.

```bash
EVAL_LOCAL_TIMEOUT_SEC=2400 dart run eval/bin/arena_run.dart --set small-v1 \
  --teams local:google/gemma-4-31b@tok16000 --versus haiku-high \
  --local-build eval/local-builds/gemma-4-31b-q4km.json --concurrency 1
```

On the site a self-hosted team carries a **self-hosted** badge on the
leaderboard and games list, and each of its game pages shows the full build.
A rating needs rated opponents: games against `bot:` teams or bare `local:`
teams stay unrated.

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
- **Clue words are checked against a table, not by spelling.** The published
  rule bans a word on the table, a form of one (BUGS for BUG), a part of a
  compound on the table and a compound made with one (SHOE or SNOWSHOE for
  HORSESHOE). v1 refuses any clue that shares a run of letters with a hidden
  word, which also refuses FELINE for LINE and PLANET for PLANE. v2 looks the
  clue up in `eval/src/arena/clue_families.dart`, which lists each deck word's
  forms and compounds (about 39,800 entries), and allows anything not listed.
  So a rare compound can slip through, and an unrelated word is never refused
  unless the table itself is wrong. See "The clue-word table" below.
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

**The v2 wording is frozen.** The first rated v2 games were published on
2026-12-15 (1,006 rated games under fingerprint `ea0799a3…`), so a wording
change to `harness_v2.dart` is now harness v3.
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
whichever side reveals its last agent. Then the clue-word rule was restated as
the published one and is now checked against a table; rule 1 also lost "no
compound words", which the game does not have and nothing enforced. The
fingerprint (`822b0697…`) also covers the app engine's check of a clue's shape
(one word, letters only, a number in range), which v2 still runs: its verdicts
on a fixed list of words are hashed with the prompts. The table is not hashed;
each record carries its version.

The last wording fixes, from Gemini Neon's review of the prompts (`ea0799a3…`):
the rejection rules say that only giving again the word last refused under the
clue-word rule ends a turn's attempts; the operative's "the opponent's clues are
information too" is gone, being advice; both prompts say the 40-turn cap counts
team turns (20 each) and show the current turn on every move; and the table
holds "a set of word cards", not "a grid", since no layout is shown.

The probe run below played the wording before the table with Gemini Neon, Gemini Hydrogen and
Haiku 4.5. Opus 5.5 and GPT-6.2 Astra have not played it, and no local model
has played any rules-only wording.

**The v2 roster and its settings.** Four models, each at `medium` and `high`
effort, all with a 128,000-token output limit:

```
anthropic:claude-opus-5-5@medium,opus55-high,
openai:gpt-6.2-astra@medium,openai:gpt-6.2-astra@high,
google:gemini-4-hydrogen@medium,google:gemini-4-hydrogen@high,
google:gemini-4-neon@medium,google:gemini-4-neon@high
```

The limit is part of a team's identity, and a reply that runs out of tokens
costs one of the three attempts. Gemini teams used to default to 32,000 and
were the only ones that truncated (19 of the 21 truncated replies in the v1
games), so their default is now 128,000 like Claude's and OpenAI's. The probe
run `v2-probe-cap-1` (2026-12-12, 8 games, not published) confirmed the API
accepts it: Neon and Hydrogen played at 128,000 with no call refused, and
their largest reply was 16,790 tokens. The v1 Gemini teams keep their ids;
`@tok32000` names that config.

The same probe is the first time a real model had replies rejected under v2.
Hydrogen limited to 4,000 tokens ran out on 18 clue calls. It answered within
its three attempts on all but two turns, which were lost as the rules say, and
the games went on.

**Roster runs so far**, neither published:

| Run | Boards | Fingerprint | Games | Result |
|---|---|---|---:|---|
| `v2-roster-b1`, 2026-12-12 | `sb-001` | `5394bec3…` (superseded) | 56 | All rated, one rejected reply, no lost turn. `eval/reports/arena-v2-roster-board-1-2026-12-12.md` |
| `v2-roster-b2-3`, 2026-12-12 | `sb-002`, `sb-003` | `ea0799a3…` (current) | 112 | All rated, no rejected reply, no lost turn. No report yet |

The wording changed between the two runs, so board 1's games are not on the
current fingerprint and are not rated with the others. Replaying `sb-001`
costs about $30 at list prices.

Both efforts stay in the roster. On board 1 no model did better at `high`
than at `medium`; on boards 2 and 3 `high` was ahead for GPT-6.2 Astra
(20–8 against 11–17), Opus 5.5 (10–18 against 5–23) and Gemini Neon (21–7
against 19–9), and behind for Gemini Hydrogen (11–17 against 15–13).

### Stopping and resuming a run

A CI job is killed at 300 minutes, which loses every game in flight. So
`eval.yml` adds `--time-limit 240` to an arena run that does not name its own
limit: after that many minutes no new game starts, the games under way finish,
and the run ends cleanly. `run.json` then has `stoppedAtTimeLimit: true`, the
games that were not played under `unplayed`, and `resumeSkipGames`. Dispatch
again with the same teams and boards plus `--skip-games <resumeSkipGames>` and
a new `--run-id` to play the rest. A run stopped by an exhausted quota is
picked up the same way.

`run.json` is rewritten after every game (`finished: false` until the end), so
a run that is killed anyway still says what it completed.

`run.json` also has `servedModels`: for each config, the model ids the provider
said answered, with call counts, and each call in a trace carries its
`servedModel`. A team is keyed on the model id that was asked for, which may be
an alias. Two ids under one config mean the provider changed the model behind
the name during the run.

### The clue-word table

`eval/src/arena/clue_families.dart` is generated by
`tool/build_clue_families.py` from each deck word's regular forms, the
irregular forms and "Derived terms" of its English Wiktionary entry, and the
hand entries in `tool/clue_families_extra.txt`. A derived term is kept only if
it is visibly the deck word joined to another word or an affix. The file is
under CC BY-SA 4.0 (`eval/src/arena/CLUE_FAMILIES_LICENSE.md`); the rest of
the repository is MIT.

A rebuild is not exactly repeatable: the script reads the live dictionary
pages (kept in a local cache under `build/`, which is not committed) and the
word list at `/usr/share/dict/words`. After a rebuild, read the diff of
`clue_families.dart`; entries other than the one being corrected may have
moved, and the replay test below says whether any past verdict did.

The table is not part of the harness fingerprint, so it can be corrected after
the wording is frozen. Each game record carries the table's version
(`harness.clueTable`) and every clue word that was checked, with its verdict
(`clueChecks` on a spymaster event). Two things keep a correction honest:

- **Review of refusals.** A refused clue word costs an attempt, so a wrong
  refusal is unfair to that team. Before a v2 run is published, list what it
  refused, and optionally ask a model which refusals look wrong. The model
  only flags; a person decides.

  ```bash
  dart run eval/bin/clue_audit.dart list   eval/results/<run>
  dart run eval/bin/clue_audit.dart review eval/results/<run> --model <config id>
  ```

  For a refusal that was wrong, add a `-` line to
  `tool/clue_families_extra.txt`, rebuild the table, leave that game and its
  side-swapped partner out of the publish, and play both again. That last step
  is by hand: nothing voids a board pair automatically, and a run dispatched
  with `publish: true` is not held back, so do not use it for v2 until the
  review is wired into the workflow.

- **Replay.** A change to the table is allowed only if every clue word checked
  in every rated game still gets the verdict it got. The checks of published
  games are kept in `eval/sets/clue-checks-v2.jsonl` (append a run's with
  `dart run eval/bin/clue_audit.dart ledger eval/results/<run>` when it is
  published) and `test/arena_clue_rule_test.dart` replays them. A game that was
  voided for a wrong refusal is never in the ledger, so fixing the table does
  not contradict it.

The audit looks only at refusals. A real compound that the table misses is
accepted in play and stays accepted.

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

## Playing OpenAI teams

OpenAI models play through the provider registry as `openai:<model>@<effort>`,
on the **Responses API** (`/v1/responses`) with the key read from
`OPENAI_API_KEY`. The GPT-6 models (`gpt-6-astra`, `gpt-6-sol`, `gpt-6-luna`)
were checked against OpenAI's model pages on 2026-09-24. There is no GPT-6
Terra; Terra exists only as `gpt-5.6-terra`. The provider was verified by the
smoke run `ci-openai-smoke-1` (2026-09-25): 4 of 4 games rated, token counts on
every call, and reasoning summaries on 44 of 51 OpenAI calls.

**1. Add the key (once).** It becomes a repository secret that `eval.yml`
passes to the run; nothing else reads it.

    gh secret set OPENAI_API_KEY

**2. Smoke test: 2 games, a few cents.** This proves the request shape, the
answer parsing and the fault handling before real money is spent.

    gh workflow run eval.yml --ref main -f arena="--set small-v1 \
      --teams openai:gpt-6-sol@high --versus haiku-medium --max-boards 1 \
      --concurrency 2 --run-id ci-openai-smoke-1"

Pass means `run.json` shows `rated: 2, voided: 0`, and the records show legal
moves, no forfeits, token counts on every call, and a non-empty `thinking`
field on the OpenAI calls (the reasoning summary). Then set `verified: true`
on the `openai` entry in `eval/src/arena/providers.dart` and update the test
that pins the verified list. The smoke games are ordinary rated games; publish
them with the first real run.

**3. The real run.** For example, both GPT-6 frontier models against the
strongest Claude teams on all 10 boards:

    gh workflow run eval.yml --ref main -f arena="--set small-v1 \
      --teams openai:gpt-6-astra@high,openai:gpt-6-sol@high \
      --versus opus55-high,opus5-high,sonnet5-high --concurrency 6 \
      --run-id ci-openai-1"

That is 2 × 3 pairings × 10 boards × 2 orientations = 120 games. State its cost
before dispatching: Astra lists at $10 / $50 per MTok, 2.5× Opus 5.5.

Things to know:

- **Always name the effort.** Sol's API default is `medium`. A spec without
  `@effort` plays at the API default and is labelled "default", which is a
  different team from `@high`.
- **Reasoning summaries, not raw reasoning.** Every request asks for
  `reasoning.summary: "auto"`, and the summary lands in each call's `thinking`
  field (`thinkingFidelity: summarized`), the same fidelity as Claude's traces.
  OpenAI does not return the raw chain of thought. Requests are sent with
  `store: false`.
- **Rate limits.** OpenAI reserves `max_output_tokens` (128k by default)
  against the tokens-per-minute limit for every request in flight. A low-tier
  account at concurrency 6 can hit 429s. Those void games rather than rating
  them, so check `voided` in `run.json`. Lower `--concurrency`, or set
  `@tok64000` on every OpenAI team; a different token cap is a different team.
- **A quota wall stops the run.** On OpenAI's `insufficient_quota` the runner
  stops scheduling games, as it does for an exhausted Anthropic quota. The
  remaining games are counted as `skipped`, not voided.

## Playing open-weight models (OpenRouter)

Open-weight models play through OpenRouter as
`openrouter:<model>@<effort>`, with the key read from `OPENROUTER_API_KEY`.
Verified by run `v2-openrouter-smoke-1` (2026-12-15): 2 of 2 games rated,
reasoning returned on every call.

**A team is the model and its effort, whatever host serves it.** OpenRouter
serves one model id from many hosts. On 2026-12-15 DeepSeek V4.1 Flash 1017
had 60 endpoints, at fp4, fp8 and full precision, at prices up to 25x apart.
The arena accepts those build differences rather than pinning a host:
OpenRouter's default routing picks the host per call, favouring cheaper ones,
and the host is not part of the team's identity. One team per host would
multiply the games, and the cost, to measure small differences within one
model version. Every request sends `provider: {require_parameters: true}`, so
OpenRouter only routes to hosts that honour the effort instead of silently
dropping it. **The effort is required**, because the API default differs by
model (`max` on GLM, Kimi and MiniMax; `high` on DeepSeek).

**The roster priced so far.** These are the most-used open-weight models on
OpenRouter in the week to 2026-12-15 (by its weekly token ranking, open-weight
as flagged by its own API). Prices are USD per million tokens, input / output,
read on 2026-12-15. The OpenRouter column is the model-level price on its live
model list, which the cost page uses as the reference. The host OpenRouter
picks may charge a different price, so costs are marked as estimates. The Azure column is from
Azure's retail price API (Global Standard, East US 2).

| Spec | OpenRouter | Azure Foundry | Efforts |
|---|---|---|---|
| `openrouter:deepseek/deepseek-v4.1-flash-1017@high` | 0.036 / 0.50 | 0.30 / 1.20 | none low high max |
| `openrouter:deepseek/deepseek-v4-pro-0813@high` | 0.55 / 2.00 | 1.74 / 3.48 (V4 Pro, older snapshot) | none low high max |
| `openrouter:z-ai/glm-5.3-flash@high` | 0.074 / 0.24 | 0.15 / 0.50 (via Baseten) | low high max |
| `openrouter:z-ai/glm-5.4@high` | 1.40 / 4.40 | not offered | low high max |
| `openrouter:moonshotai/kimi-k3.1-pro@high` | 0.21 / 8.10 | 2.30 / 11.50 | none low high max |
| `openrouter:minimax/minimax-m3.1-flash@high` | 0.075 / 0.30 | not offered | low … max |
| `openrouter:qwen/qwen4-35b-a3b@high` | 0.024 / 0.144 | not offered | none low high xhigh |
| `openrouter:nvidia/nemotron-3-ultra-550b-a55b@high` | 0.50 / 2.20 | 0.66 / 2.64 (via Fireworks, US data zone) | none medium high |
| `openrouter:openai/gpt-oss-120b@high@tok64000` | 0.09 / 0.36 | 0.15 / 0.60 | low medium high |

Azure is never cheaper than OpenRouter, and it lacks three of the nine
models, so the arena plays these through OpenRouter. gpt-oss plays at
`@tok64000` because several of its hosts cap output below 128k. A model
missing from `prices.dart` plays but shows no cost.

**1. Add the key (once).**

    gh secret set OPENROUTER_API_KEY

**2. Smoke test: 2 games, under 5 cents of OpenRouter credit** (Haiku's side
is a few cents more). GLM 5.3 Flash is the cheapest model above that thinks
at every effort:

    gh workflow run eval.yml --ref main -f arena="--set small-v2 \
      --teams openrouter:z-ai/glm-5.3-flash@high \
      --versus haiku-medium --max-boards 1 --concurrency 2 \
      --run-id v2-openrouter-smoke-1"

Pass means `run.json` shows `rated: 2, voided: 0`, every call has token
counts, and the `thinking` field is non-empty (OpenRouter returns the model's
own reasoning in `message.reasoning`, so fidelity should be `full`; the
registry still says `full` by default and the smoke run is what confirms it).
It passed on 2026-12-15 (report:
`eval/reports/arena-v2-openrouter-smoke-2026-12-15.md`), and the `openrouter`
entry is now `verified: true`.

## Cost: the prompt cache and discounted tiers

Neither changes a prompt, a model setting or a rating. They change the bill,
and a tier also changes how long a run takes.

**Prompt cache.** A v2 system prompt is the same on every call a config makes
in a role, in every game. The Claude provider marks it cacheable, so calls
after the first read it at the cache rate (a prompt that never repeats, as in
v1, is sent unmarked). The v2 system prompts are about 600 to 750 tokens:
long enough for Opus 5.5, Opus 5, Sonnet 5.5, Haiku 5.5 and Fable 5.2, too
short for Sonnet 5 (1,024) and Haiku 4.5 (4,096), which ignore the marker.
Input is the small part of a thinking model's bill, so expect a few percent,
not a step change. OpenAI and Gemini cache on their
own once a prompt is long enough. Every recorded call says how many of its
input tokens were read from the cache (`cachedInputTokens`) or written to it
(`cacheWriteTokens`). The site's cost per game stays at list price so teams
compare like for like.

**Discounted tiers.** `arena_run --tier` picks one for the whole run. The
default is `auto`: a run of fewer than 20 games (a smoke test, or anything
like it) plays at `standard`, and a run of 20 games or more plays at `flex`.
Name a tier to override that, for example `--tier standard` for a big run
someone is waiting on. `run.json` records the tier and `tierChosenBy`
(`auto` or `flag`).

| `--tier` | OpenAI | Gemini | Claude |
|---|---|---|---|
| `standard` | standard | standard | standard |
| `flex` | flex, 50% off | flex, 50% off | standard |
| `2h` | background completion window, 30% off | flex | standard |
| `8h` | background completion window, 40% off | flex | standard |

- Claude has no discounted tier for one-at-a-time calls. Batch APIs are 50%
  off everywhere but cannot play a game, whose calls each depend on the last.
- A call the tier cannot serve is sent again at standard, so a tier can slow
  a run but cannot void a game. That covers no capacity, a model the tier does
  not cover (OpenAI's flex leaves out GPT-6.2 Astra and Sol; its windows leave
  out GPT-6.1 Sol) and a window answer that has not come within 30 minutes.
  After a refusal a config stops asking for the tier for the rest of the run.
  After three calls in a row fall back it pauses the tier for 10 minutes,
  then tries it again: flex capacity comes and goes, and on
  `ci-flex-full-1` a permanent stop cost Gemini its discount for half the
  run.
- `run.json` has `tierUse` for each config: `sentAt` counts its calls by the
  tier the harness sent them on in the end (`standard` for a fallback or a
  call made while the tier was paused), `servedBy` by the tier the provider
  says served them, `fallbacks` the ones sent again at standard and `pauses`
  how often the tier was paused. Each call in a trace carries its own
  `sentTier` and, when the provider reports one, `serviceTier`. Gemini never
  reports one, so `sentTier` is what splits its calls for the bill.
- On a discounted run Claude's cached prompt is kept for an hour instead of
  five minutes, because a slow opponent stretches the gap between its calls.
- A CI job stops after 300 minutes. A discounted run is slower, so give it
  fewer games per dispatch or a lower `--concurrency` than you would at
  standard. That includes runs that `auto` put on flex: games with Gemini
  took about three times as long there.
- With a completion window OpenAI keeps the response for a short while so it
  can be collected, even though requests say `store: false`.
- **Flex, played live once** (`eval/reports/arena-flex-smoke-2026-12-11.md`, 6
  games on `flex`). OpenAI served every call on flex with no slowdown, and
  its console bills those calls as `flex` line items at half the list rate
  (plus a small cache-write line the harness does not count). Gemini
  accepted flex but its replies do not name a tier, so its calls count as
  `unreported`, but Google bills them under separate `flex` SKUs at half the
  list rate. It answered 503
  often and its games took about three times as long.
- **The `2h` window, played live once** (`eval/reports/arena-2h-smoke-2026-12-11.md`,
  2 games, GPT-6 Luna and GPT-6.2 Sol). Every call was served on `2h`
  without fallback, but no call came back in under five minutes, so a game
  took over two hours. A window run fits in a CI job only if its games all
  run at once. Use a window only for models that have no flex. The `8h`
  window has not been played live.
- Before a long run, play one board on the tier and read `tierUse.servedBy`.
  OpenAI's discount shows as calls counted under `flex`, `2h` or `8h`.
  Gemini's calls always count as `unreported`, so check its flex on the
  Cloud Billing SKUs (`… text flex`).

```
gh workflow run eval.yml --ref main \
    -f arena="--set small-v2 --teams openai:gpt-6-sol@high,google:gemini-4-hydrogen@high"
# 10 boards x 2 orientations = 20 games, so auto plays it at flex.
```

## Requests for runs

The site's **Request a run** page (`arena/web/request.js`) lets anyone pick
a team, up to three opponents and how many games, shows the expected cost, and
opens a filled-in `team-request.yml` issue. Each opponent is a separate match, and
both roles of every team can be any model, played before or not. Nothing runs until the maintainer dispatches it.

- **What it offers** comes from the index's `catalog`
  (`eval/src/arena/run_catalog.dart`): the verified providers and every price in
  `prices.dart`. The page adds OpenRouter's public model list, fetched when the
  page is opened, for models the table lacks. The arena's own price wins.
- **What a side costs per game.** A team that has played: its own average. A
  model that has played at another effort: its own tokens, doubled for each
  effort step up (v2 pairs ran 1.3x to 2.9x from medium to high). A new model:
  the median of its provider's teams, or of all teams if the provider has fewer
  than two, with the range they span. An unknown price is never guessed.
- **Mixed teams.** A team can have one model for the clues and another for the
  guesses, written `cluegiver+guesser` as `--teams` takes it. Until that team
  has played, it is priced as each model's cost for its own role: the index's
  `clueShare` (`spend.dart`) says how much of a model's cost is clue-giving. A
  run on a visitor's own keys then needs a key for each provider involved.
- **It is list price** at the standard tier. A run of 20 games or more plays at
  flex, so OpenAI and Gemini sides usually bill less.
- **Every requested run has a cost cap.** The page sets it at 1.5 times the
  expected cost of the games asked for, rounded up, and puts it in the issue.
  Pass it on with `--max-cost`; the eval workflow refuses a `request` without
  one. `arena_run` adds up the list cost after every game and stops starting
  games when another, at the run's average so far, could pass the cap. Games
  under way finish, so a run can go slightly over if its last games are its
  dearest. A run that stops lists what was not played in `run.json`, and
  `--skip-games` picks it up under a new cap. A team with no known list price
  cannot be capped, so it cannot be a requested run until it has one.
- The estimate and cap in an issue are text its author can edit. Check them
  before dispatching.

```
gh workflow run eval.yml --ref main -f request=<issue number> \
    -f arena="--set small-v2 --teams <models> --versus <opponents> --max-boards 10 --max-cost <cap>"
```

### What the person who asked is told

Everything is posted on one GitHub issue, so GitHub's own emails do the
notifying. The wording is in `eval/src/arena/run_notices.dart`, and
`arena/notify.sh` posts it. A message that cannot be posted never stops a run
or a publish.

| | Request in an issue | Own keys |
|---|---|---|
| Which issue | theirs | one the server opens; the page links to it |
| Started | comment, with a link to the workflow run | the issue itself |
| While it plays | on the workflow run's page | the issue's text is updated: games, cost, cap |
| Finished, or failed | comment | comment |
| Held for review | (you decide) | comment |
| Published | comment with results and links; the issue is closed | the same |
| Withdrawn, restored | comment, with your public reason | the same |

An own-keys issue mentions the visitor by their GitHub username, which subscribes
them to it. The page says so before they start.

### Runs on a visitor's own keys

The code is
`eval/bin/arena_server.dart` (rules in `eval/src/arena/byok.dart`) and
`arena/web/own-keys.js`. While no server is named the page does not mention it.
With one, the page's last step is a choice of one way or the other, asking the
maintainer or own keys, and shows only the chosen way's details.

A visitor signs in with GitHub (public profile only,
`github_sign_in.dart`), pastes a key for each provider in the run,
confirms the expected cost and starts it. The server plays the games on those
keys only, and every run includes Haiku 5.5 at medium as a common opponent.
Limits: 60 games a run, 3 runs a person a day, 2 runs at a time.

The visitor also agrees to a cost cap (1.5 times the expected cost), which the
server passes to `arena_run --max-cost`; it refuses a run without one.

**A finished run publishes itself if it needs no judgement.** `arena/submit.sh`
leaves its games, and who asked for it, in a private container. Every two hours
`community-publish.yml` publishes the runs in which every record is valid,
belongs to that run, is marked as a community game, was played under the current
rules and has only hosted, ranked teams; at most 6 a day (repository variable
`COMMUNITY_DAILY_LIMIT`), and the rest wait their turn. A run with a clue
refused as a form or compound of a board word is held, and its issue says which
words. Publish it with
`gh workflow run community-publish.yml --ref main -f release=<run id>`, or leave
it. To take a published run back out, see "Taking a run back out".

These runs are not added to the clue ledger as they publish. Before changing the
clue-word table, catch up from the newest weekly backup:
`dart run eval/bin/clue_audit.dart ledger <unpacked backup>/data`.

Every team needs a key: one for each provider in the run, opponents and the
reference team included. The page names what each key pays for, and the server
asks each provider whether its key is valid (`key_check.dart`) before anything
is played.

**Where it runs.** Azure Container Apps, one small instance that is always on
(app `arena-runs`, about $10 a month) with its image in a private registry
($5). `arena/host.sh` creates and updates all of it; `arena/server/Dockerfile`
is the image. Its identity can pull that image and write to the
`community-pending` container, and has no access to the published results. None
of the arena's own provider keys are on it.

Runs live in the instance's memory. An update or a restart loses the ones in
progress, and their issues stay at the last count: close those by hand.
`arena/host.sh` refuses to update while a run is in progress.

To switch it on:

1. **Server.** `arena/host.sh`. It prints the address.
2. **Sign-in.** On GitHub, make an OAuth app with the callback URL
   `https://secretagentarena.com/`, and give its client id and a client secret
   to `arena/host.sh` as `GITHUB_CLIENT_ID` and `GITHUB_CLIENT_SECRET`.
3. **Run issues.** A fine-grained GitHub token limited to this repository, with
   *Issues: read and write* and nothing else, given as `ARENA_GITHUB_TOKEN` to
   `arena/host.sh`. The issues are opened in its owner's name. Create the label
   once: `gh label create "community run"`. Without a token, or once it expires,
   runs still play and publish but have no issue.
4. **Site.** Set the repository variable `ARENA_RUN_SERVER` to the server's
   address and dispatch `arena-publish.yml`.
5. **Check** with a one-board run on keys that have a small spending limit.

To switch it off at once, remove the client id:
`az containerapp update -n arena-runs -g secret-agent-arena-rg --remove-env-vars GITHUB_CLIENT_ID`.
To stop paying for it: `az containerapp delete -n arena-runs -g secret-agent-arena-rg`
and `az acr delete -n saarenaregistry -g secret-agent-arena-rg`.

## Publishing

A run reaches the public site in one of two ways.

**From CI (normal).** Dispatch the eval with `publish: true` and the run
publishes itself when it finishes:

```
gh workflow run eval.yml --ref main \
    -f arena="--set small-v1 --teams haiku-medium,haiku-high --max-boards 5" \
    -f publish=true
```

`arena_run` exits non-zero if any game failed, so a partially failed run does
**not** publish itself. Look at it first, then publish it on purpose:

```
gh workflow run arena-publish.yml --ref main -f run_id=<eval run id>
```

Dispatching `arena-publish` with no `run_id` rebuilds the site from the records
already published and changes no games — the safe way to test the pipeline, or
to re-render the site after a builder change.

### Games worth reading

The top of the Games page lists games worth opening. A few were chosen by hand
and have written commentary (`arena/web/featured.js`). The rest are found by
the site build itself (`eval/src/arena/notable_games.dart`), so every publish
looks through every rated game again and new runs bring their own. It looks for
facts it can count in the record: a win on the last possible turn, a loss one
word from winning, a big upset, and so on. It takes the best game for each
reason, favours recent ones, and makes no model calls.

### How runs are stored and added up

- **One file per game.** A game record (`data/traces/<game id>.json` in the
  storage account's `$web` container) holds the whole game: teams, settings,
  board, every prompt and answer, tokens, result, the id of its run, and who
  asked for it (`origin`). These files are the database. There is no other.
- **A run is a label.** It is every game carrying the same `runId`. Nothing is
  stored per run.
- **Everything else is recomputed on every publish.** `arena_site` reads all
  the records and rebuilds the leaderboards, insights, costs and lists into
  `data/index.json`. All rated games of a version count equally, whichever run
  they came from: the ratings are refitted from scratch, not adjusted. So
  taking a run out gives exactly the leaderboard there would have been
  without it.

### Who asked for a run

A record with no `origin` is the maintainer's. For a run that someone asked for
in an issue, dispatch the eval with `-f request=<issue number>` (and the cost cap, see
"Requests for runs"); the workflow looks up the author. Runs on a visitor's own keys are marked `own-keys` and
shown as "community run". Records are public, so no email address goes in one.

### Taking a run back out

```
gh workflow run arena-publish.yml --ref main \
    -f withdraw=<run id>[,<run id>] -f reason="Why (public)"
```

The runs leave every leaderboard, list and insight, and are named under
"Withdrawn runs" on the Runs page with the reason. Nothing is deleted: the
records stay in storage and in the backups, and `-f restore=<run id>` puts them
back exactly as they were. A run id that matches nothing stops the publish.

### The admin page

`/admin/` on the site lists every run with who requested it, its source, state,
games, cost and cap. Click a person to see only their runs, tick runs, and copy
the command that withdraws or restores them.

It holds the GitHub usernames of people who ran games on their own keys, so:

- the page and its data (`arena/admin`, `eval/bin/arena_admin.dart`) go only to
  the Static Web App, never to the public `$web` container;
- Azure opens `/admin*` only to the `owner` role, after a GitHub sign-in (the
  rule is in `staticwebapp.config.json`);
- every deploy then asks for the list as a stranger would, and removes the page
  and fails if it can be read.

Signing in is not enough: without the role the page answers "this account has no
access" (`arena/web/no-access.html`). Give yourself the role once. This prints a link; open it within a day and sign
in with GitHub:

```
az staticwebapp users invite -n saarena-site -g secret-agent-arena-rg \
    --authentication-provider GitHub --user-details <GitHub login> \
    --roles owner --domain secretagentarena.com --invitation-expiration-in-hours 24
```

**From a laptop.** `arena/deploy.sh` still works unchanged; it defaults to
`ARENA_AUTH_MODE=key`, which an interactive `az login` can always use.

Either way publishing is **additive and idempotent**: every publish downloads
the records already on the site, rebuilds the whole thing from those plus the
new ones, and de-duplicates by game id.

### One-time setup for CI publishing

CI signs in to Azure with a **federated (OIDC) credential**, so no Azure key or
password is stored in GitHub — only three non-secret identifiers. The identity
is bound to the `arena-production` GitHub environment rather than to a branch,
so it keeps working when the arena stack merges to `main`.

This was done on 2026-09-23 and the identity now exists; the commands are kept
here because they are the definition of what CI is allowed to do, and because
re-creating the identity (a new subscription, a lost tenant) means running them
again. They are idempotent apart from the app registration itself.

```bash
RG=secret-agent-arena-rg
SUB=$(az account show --query id -o tsv)
TENANT=$(az account show --query tenantId -o tsv)

APP_ID=$(az ad app create --display-name secret-agent-arena-ci-publish \
    --query appId -o tsv)
az ad sp create --id "$APP_ID"

# Trust exactly one thing: this repo's arena-production environment.
# The subject carries the owner's and the repository's numeric ids: GitHub
# issues that form to every repository created after 2026-07-15. The older
# form (repo:funkmesh/secret-agent-arena:...) is refused with AADSTS700213.
# Read the prefix GitHub actually uses with:
#   gh api repos/funkmesh/secret-agent-arena/actions/oidc/customization/sub --jq .sub_claim_prefix
az ad app federated-credential create --id "$APP_ID" --parameters '{
  "name": "github-secret-agent-arena-production",
  "issuer": "https://token.actions.githubusercontent.com",
  "subject": "repo:funkmesh@42812348/secret-agent-arena@1477109845:environment:arena-production",
  "audiences": ["api://AzureADTokenExchange"]
}'

# Least privilege: write blobs in the storage account, read the Static Web
# App's deployment token. Nothing else in the subscription.
az role assignment create --assignee "$APP_ID" \
    --role "Storage Blob Data Contributor" \
    --scope "$(az storage account show -n saarenad6a00ca417 -g $RG --query id -o tsv)"
az role assignment create --assignee "$APP_ID" --role Contributor \
    --scope "$(az staticwebapp show -n saarena-site -g $RG --query id -o tsv)"

gh secret set AZURE_CLIENT_ID --body "$APP_ID"
gh secret set AZURE_TENANT_ID --body "$TENANT"
gh secret set AZURE_SUBSCRIPTION_ID --body "$SUB"
```

Role assignments take a few minutes to propagate; an
`AuthorizationPermissionMismatch` in the first few minutes is propagation, not
a misconfiguration. Verify with a rebuild-only dispatch of `arena-publish.yml`,
which should leave the game count unchanged and update `generatedAt`.

## Roadmap

1. **Eval sets + ratings** — #30
2. **Frozen harness v1** (prompts, output contract, request policy) — #31
3. **Game runner, full-trace records, outcome rules** — this PR
4. `arena_run` CLI, config fingerprints for team identity, first live games
5. Provider registry — US and Chinese labs
6. API server + storage + web UI (leaderboard, runs, game viewer with traces)
7. Azure deployment + CI publishing
8. Insights generated after each run
9. Bring-your-own-key runs behind GitHub sign-in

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
