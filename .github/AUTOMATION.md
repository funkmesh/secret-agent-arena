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

That creates the `claude-fix` / `bug` labels and sets the only required secret,
**`ANTHROPIC_API_KEY`** (the Claude Code action uses it).

The workflows only fire once they're on the default branch (`main`), so merge the setup PR first.

## Files

- `.github/workflows/claude-fix.yml` — the whole pipeline (fix → gate → merge).
- `.github/workflows/ci.yml` — `analyze lib test` + `test` + `build web` for ordinary human PRs.
- `.github/ISSUE_TEMPLATE/bug.yml` — bug form (applies `bug`; the owner adds `claude-fix`).

## Tuning

- **Model:** bump `--model claude-sonnet-4-6` to `claude-opus-4-8` in `claude-fix.yml` for harder bugs.
- **Human gate instead of auto-merge:** delete the "Gate the fix, then merge" step's
  `gh pr merge` line; the PR is then left open for you to review and merge yourself.
