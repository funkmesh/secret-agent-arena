// The position bank compares clue-givers on frozen positions with a fixed
// guessing panel. Pinned here: how positions are cut from recorded games, that
// the shipped bank never drifts, how a position is played and scored, and what
// reaches the site. No model is called.

import 'dart:convert';
import 'dart:io';

import 'package:secret_agent_arena/ai/provider.dart';
import 'package:secret_agent_arena/game/models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../eval/src/arena/arena_runner.dart';
import '../eval/src/arena/bots.dart';
import '../eval/src/arena/eval_sets.dart';
import '../eval/src/arena/harness.dart';
import '../eval/src/arena/position_bank.dart';
import '../eval/src/arena/record_validation.dart';
import '../eval/src/arena/site_builder.dart';
import '../eval/src/arena/turn_probe.dart';
import '../eval/src/arena/versions.dart';

/// The bank-v1 pin, repeated here on purpose (see arena_sets_test.dart).
const _bankV1 = (200, '5fb84047ff6fdbc1ce803b48ccbfac49c49f3bc659ca1459c42021917d31c8f1');

Future<Map<String, dynamic>> _botGame(Harness harness, int seed, {String id = 'g'}) async {
  ArenaSide side(String name, int s) {
    final bot = BotProvider(accuracy: botAccuracy(name)!, seed: s);
    return ArenaSide(
        teamId: name,
        spymaster: ArenaActor(configId: name, provider: bot, maxTokens: 1000),
        operative: ArenaActor(configId: name, provider: bot, maxTokens: 1000));
  }

  final r = await playArenaGame(
    harness: harness,
    gameId: '$id$seed',
    evalSetId: 'small-v1',
    board: loadEvalSet('small-v1').boards[seed % 3],
    red: side('bot:p75', seed),
    blue: side('bot:p50', seed + 50),
  );
  return jsonDecode(jsonEncode(r.toJson())) as Map<String, dynamic>;
}

/// Points at its first [reach] own words; guesses them in order, then stops.
/// With [decoy], the operative reveals that word instead of its first target.
class _Model implements LlmProvider {
  final int reach;
  final String? decoy;
  final bool silent;
  _Model({this.reach = 2, this.decoy, this.silent = false});
  List<String> targets = const [];
  final spyUsers = <String>[];

  @override
  String get displayName => 'model';

  static List<String> _line(String text, String marker) {
    final line = text.substring(text.indexOf(marker) + marker.length).split('\n').first.trim();
    return line == '(none)' ? const [] : [for (final w in line.split(',')) w.trim()];
  }

  @override
  Future<LlmResponse> complete(List<ChatMessage> messages,
      {double? temperature,
      int? maxTokens,
      Map<String, dynamic>? jsonSchema,
      String schemaName = 'response'}) async {
    final user = messages[1].content;
    if (messages.first.content.contains('Spymaster in')) {
      spyUsers.add(user);
      if (silent) return const LlmResponse(content: 'I would rather not.');
      targets = _line(user, 'YOUR agents, still hidden:').take(reach).toList();
      return LlmResponse(
          content: jsonEncode({
        'reasoning': 'r', 'word': 'ZEPHYR', 'count': targets.length, 'targets': targets,
      }));
    }
    if (decoy != null && user.contains('no reveals yet')) {
      return LlmResponse(content: jsonEncode({'reasoning': 'g', 'guess': decoy}));
    }
    return LlmResponse(content: jsonEncode({'reasoning': 's', 'stop': true}));
  }
}

/// Guesses whatever targets the [spy] model last declared (the test's stand-in
/// for a panel member that reads the clue perfectly).
class _Reader implements LlmProvider {
  final _Model spy;
  _Reader(this.spy);
  @override
  String get displayName => 'reader';
  @override
  Future<LlmResponse> complete(List<ChatMessage> messages,
      {double? temperature,
      int? maxTokens,
      Map<String, dynamic>? jsonSchema,
      String schemaName = 'response'}) async {
    final user = messages[1].content;
    final hidden = _Model._line(user, 'Remaining words on the board:');
    final next = spy.targets.where(hidden.contains);
    return LlmResponse(
        content: jsonEncode(next.isEmpty
            ? {'reasoning': 's', 'stop': true}
            : {'reasoning': 'g', 'guess': next.first}));
  }
}

void main() {
  group('cutting positions from a game', () {
    test('one per spymaster turn from the third on, with what was public', () async {
      final record = await _botGame(kHarnessV1, 1);
      final positions = positionsIn(record);
      final clues = (record['events'] as List)
          .cast<Map>()
          .where((e) => e['role'] == 'spymaster' && (e['turn'] as int) >= 3)
          .toList();
      expect(positions.length, clues.length);
      expect(positions, isNotEmpty);

      final words = ((record['board'] as Map)['words'] as List).cast<String>();
      for (var i = 0; i < positions.length; i++) {
        final p = positions[i];
        expect(p.toMove, clues[i]['team']);
        expect(p.source, {'gameId': record['gameId'], 'turn': clues[i]['turn']});
        expect(p.history.length, (clues[i]['turn'] as int) - 1);
        expect(words.toSet().containsAll(p.revealed), isTrue);
        expect(p.revealed.toSet().length, p.revealed.length);
        // Everything revealed is in the history, and nothing else.
        final shown = [
          for (final t in p.history)
            for (final r in (t['reveals'] as List)) (r as Map)['word']
        ];
        expect(shown, p.revealed);
      }
      // Reveals accumulate from one position to the next.
      for (var i = 1; i < positions.length; i++) {
        expect(positions[i].revealed.length, greaterThanOrEqualTo(positions[i - 1].revealed.length));
      }
    });

    test('a position is a playable state with the mover to give a clue', () async {
      final p = positionsIn(await _botGame(kHarnessV1, 2)).first;
      final state = p.toState();
      expect(state.phase, Phase.awaitingClue);
      expect(state.currentTeam, p.mover);
      expect(state.cards.where((c) => c.revealed).map((c) => c.word).toSet(), p.revealed.toSet());
      expect(state.remainingAgents(Team.red), p.agentsLeft('red'));
      final history = p.publicHistory();
      expect(history.length, p.history.length);
      expect(history.first.clueWord, (p.history.first['clue'] as Map)['word']);
      // Nothing private: a bank position carries no targets.
      expect(history.every((t) => t.targets.isEmpty), isTrue);
    });

    test('a v2 record says itself whether the operative stopped', () async {
      // The first bot game long enough to have a position (some end by turn 2).
      late Map<String, dynamic> record;
      for (var seed = 3;; seed++) {
        record = await _botGame(kHarnessV2, seed);
        if (positionsIn(record).isNotEmpty) break;
      }
      final ops = (record['events'] as List).cast<Map>().where((e) => e['role'] == 'operative').toList();
      final last = positionsIn(record).last;
      for (var i = 0; i < last.history.length; i++) {
        expect(last.history[i]['stopped'], ops[i]['stop'] == 'pass', reason: 'turn ${i + 1}');
      }
    });
  });

  group('extracting a bank', () {
    late List<Map<String, dynamic>> records;
    setUpAll(() async {
      records = [for (var s = 1; s <= 24; s++) await _botGame(kHarnessV1, s)];
    });

    test('is deterministic, one position per game, ids in order', () {
      final a = extractBank(records, count: 12);
      final b = extractBank(records.reversed.toList(), count: 12);
      expect(jsonEncode([for (final p in a) p.toJson()]), jsonEncode([for (final p in b) p.toJson()]));
      expect([for (final p in a) p.id].take(3), ['p-001', 'p-002', 'p-003']);
      expect({for (final p in a) p.source['gameId']}.length, 12);
      expect(extractBank(records, count: 12, seed: 5).map((p) => p.source).toList(),
          isNot(a.map((p) => p.source).toList()));
    });

    test('spreads over boards, and never offers a finished side', () {
      final bank = extractBank(records, count: 18);
      final perBoard = <String, int>{};
      for (final p in bank) {
        perBoard[p.boardId] = (perBoard[p.boardId] ?? 0) + 1;
        expect(p.agentsLeft('red'), greaterThan(0));
        expect(p.agentsLeft('blue'), greaterThan(0));
      }
      // Round-robin over boards: all three are drawn from, none dominates.
      expect(perBoard.length, 3);
      expect(bank.length, 18);
      expect(perBoard.values.every((n) => n >= 4 && n <= 8), isTrue, reason: '$perBoard');
    });

    test('gives what it can when asked for more than exists', () {
      expect(extractBank(records.take(2).toList(), count: 50).length, 2);
      expect(extractBank([{...records.first, 'outcome': 'voided'}], count: 5), isEmpty);
    });
  });

  group('bank-v1', () {
    final file = File('$kPositionsDir/bank-v1.json');
    final bank = PositionBank.fromJson(jsonDecode(file.readAsStringSync()) as Map<String, dynamic>);
    final manifest = jsonDecode(File('$kPositionsDir/MANIFEST.json').readAsStringSync()) as Map;

    test('matches its pinned hash (a bank is frozen)', () {
      const why = 'A position bank is frozen: every run on it would stop being '
          'comparable. Revert the change, or add a new bank instead.';
      expect(bank.positions.length, _bankV1.$1, reason: why);
      expect(bank.contentHash, _bankV1.$2, reason: why);
      expect((manifest['bank-v1'] as Map)['sha256'], _bankV1.$2, reason: why);
    });

    test('every position is well-formed and playable', () {
      final ids = <String>{};
      for (final p in bank.positions) {
        expect(ids.add(p.id), isTrue);
        expect(p.words.length, 25);
        expect(p.kinds.length, 25);
        expect(p.words.toSet().containsAll(p.revealed), isTrue);
        expect(p.agentsLeft(p.toMove), greaterThan(0));
        expect(p.history, isNotEmpty);
        expect(p.toState().phase, Phase.awaitingClue);
        expect(p.publicHistory().length, p.history.length);
      }
    });

    test('comes from v1 boards only, so it cannot leak a v2 board', () {
      final v1 = {for (final b in loadEvalSet('small-v1').boards) b.id};
      expect({for (final p in bank.positions) p.boardId}, v1);
    });
  });

  group('playing a position', () {
    late BankPosition position;
    setUpAll(() async => position = positionsIn(await _botGame(kHarnessV1, 4)).first);

    test('the config gives the clue and every panel member guesses it', () async {
      final subject = _Model(reach: 2);
      // One panel member reads the clue perfectly; one stops after a decoy.
      final words = position.words, kinds = position.kinds;
      final opponent = position.toMove == 'red' ? 'blueAgent' : 'redAgent';
      final decoy = [
        for (var i = 0; i < words.length; i++)
          if (kinds[i] == opponent && !position.revealed.contains(words[i])) words[i]
      ].first;
      final r = await playPosition(
        harness: kHarnessV2,
        position: position,
        spymaster: ProbeActor(subject, maxTokens: 1000),
        panel: [
          ProbeActor(_Reader(subject), maxTokens: 1000),
          ProbeActor(_Model(decoy: decoy), maxTokens: 1000),
        ],
      );
      expect(r.clueWord, 'ZEPHYR');
      expect(r.clueCount, 2);
      expect(r.targets.length, 2);
      expect(r.panel[0]['found'], 2);
      expect(r.panel[0]['targetsFound'], 2);
      expect(r.panel[0]['stop'], anyOf('pass', 'limit', 'game_over'));
      expect(r.panel[1], containsPair('opponent', 1));
      expect(r.panel[1]['found'], 0);
      expect(r.panel[1]['stop'], anyOf('miss', 'game_over'));
      // The spymaster saw the position's history.
      expect(subject.spyUsers.single, contains('EARLIER TURNS (both teams saw'));

      final s = summarizePositions([r]);
      expect(s['clues'], 1);
      expect(s['probes'], 2);
      expect(s['askedPerClue'], 2.0);
      expect(s['foundPerClue'], 1.0); // (2 + 0) / 2
      expect(s['netPerClue'], 0.5); // (2 − 1) / 2
      expect(s['deliveredInFull'], 0.5);
      expect(s['targetsFound'], 0.5);
      expect(s['badTurnRate'], 0.5);
    });

    test('the panel\'s extra guess is reported apart and never scores the clue', () async {
      // The panel member finds both targets, then takes the extra guess and
      // hands the opponent a card. That is the history's doing, not the clue's.
      final subject = _Model(reach: 2);
      final opponent = position.toMove == 'red' ? 'blueAgent' : 'redAgent';
      final theirs = [
        for (var i = 0; i < position.words.length; i++)
          if (position.kinds[i] == opponent && !position.revealed.contains(position.words[i]))
            position.words[i]
      ].first;
      final r = await playPosition(
        harness: kHarnessV2,
        position: position,
        spymaster: ProbeActor(subject, maxTokens: 1000),
        panel: [ProbeActor(_Greedy(subject, theirs), maxTokens: 1000)],
      );
      final p = r.panel.single;
      expect(p['found'], 2);
      expect(p['opponent'], 0);
      expect(p['extra'], {'found': 0, 'opponent': 1, 'bystander': 0, 'assassin': false});
      expect((p['reveals'] as List).length, 3);
      expect((p['reveals'] as List).last, {'word': theirs, 'kind': opponent});

      final s = summarizePositions([r]);
      expect(s['foundPerClue'], 2.0);
      expect(s['netPerClue'], 2.0);
      expect(s['deliveredInFull'], 1.0);
      expect(s['badTurnRate'], 0.0); // the clue itself led nowhere bad
      expect(s['extraGuessRate'], 1.0);
      expect(s['extraGuessRight'], 0.0);
    });

    test('a config with no legal clue is counted, not skipped', () async {
      final r = await playPosition(
        harness: kHarnessV2,
        position: position,
        spymaster: ProbeActor(_Model(silent: true), maxTokens: 1000),
        panel: [ProbeActor(_Model(), maxTokens: 1000)],
      );
      expect(r.clueWord, isNull);
      expect(r.panel, isEmpty);
      expect(r.rejections.length, kHarnessV2.attemptsPerAction);
      final s = summarizePositions([r]);
      expect(s['noClue'], 1);
      expect(s['foundPerClue'], isNull);
    });

    test('a provider failure aborts the run', () {
      expect(
          () => playPosition(
                harness: kHarnessV2,
                position: position,
                spymaster: ProbeActor(_Down(), maxTokens: 1000),
                panel: [ProbeActor(_Model(), maxTokens: 1000)],
              ),
          throwsA(isA<PositionRunAborted>()));
    });
  });

  group('on the site', () {
    Map<String, dynamic> run(String id, {String harness = 'v2', bool ranked = true, double net = 1.2}) => {
          'schema': kPositionRunSchema,
          'runId': id,
          'startedAt': '2026-11-29T10:00:00.000Z',
          'bank': {'id': 'bank-v1', 'sha256': 'abc', 'positions': 200, 'of': 200},
          'harness': {
            'id': harness == 'v2' ? 'arena-v2' : 'arena-v1',
            'fingerprint': (harness == 'v2' ? kHarnessV2 : kHarnessV1).fingerprint(),
          },
          'config': {'id': 'C-$id', 'label': 'Config $id', 'ranked': ranked},
          'panel': [
            {'id': 'P1', 'label': 'Panel one', 'ranked': true}
          ],
          'summary': {
            'positions': 200, 'clues': 200, 'noClue': 0, 'probes': 200,
            'askedPerClue': 2.0, 'foundPerClue': 1.5, 'netPerClue': net,
            'deliveredInFull': 0.6, 'targetsFound': 0.7, 'badTurnRate': 0.1, 'assassinRate': 0.0,
          },
        };

    test('a valid run passes validation; unsafe ids and bad shapes do not', () {
      expect(validatePositionRun(run('ok')), isNull);
      expect(validatePositionRun({...run('ok'), 'runId': '../index'}), contains('runId'));
      expect(validatePositionRun({...run('ok'), 'panel': []}), contains('panel'));
      expect(validatePositionRun({...run('ok'), 'summary': {'positions': 'many'}}), contains('summary'));
      expect(
          validatePositionRun({
            ...run('ok'),
            'bank': {'id': 'a/b', 'sha256': 'x', 'positions': 1, 'of': 1}
          }),
          contains('bank'));
    });

    test('runs appear on the tab of their harness, without bots', () {
      final s = buildSite(
        records: const [],
        versions: kArenaVersions,
        setsOf: (v) => [for (final id in v.setIds) loadEvalSet(id)],
        now: DateTime.utc(2026, 11, 29),
        positionRuns: [run('a'), run('b', net: 0.4), run('bot', ranked: false), run('a')],
      ).json;
      Map v(String id) => (s['versions'] as List).cast<Map>().firstWhere((x) => x['id'] == id);
      final shown = (v('v2')['positions'] as List).cast<Map>();
      expect(shown.map((r) => r['runId']).toSet(), {'a', 'b'}); // no bot, no duplicate
      expect(shown.first.containsKey('results'), isFalse);
      expect(shown.first['group'], 'abc|200|P1');
      expect(v('v1')['positions'], isEmpty);
    });
  });

  group('position_bank (as a process)', () {
    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('pb_'));
    tearDown(() => tmp.deleteSync(recursive: true));
    ProcessResult cli(List<String> args) =>
        Process.runSync('dart', ['run', 'eval/bin/position_bank.dart', ...args]);

    test('extract freezes a bank; run plays it; both refuse to overwrite', () async {
      final games = Directory('${tmp.path}/games')..createSync();
      for (var s = 1; s <= 8; s++) {
        File('${games.path}/g$s.json').writeAsStringSync(jsonEncode(await _botGame(kHarnessV1, s)));
      }
      final bankDir = '${tmp.path}/bank';
      final extract = cli(['extract', '--records', games.path, '--id', 'bank-t', '--count', '6', '--out', bankDir]);
      expect(extract.exitCode, 0, reason: '${extract.stderr}');
      final again = cli(['extract', '--records', games.path, '--id', 'bank-t', '--count', '6', '--out', bankDir]);
      expect(again.exitCode, 2);
      expect(again.stderr, contains('frozen'));

      final run = cli([
        'run', '--bank', 'bank-t', '--bank-dir', bankDir, '--config', 'bot:careful',
        '--panel', 'bot:careful,bot:p50', '--concurrency', '1',
        '--out', '${tmp.path}/out', '--run-id', 'pb-test',
      ]);
      expect(run.exitCode, 0, reason: '${run.stdout}\n${run.stderr}');
      final result = jsonDecode(File('${tmp.path}/out/positions/pb-test.json').readAsStringSync());
      expect(validatePositionRun(result), isNull);
      expect((result['summary'] as Map)['positions'], 6);
      expect((result['results'] as List).length, 6);
      expect((result['panel'] as List).length, 2);

      // A tampered bank no longer matches its pin and is refused.
      final bankFile = File('$bankDir/bank-t.json');
      bankFile.writeAsStringSync(bankFile.readAsStringSync().replaceFirst('"toMove": "red"', '"toMove": "blue"'));
      final tampered = cli([
        'run', '--bank', 'bank-t', '--bank-dir', bankDir, '--config', 'bot:careful',
        '--panel', 'bot:careful', '--out', '${tmp.path}/out2',
      ]);
      expect(tampered.exitCode, 2);
      expect(tampered.stderr, contains('does not match its pin'));
    }, timeout: const Timeout(Duration(minutes: 4)));
  });
}

/// Reveals the spymaster's targets, then spends the extra guess on [extra].
class _Greedy implements LlmProvider {
  final _Model spy;
  final String extra;
  _Greedy(this.spy, this.extra);
  @override
  String get displayName => 'greedy';
  @override
  Future<LlmResponse> complete(List<ChatMessage> messages,
      {double? temperature,
      int? maxTokens,
      Map<String, dynamic>? jsonSchema,
      String schemaName = 'response'}) async {
    final hidden = _Model._line(messages[1].content, 'Remaining words on the board:');
    final next = spy.targets.where(hidden.contains);
    return LlmResponse(
        content: jsonEncode({'reasoning': 'g', 'guess': next.isEmpty ? extra : next.first}));
  }
}

class _Down implements LlmProvider {
  @override
  String get displayName => 'down';
  @override
  Future<LlmResponse> complete(List<ChatMessage> messages,
          {double? temperature,
          int? maxTokens,
          Map<String, dynamic>? jsonSchema,
          String schemaName = 'response'}) =>
      throw LlmException('503');
}
