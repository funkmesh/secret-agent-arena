# Arena v2: an open-weight ladder (more signal for less)

**Runs:** `v2-openweight-4` (CI 49705429313, stage 1) and `v2-openweight-5`
(CI 50105467445, stage 2), both from `main` · **Set:** `small-v2`, boards 1–5
(stage 1) and 6–10 (stage 2), both colours · **Harness:** `arena-v2`,
fingerprint `ea0799a3…` · **Dates:** 2026-12-16/17 · **Published** (publish
runs 50105462162 and 50153624329).

Follows [arena-v2-openweight-2026-12-16.md](arena-v2-openweight-2026-12-16.md),
where every open-weight model played only Haiku 5.5 · medium.

## TL;DR

- **150 games for $12.79 at list price** narrowed the open-weight intervals by
  a quarter to more than half. The 180 hub games before them cost $12.63.
- **The three-way tie at 1620 is broken.** Kimi K3.1 Pro (1693) and DeepSeek
  V4.1 Flash (1674) sit with GPT-6.2 Astra · medium and Gemini Hydrogen ·
  medium; **GLM 5.4 fell to 1490**, level with Opus 5.5 · high. It went 5–25 in
  stage 1, losing 9–1 to Kimi.
- **DeepSeek V4.1 Flash is the value pick:** 1674 for $0.041 a game, and 27–3
  in stage 2 (10–0 against MiniMax M3.1 Flash).
- **Haiku flattered the cheap models.** gpt-oss-120b fell 1520 → 1452, Qwen4
  35B 1478 → 1389. Qwen4 is now level with GPT-6 Luna · medium (5–5), not
  above the Opus 5.5 teams.
- 150 games, all rated, none voided. 3 clues refused out of 1,145 checked,
  all correct (SPINAL for SPINE twice, PLAYGROUND for PLAY).

## Why a ladder

Against Haiku 5.5 · medium the strong open models won 85–95% of their games. A
game's information about a rating difference scales with p(1−p), so those games
carried a quarter to a half of what an even game does. The three models tied at
1620 had never played each other, and the open-weight group's only link to the
rest of the board ran through Haiku.

So both stages paired teams of similar rating, added a well-settled closed
team as an anchor, and put each stage in **one run of at least 20 games** so
that `auto` would pick the flex tier.

| Stage | Schedule | Games | List cost |
|---|---|---:|---:|
| 1 | Kimi K3.1 Pro, GLM 5.4, DeepSeek V4.1 Flash, GPT-6.2 Astra · medium, all-play-all, `--max-boards 5` | 60 | $9.75 |
| 2 | gpt-oss-120b, Qwen4 35B, MiniMax M3.1 Flash `--versus` DeepSeek V4.1 Flash, GPT-6 Luna · medium, GLM 5.3 Flash, `--skip-boards 5` | 90 | $3.04 |

Open-weight teams are `openrouter:<model>@high` as before (gpt-oss-120b at
`@tok64000`). Every team resolved to the id already on the board.

## Results by pairing

| Stage 1 | Result | Stage 2 | Result |
|---|---|---|---|
| Kimi vs GLM 5.4 | 9–1 | DSV4.1 Flash vs MiniMax | 10–0 |
| DSV4.1 Flash vs GLM 5.4 | 8–2 | DSV4.1 Flash vs Qwen4 | 9–1 |
| Astra 6.2 · med vs GLM 5.4 | 8–2 | DSV4.1 Flash vs gpt-oss-120b | 8–2 |
| Kimi vs DSV4.1 Flash | 6–4 | gpt-oss-120b vs GLM 5.3 Flash | 8–2 |
| Astra 6.2 · med vs Kimi | 6–4 | Luna · med vs gpt-oss-120b | 6–4 |
| Astra 6.2 · med vs DSV4.1 Flash | 6–4 | MiniMax vs Luna · med | 6–4 |
| | | Qwen4 vs Luna · med | 5–5 |
| | | Qwen4 vs GLM 5.3 Flash | 5–5 |
| | | MiniMax vs GLM 5.3 Flash | 5–5 |

GLM 5.4's 25 stage-1 losses were ordinary: 24 to the other side finishing its
agents, 1 to the assassin. Stage 2 had 15 assassin endings in 90 games.

## Open-weight teams on the board, before and after

Whole-board fit after both publishes: 1,155 small-v2 games, one component,
first-mover win probability 0.520.

| Team | Elo before | 95% CI before | Elo now | 95% CI now | Games now | Width |
|---|---:|---|---:|---|---:|---|
| DeepSeek V4 Pro | 1788 | 1572–2028 | 1770 | 1559–2008 | 20 | not in ladder |
| Kimi K3.1 Pro | 1620 | 1423–1955 | **1693** | 1581–1825 | 50 | 532 → 244 |
| DeepSeek V4.1 Flash | 1620 | 1448–1908 | **1674** | 1581–1785 | 80 | 460 → 204 |
| GLM 5.4 | 1620 | 1452–1936 | **1490** | 1387–1586 | 50 | 484 → 199 |
| gpt-oss-120b | 1520 | 1374–1743 | **1452** | 1344–1553 | 50 | 369 → 209 |
| Qwen4 35B | 1478 | 1331–1655 | **1389** | 1275–1491 | 50 | 324 → 216 |
| Nemotron 3 Ultra | 1371 | 1179–1537 | 1352 | 1185–1524 | 20 | not in ladder |
| GLM 5.3 Flash | 1344 | 1256–1419 | 1324 | 1234–1403 | 112 | 163 → 169 |
| MiniMax M3.1 Flash | 1234 | 1043–1375 | **1280** | 1142–1383 | 50 | 332 → 241 |

For reference: GPT-6.2 Astra · medium 1703, Gemini Hydrogen · medium 1666,
Opus 5.5 · high 1483, GPT-6 Luna · medium 1363, Haiku 5.5 · medium 1310.
Other sessions' runs were published in the same window, so closed teams moved
by 10–30 points too.

## Cost

- **List:** $9.75 + $3.04 = $12.79.
- **OpenRouter billed $7.98** for both stages (key usage $14.66 → $22.64),
  about 1.0× list for its share, down from 1.3× in the hub run. $27.36 of the
  $50 cap is left; the key expires 2027-01-14.
- **Astra did not get flex.** OpenAI does not offer it for this model (400,
  "This model does not support service_tier=flex"), so all 406 Astra calls in
  stage 1 ran at standard price (about $4.80). Luna got flex for all 442 calls
  in stage 2. *(Corrected 2026-12-20: this first read as an unexplained
  failure.)*

## Caveats

- 10 games a pair resolves gaps of about 150 Elo. Kimi vs DeepSeek V4.1 Flash
  (19 points apart) and Qwen4 vs Luna are still unresolved.
- DeepSeek V4 Pro and Nemotron 3 Ultra were left out on cost; their ratings
  still rest on 20 games against Haiku alone.
- Boards 1–5 and 6–10 were split between stages, so no pair of teams has played
  all ten boards against each other.

## Next, if wanted

- **DeepSeek V4 Pro** is the one open model whose place is still loose (±225).
  Ten games each against GPT-6.2 Astra · high and Gemini Neon · medium would
  pin it for about $8–9 list, most of it its own 100k output tokens a game.
- For a cheaper Astra, try the `2h` or `8h` tier; flex is not available for it.
- Done since: [arena-v2-openweight-dsv4pro-2026-12-18.md](arena-v2-openweight-dsv4pro-2026-12-18.md)
  places DeepSeek V4 Pro at 1638.
