# Arena v2: placing DeepSeek V4 Pro

**Run:** `v2-openweight-6` (CI 50395825330), from `main` · **Set:** `small-v2`,
boards 1–5, both colours · **Harness:** `arena-v2`, fingerprint `ea0799a3…` ·
**Date:** 2026-12-18 · **Published** (publish run 50668968761).

Follows [arena-v2-openweight-ladder-2026-12-17.md](arena-v2-openweight-ladder-2026-12-17.md),
which left DeepSeek V4 Pro · high rated on 20 games against Haiku 5.5 · medium.

## TL;DR

- **DeepSeek V4 Pro is not a top-of-the-board team.** It went 2–8 against
  GPT-6.2 Astra · high and 2–8 against Gemini Neon · medium, and fell from
  1770 (4th) to **1638 (10th)**. Its 95% interval is now 1523–1777, 254 wide
  instead of 449.
- **It is poor value.** DeepSeek V4.1 Flash rates 1676 at $0.041 a game; V4 Pro
  costs $0.223. Their intervals overlap, so the order of the two is not settled.
- 20 games, all rated, none voided; 118 clues checked, none refused. 3 h 26 min.

## Results

| Opponent | V4 Pro's record | Opponent's Elo now |
|---|---|---:|
| GPT-6.2 Astra · high | 2–8 | 1818 |
| Gemini Neon · medium | 2–8 | 1810 |

Of its 16 losses, 14 came from the other side finding all its agents and 2 from
picking the assassin (both against Astra).

The earlier 19–1 against Haiku said only that V4 Pro is much stronger than
Haiku. A near-sweep of a weak opponent barely limits how high a rating can go.

## Open-weight teams now

Whole-board fit: 1,175 small-v2 games, one component, first-mover win
probability 0.522.

| Board rank | Team | Elo | 95% CI | Games |
|---:|---|---:|---|---:|
| 7 | Kimi K3.1 Pro | 1698 | 1572–1851 | 50 |
| 9 | DeepSeek V4.1 Flash | 1676 | 1584–1781 | 80 |
| 10 | DeepSeek V4 Pro | 1638 | 1523–1777 | 40 |
| 13 | GLM 5.4 | 1492 | 1373–1608 | 50 |
| 15 | gpt-oss-120b | 1448 | 1339–1561 | 50 |
| 17 | Qwen4 35B | 1384 | 1268–1491 | 50 |
| 19 | Nemotron 3 Ultra | 1345 | 1178–1518 | 20 |
| 21 | GLM 5.3 Flash | 1320 | 1232–1402 | 112 |
| 23 | MiniMax M3.1 Flash | 1275 | 1145–1371 | 50 |

The top three open-weight teams cannot be told apart yet.

## Cost

- **$10.03 at list price.**
- **OpenRouter:** key usage rose $7.78 ($22.64 → $30.42) against about $4.64 at
  list for V4 Pro's games, about 1.7× list if nothing else used the key in
  between. $19.58 of the $50 cap was left.
- **GPT-6.2 Astra cannot use flex.** OpenAI answers 400: "This model does not
  support service_tier=flex", and points to background completion windows. The
  same error explains Astra's full-price calls in `v2-openweight-4`. `auto`
  therefore never discounts Astra, whatever the size of the run; the `2h` and
  `8h` tiers are the ones to try.
- **Gemini Neon** got flex for 132 of 140 calls; 8 fell back to standard. The
  three log lines read were 15-minute timeouts.

## Caveats

- Ten games a pair, on boards 1–5 only for these two opponents.
- Nemotron 3 Ultra still rests on 20 games against Haiku alone, the same
  weakness V4 Pro had.
