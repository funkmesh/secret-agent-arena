// Everything in a game record is hostile until proven otherwise: ids become
// file names, strings land on a public page, and one record that makes the
// builder throw would take the site — and every later publish — down with it.
// These are the attacks an independent review actually demonstrated.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../eval/src/arena/eval_sets.dart';
import '../eval/src/arena/harness.dart';
import '../eval/src/arena/record_validation.dart';
import '../eval/src/arena/site_builder.dart';

Map<String, dynamic> _good([String id = 'run1-0001']) => {
      'schema': 'saa.game.v1',
      'gameId': id,
      'runId': 'run1',
      'evalSet': 'small-v1',
      'boardId': 'sa-001',
      'replay': 0,
      'harness': {'id': 'arena-v1', 'fingerprint': kHarnessV1.fingerprint()},
      'red': {'teamId': 'A', 'spymaster': 'A', 'operative': 'A'},
      'blue': {'teamId': 'S+O', 'spymaster': 'S', 'operative': 'O'},
      'configs': {
        'A': {'label': 'Team A'},
      },
      'startingTeam': 'red',
      'outcome': 'win',
      'winner': 'red',
      'endKind': 'agents',
      'endReason': '',
      'turns': 10,
      'startedAt': '2026-09-21T10:00:00.000Z',
      'board': {
        'words': List.generate(25, (i) => 'W$i'),
        'kinds': List.filled(25, 'bystander'),
      },
      'events': [
        {'team': 'red', 'role': 'spymaster', 'ok': true, 'configId': 'A', 'turn': 1}
      ],
    };

Map<String, dynamic> _with(Map<String, dynamic> changes) =>
    {..._good(), ...changes};

void main() {
  test('a well-formed record passes, mixed team included', () {
    expect(validateGameRecord(_good()), isNull);
  });

  group('ids become file names', () {
    for (final id in [
      '../index', // overwrote data/index.json in the review
      '../../../ESCAPED',
      'a/b',
      r'a\b',
      'a.json',
      '.hidden',
      '',
      'x' * 81,
      'has space',
    ]) {
      test('gameId "$id" is rejected', () {
        expect(validateGameRecord(_with({'gameId': id})), contains('gameId'));
      });
    }
    test('runId, boardId and evalSet are held to the same rule', () {
      expect(validateGameRecord(_with({'runId': '../x'})), isNotNull);
      expect(validateGameRecord(_with({'boardId': '../x'})), isNotNull);
      expect(validateGameRecord(_with({'evalSet': 'a/b'})), isNotNull);
      expect(validateGameRecord(_with({'runId': 7})), isNotNull);
    });
  });

  group('every shape the review crashed the builder with', () {
    final cases = <String, Map<String, dynamic>>{
      'red missing': {'red': null},
      'red.teamId missing': {
        'red': {'spymaster': 'A', 'operative': 'A'}
      },
      'configs is a list': {'configs': []},
      'turns is a string': {'turns': '10'},
      'turns is a double': {'turns': 10.0},
      'turns missing': {'turns': null},
      'startedAt missing': {'startedAt': null},
      'startedAt unparseable': {'startedAt': 'zzzz'},
      'harness is a string': {'harness': 'arena-v1'},
      'winner is an int': {'winner': 1},
      'events missing': {'events': null},
      'event without a configId': {
        'events': [
          {'team': 'red', 'role': 'spymaster', 'turn': 1}
        ]
      },
      'clue count is a string': {
        'events': [
          {'team': 'red', 'role': 'spymaster', 'turn': 1, 'configId': 'A',
           'clue': {'word': 'X', 'count': 'two'}}
        ]
      },
      'board has 24 words': {
        'board': {
          'words': List.generate(24, (i) => 'W$i'),
          'kinds': List.filled(25, 'bystander'),
        }
      },
    };
    cases.forEach((name, change) {
      test(name, () => expect(validateGameRecord(_with(change)), isNotNull));
    });
    test('and not-an-object at all', () {
      expect(validateGameRecord('nope'), isNotNull);
      expect(validateGameRecord(null), isNotNull);
      expect(validateGameRecord([1, 2]), isNotNull);
    });
  });

  group('outcomes must make sense', () {
    test('nonsense is not rated as a win for blue', () {
      // The review: outcome "lol" + winner "green" was scored as a blue win.
      expect(validateGameRecord(_with({'outcome': 'lol', 'winner': 'green'})),
          isNotNull);
      expect(validateGameRecord(_with({'winner': 'green'})), isNotNull);
    });
    test('a win needs a winner; nothing else may have one', () {
      expect(validateGameRecord(_with({'winner': null})), isNotNull);
      expect(validateGameRecord(_with({'outcome': 'draw'})), isNotNull);
      expect(validateGameRecord(_with({'outcome': 'draw', 'winner': null})),
          isNull);
      expect(validateGameRecord(_with({'outcome': 'voided', 'winner': null})),
          isNull);
    });
  });

  test('a team id must be derived from its configs', () {
    expect(
        validateGameRecord(_with({
          'red': {'teamId': 'IMPOSTOR', 'spymaster': 'A', 'operative': 'A'}
        })),
        contains('does not match'));
    expect(
        validateGameRecord(_with({
          'blue': {'teamId': 'S', 'spymaster': 'S', 'operative': 'O'}
        })),
        contains('does not match'));
  });

  test('labels are short strings', () {
    expect(
        validateGameRecord(_with({
          'configs': {
            'A': {'label': 'x' * 5000}
          }
        })),
        isNotNull);
  });

  group('the builder', () {
    final sets = [for (final id in listEvalSetIds()) loadEvalSet(id)];
    Map<String, dynamic> build(List<Map<String, dynamic>> r) => buildSiteIndex(
          records: r,
          sets: sets,
          harness: kHarnessV1,
          now: DateTime.utc(2026, 9, 21),
        ).json;

    test('self-play no longer distorts a team\'s stats', () {
      final selfPlay = [
        for (var i = 0; i < 5; i++)
          _with({
            'gameId': 'self-$i',
            'blue': {'teamId': 'A', 'spymaster': 'A', 'operative': 'A'},
            'turns': 90,
            'endKind': 'assassin',
            'winner': 'blue',
          })
      ];
      final idx = build([_good(), ...selfPlay]);
      final board = (idx['leaderboards'] as Map)['small-v1'] as Map;
      final a = (board['teams'] as List)
          .cast<Map>()
          .firstWhere((t) => t['team'] == 'A');
      expect(a['games'], 1);
      expect(a['avgTurns'], 10.0); // was 50 in the review
      expect(a['assassinLosses'], 0); // was 5
      expect((board['headToHead'] as Map)['A'], isNot(contains('A')));
    });

    test('level leaders are described as level', () {
      final idx = build([
        _good('g1'),
        _with({'gameId': 'g2', 'winner': 'blue'}),
      ]);
      final text = ((idx['insights'] as Map)['small-v1'] as List)
          .cast<Map>()
          .firstWhere((i) => i['kind'] == 'leader')['text'] as String;
      expect(text, contains('are level at'));
      expect(text, isNot(contains('0 ahead')));
    });
  });

  group('arena_site end to end', () {
    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('arena_site_test'));
    tearDown(() => tmp.deleteSync(recursive: true));

    ProcessResult site(List<String> recordDirs) => Process.runSync('dart', [
          'run',
          'eval/bin/arena_site.dart',
          '--records',
          recordDirs.join(','),
          '--out',
          '${tmp.path}/out',
          '--web',
          '${tmp.path}/no-web',
        ]);
    void put(String dir, String file, Object json) {
      Directory('${tmp.path}/$dir').createSync(recursive: true);
      File('${tmp.path}/$dir/$file').writeAsStringSync(jsonEncode(json));
    }

    test('a traversal id cannot overwrite the index or escape the out dir', () {
      put('in', 'good.json', _good());
      put('in', 'evil.json',
          _with({'gameId': '../index', 'pwned': 'yes'}));
      put('in', 'evil2.json', _with({'gameId': '../../../ESCAPED'}));
      final r = site(['${tmp.path}/in']);
      expect(r.exitCode, 0, reason: '${r.stderr}');
      final index = jsonDecode(
          File('${tmp.path}/out/data/index.json').readAsStringSync()) as Map;
      expect(index['schema'], kMultiSiteSchema);
      expect(index.containsKey('pwned'), isFalse);
      expect((index['totals'] as Map)['games'], 1);
      expect(File('${tmp.path}/ESCAPED.json').existsSync(), isFalse);
      expect(r.stderr, contains('REJECTED'));
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('one malformed record does not take the build down', () {
      put('in', 'good.json', _good());
      put('in', 'bad.json', _with({'gameId': 'bad', 'turns': '10'}));
      put('in', 'broken.json', '{{{ not json');
      final r = site(['${tmp.path}/in']);
      expect(r.exitCode, 0, reason: '${r.stderr}');
      expect(File('${tmp.path}/out/data/games/run1-0001.json').existsSync(),
          isTrue);
      expect(File('${tmp.path}/out/data/games/bad.json').existsSync(), isFalse);
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('a reused game id never replaces the one already published', () {
      put('published', 'g.json', _good('same-id'));
      put('incoming', 'g.json', _with({'gameId': 'same-id', 'winner': 'blue'}));
      final r = site(['${tmp.path}/published', '${tmp.path}/incoming']);
      expect(r.exitCode, 0, reason: '${r.stderr}');
      final kept = jsonDecode(
          File('${tmp.path}/out/data/traces/same-id.json').readAsStringSync());
      expect((kept as Map)['winner'], 'red');
      expect(r.stderr, contains('IGNORED'));
    }, timeout: const Timeout(Duration(minutes: 3)));
  });
}
