# Arena runs `ci-gemini-1/2`: Gemini 4 Argon enters level with Opus 5, Hydrogen in the pack behind

*2026-11-24/25 · GitHub Actions runs 45496833225 and 45523562533 · `arena_run
--set small-v1 --teams google:gemini-4-argon@high,google:gemini-4-hydrogen@high
--versus opus55-high,opus5-high,sonnet5-high --concurrency 6` (boards 1–5, then
`--skip-boards 5`) · harness v1 (`bd69f228fce3…`) · 120 games, 120 rated ·
about $74 at list prices · 3 h 01 min and 1 h 58 min wall-clock.*

> **Update 2026-11-29:** `gemini-4-neon@high` has since played the same three
> opponents and went 45–15. It enters second at 1784, above Argon. See
> [Update: Gemini 4 Neon](#update-2026-11-29-gemini-4-neon) at the end; the
> sections before it describe the leaderboard as it stood on 2026-11-25.

The first Google teams in the arena, played through Gemini's OpenAI-compatible
endpoint. Three smoke runs came first; they are covered under
[Getting the provider to work](#getting-the-provider-to-work).

## TL;DR

- **120 of 120 games rated.** 0 voided, 0 forfeits, 0 refusals. Argon had 19
  calls cut off at its 32k output limit; every one answered on the repair
  retry.
- **Argon went 40–20** and enters the combined leaderboard **second at 1734
  Elo**, above Opus 5 (1696) with overlapping intervals. Head to head it lost
  to Opus 5, 9–11. Its rating comes from the other two opponents: 18–2 against
  Opus 5.5 (8 board sweeps to 0, sign test p = 0.01) and 13–7 against Sonnet 5.
- **Hydrogen went 30–30** and enters fourth at 1610: 5–15 against Opus 5 (0
  sweeps to 5, p = 0.06), 13–7 against Opus 5.5, 12–8 against Sonnet 5. Neither
  of the last two is significant.
- **Both Gemini operatives almost never guess wrong.** Argon guessed at 99.1%
  and Hydrogen at 99.8%, each with every first guess right and no assassin
  hits. Argon pairs that with ambitious clues (2.26 words asked, 1.91 found);
  Hydrogen asks for less (1.92 asked, 1.79 found).
- **Argon is the most expensive team recorded:** about 54,000 output tokens
  and $0.56 per game, twice the cost of Opus 5 for a result that is not
  distinguishable from it. Hydrogen costs $0.26 per game, the same as Opus 5.
- **`gemini-4-carbon@high` could not be rated.** It did not finish a game in
  95 minutes. No call failed; each one simply took minutes.
- **Effort is recorded as `high` but cannot be read from a trace.** Gemini
  returns no reasoning text on this endpoint (`thinkingFidelity: none`). The
  evidence that it thought is the token count: 6,700 output tokens per Argon
  call against a visible answer of about 60.

## Head to head, board by board

Each board is played twice with the colours swapped. W/L is the Gemini team's
result as red, then as blue. `WW` is a Gemini sweep, `LL` an opponent sweep; a
split means the same colour won both games, so the board decided it.

**gemini-4-argon · high**

| Board | vs Opus 5 | vs Opus 5.5 | vs Sonnet 5 |
|---|---|---|---|
| sa-001 | LL | WL | **WW** |
| sa-002 | WL | **WW** | WL |
| sa-003 | WL | **WW** | WL |
| sa-004 | LW | **WW** | LW |
| sa-005 | WL | **WW** | **WW** |
| sa-006 | **WW** | **WW** | **WW** |
| sa-007 | LL | LW | LL |
| sa-008 | LL | **WW** | LW |
| sa-009 | LW | **WW** | LW |
| sa-010 | **WW** | **WW** | **WW** |

**gemini-4-hydrogen · high**

| Board | vs Opus 5 | vs Opus 5.5 | vs Sonnet 5 |
|---|---|---|---|
| sa-001 | LL | WL | WL |
| sa-002 | WL | **WW** | WL |
| sa-003 | LL | **WW** | WL |
| sa-004 | LL | LW | LW |
| sa-005 | WL | **WW** | LW |
| sa-006 | LW | LW | **WW** |
| sa-007 | LL | WL | **WW** |
| sa-008 | LW | **WW** | LW |
| sa-009 | LW | LW | LW |
| sa-010 | LL | LL | LW |

| Gemini team | Opponent | W–L | Gemini sweeps | Opponent sweeps | Colour-decided | Sign test p |
|---|---|---|---:|---:|---:|---:|
| Argon | Opus 5 · high | 9–11 | 2 | 3 | 5 | 1.00 |
| Argon | Opus 5.5 · high | 18–2 | 8 | 0 | 2 | 0.01 |
| Argon | Sonnet 5 · high | 13–7 | 4 | 1 | 5 | 0.38 |
| Hydrogen | Opus 5 · high | 5–15 | 0 | 5 | 5 | 0.06 |
| Hydrogen | Opus 5.5 · high | 13–7 | 4 | 1 | 5 | 0.38 |
| Hydrogen | Sonnet 5 · high | 12–8 | 2 | 0 | 8 | 0.50 |

One result is significant: Argon over Opus 5.5. Opus 5 swept Hydrogen on five
boards and lost none, which is close (p = 0.06). Everything else is inside
what colour alone produces.

First move mattered more than usual in these games. Argon won 23 of 30 moving
first and 17 of 30 moving second; Hydrogen won 19 of 30 and 11 of 30.

## By role

All 120 games. The Claude rows cover only their games against the two Gemini
teams.

| Config | Games | W–L | Asks for | Found per clue | Guess accuracy | First guess right | Assassin hits | Out tok/game | $/game |
|---|---:|---|---:|---:|---:|---:|---:|---:|---:|
| **gemini-4-argon · high** | 60 | 40–20 | 2.26 | 1.91 | 99.1% | **100%** | 0 | 54,338 | $0.562 |
| **gemini-4-hydrogen · high** | 60 | 30–30 | 1.92 | 1.79 | **99.8%** | **100%** | 0 | 32,505 | $0.258 |
| Opus 5 · high | 40 | 26–14 | 2.22 | **2.04** | 95.2% | 99% | 0 | 7,869 | $0.261 |
| Opus 5.5 · high | 40 | 9–31 | 1.97 | 1.73 | 97.7% | 99% | 0 | **6,903** | $0.194 |
| Sonnet 5 · high | 40 | 15–25 | 2.27 | 1.78 | 88.6% | 96% | 2 | 15,107 | **$0.178** |

Words found per clue again orders the teams: Opus 5 (2.04), Argon (1.91),
Hydrogen (1.79), Sonnet 5 (1.78), Opus 5.5 (1.73). That is the order of their
records in these games, except that Hydrogen and Sonnet 5 are tied on it and
Hydrogen won more. Hydrogen's edge there is accuracy: Sonnet 5 guessed wrong
on 11% of guesses and hit the assassin twice.

Argon is the first team to combine Opus 5's clue size with better-than-Opus-5.5
accuracy. It asks for as much as Opus 5 and Sonnet 5 do, and its operative
still gets 99% of guesses right. It finds slightly fewer words per clue than
Opus 5 because it stops early, not because it misses: on 62 of its 244
operative turns it stopped short of the clue's number with every guess
correct, and it guessed wrong on 4. Opus 5 stopped short on 5 of 156 turns and
guessed wrong on 16.

The usual caveat applies: in a single-model team the operative reads its own
model's clues, so the two roles are not separated here.

## Combined leaderboard: all 704 rated games on small-v1

As published after these runs (772 records on the site).

| # | Team | Elo | 95% CI | W–L | Boards | Out tok/game |
|---|---|---:|---|---|---:|---:|
| 1 | Fable 5.2 · medium | 1912 | 1834–2034 | 87–14 | 10 / 10 | 3,707 |
| 2 | **gemini-4-argon · high** | **1734** | 1651–1841 | 40–20 | 10 / 10 | 52,066 |
| 3 | Opus 5 · high | 1696 | 1644–1764 | 136–69 | 10 / 10 | 7,898 |
| 4 | **gemini-4-hydrogen · high** | **1610** | 1522–1702 | 30–30 | 10 / 10 | 32,505 |
| 5 | gpt-6.2-astra · medium | 1592 | 1512–1677 | 44–57 | 10 / 10 | 1,358 |
| 6 | Sonnet 5 · high | 1576 | 1534–1631 | 126–105 | 10 / 10 | 15,751 |
| 7 | Opus 5.5 · high | 1565 | 1508–1628 | 83–97 | 10 / 10 | 6,762 |
| 8 | gpt-6-sol · high | 1550 | 1466–1636 | 46–36 | 10 / 10 | 16,308 |
| 9 | gpt-6.2-sol · medium | 1520 | 1446–1604 | 33–69 | 10 / 10 | 2,611 |
| 10 | Haiku 4.5 · high | 1398 | 1272–1504 | 28–31 | 5 / 10 | 26,769 |

Argon sits above Opus 5 although it lost to it head to head. The fit credits
it for the 18–2 against Opus 5.5, a team Opus 5 itself has beaten 12–8. The
two intervals overlap almost completely, so their order is not established.
Neither Gemini team has played Fable 5.2 or any GPT team; their position
against those rests on the chain through the three Claude opponents.

The site's token figure for Argon (52,066) is lower than this report's
(54,338) because the site leaves out any turn that includes a call with no
token count, and a truncated call has none.

## Cost

| Config | Games | Cost | $/game |
|---|---:|---:|---:|
| gemini-4-argon · high | 60 | $33.69 | $0.562 |
| gemini-4-hydrogen · high | 60 | $15.46 | $0.258 |
| Opus 5 · high | 40 | $10.43 | $0.261 |
| Opus 5.5 · high | 40 | $7.74 | $0.194 |
| Sonnet 5 · high | 40 | $7.11 | $0.178 |
| **Total** | | **$74.43** | |

Prices per MTok: Opus 5 $5 / $25, Opus 5.5 $4 / $20, Sonnet 5 $2 / $10.
**The Gemini prices are unverified:** Argon $2 / $10 and Hydrogen $1.50 /
$7.50 come from third-party pages, because Google's own pricing page could not
be reached from the session that ran this. Argon was reported to double on
2026-12-01.

The Gemini figures are also a floor. The 19 truncated Argon calls returned no
token count, and at 32k tokens each they would add about $6. Whether the 16
timed-out calls were billed is not known.

## Getting the provider to work

| Run | Actions run | What it played | Outcome |
|---|---|---|---|
| `ci-gemini-smoke-1` | 45058709277 | Carbon, Argon, Hydrogen vs Haiku medium, sa-001 | 3 rated, 2 voided, 1 never finished; cancelled at 101 min |
| `ci-gemini-smoke-2` | 45068970023 | Carbon vs Haiku medium | 0 games in 23 min; cancelled |
| `ci-gemini-smoke-3` | 45465635603 | Carbon vs Haiku medium, with failed-call logging | 0 games in 35 min, 0 failed calls; cancelled |

None of the smoke games were published.

- **`eval.yml` did not pass `GEMINI_API_KEY`.** Fixed in the same PR as this
  report.
- **Thinking tokens were not counted.** Gemini's endpoint leaves reasoning out
  of `completion_tokens`: a smoke call that took 87 seconds recorded 57 output
  tokens. Output tokens are now the larger of `completion_tokens` and
  `total_tokens − prompt_tokens`
  (`OpenAiCompatibleProvider.outputTokensFrom`). With the fix Argon records
  6,700 per call.
- **Two voids in the first second.** Both were HTTP 402, "Your prepayment
  credits are depleted", on calls that started together; a third call at the
  same moment succeeded. It did not recur after the account was topped up.
- **Carbon at `high` is too slow to play.** Smoke 3 logged every failed call
  and there were none, with a 15-minute limit per call, so each Carbon call
  succeeded after some minutes. A game needs a dozen or more.
- **Argon calls hang.** In `ci-gemini-1`, 16 Argon calls sat for the full
  15-minute timeout and then succeeded on retry; one call went through three.
  That is why the run took three hours. `ci-gemini-2` had none and took two.
  One call returned 503 "high demand" and succeeded on retry.

The `google` registry entry is marked verified on the strength of
`ci-gemini-1`. That run's records were written before the flag changed and
carry `verifiedProvider: false`; `ci-gemini-2`'s carry `true`, and the site
shows both teams as verified.

## Caveats

- **Argon's 32k limit binds.** 19 of 508 calls (3.7%) ran out of tokens before
  answering: 4 on boards 1–5 and 15 on boards 6–10. The repair retry asks the
  model to think more briefly, so those turns were played on less thinking
  than the config's label implies. The registry default for `google` is 32k
  where the Claude and OpenAI teams play with 128k. A `@tok64000` Argon would
  be a different team and might be a stronger one.
- **`high` is not confirmed from the wire.** No reasoning text is returned and
  the harness does not request Gemini's thought summaries, because on this
  endpoint they cannot be combined with `reasoning_effort`.
- **Model ids were not checked against Google's documentation.** They were
  taken from Google Cloud and Firebase release notes and accepted by the API.
- **Three opponents.** Neither Gemini team has played Fable 5.2, a GPT team,
  or the other Gemini team.
- **One effort level, no mixed teams.**

## Publishing

Both runs were published with `arena-publish.yml` after their records were
checked: 772 records and 22 runs on the site, 704 rated games on small-v1.

## Update 2026-11-29: Gemini 4 Neon

*GitHub Actions run 46285569352 · `arena_run --set small-v1 --teams
google:gemini-4-neon@high --versus opus55-high,opus5-high,sonnet5-high
--concurrency 6 --run-id ci-gemini-neon-2` · harness v1 (`bd69f228fce3…`) ·
60 games, 60 rated · about $57 · 1 h 52 min wall-clock.*

- **60 of 60 games rated.** 0 voided, 0 forfeits, 0 refusals, and no call cut
  off at the 32k limit. One Neon call returned 503 and succeeded on retry;
  none timed out.
- **Neon went 45–15**, the best record any team has posted against these
  three opponents: 12–8 against Opus 5, 18–2 against Opus 5.5 (8 board sweeps
  to 0, sign test p = 0.01), 15–5 against Sonnet 5 (6 sweeps to 1, p = 0.12).
  Only the Opus 5.5 result is significant.
- **It enters the combined leaderboard second at 1784 Elo**, above Argon
  (1712) and Opus 5 (1678) and below Fable 5.2 · medium (1890). Its interval
  overlaps Argon's and, narrowly, Opus 5's.
- **It finds more words per clue than any team in these runs:** 2.06, from
  2.20 asked, at 99.4% guess accuracy with every first guess right.
- **It costs the most per game:** about $0.73, at a price that is unverified.

### Head to head, board by board

W/L is Neon's result as red, then as blue.

| Board | vs Opus 5 | vs Opus 5.5 | vs Sonnet 5 |
|---|---|---|---|
| sa-001 | WL | WL | **WW** |
| sa-002 | LW | **WW** | **WW** |
| sa-003 | **WW** | **WW** | **WW** |
| sa-004 | **WW** | **WW** | LL |
| sa-005 | WL | **WW** | WL |
| sa-006 | **WW** | LW | LW |
| sa-007 | WL | **WW** | **WW** |
| sa-008 | WL | **WW** | **WW** |
| sa-009 | LW | **WW** | LW |
| sa-010 | LL | **WW** | **WW** |

| Opponent | W–L | Neon sweeps | Opponent sweeps | Colour-decided | Sign test p |
|---|---|---:|---:|---:|---:|
| Opus 5 · high | 12–8 | 3 | 1 | 6 | 0.62 |
| Opus 5.5 · high | 18–2 | 8 | 0 | 2 | 0.01 |
| Sonnet 5 · high | 15–5 | 6 | 1 | 3 | 0.12 |

Neon is the first of the three Gemini teams with a winning record against
Opus 5, but 3 sweeps to 1 is not evidence that it is the stronger team. First
move mattered little here: Neon won 23 of 30 moving first and 22 of 30 moving
second.

### By role

The Claude rows cover only their games against Neon.

| Config | Games | W–L | Asks for | Found per clue | Guess accuracy | First guess right | Assassin hits | Out tok/game | $/game |
|---|---:|---|---:|---:|---:|---:|---:|---:|---:|
| **gemini-4-neon · high** | 60 | 45–15 | 2.20 | 2.06 | **99.4%** | **100%** | 0 | 47,067 | $0.732 |
| Opus 5 · high | 20 | 8–12 | 2.48 | **2.11** | 93.2% | 97% | 0 | 8,488 | $0.271 |
| Sonnet 5 · high | 20 | 5–15 | 2.31 | 1.97 | 91.8% | **100%** | 0 | 16,143 | **$0.186** |
| Opus 5.5 · high | 20 | 2–18 | 2.01 | 1.74 | 95.7% | 99% | 0 | **6,892** | $0.188 |

Neon differs from Argon in one respect. Both ask for about 2.2 words a clue
and both guess at 99%, but Argon's operative stopped short of the clue's
number with every guess correct on 62 of 244 turns, and Neon's did so on 30
of 236. Neon therefore converts more of what it asks for: 2.06 words found per
clue against Argon's 1.91. Opus 5 found slightly more per clue in these games
(2.11) and still lost the series, because it guessed wrong on 11 of 71 turns
and Neon on 3 of 236.

Neon used fewer output tokens than Argon (5,983 a call against 6,663) and
never reached the 32k limit that cut off 19 of Argon's calls. Its calls took a
median of 43 seconds and at most 219.

### Combined leaderboard: all 764 rated games on small-v1

As published after this run (832 records on the site).

| # | Team | Elo | 95% CI | W–L | Boards | Out tok/game |
|---|---|---:|---|---|---:|---:|
| 1 | Fable 5.2 · medium | 1890 | 1817–1994 | 87–14 | 10 / 10 | 3,707 |
| 2 | **gemini-4-neon · high** | **1784** | 1695–1896 | 45–15 | 10 / 10 | 47,067 |
| 3 | gemini-4-argon · high | 1712 | 1628–1811 | 40–20 | 10 / 10 | 52,066 |
| 4 | Opus 5 · high | 1678 | 1626–1742 | 144–81 | 10 / 10 | 7,950 |
| 5 | gemini-4-hydrogen · high | 1588 | 1506–1680 | 30–30 | 10 / 10 | 32,505 |
| 6 | gpt-6.2-astra · medium | 1571 | 1494–1660 | 44–57 | 10 / 10 | 1,358 |
| 7 | Sonnet 5 · high | 1557 | 1514–1611 | 131–120 | 10 / 10 | 15,784 |
| 8 | Opus 5.5 · high | 1535 | 1480–1603 | 85–115 | 10 / 10 | 6,775 |
| 9 | gpt-6-sol · high | 1529 | 1436–1615 | 46–36 | 10 / 10 | 16,308 |
| 10 | gpt-6.2-sol · medium | 1499 | 1425–1582 | 33–69 | 10 / 10 | 2,611 |

Every other team's rating is a little lower than it was on 2026-11-25; the
three Claude teams lost 45 more games in between. Neon has played only those three: it has not met Fable
5.2, a GPT team, or another Gemini team, so its place above Argon and below
Fable rests on the chain through the Claude teams.

### Cost

| Config | Games | Cost | $/game |
|---|---:|---:|---:|
| gemini-4-neon · high | 60 | $43.94 | $0.732 |
| Opus 5 · high | 20 | $5.41 | $0.271 |
| Opus 5.5 · high | 20 | $3.77 | $0.188 |
| Sonnet 5 · high | 20 | $3.71 | $0.186 |
| **Total** | | **$56.83** | |

Neon's price is taken as $3 / $15 per MTok from a third-party page and is
unverified, like the other Gemini prices in this report.

### Runs that did not count

| Run | Actions run | What it played | Outcome |
|---|---|---|---|
| `ci-gemini-neon-smoke-1` | 46191645435 | Neon vs Haiku medium, sa-001 | 2 voided: the Anthropic workspace was at its usage limit |
| `ci-gemini-neon-smoke-2` | 46191922659 | Neon vs `bot:careful`, sa-001 | 2 rated, Neon 2–0; showed Neon finishes games |
| `ci-gemini-neon-1` | 46283911828 | The 60-game schedule | 3 rated, 3 voided, 54 skipped: the Anthropic limit was hit in the first second and the runner stopped scheduling |

None of these were published. `ci-gemini-neon-2` replayed the whole schedule.
In `ci-gemini-neon-1` the three games already in flight finished with working
Claude calls after the limit error, so the limit appears to have been lifted
within seconds of the run starting.

### Caveats

- **`high` is still not confirmed from the wire,** for the same reason as
  Argon and Hydrogen: no reasoning text is returned.
- **Neon's model id was not checked against Google's documentation.**
  Secondary sources listed it as an enterprise model; the Gemini API accepted
  it.
- **Three opponents, one effort level, no mixed teams.**

### Publishing

`ci-gemini-neon-2` was published with `arena-publish.yml` after its records
were checked: 832 records and 23 runs on the site, 764 rated games on
small-v1.
