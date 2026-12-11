# Flex tier smoke test: OpenAI flex cost nothing in speed; Gemini flex was slow and shed load, and no game was lost

*2026-12-11 · GitHub Actions run 48865688674, from branch `claude/cost-tiers`
· run id `ci-flex-smoke-1` · harness v2 (`9552cd16b894…`) · `--tier flex` ·
about $1.43 at list prices · 34 minutes wall clock · **not published**.*

The first live use of `arena_run --tier`. The purpose was to see what flex
does in practice: whether the providers accept it, how much slower it is, and
whether falling back to the standard tier keeps games alive. Six games say
nothing about which team is stronger.

## TL;DR

- **6 of 6 games rated.** 0 voided, 0 forfeits, 0 model faults.
- **OpenAI flex worked and was not slower.** All 116 calls (GPT-6 Sol and
  GPT-6 Luna) came back with `service_tier: "flex"`. None fell back. The
  median call took 8 seconds and the slowest 37. Reasoning summaries still
  came back.
- **Gemini accepted flex but does not say it applied it.** The
  OpenAI-compatible endpoint took `service_tier: "flex"` without a 400. Its
  replies carry no tier field, so all 62 calls are counted `unreported`. The
  discount is unconfirmed until Google's billing page is checked.
- **Gemini on flex was slow.** It answered 503 "high demand" 46 times. Calls
  averaged 56 seconds, 11 of 62 took over two minutes and the slowest took
  377 seconds. Games with Gemini took 15 to 20 minutes; the two OpenAI-only
  games took 4 to 5.
- **Fallback did its job.** Six Gemini calls ran out of flex attempts and were
  sent at the standard tier. All six were answered.

## What was run

```
gh workflow run eval.yml --ref claude/cost-tiers \
  -f arena="--set small-v2 --teams openai:gpt-6-luna@high,openai:gpt-6-sol@high,google:gemini-4-hydrogen@high --max-boards 1 --tier flex --concurrency 3 --run-id ci-flex-smoke-1"
```

Three teams, board sb-001, both orientations: 6 games, 3 at a time.

## Tier use (`run.json` → `tierUse`)

| Config | Calls | Served by | Fell back to standard | Median call | 90th pct | Slowest |
|---|---:|---|---:|---:|---:|---:|
| gpt-6-sol · high | 62 | flex 62 | 0 | 8 s | 18 s | 29 s |
| gpt-6-luna · high | 54 | flex 54 | 0 | 8 s | 31 s | 37 s |
| gemini-4-hydrogen · high | 62 | unreported 62 | 6 | 13 s | 175 s | 377 s |

A call's time includes its retries.

For comparison, at the standard tier earlier the same day
(`arena-v2-smoke-2026-12-11.md`) Hydrogen's operative calls averaged 5.9
seconds and its clue calls 42. On flex its calls averaged 56 seconds overall.
That run used GPT-6.2 Astra, not Sol or Luna, so there is no same-model
standard figure for OpenAI; in the published v1 traces GPT-6 Sol's median call
was 13 seconds.

## What Gemini's flex did

Every failure was the same reply: HTTP 503, `UNAVAILABLE`, "This model is
currently experiencing high demand." Some came back within a second. Others
came after the request had been held for minutes (142, 225 and 373 seconds in
the log). That matches Google's description of flex as traffic it may shed.

The provider tries a flex call three times, then the standard tier takes it.
Six calls went that way. Three in a row never did, so the tier was not dropped
for the run.

## Tokens and cost

| Config | Input | Cached | Output | List price |
|---|---:|---:|---:|---:|
| gpt-6-sol · high | 60,365 | 0 | 27,929 | $0.40 |
| gpt-6-luna · high | 52,188 | 0 | 19,464 | $0.01 |
| gemini-4-hydrogen · high | 61,259 | 0 | 122,070 | $1.01 |

If flex is billed as documented, the OpenAI calls cost half of list. Prices in
`prices.dart` are unverified for all three models.

No provider reported a cached token. A v2 request is about 975 input tokens,
under OpenAI's 1,024-token minimum and far under Gemini's 4,096, so neither
will cache these prompts.

## Games

| Game | Red | Blue | Winner | Turns | Minutes |
|---|---|---|---|---:|---:|
| 0001 | gpt-6-luna | gpt-6-sol | blue | 9 | 4.8 |
| 0002 | gpt-6-sol | gpt-6-luna | red | 8 | 4.1 |
| 0003 | gpt-6-luna | gemini-4-hydrogen | blue | 7 | 18.7 |
| 0004 | gemini-4-hydrogen | gpt-6-luna | red | 8 | 15.7 |
| 0005 | gpt-6-sol | gemini-4-hydrogen | blue | 7 | 20.1 |
| 0006 | gemini-4-hydrogen | gpt-6-sol | red | 8 | 14.8 |

Every game ended with a team finding all its agents.

## What this means for long runs

- **OpenAI: use flex.** Half price, no fallbacks and no visible slowdown on
  Sol and Luna. OpenAI says flex is unavailable on GPT-6.2 Astra and Sol,
  which this run did not test; those would fall back.
- **Gemini: flex roughly triples game time.** At three or four times the
  wall clock, a CI job's 300 minutes hold about a third as many Gemini games.
  Whether that is worth it depends on the discount being real, which the API
  does not confirm.
- **The 15-minute cutoff was never reached.** The slowest call took just over
  six minutes.

## Caveats

- One board, one afternoon. Flex capacity changes by the hour.
- The Gemini discount is unconfirmed (see above).
- The `2h` and `8h` completion windows have still not been played live.
- Claude did not play: its sign-in trusts only `main`, and this run came from
  a branch.
