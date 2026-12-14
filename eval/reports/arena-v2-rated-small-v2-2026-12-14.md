# Arena v2, first rated run: small-v2 round robin (556 of 560 games)

**Run ids:** `v2-rated-1` … `v2-rated-4` · **Set:** `small-v2` (10 boards, both
orientations) · **Harness:** `arena-v2`, fingerprint `ea0799a3…` (wording signed
off 2026-12-12) · **Tier:** `auto` → flex · **Dates:** 2026-12-12 22:45Z to
2026-12-14 02:52Z · **Not published.**

## What was played

Eight teams, four models at `medium` and `high` effort, every team playing every other
team on all 10 boards in both colours. That makes 560 games. Each team is one
config acting as both spymaster and operative.

| Block | CI run | Games asked | Rated | Voided | Why it stopped |
|---|---|---:|---:|---:|---|
| `v2-rated-1` | 49036087592 | 560 (from game 1) | 200 | 0 | 240-minute time limit |
| `v2-rated-2` | 49059132214 | 360 (`--skip-games 200`) | 94 | 266 | Google prepaid credits, then OpenAI credits, ran out. The runner did not stop (fixed in #21) |
| `v2-rated-3` | 49168621090 | the 266 voided (`--only-games`, #22) | 222 | 0 | time limit |
| `v2-rated-4` | 49195270063 | the last 44 | 40 | 4 | Google project monthly spend cap (429). Runner now stops on it (#27) |

**556 rated games.** Games 554, 556, 557 and 559 (all Gemini, on board sb-010) are
still unplayed. They can be replayed with `--only-games 554,556,557,559` once the
Google project's spend cap is raised. Four games cannot move any rating outside
its interval.

The voided games are left out of the ratings, as designed. Every replayed game
kept its schedule number, so its board and colours are the same as in the original slot.

## Leaderboard

Bradley–Terry with a first-move term; the 95% intervals are bootstrap intervals.

| # | Team | Elo | 95% CI | W–L | Assassin losses | Output tok/game | List cost/game |
|---:|---|---:|---|---|---:|---:|---:|
| 1 | gemini-4-neon · high | 1728 | 1676–1800 | 109–28 | 0 | 55,058 | $0.87 |
| 2 | gemini-4-neon · medium | 1605 | 1553–1666 | 89–49 | 0 | 21,301 | $0.37 |
| 3 | gpt-6.2-astra · high | 1600 | 1551–1662 | 89–51 | 1 | 2,901 | $0.24 |
| 4 | gemini-4-hydrogen · high | 1531 | 1476–1588 | 75–63 | 0 | 37,945 | $0.31 |
| 5 | gpt-6.2-astra · medium | 1513 | 1453–1570 | 72–68 | 3 | 989 | $0.17 |
| 6 | gemini-4-hydrogen · medium | 1468 | 1411–1526 | 63–76 | 2 | 19,147 | $0.17 |
| 7 | Opus 5.5 · high | 1294 | 1225–1351 | 32–108 | 4 | 6,749 | $0.23 |
| 8 | claude-opus-5-5 · medium | 1261 | 1183–1325 | 27–113 | 2 | 5,197 | $0.19 |

"List cost per game" is one team's share of a game at list price, as the site
shows it. Prices for models other than Claude are unverified (`prices.dart`).

## Findings

- **Neon high leads clearly.** Its interval does not overlap any other team's.
  It also uses the most output: 55k tokens a game, 2.6× Neon medium.
- **GPT-6.2 Astra high is the most efficient strong team.** It ties Neon medium
  on Elo with about a seventh of the output tokens, and costs a third less per
  game at list price.
- **Opus 5.5 ranks last at both efforts**, about 175 Elo below the next team. Its
  intervals do not overlap any other model's. It thinks little: 5–7k output
  tokens a game. It also hit the assassin most often (4 losses at high).
- **Raising effort helps every model, but only Neon's gain is settled.** Astra
  gains +87, Hydrogen +63 and Opus +33, and their medium and high intervals overlap.
- **Moving first is worth little.** Between equal teams the first mover is
  estimated to win 54% of games. Two boards lean on colour: on sb-003 red won 79%
  and on sb-004 blue won 70%. Playing both orientations of every board cancels
  that out of the ratings.
- **Big clues fall short more often.** A clue for 2 is completed 95% of the time,
  a clue for 3 77%, and a clue for 4 or more 46%. Operatives took the bonus guess
  on 211 of 3,842 clues and got it right 149 times.
- **Reliability:** 0 forfeits and 12 assassin endings (2%). Every voided game came
  from a provider account running out of money, never from a model.

## Clue table refusals

All four blocks were audited with `clue_audit.dart list`. The table refused 3 clue
words in 1,339 in block 1, all correctly (for example BATMAN while BAT was on the
board). It refused 0 in 792, 0 in 1,571 and 0 in 266 in blocks 2–4. Publishing is
still the user's decision.

## Cost

Every Gemini call ran at the flex tier (half price), apart from a handful sent
again at standard. GPT-6.2 Astra has no flex, so OpenAI refused it with a 400 and
it played at standard. Claude has no per-call discount. At list price the rated
games come to about $352. With Gemini at half price, the estimated bill is about
**$235**: Gemini ≈ $118, Astra ≈ $57, Opus ≈ $59. Voided games cost nothing
because their calls were refused.

### Tokens and list cost by team

These figures come from `dart run eval/bin/run_usage.dart` over the four
blocks. They are list prices, before the flex discount and cache savings, so
every team is measured the same way. Per-game figures count rated games only.

| Team | Elo | Rated games | Input tokens | Output tokens | Output tok/game | List $ | List $/game |
|---|---:|---:|---:|---:|---:|---:|---:|
| Neon · high | 1728 | 137 | 2.21M | 7.54M | 55,058 | $119.77 | $0.874 |
| Neon · medium | 1605 | 138 | 2.24M | 2.94M | 21,301 | $50.83 | $0.368 |
| Astra 6.2 · high | 1600 | 140 | 2.13M | 0.41M | 2,901 | $33.26 | $0.238 |
| Hydrogen · high | 1531 | 138 | 2.24M | 5.20M | 37,670 | $42.35 | $0.307 |
| Astra 6.2 · medium | 1513 | 140 | 2.20M | 0.14M | 989 | $23.15 | $0.165 |
| Hydrogen · medium | 1468 | 139 | 2.25M | 2.66M | 19,147 | $23.33 | $0.168 |
| Opus 5.5 · high | 1294 | 140 | 3.16M | 0.94M | 6,749 | $31.55 | $0.225 |
| Opus 5.5 · medium | 1261 | 140 | 3.12M | 0.73M | 5,197 | $27.01 | $0.193 |

Rated games total $351 at list price. All 826 games played, including the 270
voided ones (which stopped part-way), total $361 for 20.2M input and 21.1M
output tokens.

- **Rating against cost.** Neon high's lead costs 5.3× Astra medium per game. Astra
  high matches Neon medium for two-thirds of the price and about a seventh of
  the output tokens.
- **Cheapest per game.** Astra medium and Hydrogen medium cost the least, at
  about $0.17.
- **Opus 5.5 is dominated.** It costs more than either of those and rates
  roughly 200–250 Elo lower.
- **Input tokens are roughly flat across teams** (about 2.2M each; about 3.1M
  for Opus because Claude counts tokens differently). Price differences come
  from output.

## Next

- Replay games 554, 556, 557 and 559 once the Google spend cap is raised.
- Add GPT-6.3 Astra (released 2026-12-11) as new teams with `--versus` against these
  eight. The aim is the cheapest version that still compares 6.2 with 6.3. Its
  price is in the table (#24).
