// Plays PART of a game under a one-card-at-a-time harness: one clue, and the
// guessing that follows it. The arena's two measuring tools are built on this:
//
//   * the board screen asks what an OPENING clue delivers for each colour;
//   * the position bank asks what a clue delivers from a frozen mid-game
//     position, with a fixed panel doing the guessing.
//
// It uses the harness's own agents and request policy, so a probe is played
// exactly as a rated game would play that turn.

import 'package:codenames_ai/ai/provider.dart';
import 'package:codenames_ai/game/game_engine.dart';
import 'package:codenames_ai/game/models.dart';

import 'agents_v2.dart';
import 'harness.dart';
import 'harness_v2.dart';

/// Adds up what a provider is asked and what it reports.
class CountingProvider implements LlmProvider {
  final LlmProvider inner;
  int calls = 0;
  int inputTokens = 0;
  int outputTokens = 0;

  /// Calls that reported no usage (their tokens are NOT in the sums).
  int unreported = 0;
  CountingProvider(this.inner);

  @override
  String get displayName => inner.displayName;

  @override
  Future<LlmResponse> complete(List<ChatMessage> messages,
      {double? temperature,
      int? maxTokens,
      Map<String, dynamic>? jsonSchema,
      String schemaName = 'response'}) async {
    calls++;
    final r = await inner.complete(messages,
        temperature: temperature,
        maxTokens: maxTokens,
        jsonSchema: jsonSchema,
        schemaName: schemaName);
    if (r.inputTokens == null || r.outputTokens == null) {
      unreported++;
    } else {
      inputTokens += r.inputTokens!;
      outputTokens += r.outputTokens!;
    }
    return r;
  }
}

/// A model and its output-token budget, as a harness plays it.
class ProbeActor {
  final LlmProvider provider;
  final int maxTokens;
  const ProbeActor(this.provider, {required this.maxTokens});
}

class ClueProbe {
  /// Null when no legal clue was produced.
  final Clue? clue;
  final List<String> targets;
  final String? error;

  /// True when the failure was the provider's (says nothing about the model).
  final bool providerFailure;
  final List<String> rejections;

  /// The position after the clue, ready for guessing. Null without a clue.
  final GameState? state;
  const ClueProbe(
      {this.clue,
      this.targets = const [],
      this.error,
      this.providerFailure = false,
      this.rejections = const [],
      this.state});
}

class GuessProbe {
  final List<PublicReveal> reveals;

  /// `pass` | `miss` | `limit` | `game_over` | `failed`, as in a game record.
  final String stop;
  final String? error;
  final bool providerFailure;
  const GuessProbe(
      {required this.reveals,
      required this.stop,
      this.error,
      this.providerFailure = false});

  int found(Team team) => reveals.where((r) => r.kind.team == team).length;
  bool get hitAssassin => reveals.any((r) => r.kind == CardKind.assassin);
  bool hitOpponent(Team team) => reveals.any((r) => r.kind.team == team.other);
}

ArenaPromptsV2 _prompts(Harness harness) {
  final p = harness.prompts;
  if (harness.guessing != Guessing.oneAtATime || p is! ArenaPromptsV2) {
    throw ArgumentError('${harness.id}: probes need a one-card-at-a-time harness');
  }
  return p;
}

/// [team]'s spymaster gives a clue from [state], which must be waiting for
/// [team]'s clue.
Future<ClueProbe> probeClue({
  required Harness harness,
  required GameState state,
  required Team team,
  required ProbeActor spymaster,
  List<PublicTurn> history = const [],
}) async {
  final agent = SpymasterV2(
      HarnessPolicyProvider(spymaster.provider, harness, maxTokens: spymaster.maxTokens),
      prompts: _prompts(harness),
      attempts: harness.attemptsPerAction);
  final d = await agent.clue(state, team, history);
  final clue = d.clue;
  if (clue == null) {
    return ClueProbe(
        error: d.error,
        providerFailure: d.errorKind == FailureKind.api,
        rejections: d.rejections);
  }
  return ClueProbe(
    clue: clue,
    targets: d.targets,
    rejections: d.rejections,
    state: GameEngine.giveClue(state, clue, wordRuleApplied: true),
  );
}

/// [team]'s operative guesses under the clue already given in [state], one
/// decision at a time, until the turn ends.
Future<GuessProbe> probeGuesses({
  required Harness harness,
  required GameState state,
  required Team team,
  required ProbeActor operative,
  List<PublicTurn> history = const [],
}) async {
  final agent = OperativeV2(
      HarnessPolicyProvider(operative.provider, harness, maxTokens: operative.maxTokens),
      prompts: _prompts(harness),
      attempts: harness.attemptsPerAction);
  final clue = state.currentClue!;
  final reveals = <PublicReveal>[];
  var s = state;
  while (true) {
    final d = await agent.decide(s, team, clue, history, List.unmodifiable(reveals));
    if (d.failed) {
      return GuessProbe(
          reveals: reveals,
          stop: 'failed',
          error: d.error,
          providerFailure: d.errorKind == FailureKind.api);
    }
    if (d.stop) return GuessProbe(reveals: reveals, stop: 'pass');
    final idx = s.cards.indexWhere((c) => !c.revealed && c.word == d.word);
    final kind = s.cards[idx].kind;
    s = GameEngine.guess(s, idx);
    reveals.add(PublicReveal(d.word!, kind, reasoning: d.reasoning));
    if (s.isOver) return GuessProbe(reveals: reveals, stop: 'game_over');
    if (s.phase != Phase.awaitingGuess) {
      return GuessProbe(reveals: reveals, stop: kind.team == team ? 'limit' : 'miss');
    }
  }
}
