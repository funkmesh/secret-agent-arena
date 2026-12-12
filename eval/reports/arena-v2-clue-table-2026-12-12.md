# Arena v2 clue table: does it refuse anything in practice?

*2026-12-12 · GitHub Actions run 49006544736 · harness v2 (`0fded59c…`),
clue table 39,836 entries · 16 games · **not published**.*

The v2 clue rule is a lookup in a table of each deck word's forms and
compounds (funkmesh/secret-agent-arena#13). This checks how often that table
refuses a clue: first against every clue in the 832 published v1 games, then
in 16 new v2 games on the boards with the most risky cards.

## TL;DR

- **The 16 v2 games refused nothing.** 106 clues, 0 refused, 0 rejected
  replies, 16 of 16 rated.
- **Only one of those clues shared spelling with a hidden card:** OVERCOAT
  with COVER hidden. v1's spelling check would have refused it; the table
  allows it, correctly.
- **In the 832 v1 games, the table would refuse 10 of 6,554 clues.** Every one
  was aimed at the hidden card itself (CROSSING for CROSS, VETERAN for VET,
  SKY and SKYLINE for SKYSCRAPER, MINERAL for MINE, and four board words).
- **18 clues v1 refused are allowed by the table.** Each was given for its
  meaning, and the spelling was a coincidence (HOP for RABBIT with SHOP
  hidden, VANTAGE for TOWER with TAG hidden, DUVET for COVER with VET hidden).
- **No place name, surname or brand was refused in either set.**

## The v2 games

`arena_run --set small-v2 --teams openai:gpt-6.2-astra@medium --versus
google:gemini-4-hydrogen@high,google:gemini-4-neon@high --skip-boards 6
--max-boards 4 --concurrency 6 --run-id v2-clue-table-2`.

Boards `sb-007` to `sb-010` were picked because their cards have the most
table entries that are names or common words built from the card: PORT (37),
FIELD (30), GREEN (29), MOUTH (20), SNOWMAN (34), LINE, BACK, CAST, NOTE.

A first dispatch with Claude teams (run 49006399904, `v2-clue-table-1`)
played no games: CI's Claude API sign-in is limited to `main`, and this
branch is not merged.

| Team | Games | W–L |
|---|---:|---|
| Gemini Neon · high | 8 | 6–2 |
| Gemini Hydrogen · high | 8 | 5–3 |
| GPT-6.2 Astra · medium | 16 | 5–11 |

Sixteen games on four boards say nothing reliable about strength.

The models chose clues far from the cards' spelling: BASEBALL, PYRAMID,
DOWNLOAD, NORMANDY, ACHE, COBBLER. No clue was a form of, or a compound with,
a hidden card.

## The v1 games

The v1 games were played under a prompt that told spymasters to avoid
compounds, and v1 refused any clue sharing a run of letters with a hidden
card. Their reasoning, read from the traces:

| Clue | Hidden card | Aimed at | v1 | Table |
|---|---|---|---|---|
| GREEN, FOREST, SPY, SHARK | the same word | the card itself | refused | refused |
| CROSSING | CROSS | CROSS, RABBIT, FIRE | refused | refused |
| VETERAN | VET | VET | refused | refused |
| SKY | SKYSCRAPER | SKYSCRAPER, TOWER | refused | refused |
| MINERAL | MINE | MINE, COMPOUND | refused | refused |
| SKYLINE (2) | SKYSCRAPER | | allowed | refused |
| HOP (6) | SHOP | RABBIT, DANCE | refused | allowed |
| DUVET (2) | VET | COVER, HOTEL | refused | allowed |
| CHLORAMINE (2) | MINE | TAP, POOL, COMPOUND | refused | allowed |
| PUP | PUPIL | SEAL, LAB | refused | allowed |
| BALLETIC | BALL | GRACE | refused | allowed |
| BALLAD | BALL | Robin Hood | refused | allowed |
| GROWTH | ROW | BOOM, COMPOUND | refused | allowed |
| VANTAGE | TAG | TOWER, EYE | refused | allowed |
| CABINET | NET | SINK, SHADOW, AMERICA | refused | allowed |
| SURFACE | FACE | FACE, COURT, APPLE | refused | allowed |

SURFACE is the one allowed clue that was aimed through the spelling. It is
not a form of FACE or a compound with it, so the published rule allows it.

## Caveats

- Neither set had a Claude spymaster on the v2 wording with this table.
- Zero refusals in 106 clues bounds the refusal rate only loosely (below
  about 3% at 95%). The audit (`eval/bin/clue_audit.dart`) lists refusals in
  each later run.
