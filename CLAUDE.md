# Working in this repository

## How fixes are tracked

- **One GitHub issue per proposed fix.** File the issue before starting the
  work. Give it a checklist that says what "done" means.
- **Track progress in that issue as you go.** Tick the checklist items and
  comment with what was done and what is left, so the issue shows the true
  state at any time.
- **One fix per branch and pull request.** Do not bundle fixes. Start each
  branch from `main`, and name the issue in the pull request (`Fixes #N`).

## Running the tests

CI runs `flutter pub get`, `flutter analyze lib test`, `flutter test` and
`flutter build web --release` on Flutter 3.44.3 (`.github/workflows/ci.yml`).

## Looking at the site with real data

The published index is at `https://secretagentarena.com/data/index.json`.
Copy `arena/web/*` into a folder, put that file at `data/index.json` next to
them, and serve the folder to see a change against live data without a deploy.

Every published game record, with its full trace, is in the newest
`backup-weekly-*` release. Rebuild the site from it with
`dart run eval/bin/arena_site.dart --records <dir> --out build/arena`.
