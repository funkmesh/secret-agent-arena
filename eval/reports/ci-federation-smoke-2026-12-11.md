# Federation smoke test: two games, the first Claude calls with no stored key

*2026-12-11 · GitHub Actions run 48856143099 on `main` · harness v1
(`bd69f228fce3…`) · about $0.14 at list prices · 2 min wall-clock ·
**not published**.*

The purpose was to check that the eval workflow can sign in to the Claude API
by workload identity federation, now that the rule exists in the Claude
Console. Two games on one board against a scripted bot say nothing about how
strong Haiku is.

## TL;DR

- **Sign-in works.** The job exchanged its GitHub identity token for a Claude
  API token and made 28 Haiku calls. The repository holds no Anthropic key.
- **2 of 2 games rated.** 0 voided, 0 forfeits, 0 failed or
  retried calls.
- **The access token works with the `anthropic-beta: oauth-2025-04-20`
  header**, which the harness sends. Whether the API would also accept the
  token without it was not tested.
- Haiku 4.5 medium lost both games to the careful bot, each by the bot finding
  all its agents (14 and 15 turns).

## What was run

`arena_run --set small-v1 --teams haiku-medium --versus bot:careful --max-boards 1`,
dispatched with `gh workflow run eval.yml --ref main -f arena="…"`. Board
`sa-001`, both orientations. Run id `r20261211191555-8f32ee`.

| Game | Red | Blue | Winner | Turns |
|---|---|---|---|---:|
| 0001 | Haiku 4.5 medium | Careful bot | blue | 15 |
| 0002 | Careful bot | Haiku 4.5 medium | red | 14 |

## Tokens and cost

| Game | Haiku calls | Input tokens | Output tokens |
|---|---:|---:|---:|
| 0001 | 14 | 16,535 | 11,431 |
| 0002 | 14 | 16,528 | 9,904 |

At $1 / $5 per million tokens that is about $0.14 in all.

## The federation setup this run verified

- Rule `secret-agent-arena-main` (`fdrl_01GKec7XRp4DtTBn5EA4jArG`), issuer
  GitHub Actions, target service account `secret-agent-arena-ci`.
- It matches on claims, not on the subject string: `repository` =
  `funkmesh/secret-agent-arena`, `repository_owner` = `funkmesh`,
  `repository_owner_id` = `42812348`, `ref` = `refs/heads/main`, any event.
- Workspace **Codenames**, scope `workspace:developer`, 10-minute tokens.
- The four identifiers are repository variables.

## Caveats

- Only `eval.yml` (a `workflow_dispatch` run) was exercised. `claude-fix.yml`
  signs in through the claude-code-action inputs on an `issues` event and has
  not been run under the rule.
- A run dispatched from any branch other than `main` is still refused.
- The rule does not pin the repository's numeric id, only the owner's. If the
  repository were deleted and its name reused under the same owner, the rule
  would match the new one.
