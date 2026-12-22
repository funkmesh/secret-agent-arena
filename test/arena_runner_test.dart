// Pins the arena's outcome rules — which endings are rated, and how:
// a provider failure voids the game; a model that cannot move forfeits its turn
// (running out of output tokens included); three forfeits in a row is a loss;
// the turn cap is a draw. Also pins that every call is traced as actually sent.

import 'package:secret_agent_arena/ai/provider.dart';
import 'package:flutter_test/flutter_test.dart';

import '../eval/src/arena/arena_runner.dart';
import '../eval/src/arena/game_record.dart';
import '../eval/src/arena/harness.dart';
import '../eval/src/arena/harness_v1.dart';
import '../eval/src/boards.dart';

// Red: 9 agents and starts. Blue: 8. Seven bystanders. YACHT is the assassin.
const _board = EvalBoard(
  id: 'test-board',
  words: [
    'APPLE', 'BREAD', 'CHAIR', 'DOOR', 'EAGLE', 'FLAME', 'GRAPE', 'HOUSE',
    'IGLOO', 'JUICE', 'KNIFE', 'LEMON', 'MOUSE', 'NURSE', 'OCEAN', 'PIANO',
    'QUEEN', 'RIVER', 'STONE', 'TIGER', 'UNCLE', 'VIOLIN', 'WAGON', 'XRAY',
    'YACHT',
  ],
  kinds: [
    'redAgent', 'redAgent', 'redAgent', 'redAgent', 'redAgent', 'redAgent',
    'redAgent', 'redAgent', 'redAgent', 'blueAgent', 'blueAgent', 'blueAgent',
    'blueAgent', 'blueAgent', 'blueAgent', 'blueAgent', 'blueAgent',
    'bystander', 'bystander', 'bystander', 'bystander', 'bystander',
    'bystander', 'bystander', 'assassin',
  ],
  startingTeam: 'red',
);

enum _Mode {
  perfect,
  truncates,
  providerDown,
  providerBug,
  operativeBabbles,
  hitsBystander,
  hitsAssassin,
}

/// Plays both roles for one side. The spymaster clues its first remaining
/// agent; the operative guesses according to [mode].
class _Player implements LlmProvider {
  final _Mode mode;

  /// When set, only these (1-based) spymaster calls misbehave; others are
  /// perfect. Null means every call follows [mode].
  final Set<int>? onlyOnClueCalls;
  int clueCalls = 0;
  String? _target;
  final List<Map<String, dynamic>?> schemasSeen = [];
  final List<int?> maxTokensSeen = [];
  _Player(this.mode, {this.onlyOnClueCalls});

  @override
  String get displayName => 'scripted-${mode.name}';

  @override
  Future<LlmResponse> complete(List<ChatMessage> messages,
      {double? temperature,
      int? maxTokens,
      Map<String, dynamic>? jsonSchema,
      String schemaName = 'response'}) async {
    schemasSeen.add(jsonSchema);
    maxTokensSeen.add(maxTokens);
    final system = messages.first.content;
    final user = messages.firstWhere((m) => m.role == ChatRole.user).content;
    final isSpymaster = system.contains('world-class Spymaster');

    if (isSpymaster) {
      // Count turns, not repair retries.
      if (messages.length == 2) clueCalls++;
      final misbehave =
          onlyOnClueCalls == null || onlyOnClueCalls!.contains(clueCalls);
      if (misbehave && mode == _Mode.truncates) {
        throw LlmException('hit max_tokens',
            statusCode: 200, modelFault: ModelFault.truncated);
      }
      if (misbehave && mode == _Mode.providerDown) {
        throw LlmException('503 overloaded', statusCode: 503);
      }
      if (misbehave && mode == _Mode.providerBug) {
        throw StateError('provider blew up');
      }
      final own = RegExp(r'make them guess ALL of these: (.*)')
          .firstMatch(user)!
          .group(1)!
          .split(', ');
      _target = own.first;
      return const LlmResponse(
          content: '{"reasoning":"r","word":"ORCHARD","count":1}');
    }

    if (mode == _Mode.operativeBabbles) {
      return const LlmResponse(content: 'I am not sure what to guess here.');
    }
    final guess = switch (mode) {
      _Mode.hitsAssassin => 'YACHT',
      _Mode.hitsBystander => RegExp(r'(RIVER|STONE|TIGER|UNCLE|VIOLIN|WAGON|XRAY)')
          .firstMatch(user)!
          .group(1)!,
      _ => _target!,
    };
    return LlmResponse(content: '{"reasoning":"r","guesses":["$guess"]}');
  }
}

ArenaSide _side(String id, _Player p, {int maxTokens = 32000}) => ArenaSide(
      teamId: id,
      spymaster: ArenaActor(configId: id, provider: p, maxTokens: maxTokens),
      operative: ArenaActor(configId: id, provider: p, maxTokens: maxTokens),
    );

Future<ArenaGameRecord> _play(_Player red, _Player blue,
        {Harness harness = kHarnessV1}) =>
    playArenaGame(
      harness: harness,
      gameId: 'g1',
      evalSetId: 'test',
      board: _board,
      red: _side('red-team', red),
      blue: _side('blue-team', blue),
    );

void main() {
  test('a clean game is a rated win, traced call by call', () async {
    final red = _Player(_Mode.perfect), blue = _Player(_Mode.perfect);
    final r = await _play(red, blue);

    // Red starts and needs 9 turns; blue gets 8 in between and needs 8 — so
    // red's 9th agent falls on turn 17, after blue's 8th on turn 16.
    expect(r.outcome, ArenaOutcome.win);
    expect(r.winner, 'blue');
    expect(r.endKind, 'agents');
    expect(r.turns, 16);
    expect(r.harnessId, 'arena-v1');
    expect(r.harnessFingerprint, kHarnessV1.fingerprint());

    final rated = r.toRatedGame()!;
    expect(rated.teamA, 'red-team');
    expect(rated.teamB, 'blue-team');
    expect(rated.aStarts, isTrue);
    expect(rated.score, 0);

    // Events alternate spymaster/operative, each with its traced call.
    expect(r.events.length, 32);
    expect(r.events.first.role, 'spymaster');
    expect(r.events.first.clueWord, 'ORCHARD');
    expect(r.events[1].role, 'operative');
    expect(r.events[1].guesses.single.correct, isTrue);
    final call = r.events.first.calls.single;
    expect(call.messages.first['role'], 'system');
    expect(call.messages.first['content'], contains('HOW THE GAME WORKS'));
    expect(call.answer, contains('ORCHARD'));
    expect(call.maxTokens, 32000);

    // Harness policy reached the provider: no schema, the config's tokens.
    expect(red.schemasSeen.every((s) => s == null), isTrue);
    expect(red.maxTokensSeen.every((t) => t == 32000), isTrue);
  });

  test('the summary form drops prompts and reasoning but keeps the moves', () {
    const e = ArenaEvent(
        seq: 1,
        turn: 1,
        team: 'red',
        role: 'spymaster',
        configId: 'c',
        ok: true,
        clueWord: 'X',
        clueCount: 2,
        calls: [
          ArenaCall(
              messages: [],
              maxTokens: 1,
              answer: 'a',
              thinking: 't',
              latencyMs: 5)
        ]);
    expect(e.toJson(withCalls: false).containsKey('calls'), isFalse);
    expect(e.toJson(withCalls: false)['callCount'], 1);
    expect(e.toJson(withCalls: false)['clue'], {'word': 'X', 'count': 2});
    expect(e.toJson()['calls'], hasLength(1));
  });

  test('revealing the assassin loses, and is labelled', () async {
    final r = await _play(_Player(_Mode.hitsAssassin), _Player(_Mode.perfect));
    expect(r.outcome, ArenaOutcome.win);
    expect(r.winner, 'blue');
    expect(r.endKind, 'assassin');
    expect(r.turns, 1);
  });

  test('running out of output tokens is a FORFEIT, not a voided game',
      () async {
    // Regression: truncation used to be filed as an API error, which ended the
    // game unrated — 6 of 10 games in the Sonnet 5 max-effort run.
    final red = _Player(_Mode.truncates), blue = _Player(_Mode.perfect);
    final r = await _play(red, blue);

    expect(r.outcome, ArenaOutcome.win, reason: 'must be rated');
    expect(r.winner, 'blue');
    expect(r.endKind, 'forfeit');
    expect(r.toRatedGame(), isNotNull);

    // Red got all 3 attempts on each of its 3 turns, and each failure is
    // traced with its fault.
    final redClues =
        r.events.where((e) => e.team == 'red' && e.role == 'spymaster');
    expect(redClues.length, kHarnessV1.forfeitLossStreak);
    for (final e in redClues) {
      expect(e.ok, isFalse);
      expect(e.errorKind, 'output');
      expect(e.calls.length, kHarnessV1.attemptsPerAction);
      expect(e.calls.every((c) => c.fault == 'truncated'), isTrue);
      expect(e.rejections.first, contains('ran out of output tokens'));
    }
    // Blue kept playing in between.
    expect(r.events.where((e) => e.team == 'blue' && e.ok).length, 4);
  });

  test('a repaired truncation costs nothing but an attempt', () async {
    // Truncate only the first call of red's first turn.
    final red = _TruncateOnce(), blue = _Player(_Mode.perfect);
    final r = await _play(red, blue);
    final first = r.events.first;
    expect(first.ok, isTrue);
    expect(first.calls.length, 2);
    expect(first.calls.first.fault, 'truncated');
    expect(first.rejections.single, contains('ran out of output tokens'));
    // The retry showed the model why it was rejected.
    expect(first.calls.last.messages.last['content'],
        contains('ran out of output tokens'));
  });

  test('forfeits only lose the game when consecutive', () async {
    // Red forfeits turns 1 and 2 of its own, plays turn 3 legally, forfeits 4
    // and 5: never three in a row, so no forfeit loss.
    final red = _Player(_Mode.truncates, onlyOnClueCalls: {1, 2, 4, 5});
    final r = await _play(red, _Player(_Mode.perfect));
    // The forfeits really happened — otherwise this test would pass even if
    // the misbehaviour never fired.
    expect(
        r.events
            .where((e) => e.team == 'red' && e.role == 'spymaster' && !e.ok)
            .length,
        4);
    expect(r.endKind, isNot('forfeit'));
    expect(r.outcome, ArenaOutcome.win);
    expect(r.winner, 'blue'); // blue simply finishes first
    expect(r.endKind, 'agents');
  });

  test('a provider failure VOIDS the game — it is never rated', () async {
    final r =
        await _play(_Player(_Mode.perfect), _Player(_Mode.providerDown));
    expect(r.outcome, ArenaOutcome.voided);
    expect(r.winner, isNull);
    expect(r.endKind, 'api_error');
    expect(r.endReason, contains('503'));
    expect(r.toRatedGame(), isNull);
    expect(r.events.last.errorKind, 'api');
    expect(r.events.last.calls.single.fault, isNull);
  });

  test('an operative that cannot answer forfeits too, and it counts', () async {
    final r =
        await _play(_Player(_Mode.operativeBabbles), _Player(_Mode.perfect));
    expect(r.outcome, ArenaOutcome.win);
    expect(r.winner, 'blue');
    expect(r.endKind, 'forfeit');
    final red = r.events.where((e) => e.team == 'red').toList();
    // Each red turn: a legal clue, then an operative with nothing usable.
    expect(red.where((e) => e.role == 'spymaster').every((e) => e.ok), isTrue);
    final ops = red.where((e) => e.role == 'operative').toList();
    expect(ops.length, kHarnessV1.forfeitLossStreak);
    for (final e in ops) {
      expect(e.ok, isFalse);
      expect(e.guesses, isEmpty);
      expect(e.calls.length, kHarnessV1.attemptsPerAction);
    }
  });

  test('a provider that throws something unexpected VOIDS the game, traced',
      () async {
    // Regression: the agents file any non-LlmException as the MODEL's bad
    // output, which made this a rated forfeit loss with no call recorded.
    final r = await _play(_Player(_Mode.providerBug), _Player(_Mode.perfect));
    expect(r.outcome, ArenaOutcome.voided);
    expect(r.toRatedGame(), isNull);
    expect(r.endKind, 'api_error');
    final call = r.events.single.calls.single;
    expect(call.error, contains('StateError'));
    expect(call.fault, isNull);
  });

  test('the turn cap is a draw', () async {
    const short = Harness(
      id: 'arena-test',
      prompts: ArenaPromptsV1(),
      attemptsPerAction: 3,
      maxTurns: 4,
      forfeitLossStreak: 3,
      sendsSchema: false,
      sendsTemperature: false,
    );
    final r = await _play(
        _Player(_Mode.hitsBystander), _Player(_Mode.hitsBystander),
        harness: short);
    expect(r.outcome, ArenaOutcome.draw);
    expect(r.winner, isNull);
    expect(r.endKind, 'turn_cap');
    expect(r.turns, 4);
    expect(r.toRatedGame()!.score, 0.5);
  });

  test('record JSON carries its scope', () async {
    final r = await _play(_Player(_Mode.hitsAssassin), _Player(_Mode.perfect));
    final j = r.toJson(withCalls: false);
    expect(j['schema'], kGameRecordSchema);
    expect(j['evalSet'], 'test');
    expect(j['boardId'], 'test-board');
    expect((j['harness'] as Map)['fingerprint'], kHarnessV1.fingerprint());
    expect((j['red'] as Map)['teamId'], 'red-team');
    expect(j['outcome'], 'win');
    expect((j['board'] as Map)['words'], hasLength(25));
  });
}

/// Perfect player whose very first call is truncated.
class _TruncateOnce extends _Player {
  var _done = false;
  _TruncateOnce() : super(_Mode.perfect);

  @override
  Future<LlmResponse> complete(List<ChatMessage> messages,
      {double? temperature,
      int? maxTokens,
      Map<String, dynamic>? jsonSchema,
      String schemaName = 'response'}) {
    if (!_done) {
      _done = true;
      throw LlmException('hit max_tokens',
          statusCode: 200, modelFault: ModelFault.truncated);
    }
    return super.complete(messages,
        temperature: temperature,
        maxTokens: maxTokens,
        jsonSchema: jsonSchema,
        schemaName: schemaName);
  }
}
