// The site builder decides what the public sees, so its scoping rules are
// pinned here: a game counts toward every eval set containing its board, games
// under another harness are listed but never rated, voided games are never
// rated, and a team is provisional until it has covered half a set.

import 'package:flutter_test/flutter_test.dart';

import '../eval/src/arena/eval_sets.dart';
import '../eval/src/arena/harness.dart';
import '../eval/src/arena/harness_v1.dart';
import '../eval/src/arena/site_builder.dart';
import '../eval/src/arena/versions.dart';

final _fp = kHarnessV1.fingerprint();

Map<String, dynamic> _game(
  String id, {
  required String board,
  String red = 'A',
  String blue = 'B',
  String? winner = 'red',
  String outcome = 'win',
  String endKind = 'agents',
  String? fingerprint,
  String run = 'run1',
  String starts = 'red',
}) =>
    {
      'schema': 'saa.game.v1',
      'gameId': id,
      'runId': run,
      'evalSet': 'small-v1',
      'boardId': board,
      'replay': 0,
      'harness': {'id': 'arena-v1', 'fingerprint': fingerprint ?? _fp},
      'red': {'teamId': red, 'spymaster': red, 'operative': red},
      'blue': {'teamId': blue, 'spymaster': blue, 'operative': blue},
      'configs': {
        red: {'id': red, 'label': 'Team $red'},
        blue: {'id': blue, 'label': 'Team $blue'},
      },
      'startingTeam': starts,
      'outcome': outcome,
      'winner': winner,
      'endKind': endKind,
      'endReason': '',
      'turns': 10,
      'startedAt': '2026-09-21T10:00:00.000Z',
      'events': const [],
    };

void main() {
  // The sets v1 is rated on (other versions have their own).
  final sets = [for (final id in versionById('v1')!.setIds) loadEvalSet(id)];
  Map<String, dynamic> build(List<Map<String, dynamic>> records) =>
      buildSiteIndex(
        records: records,
        sets: sets,
        harness: kHarnessV1,
        now: DateTime.utc(2026, 9, 21),
      ).json;
  Map board(Map idx, String set) => (idx['leaderboards'] as Map)[set] as Map;
  Map team(Map idx, String set, String id) =>
      (board(idx, set)['teams'] as List).cast<Map>().firstWhere((t) => t['team'] == id);

  test('an empty arena still builds', () {
    final idx = build([]);
    expect(idx['schema'], kSiteSchema);
    expect(board(idx, 'small-v1')['teams'], isEmpty);
    expect((idx['insights'] as Map)['small-v1'], isEmpty);
    expect(idx['runs'], isEmpty);
  });

  test('a game counts toward every set that contains its board', () {
    // sa-005 is in all three sets; sa-020 only in medium and large;
    // sa-080 only in large.
    final idx = build([
      _game('g1', board: 'sa-005'),
      _game('g2', board: 'sa-020'),
      _game('g3', board: 'sa-080'),
    ]);
    expect(board(idx, 'small-v1')['games'], 1);
    expect(board(idx, 'medium-v1')['games'], 2);
    expect(board(idx, 'large-v1')['games'], 3);
  });

  test('games under another harness are listed but never rated', () {
    final idx = build([
      _game('g1', board: 'sa-001'),
      _game('old', board: 'sa-001', fingerprint: 'an-older-harness', winner: 'blue'),
    ]);
    expect(board(idx, 'small-v1')['games'], 1);
    expect(team(idx, 'small-v1', 'A')['wins'], 1);
    expect(team(idx, 'small-v1', 'B')['wins'], 0);
    expect((idx['totals'] as Map)['otherHarness'], 1);
    final listed = (idx['games'] as List).cast<Map>();
    expect(listed.length, 2);
    expect(listed.firstWhere((g) => g['gameId'] == 'old')['inScope'], isFalse);
  });

  test('voided games are never rated, but are counted', () {
    final idx = build([
      _game('g1', board: 'sa-001'),
      _game('v', board: 'sa-002', outcome: 'voided', winner: null, endKind: 'api_error'),
    ]);
    expect(board(idx, 'small-v1')['games'], 1);
    expect(team(idx, 'small-v1', 'A')['games'], 1);
    expect(team(idx, 'small-v1', 'A')['voided'], 1);
    final run = (idx['runs'] as List).single as Map;
    expect(run['games'], 2);
    expect(run['rated'], 1);
    expect(run['voided'], 1);
  });

  test('draws count for both sides', () {
    final idx = build([
      _game('d', board: 'sa-001', outcome: 'draw', winner: null, endKind: 'turn_cap'),
    ]);
    expect(team(idx, 'small-v1', 'A')['draws'], 1);
    expect(team(idx, 'small-v1', 'B')['draws'], 1);
    final h2h = board(idx, 'small-v1')['headToHead'] as Map;
    expect((h2h['A'] as Map)['B'], {'w': 0, 'l': 0, 'd': 1});
  });

  test('head-to-head, assassin and forfeit losses land on the right team', () {
    final idx = build([
      _game('g1', board: 'sa-001', winner: 'red'),
      _game('g2', board: 'sa-002', winner: 'blue', endKind: 'assassin'),
      _game('g3', board: 'sa-003', winner: 'red', endKind: 'forfeit'),
    ]);
    final h2h = board(idx, 'small-v1')['headToHead'] as Map;
    expect((h2h['A'] as Map)['B'], {'w': 2, 'l': 1, 'd': 0});
    expect((h2h['B'] as Map)['A'], {'w': 1, 'l': 2, 'd': 0});
    // g2: blue won because RED (team A) revealed the assassin.
    expect(team(idx, 'small-v1', 'A')['assassinLosses'], 1);
    expect(team(idx, 'small-v1', 'B')['assassinLosses'], 0);
    // g3: red won because BLUE (team B) forfeited.
    expect(team(idx, 'small-v1', 'B')['forfeitLosses'], 1);
  });

  test('provisional until half the set\'s boards are covered', () {
    final five = [
      for (var i = 1; i <= 5; i++)
        _game('g$i', board: 'sa-00$i', winner: i.isEven ? 'red' : 'blue')
    ];
    final idx = build(five);
    final a = team(idx, 'small-v1', 'A');
    expect(a['boardsPlayed'], 5);
    expect(a['coverage'], 0.5);
    expect(a['provisional'], isFalse); // 5 of 10
    expect(team(idx, 'medium-v1', 'A')['provisional'], isTrue); // 5 of 30
    expect(team(idx, 'large-v1', 'A')['provisional'], isTrue); // 5 of 100
    // Replaying a board does not add coverage.
    final replayed = build([...five.take(4), _game('again', board: 'sa-001')]);
    expect(team(replayed, 'small-v1', 'A')['boardsPlayed'], 4);
    expect(team(replayed, 'small-v1', 'A')['provisional'], isTrue);
  });

  test('labels come from the configs, including mixed teams', () {
    final g = _game('g1', board: 'sa-001');
    g['red'] = {'teamId': 'S+O', 'spymaster': 'S', 'operative': 'O'};
    g['configs'] = {
      'S': {'label': 'Clue Model'},
      'O': {'label': 'Guess Model'},
      'B': {'label': 'Team B'},
    };
    final idx = build([g]);
    final t = (idx['teams'] as Map)['S+O'] as Map;
    expect(t['label'], 'Clue Model (clues) + Guess Model (guesses)');
    expect(t['mixed'], isTrue);
    expect(((idx['teams'] as Map)['B'] as Map)['mixed'], isFalse);
  });

  test('insights are traceable to the numbers', () {
    final games = [
      for (var i = 1; i <= 9; i++)
        _game('w$i', board: 'sa-00$i', winner: 'red',
            endKind: i <= 3 ? 'assassin' : 'agents'),
    ];
    final idx = build(games);
    final texts = ((idx['insights'] as Map)['small-v1'] as List)
        .cast<Map>()
        .map((i) => i['text'] as String)
        .join('\n');
    expect(texts, contains('Team A leads'));
    expect(texts, contains('33% of rated games (3 of 9)'));
    // Team B lost all three assassin games.
    expect(texts, contains('Team B is the most assassin-prone: it lost 3 of its 9'));
  });

  test('runs are grouped and newest first', () {
    final older = _game('o', board: 'sa-001', run: 'runA')
      ..['startedAt'] = '2026-09-01T00:00:00.000Z';
    final newer = _game('n', board: 'sa-002', run: 'runB')
      ..['startedAt'] = '2026-09-20T00:00:00.000Z';
    final idx = build([older, newer]);
    final runs = (idx['runs'] as List).cast<Map>();
    expect(runs.map((r) => r['runId']), ['runB', 'runA']);
    expect(runs.first['teams'], ['A', 'B']);
  });

  test('Claude teams are named by model id, whatever label they were played under', () {
    final g = _game('g1', board: 'sa-001');
    g['configs'] = {
      'A': {'label': 'Opus 5.5 · high', 'provider': 'anthropic', 'model': 'claude-opus-5-5'},
      'B': {'label': 'claude-opus-5-5 · medium', 'provider': 'anthropic', 'model': 'claude-opus-5-5'},
    };
    final idx = build([g]);
    final teams = idx['teams'] as Map;
    expect((teams['A'] as Map)['label'], 'claude-opus-5-5 · high');
    expect((teams['B'] as Map)['label'], 'claude-opus-5-5 · medium');
    expect(((idx['configs'] as Map)['A'] as Map)['label'], 'claude-opus-5-5 · high');
    // The record itself is left as it was.
    expect(((g['configs'] as Map)['A'] as Map)['label'], 'Opus 5.5 · high');
  });

  test('two teams never share a name', () {
    Map<String, dynamic> game(Object? limitA, Object? limitB) {
      final g = _game('g1', board: 'sa-001');
      g['configs'] = {
        'A': {'label': 'Qwen', 'maxTokens': limitA},
        'B': {'label': 'Qwen', 'maxTokens': limitB},
      };
      return g;
    }

    List<Object?> names(Map<String, dynamic> g) =>
        [for (final t in ['A', 'B']) (((build([g])['teams'] as Map)[t]) as Map)['label']];
    expect(names(game(32000, 64000)), ['Qwen · 32k tokens', 'Qwen · 64k tokens']);
    // Nothing readable tells these apart, so the config id does.
    expect(names(game(32000, 32000)), ['Qwen · A', 'Qwen · B']);
  });

  test('role ratings ride along, labelled, and claim nothing without mixed teams', () {
    final idx = build([
      _game('g1', board: 'sa-001'),
      _game('g2', board: 'sa-002', winner: 'blue'),
    ]);
    final roles = idx['roles'] as Map;
    expect(roles['games'], 2);
    expect(roles['mixedGames'], 0);
    final configs = (roles['configs'] as List).cast<Map>();
    expect(configs.map((c) => c['label']).toSet(), {'Team A', 'Team B'});
    expect(configs.every((c) => c['separated'] == false && c['clue'] == null), isTrue);
  });

  group('versions', () {
    Map<String, dynamic> site(List<Map<String, dynamic>> records,
            {List<ArenaVersion> versions = kArenaVersions}) =>
        buildSite(
          records: records,
          versions: versions,
          setsOf: (v) => [for (final id in v.setIds) loadEvalSet(id)],
          now: DateTime.utc(2026, 9, 21),
          notice: ' Demo ',
        ).json;

    test('each version is a full index, and the top level keeps what the '
        'publish workflow reads', () {
      final s = site([_game('g1', board: 'sa-001'), _game('g2', board: 'sa-002')]);
      expect(s['schema'], kMultiSiteSchema);
      expect(s['notice'], 'Demo');
      expect(s['generatedAt'], isA<String>());
      expect((s['runs'] as List).single['version'], 'v1');
      expect((s['totals'] as Map)['games'], 2);
      final v1 = (s['versions'] as List).cast<Map>().firstWhere((v) => v['id'] == 'v1');
      // Exactly what buildSiteIndex gives for the same records.
      final alone = build([_game('g1', board: 'sa-001'), _game('g2', board: 'sa-002')]);
      for (final key in ['leaderboards', 'insights', 'overall', 'games', 'runs', 'totals']) {
        expect(v1[key], alone[key], reason: key);
      }
      expect((v1['evalSets'] as List).map((e) => (e as Map)['id']),
          ['small-v1', 'medium-v1', 'large-v1']);
    });

    test('a record goes to the version whose harness it was played under', () {
      const v0 = ArenaVersion(
        id: 'v0',
        title: 'v0',
        summary: '',
        harness: Harness(
          id: 'arena-v0',
          prompts: ArenaPromptsV1(),
          attemptsPerAction: 2, // a different policy: a different fingerprint
          maxTurns: 40,
          forfeitLossStreak: 3,
          sendsSchema: false,
          sendsTemperature: false,
        ),
        setIds: ['small-v1'],
      );
      final s = site([
        _game('new', board: 'sa-001'),
        _game('old', board: 'sa-001', fingerprint: v0.harness.fingerprint()),
        // Names v0's harness id but not its fingerprint: listed there, unrated.
        {..._game('odd', board: 'sa-001', fingerprint: 'feedface'),
          'harness': {'id': 'arena-v0', 'fingerprint': 'feedface'}},
        // Unknown to every version: falls to the oldest (last) one.
        {..._game('lost', board: 'sa-001'),
          'harness': {'id': 'arena-x', 'fingerprint': 'x'}},
      ], versions: [...kArenaVersions, v0]);
      Map v(String id) =>
          (s['versions'] as List).cast<Map>().firstWhere((x) => x['id'] == id);
      List<String> ids(String id) =>
          [for (final g in v(id)['games'] as List) (g as Map)['gameId'] as String]..sort();
      expect(ids('v1'), ['new']);
      expect(ids('v0'), ['lost', 'odd', 'old']);
      expect((v('v0')['totals'] as Map)['inScope'], 1);
      expect((v('v0')['totals'] as Map)['otherHarness'], 2);
    });

    test('visitors land on the newest version that has rated games', () {
      const empty = ArenaVersion(
        id: 'v9',
        title: 'v9',
        summary: '',
        harness: Harness(
          id: 'arena-v9',
          prompts: ArenaPromptsV1(),
          attemptsPerAction: 5,
          maxTurns: 40,
          forfeitLossStreak: 3,
          sendsSchema: false,
          sendsTemperature: false,
        ),
        setIds: [],
      );
      final s = site([_game('g1', board: 'sa-001')],
          versions: [empty, ...kArenaVersions]);
      // v9 and v2 are newer but have no rated game yet: v1 is where to land.
      expect((s['versions'] as List).map((v) => (v as Map)['id']), ['v9', 'v2', 'v1']);
      expect(s['defaultVersion'], 'v1');
      expect(site(const [], versions: [empty, ...kArenaVersions])['defaultVersion'], 'v9');
    });

    test('a v2 game on a v2 board is rated on the v2 tab only', () {
      final v2Game = {
        ..._game('v2g', board: 'sb-001', fingerprint: kHarnessV2.fingerprint()),
        'harness': {'id': 'arena-v2', 'fingerprint': kHarnessV2.fingerprint()},
        'evalSet': 'small-v2',
      };
      // Harness v2 on a v1 board (a --harness smoke run): listed, never rated.
      final smoke = {
        ..._game('smoke', board: 'sa-001', fingerprint: kHarnessV2.fingerprint()),
        'harness': {'id': 'arena-v2', 'fingerprint': kHarnessV2.fingerprint()},
      };
      final s = site([_game('v1g', board: 'sa-001'), v2Game, smoke]);
      Map v(String id) =>
          (s['versions'] as List).cast<Map>().firstWhere((x) => x['id'] == id);
      expect(s['defaultVersion'], 'v2');
      expect(((v('v2')['leaderboards'] as Map)['small-v2'] as Map)['games'], 1);
      expect((v('v2')['games'] as List).length, 2);
      expect((v('v2')['evalSets'] as List).map((e) => (e as Map)['id']), ['small-v2']);
      expect(((v('v1')['leaderboards'] as Map)['small-v1'] as Map)['games'], 1);
      expect((v('v1')['games'] as List).single['gameId'], 'v1g');
    });

    test('every committed eval set belongs to exactly one version', () {
      final claimed = [for (final v in kArenaVersions) ...v.setIds];
      expect(claimed.toSet().length, claimed.length);
      expect(claimed.toSet(), listEvalSetIds().toSet());
      for (final id in claimed) {
        expect(versionForSet(id), isNotNull);
      }
    });
  });
}
