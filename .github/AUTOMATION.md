# Automated bug-fix pipeline

Label a bug `claude-fix`, and it gets fixed and merged with no further action.
Only the repository owner's label starts it. No paid GitHub plan and no Personal Access Token
required.

## How it works

It all happens in a single workflow run (`claude-fix.yml`):

```
File issue → owner reviews it and adds the claude-fix label
        │
        ▼
Claude Code writes a fix in lib/ + a test, opens a PR (Closes #N)
        │
        ▼
Same run: flutter analyze lib test + flutter test + flutter build web   ← the gate
        │
        ▼ (green)
Squash-merge the PR to main & delete the branch   →   issue auto-closes
```

- **Owner only.** The job runs only when the repository owner applies `claude-fix`; a label from
  anyone else (a collaborator, a bot, an issue template) does nothing. The run has the Anthropic
  API key, a shell, write access and an automatic merge to `main`, and the issue's text is its
  prompt, so on a public repository anyone who could start it could steer it. Read an issue
  before labelling it, especially one someone else filed.
- The **bug issue template** applies only `bug`. Filing a bug does not start the pipeline.
- If Claude can't produce a fix that passes `flutter analyze lib test` + `flutter test`, it
  comments on the issue and opens **no** PR — nothing merges.
- If a fix is pushed but the gate fails, the PR is left **open and unmerged** for you to review.

> **Why one workflow / no PAT?** PRs created by the default `GITHUB_TOKEN` don't trigger *other*
> workflows, so a separate CI/auto-merge workflow would never fire. Doing fix → test → merge in the
> same run sidesteps that — and avoids branch protection, which is paywalled for private repos.

> **No deploy.** GitHub Pages needs a public repo or paid plan, so the pipeline ends at
> merged-to-`main`. To add hosting later (Firebase / Cloudflare Pages / Netlify all work with
> private repos), add a `deploy.yml` triggered on `push: main`.

> **`flutter analyze lib test`, not `flutter analyze`.** The repo's `eval/` dev harness currently
> has analyzer errors that are unrelated to the app, so CI scopes analysis to `lib/` + `test/`.

## One-time setup

```bash
bash scripts/setup-automation.sh
```

That creates the `claude-fix` / `bug` labels and checks the Claude API sign-in.

### Claude API sign-in (no stored key)

The workflows sign in to the Claude API by **workload identity federation**.
Each run asks GitHub for a signed identity token and exchanges it for an access
token that lives about ten minutes. No Anthropic API key is stored in the
repository.

One-time setup, by an organization admin in the Claude Console:

1. Open **Workload identity** (`platform.claude.com/settings/workload-identity-federation`),
   choose **Connect workload**, then **GitHub Actions**.
2. Match only this repository's default branch. In the wizard's guided fields:
   - GitHub organization `funkmesh`, repository `secret-agent-arena`
   - branch `refs/heads/main`
   - allowed events **Any event** (the default, "Only push", refuses both
     workflows: `eval.yml` runs on `workflow_dispatch` and `claude-fix.yml` on
     `issues`)
   - organization numeric ID `42812348`
   - one workspace, the one whose spend limit should apply; scope
     `workspace:developer`

   The wizard compiles these to claim conditions (`repository`,
   `repository_owner`, `repository_owner_id`, `ref`), so the rule does not
   depend on the form of the subject string. If you write a subject pattern
   instead, note that this repository's subject carries numeric ids
   (`repo:funkmesh@42812348/secret-agent-arena@1477109845:ref:refs/heads/main`);
   the older `repo:funkmesh/secret-agent-arena:...` form matches nothing. To
   read the prefix GitHub actually uses:

   ```bash
   gh api repos/funkmesh/secret-agent-arena/actions/oidc/customization/sub --jq .sub_claim_prefix
   ```

   This was done on 2026-12-11: rule `secret-agent-arena-main`, service
   account `secret-agent-arena-ci`, workspace Codenames. The first run under
   it is written up in `eval/reports/ci-federation-smoke-2026-12-11.md`.
3. Store the identifiers it gives you as repository variables. They are not
   secrets:

```bash
gh variable set ANTHROPIC_FEDERATION_RULE_ID --body fdrl_...
gh variable set ANTHROPIC_ORGANIZATION_ID --body <organization uuid>
gh variable set ANTHROPIC_SERVICE_ACCOUNT_ID --body svac_...
gh variable set ANTHROPIC_WORKSPACE_ID --body wrkspc_...   # only if the rule covers several workspaces
```

Because the rule names `refs/heads/main`, a workflow dispatched from any other
branch, and any pull request, is refused a token. To run an eval from a
feature branch, add a second rule for that branch (and remove it afterwards).

`eval.yml` still honours an `ANTHROPIC_API_KEY` secret if one is set; it wins
over federation. `claude-fix.yml` uses federation only.

The workflows only fire once they're on the default branch (`main`), so merge the setup PR first.

## Files

- `.github/workflows/claude-fix.yml` — the whole pipeline (fix → gate → merge).
- `.github/workflows/ci.yml` — `analyze lib test` + `test` + `build web` for ordinary human PRs.
- `.github/ISSUE_TEMPLATE/bug.yml` — bug form (applies `bug`; the owner adds `claude-fix`).

## Tuning

- **Model:** bump `--model claude-sonnet-4-6` to `claude-opus-4-8` in `claude-fix.yml` for harder bugs.
- **Human gate instead of auto-merge:** delete the "Gate the fix, then merge" step's
  `gh pr merge` line; the PR is then left open for you to review and merge yourself.
