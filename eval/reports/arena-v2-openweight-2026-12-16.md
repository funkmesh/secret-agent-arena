# Arena v2: nine open-weight models via OpenRouter

**Runs:** `v2-openweight-1` (CI 49639093337), `v2-openweight-2` (CI 49639856293),
`v2-openweight-3` (CI 49685180564, the 5 games `-1` left at its 240-minute limit),
all from `main` · **Set:** `small-v2`, all 10 boards, both colours ·
**Harness:** `arena-v2`, fingerprint `ea0799a3…` · **Dates:** 2026-12-15/16 ·
**Published** to the arena site as each run finished.

## TL;DR

- **DeepSeek V4 Pro · high is the best open-weight model and 2nd on the whole
  board.** It went 19–1 against Haiku 5.5 · medium and rates **1788**, behind only
  Gemini 4 Neon · high (1879) and just ahead of GPT-6.2 Astra · high (1758).
  It rests on 20 games against one opponent, so its interval is wide (1572–2028).
- **Kimi K3.1 Pro, GLM 5.4 and DeepSeek V4.1 Flash tie at 1620** (17–3 each),
  between Gemini Hydrogen · medium and the Opus 5.5 teams.
- **Six of the nine beat Haiku 5.5 · medium; Nemotron 3 Ultra only just, and
  GLM 5.3 Flash and MiniMax M3.1 Flash lost to it.**
- **Best value:** Qwen4 35B-A3B (1478 for $0.0035 a game) and DeepSeek V4.1 Flash
  (1620 for $0.041). **Worst:** Nemotron 3 Ultra, the second most expensive
  open-weight team ($0.144) and a 11–9 record.
- 180 games, all rated, none voided; 1 clue refused out of 1,359 checked
  (BATMAN for BAT, correct). Cost **$12.63 at list price**; OpenRouter actually
  billed $14.64 for its share ($11.42 at list), about 1.3× list.

## Design

Each open-weight model played Haiku 5.5 · medium, the cheapest rated team
($0.007 a game), on all 10 boards in both colours: 20 games per model. The open
models did not play each other. Haiku 5.5 already had 139 games linking it to the
rest of the board (through Gemini Hydrogen · medium, GPT-6 Luna, GPT-6.2 Astra and
GLM 5.3 Flash), so the whole board is still one connected component. Every team
is `openrouter:<model>@high` with OpenRouter choosing the host per call
(`require_parameters: true`); gpt-oss-120b plays at `@tok64000`.

## Results on the combined board

The published small-v2 board after these runs: 1,005 rated games, one
component, first-mover win probability 0.517 between equal teams. Open-weight
teams in bold; Elo is the whole-board fit, not this run alone.

| # | Team | Elo | 95% CI | Games | W–L | Assassin losses | Output tok/game | List $/game |
|---:|---|---:|---|---:|---|---:|---:|---:|
| 1 | Gemini 4 Neon · high | 1879 | 1783–1993 | 140 | 111–29 | 0 | 54,652 | $0.868 |
| 2 | **DeepSeek V4 Pro · high** | **1788** | 1572–2028 | 20 | 19–1 | 0 | 102,827 | $0.214 |
| 3 | GPT-6.2 Astra · high | 1758 | 1669–1862 | 160 | 102–58 | 1 | 2,893 | $0.237 |
| 4 | Gemini 4 Neon · medium | 1749 | 1660–1843 | 160 | 100–60 | 0 | 21,016 | $0.364 |
| 5 | GPT-6.3 Astra · medium | 1688 | 1589–1802 | 84 | 41–43 | 2 | 715 | $0.151 |
| 6 | Gemini 4 Hydrogen · high | 1686 | 1594–1793 | 140 | 76–64 | 0 | 37,996 | $0.310 |
| 7 | GPT-6.2 Astra · medium | 1664 | 1581–1761 | 182 | 99–83 | 3 | 975 | $0.165 |
| 8 | Gemini 4 Hydrogen · medium | 1634 | 1552–1716 | 182 | 92–90 | 2 | 18,890 | $0.166 |
| 9 | **Kimi K3.1 Pro · high** | **1620** | 1423–1955 | 20 | 17–3 | 0 | 10,305 | $0.087 |
| 10 | **GLM 5.4 · high** | **1620** | 1452–1936 | 20 | 17–3 | 1 | 5,436 | $0.047 |
| 11 | **DeepSeek V4.1 Flash · high** | **1620** | 1448–1908 | 20 | 17–3 | 2 | 80,605 | $0.041 |
| 12 | Gemma 4 31B (local) | 1586 | 1325–1844 | 6 | 5–1 | 0 | 31,750 | $0.016 |
| 13 | **gpt-oss-120b · high** | **1520** | 1374–1743 | 20 | 15–5 | 2 | 80,392 | $0.031 |
| 14 | **Qwen4 35B-A3B · high** | **1478** | 1331–1655 | 20 | 14–6 | 0 | 21,198 | $0.0035 |
| 15 | Opus 5.5 · high | 1449 | 1353–1554 | 140 | 32–108 | 4 | 6,749 | $0.225 |
| 17 | Opus 5.5 · medium | 1416 | 1302–1520 | 140 | 27–113 | 2 | 5,197 | $0.193 |
| 18 | GPT-6 Luna · medium | 1375 | 1235–1490 | 40 | 22–18 | 2 | 5,211 | $0.004 |
| 19 | **Nemotron 3 Ultra · high** | **1371** | 1179–1536 | 20 | 11–9 | 4 | 61,691 | $0.144 |
| 21 | **GLM 5.3 Flash · high** | **1344** | 1256–1419 | 82 | 34–48 | 8 | 7,285 | $0.003 |
| 22 | Haiku 5.5 · medium | 1330 | 1263–1376 | 319 | 126–193 | 40 | 9,038 | $0.007 |
| 23 | **MiniMax M3.1 Flash · high** | **1234** | 1042–1375 | 20 | 7–13 | 4 | 61,571 | $0.020 |

Rows 16, 20 and 24–26 (local Qwen3.6-27B, gpt-oss-20b, Haiku 4.5) are left out.
GLM 5.3 Flash's 82 games include `v2-glm53-1` (60, another session's run) and
the 2-game smoke.

"List $/game" is one team's share of a game at OpenRouter's model-level
reference price (`prices.dart`, read 2026-12-15, unverified). OpenRouter routed
each call to whichever host it chose and billed about 1.3× that reference across
these runs, so real costs run a little higher than the column.

## Findings

- **The top open models are frontier-class on this task.** DeepSeek V4 Pro's
  19–1 is the most lopsided record against Haiku 5.5 on the board, and its
  interval overlaps every team above Hydrogen · high. It needs games against
  Neon and Astra to place it properly.
- **Token use, not price, drives cost.** DeepSeek V4 Pro, V4.1 Flash,
  gpt-oss-120b, MiniMax and Nemotron all wrote 60–100k output tokens a game,
  6–10× Haiku 5.5. GLM 5.4 and Kimi K3.1 Pro reached the same 1620 as V4.1 Flash
  on 5–10k. My pre-run estimate assumed 10–20k for everyone and so came in low
  for batch 1 ($4 estimated, $9.21 actual) and high for batch 2 ($7, $2.86).
- **Nemotron and MiniMax lose to the assassin.** Each ended 4 of its 20 games
  on it, the same rate as Haiku 5.5. GLM 5.3 Flash's 8 in 82 continues the
  pattern `v2-glm53-1` reported.
- **The DeepSeek pair and Qwen4 sit well above the cost trend.** Qwen4 at
  $0.0035 a game rates above both Opus 5.5 teams, which cost 55–65× as much.

## Caveats

- Every open model's rating comes from 20 games against one opponent. The
  intervals are 300–500 points wide; ties among the 1620 group mean nothing yet.
- Hosts vary: OpenRouter served several builds of the same model id (see
  `arena/README.md`), and the arena deliberately does not tell them apart.
- `v2-openweight-1` stopped at its 240-minute limit after 135 games because the
  DeepSeek and gpt-oss calls are long; `v2-openweight-3` played the last 5 with
  `--skip-games 135`. Six calls failed and were retried within their attempts;
  no game was voided.

## Next, if wanted

The cheapest informative step is to play the top four (DeepSeek V4 Pro, Kimi,
GLM 5.4, V4.1 Flash) against GPT-6.2 Astra · medium (1664, $0.165 a game,
OpenAI, no flex) on all 10 boards: 80 games, about $13 for Astra plus about
$10 on OpenRouter at this run's token use.
