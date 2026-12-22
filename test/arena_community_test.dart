// Which community runs publish themselves, and which wait for a person.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../eval/src/arena/admin_runs.dart';
import '../eval/src/arena/arena_runner.dart';
import '../eval/src/arena/bots.dart';
import '../eval/src/arena/community_runs.dart';
import '../eval/src/arena/eval_sets.dart';
import '../eval/src/arena/harness.dart';

const _run = 'cabcdefghij12';
const _email = 'someone@visitor.example';

Future<Map<String, dynamic>> _game(String gameId, {String run = _run}) async {
  ArenaSide side(String name, int seed) {
    final bot = BotProvider(accuracy: botAccuracy(name)!, seed: seed);
    final actor = ArenaActor(configId: name, provider: bot, maxTokens: 1000);
    return ArenaSide(teamId: name, spymaster: actor, operative: actor);
  }

  final r = await playArenaGame(
    harness: kHarnessV2,
    gameId: gameId,
    evalSetId: 'small-v2',
    board: loadEvalSet('small-v2').boards.first,
    red: side('bot:careful', 1),
    blue: side('bot:random', 2),
    runId: run,
    configs: {
      for (final c in ['bot:careful', 'bot:random']) c: {'label': c, 'ranked': true},
    },
  );
  return {
    ...jsonDecode(jsonEncode(r.toJson())) as Map<String, dynamic>,
    'origin': {'kind': 'own-keys'},
  };
}

void main() {
  late Map<String, dynamic> good;
  setUpAll(() async => good = await _game('$_run-0001'));
  String? hold(List<Object?> games, {bool released = false, Object? asked = 2, String id = _run}) =>
      holdReason(id, games, gamesAsked: asked, released: released);

  /// [good] with a clue refused as a form of a board word.
  Map<String, dynamic> withRefusal(String word) {
    final g = jsonDecode(jsonEncode(good)) as Map<String, dynamic>;
    ((g['events'] as List).first as Map)['clueChecks'] = [
      {'word': word, 'blockedBy': 'BUG'},
    ];
    return g;
  }

  test('a clean run publishes itself', () => expect(hold([good]), isNull));

  test('a refused clue is held until a person releases it', () {
    expect(hold([withRefusal('BUGGED')]), contains('BUGGED for BUG'));
    expect(hold([withRefusal('BUGGED')], released: true), isNull);
    // Saying the board word itself is plainly illegal: nothing to review.
    expect(hold([withRefusal('BUG')]), isNull);
    // The reason goes in a public issue; a clue is a model's own text.
    expect(hold([withRefusal('@everyone [x](http://evil.example)')]),
        allOf(contains('(odd text)'), isNot(contains('evil'))));
  });

  test('anything else wrong is held, released or not', () {
    final bad = <String, List<Object?>>{
      'no games': [],
      'more games': [good, {...good, 'gameId': '$_run-0002'}, {...good, 'gameId': '$_run-0003'}],
      'not valid': [good, null],
      'does not belong': [{...good, 'runId': 'v2-rated-1'}],
      'not marked': [{...good}..remove('origin')],
      'current rules': [{...good, 'harness': {'id': 'arena-v2', 'fingerprint': 'other'}}],
      'unranked': [{...good, 'configs': {'x': {'label': 'x', 'ranked': false}}}],
    };
    bad.forEach((why, games) {
      expect(hold(games), contains(why));
      expect(hold(games, released: true), contains(why));
    });
    expect(hold([{...good, 'gameId': 'v2-rated-1-0001'}]), contains('does not belong'));
    expect(hold([good, good]), contains('does not belong'));
    expect(hold([good], id: 'v2-rated-1'), contains('run id'));
    expect(hold([good], asked: null), contains('more games'));
  });

  test('oldest first, once each, within the daily limit', () {
    final now = DateTime.utc(2026, 12, 22, 12);
    String id(int n) => 'cabcdefghij$n';
    final requests = {
      for (var i = 9; i > 0; i--) id(i): {'requestedAt': '2026-12-2${i ~/ 5}T0$i:00:00Z'},
    };
    final states = {
      id(1): {'state': 'published', 'at': '2026-12-22T01:00:00Z'},
      id(2): {'state': 'published', 'at': '2026-12-19T01:00:00Z'},
      id(3): {'state': 'held', 'at': '2026-12-22T01:00:00Z'},
    };
    List<String> pick(int limit, {String? release}) => selectCommunityRuns(
        requests: requests, states: states, limit: limit, now: now, release: release);
    expect(pick(3), [id(4), id(5)]);
    expect(pick(1), isEmpty);
    expect(pick(1, release: id(3)), [id(3)]);
    expect(() => pick(1, release: 'nope'), throwsFormatException);
  });

  test('the tool copies clean runs, holds the rest, and never prints who asked', () {
    final tmp = Directory.systemTemp.createTempSync('community_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    const heldRun = 'cabcdefghij34';
    void put(String path, Object json) => File('${tmp.path}/pending/$path')
      ..createSync(recursive: true)
      ..writeAsStringSync(jsonEncode(json));
    for (final id in [_run, heldRun]) {
      put('$id/request.json', {
        'schema': kRequestSchema, 'requestedAt': '2026-12-22T0${id == _run ? 1 : 2}:00:00Z',
        'requester': {'email': _email}, 'games': 2, 'issue': 77,
      });
    }
    put('$_run/games/a.json', good);
    put('$heldRun/games/a.json',
        {...withRefusal('BUGGED'), 'runId': heldRun, 'gameId': '$heldRun-0001'});
    ProcessResult tool(List<String> args) =>
        Process.runSync('dart', ['run', 'eval/bin/community_runs.dart', ...args]);
    final select = tool(['select', '${tmp.path}/pending', '--limit', '6', '--release', '']);
    expect(select.stdout, '$_run\n$heldRun\n', reason: '${select.stderr}');
    final ids = File('${tmp.path}/ids')..writeAsStringSync(select.stdout as String);
    final check = tool(['check', '${tmp.path}/pending', '--out', '${tmp.path}/in',
      '--ids', ids.path, '--release', '']);
    expect(check.exitCode, 0, reason: '${check.stderr}');
    expect('${check.stdout}${check.stderr}', isNot(contains(_email)));
    final copied = Directory('${tmp.path}/in').listSync(recursive: true).whereType<File>();
    expect(copied.map((f) => f.path.split('/').last), ['$_run-0001.json']);
    expect(File('${tmp.path}/pending/accepted.txt').readAsStringSync(), '$_run\n');
    expect(File('${tmp.path}/pending/held.txt').readAsStringSync(), '$heldRun\n');
    // The held run has an issue of its own, so it is told there.
    expect(File('${tmp.path}/pending/notices/list.tsv').readAsStringSync(), startsWith('77\t'));
    expect(File('${tmp.path}/pending/notices/0.md').readAsStringSync(),
        allOf(contains('BUGGED for BUG'), contains('release=$heldRun')));
    final state = jsonDecode(File('${tmp.path}/pending/$heldRun/state.json').readAsStringSync()) as Map;
    expect(state['state'], 'held');
  }, timeout: const Timeout(Duration(minutes: 2)));
}
