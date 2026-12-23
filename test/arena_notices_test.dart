// What somebody who asked for a run is told, and where.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../eval/src/arena/byok.dart';
import '../eval/src/arena/run_notices.dart';
import '../eval/src/arena/server.dart';

const _key = 'CALLER-VALUE-DEEPSEEK';
const _asker = VerifiedUser(subject: 'github:42', login: 'some-visitor');

ByokPlan _plan() => planByokRun(
    const ByokRequest(
      teams: ['deepseek:model-x'], evalSet: 'small-v2', boards: 2, maxCost: 16,
      credentials: {'deepseek': _key, 'anthropic': 'CALLER-VALUE-ANTHROPIC'},
    ),
    const ByokPolicy(),
    boardsInSet: 10);

Map<String, dynamic> _runJson({int played = 3, bool stopped = false, bool finished = true}) => {
      'planned': 4, 'played': played, 'finished': finished,
      'failed': [{'gameId': 'g', 'error': '401 bad key $_key'}],
      'costCap': {'maxUsd': 16, 'listCostUsd': 9.104, 'stopped': stopped},
    };

/// Stands in for GitHub and keeps every call.
class _GitHub {
  final calls = <(String, String, Map<String, dynamic>)>[];
  final int status;
  _GitHub({this.status = 201});
  late final issues = RunIssues(
    repository: 'o/r', token: 'T',
    client: MockClient((q) async {
      calls.add((q.method, q.url.path, jsonDecode(q.body) as Map<String, dynamic>));
      return http.Response(jsonEncode({'number': 12}), status);
    }),
  );
  String get text => jsonEncode([for (final (_, _, body) in calls) body]);
}

Map<String, dynamic> _index({Map<String, dynamic>? origin, List<Object> withdrawn = const []}) => {
      'withdrawn': withdrawn,
      'versions': [
        {
          'id': 'v2',
          'teams': {'a': {'label': 'Model A | @someone'}, 'b': {'label': 'Model B'}},
          'leaderboards': {
            'small-v2': {
              'teams': [
                {'team': 'b', 'elo': 1700.4, 'ciLow': 1600, 'ciHigh': 1800},
                {'team': 'z', 'elo': 1600, 'ciLow': 1500, 'ciHigh': 1700},
                {'team': 'a', 'elo': 1500, 'ciLow': 1400, 'ciHigh': 1600},
              ],
            },
          },
          'runs': [
            {'runId': 'r1', 'evalSet': 'small-v2', 'games': 3, 'rated': 3, 'cost': 9.1,
              'teams': ['a', 'b'], 'origin': ?origin},
          ],
          'games': [
            for (final w in ['red', 'red', null])
              {'runId': 'r1', 'red': 'b', 'blue': 'a', 'inScope': true, 'winner': w,
                'outcome': w == null ? 'draw' : 'win'},
            {'runId': 'other', 'red': 'a', 'blue': 'b', 'inScope': true, 'winner': 'red', 'outcome': 'win'},
          ],
        },
      ],
    };

void main() {
  test('the finished message has the numbers and never an error text', () {
    final p = RunProgress.fromRunJson(_runJson(stopped: true))!;
    final m = finishedMessage(p, ownKeys: true);
    expect(m, contains(r'3 of 4 games played, $9.10 spent at list price (cap $16.00)'));
    expect(m, allOf(contains('passed the cost cap'), contains('1 game failed and does')));
    expect(m, isNot(contains('401')));
    expect(finishedMessage(null, ownKeys: false), contains('failed before any game'));
    expect(finishedMessage(RunProgress.fromRunJson(_runJson(finished: false)), ownKeys: false),
        contains('stopped before the end'));
  });

  test('results: record in the run, rating, place, and links', () {
    final n = publishNotices(_index(origin: {'kind': 'request', 'issue': 77, 'by': 'octocat'}),
        added: {'r1'}).single;
    expect((n.issue, n.close, n.once), (77, true, 'published:r1:3'));
    expect(n.body, contains('| `Model B` | 2-0-1 | 1700 (1600 to 1800) | 1 of 3 |'));
    // A label can neither break the table nor mention anybody.
    expect(n.body, contains('| `Model A  @someone` | 0-2-1 | 1500 (1400 to 1600) | 3 of 3 |'));
    expect(n.body, contains('https://secretagentarena.com/#/v2/games?run=r1'));
  });

  test('nobody is told about the maintainer\'s runs, or runs not in this publish', () {
    expect(publishNotices(_index(), added: {'r1'}), isEmpty);
    expect(publishNotices(_index(origin: {'kind': 'own-keys'}), added: {'r1'}), isEmpty);
    expect(publishNotices(_index(origin: {'kind': 'own-keys', 'issue': 12})), isEmpty);
  });

  test('a withdrawal gives the public reason; a restored run gives its results', () {
    const origin = {'kind': 'own-keys', 'issue': 12};
    final gone = publishNotices(_index(withdrawn: [
      {'runId': 'r0', 'origin': origin, 'reason': 'Wrong model'},
      {'runId': 'old', 'origin': origin, 'reason': 'Earlier'},
    ]), withdrawn: {'r0'}).single;
    expect(gone.issue, 12);
    expect(gone.body, allOf(contains('`r0`'), contains('Reason: Wrong model')));
    final back = publishNotices(_index(origin: origin), restored: {'r1'}).single;
    expect(back.body, contains('back on the site'));
    expect(back.once, isNull);
  });

  group('a run on own keys', () {
    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('notices_'));
    tearDown(() => tmp.deleteSync(recursive: true));

    RunLauncher launcher(String script) => processLauncher(
          workDir: tmp.path, validateRecords: false,
          progressEvery: const Duration(milliseconds: 100),
          runCommand: ['bash', '-c', script],
          publishCommand: ['bash', '-c', 'cp {out}/request.json ${tmp.path}/seen.json'],
        );

    test('is followed on its own issue, which mentions who asked', () async {
      final hub = _GitHub();
      final issue = (await hub.issues.open('cabc', _plan(), _asker))!;
      expect(issue.url, 'https://github.com/o/r/issues/12');
      final half = jsonEncode(_runJson(played: 1)), whole = jsonEncode(_runJson());
      await launcher("mkdir -p {out} && echo '{origin}' > ${tmp.path}/origin && "
          "echo '$half' > {out}/run.json && sleep 1 && echo '$whole' > {out}/run.json")(
          'cabc', _plan(), _asker, issue);
      expect(File('${tmp.path}/origin').readAsStringSync().trim(), 'own-keys:12');
      expect(jsonDecode(File('${tmp.path}/seen.json').readAsStringSync())['issue'], 12);
      expect(hub.calls.map((c) => '${c.$1} ${c.$2}'), [
        'POST /repos/o/r/issues',
        'PATCH /repos/o/r/issues/12', // one game: said once, not at every tick
        'PATCH /repos/o/r/issues/12',
        'POST /repos/o/r/issues/12/comments',
      ]);
      expect(hub.calls[0].$3['body'], startsWith('@some-visitor started this run'));
      expect(hub.calls[1].$3['body'], contains('1 of 4 games'));
      expect(hub.calls[2].$3['body'], contains('3 of 4 games'));
      expect(hub.calls[3].$3['body'], contains('checked next'));
      for (final private in [_key, 'github:42']) {
        expect(hub.text, isNot(contains(private)));
      }
    });

    test('that fails says so without the reason, and closes the issue', () async {
      final hub = _GitHub();
      final issue = await hub.issues.open('cabc', _plan(), _asker);
      await expectLater(launcher('exit 9')('cabc', _plan(), _asker, issue), throwsStateError);
      expect(hub.calls[1].$3['body'], contains('This run failed'));
      expect(hub.calls[2].$3, {'state': 'closed', 'state_reason': 'not_planned'});
    });

    test('plays on when GitHub says no', () async {
      final hub = _GitHub(status: 403);
      final issue = await hub.issues.open('cabc', _plan(), _asker);
      expect(issue, isNull);
      await launcher("mkdir -p {out} && echo '{origin}' > ${tmp.path}/origin")(
          'cabc', _plan(), _asker, issue);
      expect(File('${tmp.path}/origin').readAsStringSync().trim(), 'own-keys');
    });
  });

  test('notify.sh posts once, closes, opens an issue if there is none, never fails', () {
    final tmp = Directory.systemTemp.createTempSync('notify_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    // A stand-in for gh: logs its arguments; issue 5 already has the comment.
    File('${tmp.path}/gh')
      ..writeAsStringSync('''#!/usr/bin/env bash
echo "\$*" >> "${tmp.path}/log"
case "\$*" in
  *issues/5/comments*) echo "x <!-- arena:published:r1:3 -->" ;;
  "issue comment 9 "*) exit 1 ;;
esac
''')
      ..createSync();
    Process.runSync('chmod', ['+x', '${tmp.path}/gh']);
    writeNotices('${tmp.path}/n', const [
      Notice(issue: 5, body: 'again', once: 'published:r1:3', close: true),
      Notice(issue: 9, body: 'refused', close: true),
      Notice(issue: 6, body: 'new', once: 'published:r2:3', close: true),
      Notice(title: 'A title', body: 'no issue yet'),
    ]);
    expect(File('${tmp.path}/n/2.md').readAsStringSync(), contains('<!-- arena:published:r2:3 -->'));
    final r = Process.runSync('bash', ['arena/notify.sh', '${tmp.path}/n'], environment: {
      'PATH': '${tmp.path}:${Platform.environment['PATH']}', 'GITHUB_REPOSITORY': 'o/r',
    });
    expect(r.exitCode, 0, reason: '${r.stderr}');
    expect(r.stdout, contains('::warning::could not post to issue 9'));
    final log = File('${tmp.path}/log').readAsLinesSync();
    expect(log.where((l) => l.startsWith('issue')).map((l) => l.split(' ').take(3).join(' ')),
        ['issue comment 9', 'issue comment 6', 'issue close 6', 'issue create -R']);
  });
}
