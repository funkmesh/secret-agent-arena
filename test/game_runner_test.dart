// Covers the eval game runner's failure semantics: a turn whose model output
// is unusable is FORFEITED (game goes on, fallback recorded), an API failure
// ends the game, and a matchup making no progress is cut off by the
// consecutive-forfeit guard.
//
// Regression context: previously ANY failed turn ended the game as an error,
// so one illegal clue from a weak local model voided the whole game — the
// qwen runs finished with most games "undecided (error)" and meaningless
// win rates.

import 'dart:convert';

import 'package:secret_agent_arena/ai/provider.dart';
import 'package:flutter_test/flutter_test.dart';

import '../eval/src/boards.dart';
import '../eval/src/eval_config.dart';
import '../eval/src/game_runner.dart';

// A 25-card board. Red: 9, Blue: 8, bystanders: 7, assassin: 1. Red starts.
final _board = EvalBoard(
  id: 'test-board',
  words: [
    // red 9
    'APPLE', 'BREAD', 'CHAIR', 'DOOR', 'EAGLE',
    'FLAME', 'GRAPE', 'HOUSE', 'IGLOO',
    // blue 8
    'JUICE', 'KNIFE', 'LEMON', 'MOUSE', 'NURSE',
    'OCEAN', 'PIANO', 'QUEEN',
    // bystanders 7
    'RIVER', 'STONE', 'TIGER', 'UNCLE', 'VIOLIN', 'WAGON', 'XRAY',
    // assassin
    'YACHT',
  ],
  kinds: [
    ...List.filled(9, 'redAgent'),
    ...List.filled(8, 'blueAgent'),
    ...List.filled(7, 'bystander'),
    'assassin',
  ],
  startingTeam: 'red',
);

EvalConfig _config(String id) => EvalConfig(
      id: id,
      label: id,
      model: 'stub',
      effortTier: 'test',
      effortParam: null,
      thinking: ThinkingMode.none,
      budgetTokens: null,
      maxTokens: 1000,
      inputPricePerMTok: 0,
      outputPricePerMTok: 0,
    );

/// Scripted provider: answers every spymaster prompt with a clue aimed at the
/// given [targets] (one per call, in order) and every operative prompt by
/// guessing that clue's target. Distinguishes the role by the prompt text.
class ScriptedPlayer implements LlmProvider {
  final List<String> targets;
  int _clueCalls = 0;
  String? _lastTarget;
  ScriptedPlayer(this.targets);

  @override
  String get displayName => 'scripted';

  @override
  Future<LlmResponse> complete(List<ChatMessage> messages,
      {double? temperature,
      int? maxTokens,
      Map<String, dynamic>? jsonSchema,
      String schemaName = 'response'}) async {
    // The agents pass guessSchema (with a 'guesses' property) for operative
    // calls and clueSchema for spymaster calls.
    final isGuess =
        (jsonSchema?['properties'] as Map?)?.containsKey('guesses') ?? false;
    if (isGuess) {
      final t = _lastTarget ?? targets.first;
      return LlmResponse(
          content: '{"reasoning":"r","guesses":["$t"]}', raw: '');
    }
    _lastTarget = targets[_clueCalls % targets.length];
    _clueCalls++;
    return LlmResponse(
        content: '{"reasoning":"r","word":"ZEBRA","count":1}', raw: '');
  }
}

/// Fails every call the given way; used for the team under test.
class FailingPlayer implements LlmProvider {
  final bool asApiError;
  int calls = 0;
  FailingPlayer({required this.asApiError});

  @override
  String get displayName => 'failing';

  @override
  Future<LlmResponse> complete(List<ChatMessage> messages,
      {double? temperature,
      int? maxTokens,
      Map<String, dynamic>? jsonSchema,
      String schemaName = 'response'}) async {
    calls++;
    if (asApiError) throw LlmException('quota exhausted', statusCode: 429);
    return const LlmResponse(content: 'not json at all', raw: '');
  }
}

/// Emits one garbage clue reply, then plays like [ScriptedPlayer] — exercises
/// the repaired-turn path (invalid output recorded, turn still succeeds).
class StumblingPlayer extends ScriptedPlayer {
  var _stumbled = false;
  StumblingPlayer(super.targets);

  @override
  Future<LlmResponse> complete(List<ChatMessage> messages,
      {double? temperature,
      int? maxTokens,
      Map<String, dynamic>? jsonSchema,
      String schemaName = 'response'}) {
    final isGuess =
        (jsonSchema?['properties'] as Map?)?.containsKey('guesses') ?? false;
    if (!isGuess && !_stumbled) {
      _stumbled = true;
      return Future.value(
          const LlmResponse(content: '***garbage***', raw: ''));
    }
    return super.complete(messages,
        temperature: temperature,
        maxTokens: maxTokens,
        jsonSchema: jsonSchema,
        schemaName: schemaName);
  }
}

void main() {
  test(
      'unusable output forfeits the turn — the opponent still wins the game',
      () async {
    // Red produces garbage output every turn; Blue plays perfectly and works
    // through all 8 of its agents. The game must reach a real decision.
    final result = await playGame(
      gameId: 'g1',
      board: _board,
      redConfig: _config('bad-model'),
      redProvider: FailingPlayer(asApiError: false),
      blueConfig: _config('good-model'),
      blueProvider: ScriptedPlayer([
        'JUICE', 'KNIFE', 'LEMON', 'MOUSE', 'NURSE', 'OCEAN', 'PIANO', 'QUEEN'
      ]),
    );
    expect(result.winnerConfigId, 'good-model');
    expect(result.errored, isFalse);
    expect(result.endReason, contains('agents'));
    expect(result.redFallbacks, greaterThan(0));
    // Every red fallback is recorded as an output failure, not an API one.
    for (final t in result.log.where((t) => t.clueFallback)) {
      expect(t.clueErrorKind, 'output');
    }
  });

  test('an API failure still ends the game immediately', () async {
    final result = await playGame(
      gameId: 'g2',
      board: _board,
      redConfig: _config('quota-dead'),
      redProvider: FailingPlayer(asApiError: true),
      blueConfig: _config('good-model'),
      blueProvider: ScriptedPlayer(['JUICE']),
    );
    expect(result.errored, isTrue);
    expect(result.winnerConfigId, isNull);
    expect(result.turns, 1); // died on the first turn, no forfeit-churn
    expect(result.log.first.clueErrorKind, 'api');
  });

  test(
      'a repaired turn records its invalid output in the turn log AND the '
      'trace — never silently absorbed', () async {
    final lines = <String>[];
    final result = await playGame(
      gameId: 'g4',
      board: _board,
      redConfig: _config('stumbler'),
      redProvider: StumblingPlayer([
        'APPLE', 'BREAD', 'CHAIR', 'DOOR', 'EAGLE',
        'FLAME', 'GRAPE', 'HOUSE', 'IGLOO'
      ]),
      blueConfig: _config('good-model'),
      blueProvider: ScriptedPlayer([
        'JUICE', 'KNIFE', 'LEMON', 'MOUSE', 'NURSE', 'OCEAN', 'PIANO',
        'QUEEN'
      ]),
      traceSink: lines.add,
    );

    // The stumble was repaired — no fallback, game fully decisive…
    expect(result.errored, isFalse);
    expect(result.winnerConfigId, isNotNull);
    expect(result.redFallbacks, 0);
    // …but the invalid output is counted on the turn where it happened:
    final stumbleTurn = result.log
        .firstWhere((t) => t.configId == 'stumbler' && !t.clueFallback);
    expect(stumbleTurn.clueInvalidOutputs, 1);
    // …and the offending output is written to the trace, verbatim.
    final traces =
        lines.map((l) => jsonDecode(l) as Map<String, dynamic>).toList();
    final invalid = traces.where((t) => t['invalid'] == true).toList();
    expect(invalid, hasLength(1));
    expect(invalid.first['answer'], '***garbage***');
    expect(invalid.first['error'], contains('parseable JSON'));
    expect(invalid.first['role'], 'spymaster');
  });

  test('two hopeless teams are cut off by the consecutive-forfeit guard',
      () async {
    final red = FailingPlayer(asApiError: false);
    final blue = FailingPlayer(asApiError: false);
    final result = await playGame(
      gameId: 'g3',
      board: _board,
      redConfig: _config('bad-red'),
      redProvider: red,
      blueConfig: _config('bad-blue'),
      blueProvider: blue,
    );
    expect(result.errored, isTrue);
    expect(result.winnerConfigId, isNull);
    // 6 consecutive forfeited turns (3 attempts each = 18 calls per side max),
    // NOT 40 turns of churn.
    expect(result.turns, 6);
  });
}
