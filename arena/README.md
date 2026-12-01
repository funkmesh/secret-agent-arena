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
over plain HTTP only, and Google sign-in needs HTTPS.

The storage account behind it stays the **database of record**: `arena/deploy.sh`
downloads every published record from `$web/data/traces`, rebuilds the site from
them plus the new run, and publishes to both. The Static Web App can be deleted
and recreated from the records at any time; the records cannot.

One limit to watch: the Free tier caps an app at **250 MB**, which is roughly
2,000 games at ~14 MB per 112. When that gets close, serve `data/` from the
storage account's HTTPS endpoint and keep only the shell in the app (it is
44 KB), or put Azure Front Door in front of storage instead (~$35/month).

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

| Constant | What it pins | How it is enforced |
|---|---|---|
| Eval set | The boards (words, hidden key, who starts) | `eval/sets/MANIFEST.json` SHA-256 pins, checked in `test/arena_sets_test.dart` |
| Harness version | Prompts, retry/repair policy, turn limits, outcome rules | Version + content hash stamped on every game record *(PR 2)* |

Neither is ever edited in place. New boards ship as `small-v2`; a prompt change
ships as a new harness version. Old leaderboards stay valid.

### Eval sets

| Set | Boards | Games per pairing | Head-to-head resolution (95%) |
|---|---|---|---|
| `small-v1` | 10 | 20 | about ±150 Elo |
| `medium-v1` | 30 | 60 | about ±90 Elo |
| `large-v1` | 100 | 200 | about ±50 Elo |

Each board is played twice per pairing with the sides swapped, cancelling the
first-move edge. The sets are **nested** (small ⊂ medium ⊂ large): a game on a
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
9. Bring-your-own-key runs behind Google sign-in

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
