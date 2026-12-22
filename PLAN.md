# The playable game — plan

A word-association spy game (rules after the board game *Codenames*) where any of the four player roles can be a human or an
AI agent, with pluggable model providers (OpenAI, Anthropic, Google, and any
OpenAI-compatible / local endpoint such as Ollama or LM Studio).

Built with Flutter, web-first, but structured so iOS/Android targets work later.

---

## 1. Game rules (researched)

Sources: [Wikipedia](https://en.wikipedia.org/wiki/Codenames_(board_game)),
[UltraBoardGames](https://www.ultraboardgames.com/codenames/game-rules.php),
[Codenames App FAQ](https://faq.codenamesapp.com/en/gameplay/how-to-play/rules-and-clues/).

**Setup**
- A 5×5 grid of 25 word cards.
- A secret *key card* assigns each of the 25 cards to one of four kinds:
  - **9** cards belong to the **starting team** (they have one extra agent).
  - **8** cards belong to the **second team**.
  - **7** are **innocent bystanders**.
  - **1** is the **assassin**.
- (9 + 8 + 7 + 1 = 25.) The starting team is chosen at random.

**Roles** — each team has one **Spymaster** (sees the key) and one or more
**Field Operatives** (see only revealed colors). This app models exactly one
spymaster + one operative per team (4 roles total).

**Turn structure**
1. The acting team's **Spymaster** gives a clue: exactly **one word** + a **number**.
   - The word must relate thematically to some of their team's unrevealed words.
   - It may **not** be (or contain / be contained by) any visible word on the board,
     and must be a single word with no extra hints.
   - The number says how many board words relate to the clue this turn.
2. The **Operative** guesses cards one at a time:
   - Must make **at least one** guess.
   - May guess up to **clue number + 1** cards (the extra "bonus" guess).
   - Each guess reveals the card's true kind:
     - **Own agent** → correct; may keep guessing (until limit or they stop).
     - **Bystander** → turn ends immediately.
     - **Opponent agent** → revealed for the opponent; turn ends immediately.
     - **Assassin** → the guessing team **loses immediately**.
   - The operative may also choose to **stop early** after ≥1 guess.
3. Turn passes to the other team.

**Winning** — a team wins when **all of its agents are revealed**. A team loses
instantly if it reveals the assassin (so the other team wins).

Advanced clue numbers `0` and `∞` (unlimited) are supported as data but the bonus-
guess math treats them as "guess until wrong" (implementation detail in engine).

---

## 2. Architecture

Layered, with a pure-Dart core that has **no Flutter dependency** so it is unit-
testable and reusable on every platform.

```
lib/
  main.dart                  app entry, provider wiring, theme
  game/                      PURE DART — no Flutter imports
    models.dart              CardKind, Team, Role, BoardCard, Clue, GameState, ...
    game_engine.dart         pure functions: newGame, giveClue, guess, win/loss
    word_lists.dart          loader interface (asset-backed list injected)
  ai/                        PURE DART — provider abstraction + agents
    provider.dart            LlmProvider interface, ChatMessage, LlmException
    providers/
      openai_compatible.dart OpenAI Chat Completions (also Ollama / LM Studio / etc.)
      anthropic.dart         Anthropic Messages API
      google.dart            Google Gemini generateContent API
    provider_factory.dart    build LlmProvider from ProviderConfig
    agents.dart              SpymasterAgent, OperativeAgent: prompt + parse JSON
    prompts.dart             prompt construction + robust JSON extraction
  config/
    provider_config.dart     ProviderConfig, PlayerConfig, AppConfig (serializable)
    config_store.dart        persistence via shared_preferences (keys NEVER in git)
  state/
    game_controller.dart     ChangeNotifier: orchestrates humans + AI turns
  ui/
    home_screen.dart         new game / settings entry
    game_screen.dart         board + clue bar + log
    widgets/                 card tile, clue input, team panel, log view
    settings_screen.dart     configure providers + assign roles
```

### Provider abstraction
`LlmProvider` is a single interface:

```dart
abstract class LlmProvider {
  Future<String> complete(List<ChatMessage> messages, {double? temperature});
}
```

Concrete implementations differ only in HTTP wire format:
- **OpenAICompatibleProvider** — `POST {baseUrl}/chat/completions`. Covers OpenAI,
  Ollama (`http://localhost:11434/v1`), LM Studio, vLLM, OpenRouter, Groq, Together…
  Configurable `baseUrl`, so **local models are just a base URL with no key**.
- **AnthropicProvider** — `POST {baseUrl}/v1/messages`, `x-api-key`, system separated.
- **GoogleProvider** — `POST .../models/{model}:generateContent?key=...`.

A `ProviderConfig { kind, baseUrl, apiKey, model, ... }` + `providerFactory` build the
right one. Keys come from the **settings UI**, persisted in `shared_preferences`
(browser localStorage on web) — **never committed**. `.gitignore` covers `.env`,
`*.local`, build output.

### Agents
- `SpymasterAgent.generateClue(GameState, Team)` → `Clue(word, count, reasoning)`.
  Prompt includes the team's words, opponent words, bystanders, and assassin, asks
  for strict JSON, validates the word is legal (not on board), retries once on bad
  output, and falls back to a safe heuristic clue if the model keeps failing.
- `OperativeAgent.chooseGuesses(GameState, Team, Clue)` → ordered list of words +
  a `stop` decision. The controller reveals them one at a time through the engine
  so the real rules (turn-ending, assassin) always apply regardless of AI output.

### Orchestration
`GameController` (ChangeNotifier) holds `GameState` + `PlayerConfig` per role. After
each state change it asks: is the current actor human or AI? If AI, it runs the agent
(async, with a "thinking" indicator) and applies the result through the **engine**
(never trusting the model to enforce rules). Humans act via UI callbacks. A step delay
makes AI-vs-AI watchable.

---

## 3. Milestones

1. **Scaffold + deps** — Flutter web project, packages, `.gitignore`. ✅
2. **Game core** — models + engine + word list, with unit tests. (pure Dart)
3. **Provider layer** — interface + 3 providers + factory, with parsing tests.
4. **Agents + prompts** — clue gen + guessing, JSON extraction, fallbacks.
5. **Config + persistence** — provider/role config, shared_preferences store.
6. **State controller** — orchestrate human/AI turns, AI-vs-AI auto-play.
7. **UI** — board, clue bar, log, settings; spymaster/operative views; reveal anim.
8. **Self-review rounds** — `flutter analyze`, `flutter test`, web build, refactor.
9. **Docs + repo** — README, create GitHub repo, push.

## 4. Testing & safety
- Pure-Dart engine + parsing covered by `flutter test`.
- All long shell commands run with finite timeouts.
- API keys only in localStorage / env; `.gitignore` prevents committing secrets.
- The engine is the single source of truth for rules; AI output is always validated.
