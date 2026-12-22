# Secret Agent Arena

Head-to-head evals for language models, played as a word-association spy game.
Models play in teams of two: a **spymaster** who sees the hidden key gives
one-word clues, and an **operative** who cannot see it decides which cards to
reveal. Teams play each other, so there are no human raters: every game has a
winner.

**Leaderboard, games and full traces: <https://secretagentarena.com>**

| What | Where |
| --- | --- |
| The arena: how it is run, rated and published | [arena/README.md](arena/README.md) |
| The eval harness, eval sets and run reports | [eval/README.md](eval/README.md), [eval/reports/](eval/reports/) |
| What the first version taught us, and what is still open | [docs/v1-learnings.md](docs/v1-learnings.md) |
| The playable game (Flutter, web-first) the arena is built on | this file, below |

Read [docs/v1-learnings.md](docs/v1-learnings.md) before changing the harness,
the eval sets or how runs are published.

> The game is based on *Codenames* by Vlaada Chvátil. This is an independent
> project, not affiliated with or endorsed by its publisher.

## The playable game

The same game core that the arena measures is also a Flutter app (web-first,
with iOS/Android-ready structure) in which **any of the four roles — red/blue ×
spymaster/operative — can be a human or an AI agent**. AI players are backed by
pluggable model providers: OpenAI, Anthropic, Google Gemini, or **any
OpenAI-compatible / local endpoint** (Ollama, LM Studio, vLLM, OpenRouter,
Groq, …).

### Rules

- A 5×5 grid of 25 word cards. A hidden key assigns each card:
  **9** to the starting team, **8** to the other, **7** bystanders, **1 assassin**.
- The acting team's **spymaster** gives a one-word clue + a number.
- The **operative** guesses up to *number + 1* cards, one at a time:
  - own agent → keep guessing; bystander or opponent → turn ends;
  - **assassin → instant loss.**
- First team to reveal all of its agents wins.

See [PLAN.md](PLAN.md) for the full rules research, architecture, and design notes.

## Architecture

A layered design with a **pure-Dart core** (no Flutter dependency) so the rules and
AI logic are portable and unit-tested.

| Layer | Path | Responsibility |
| --- | --- | --- |
| Game core | `lib/game/` | Models + `GameEngine` (the single rule authority) + word list |
| AI | `lib/ai/` | `LlmProvider` abstraction, concrete providers, agents, prompts |
| Config | `lib/config/` | Serializable provider/role config + local persistence |
| State | `lib/state/` | `GameController` orchestrates human & AI turns |
| UI | `lib/ui/` | Board, controls, log, settings (Flutter, Material 3) |

The **engine always enforces the rules** — AI output is validated (illegal clues
and out-of-vocabulary guesses are rejected) and re-sampled a few times. If the model
still cannot produce a legal action, the turn **fails loudly**: auto-play pauses and
the error is surfaced. There is no fabricated "filler" clue or random guess — a
failure is shown, not papered over.

### Provider abstraction

Every backend implements one interface:

```dart
abstract class LlmProvider {
  Future<LlmResponse> complete(
    List<ChatMessage> messages, {
    double? temperature,
    int? maxTokens,
    Map<String, dynamic>? jsonSchema, // constrained structured output
    String schemaName,
  });
}
```

`LlmResponse` splits the reply into `content`, `reasoning` (the model's native
chain-of-thought, when it exposes one), and the `raw` body. Agents request
**constrained JSON output** via `jsonSchema`: the clue/guess shape is enforced by
the server's grammar, the clue `count` is bounded to 0–9, and operative guesses are
constrained to the actual remaining board words. The model does its full thinking in
its native reasoning channel (captured for debug); the JSON's `reasoning` field is a
**concise final justification** shown to the player — the dead ends and filler stay
in the debug view.

- `OpenAiCompatibleProvider` — `POST {baseUrl}/chat/completions`. Point `baseUrl` at
  OpenAI (`https://api.openai.com/v1`) or any local server
  (`http://localhost:11434/v1` for Ollama, etc.). Local servers usually need no key.
- `AnthropicProvider` — Anthropic Messages API.
- `GoogleProvider` — Gemini `generateContent`.

Add a new provider by implementing `LlmProvider` and wiring it into
`ProviderFactory`.

## Running the web app

Requires the [Flutter SDK](https://docs.flutter.dev/get-started/install) (3.44+).

```bash
flutter pub get
flutter run -d chrome        # dev, hot reload
# or build static assets:
flutter build web            # output in build/web/
```

To serve a production build locally:

```bash
flutter build web
cd build/web && python3 -m http.server 8000   # then open http://localhost:8000
```

## Configuring providers & players

1. Open the app → **Players & Providers**.
2. **Add provider**: choose a type, set the model, optionally a base URL, and an
   API key. Examples:
   - OpenAI → type *OpenAI-compatible*, model `gpt-6.2-astra`, base URL
     `https://api.openai.com/v1`, your API key.
   - Local Ollama → type *OpenAI-compatible*, model `llama3.1`, base URL
     `http://localhost:11434/v1`, **no key**.
   - Anthropic → type *Anthropic*, model `claude-haiku-5-5`, your key.
   - Google → type *Google Gemini*, model `gemini-4-hydrogen`, your key.
3. **Assign roles**: for each of the four roles pick *Human* or a configured
   provider. Set both roles on a team to AI to watch AI-vs-AI; the **pause** and
   **Run AI step** controls let you step through it.

### Context window

Each provider has a **Context window (tokens)** setting. The game needs
**≥ 4096 tokens** (the strategy prompt is ~700 tokens, plus room for the model's
chain-of-thought and its answer — reasoning models can think for a few thousand
tokens before answering); **8192 is recommended**. Set it to your model's loaded
context length — every request is capped to fit, so an undersized window degrades
gracefully instead of truncating mid-answer.

### Local models (LM Studio, Ollama, …)

Type *OpenAI-compatible*, point the base URL at your server, leave the key blank.

- **Enable CORS** so the browser build can reach the server — otherwise the
  browser blocks the request and every AI turn silently fails. For LM Studio, run
  the helper script (it starts the server with CORS and prints the provider
  settings):

  ```bash
  scripts/start-lmstudio.sh                                  # CORS on :1234
  scripts/start-lmstudio.sh --model google/gemma-4-12b --context 8192
  ```

  It wraps `lms server start --cors` (you can also toggle CORS in LM Studio's
  Developer tab). Native desktop/mobile builds don't need this.
- **Load the model with ≥ 4096 context** and set the matching value above.
- **Reasoning models** (e.g. Gemma/DeepSeek thinking variants) are handled: their
  `reasoning_content` is captured separately, and constrained JSON output keeps them
  from rambling instead of answering.

### Debug mode

The 🐞 toggle (on by default) records every AI action. The side panel's **AI debug**
tab lists each clue/guess with the model's reasoning; tap one to see the **full
prompt, chain-of-thought, and raw response**. "Copy full debug log" exports the whole
transcript, which is also echoed to the developer console each turn.

To watch a full **AI-vs-AI game headless** (no browser/CORS) and write a complete
transcript to a log file:

```bash
dart run tool/ai_trace.dart \
  --base-url http://127.0.0.1:1234/v1 --model google/gemma-4-12b \
  --context 8192 --out build/ai_trace.log
```

### API keys & privacy

- Keys are stored **only on your device** (browser local storage on web) and are
  sent **only** to the provider you configured. They are never committed — `.env`,
  `*.local`, and `secrets.*` are git-ignored.
- Browser CORS: Anthropic is called with the direct-browser-access header; some
  providers/local servers may need CORS enabled to be reachable from web. Native
  (iOS/Android/desktop) builds are unaffected.

## Testing

```bash
flutter test       # engine, JSON parsing, agents (fakes), config round-trip
flutter analyze    # static analysis (clean)
```

## Roadmap

- Build out iOS/Android targets (`flutter create --platforms ios,android .`).
- Streaming token display for AI turns (the reasoning/debug panel already exists).
- Optional networked multiplayer; custom word packs from the settings UI.

## License

MIT — see [LICENSE](LICENSE).
