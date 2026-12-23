// The community-runs server, exercised over a real socket.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../eval/src/arena/byok.dart';
import '../eval/src/arena/key_check.dart';
import '../eval/src/arena/server.dart';

const _origin = 'https://arena.example';
const _credA = 'CALLER-VALUE-DEEPSEEK';
const _credH = 'CALLER-VALUE-ANTHROPIC';

const _asker = VerifiedUser(subject: 'github:42', login: 'some-visitor');

class _SignIn implements SignIn {
  @override
  Future<VerifiedUser> verify({required String code, required String verifier}) async {
    if (code.startsWith('good-') && verifier == 'v') {
      return VerifiedUser(subject: code.substring(5), login: code.substring(5));
    }
    throw const ByokRejection('That sign-in could not be verified.');
  }
}

void main() {
  late HttpServer socket;
  late ArenaServer server;
  late List<(String, ByokPlan)> launched;
  late List<VerifiedUser> askers;
  late Completer<void> finish;
  late Uri base;

  Future<void> start(
      {String? clientId = 'client-id', int maxRuns = 2, KeyChecker? checkKeys}) async {
    launched = [];
    askers = [];
    finish = Completer<void>();
    server = ArenaServer(
      signIn: _SignIn(),
      allowedOrigin: _origin,
      githubClientId: clientId,
      checkKeys: checkKeys,
      boardsInSet: 10,
      maxConcurrentRuns: maxRuns,
      launch: (id, plan, user, issue) {
        askers.add(user);
        launched.add((id, plan));
        return finish.future;
      },
    );
    socket = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    socket.listen(server.handle);
    base = Uri.parse('http://127.0.0.1:${socket.port}');
  }

  tearDown(() => socket.close(force: true));

  Future<http.Response> signIn(String code, {String verifier = 'v', String? origin = _origin}) =>
      http.post(base.resolve('/api/session'),
          headers: {'content-type': 'application/json', 'origin': ?origin},
          body: jsonEncode({'code': code, 'verifier': verifier}));

  /// [as]: who is signed in. [post] signs them in, once each.
  final sessions = <String, String>{};
  setUp(sessions.clear);
  Map<String, dynamic> body({String as = 'alice'}) => {
        'session': 'as:$as',
        'teams': ['deepseek:model-x'],
        'boards': 2,
        'maxCost': 12.5,
        'credentials': {'deepseek': _credA, 'anthropic': _credH},
      };
  Future<http.Response> post(Object? payload, {String? origin = _origin}) async {
    if (payload case {'session': String s} when s.startsWith('as:')) {
      final who = s.substring(3);
      final id = sessions[who] ??=
          (jsonDecode((await signIn('good-$who')).body) as Map)['session'] as String? ?? 'none';
      payload = {...payload as Map, 'session': id};
    }
    return http.post(base.resolve('/api/runs'),
        headers: {'content-type': 'application/json', 'origin': ?origin},
        body: payload is String ? payload : jsonEncode(payload));
  }

  /// Polls until the run leaves `running`. A fixed sleep here was flaky under
  /// a loaded machine: the status had not always changed yet.
  Future<http.Response> settled(Object? id) async {
    for (var i = 0; i < 200; i++) {
      final r = await http.get(base.resolve('/api/runs/$id'));
      if ((jsonDecode(r.body) as Map)['status'] != 'running') return r;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    fail('run $id never left "running"');
  }

  test('config is public and carries no secrets', () async {
    await start();
    final r = await http.get(base.resolve('/api/config'));
    final c = jsonDecode(r.body) as Map;
    expect(c['enabled'], isTrue);
    expect(c['referenceTeam'], kDefaultReferenceTeam);
    expect((c['providers'] as List).length, greaterThan(10));
    expect(r.headers['access-control-allow-origin'], _origin);
    expect(r.headers['cache-control'], 'no-store');
  });

  test('a good request starts a run with ONLY the caller\'s credentials',
      () async {
    await start();
    final r = await post(body());
    expect(r.statusCode, 202);
    final run = jsonDecode(r.body) as Map;
    expect(run['status'], 'running');
    // The reference opponent was added, and the response holds no credential.
    expect(run['teams'], hasLength(2));
    expect(r.body, isNot(contains(_credA)));
    expect(r.body, isNot(contains(_credH)));

    final (id, plan) = launched.single;
    expect(plan.maxCost, 12.5);
    expect(askers.single.subject, 'alice');
    expect(id, run['runId']);
    expect(plan.jobEnvironment,
        {'DEEPSEEK_API_KEY': _credA, 'ANTHROPIC_API_KEY': _credH});

    finish.complete();
    final status = jsonDecode((await settled(id)).body) as Map;
    expect(status['status'], 'finished');
    expect('$status', isNot(contains(_credA)));
  });

  test('a mixed team starts, on a key for each of its providers', () async {
    await start();
    const spec = 'deepseek:model-x+openrouter:maker/model-y@high';
    final missing = await post({...body(), 'teams': [spec]});
    expect(missing.statusCode, 400);
    expect((jsonDecode(missing.body) as Map)['error'], contains('"openrouter"'));

    const key = 'or-key-0123456789abcdef';
    final r = await post({
      ...body(),
      'teams': [spec],
      'credentials': {'deepseek': _credA, 'anthropic': _credH, 'openrouter': key},
    });
    expect(r.statusCode, 202);
    final plan = launched.single.$2;
    expect(plan.teamsArgument, contains('+'));
    expect(plan.jobEnvironment, {
      'DEEPSEEK_API_KEY': _credA, 'ANTHROPIC_API_KEY': _credH, 'OPENROUTER_API_KEY': key,
    });
  });

  test('a failed run reports no reason — it might quote a credential',
      () async {
    await start();
    final id = (jsonDecode((await post(body())).body) as Map)['runId'];
    finish.completeError(StateError('401: bad key $_credA'));
    final r = await settled(id);
    expect((jsonDecode(r.body) as Map)['status'], 'failed');
    expect(r.body, isNot(contains(_credA)));
    expect(r.body, isNot(contains('401')));
  });

  group('refusals', () {
    test('switched off without a client id', () async {
      await start(clientId: null);
      final r = await post(body());
      expect(r.statusCode, 400);
      expect(r.body, contains('not switched on'));
      expect(launched, isEmpty);
    });

    test('wrong or missing origin', () async {
      await start();
      expect((await post(body(), origin: 'https://evil.example')).statusCode, 403);
      expect((await post(body(), origin: null)).statusCode, 403);
      expect(launched, isEmpty);
    });

    test('a run without a sensible cost cap', () async {
      await start();
      for (final cap in [null, 'lots', 0, -1, 100000]) {
        final r = await post({...body(), 'maxCost': cap});
        expect(r.statusCode, 400, reason: '$cap');
      }
      expect(launched, isEmpty);
    });

    test('a key its provider refuses: named, not quoted, nothing used up', () async {
      Map<String, String>? asked;
      var bad = ['anthropic'];
      await start(checkKeys: (keys) async {
        asked = keys;
        return bad;
      });
      for (var i = 0; i < 5; i++) {
        final r = await post(body());
        expect(r.statusCode, 400);
        expect(r.body, allOf(contains('Anthropic said the key is not valid'), isNot(contains(_credH))));
      }
      // One key for every team, the reference opponent included.
      expect(asked, {'deepseek': _credA, 'anthropic': _credH});
      expect(launched, isEmpty);
      bad = [];
      expect((await post(body())).statusCode, 202);
    });

    test('bad or missing sign-in', () async {
      await start();
      expect((await signIn('forged')).statusCode, 401);
      expect((await signIn('good-alice', verifier: 'stolen code')).statusCode, 401);
      expect((await signIn('good-alice', origin: 'https://evil.example')).statusCode, 403);
      expect((await post({...body(), 'session': 'forged'})).statusCode, 401);
      expect((await post({...body()}..remove('session'))).statusCode, 401);
      expect(launched, isEmpty);
    });

    test('planner rejections come back as 400 without echoing input',
        () async {
      await start();
      final r = await post({
        ...body(),
        'teams': ['deepseek:foo,haiku-medium'], // spec smuggling
      });
      expect(r.statusCode, 400);
      expect(r.body, isNot(contains('haiku-medium')));
      expect(launched, isEmpty);
    });

    test('garbage, oversized and mistyped bodies', () async {
      await start();
      expect((await post('{{{')).statusCode, 400);
      expect((await post('[1,2]')).statusCode, 400);
      expect((await post({...body(), 'teams': 'deepseek:x'})).statusCode, 400);
      expect((await post(jsonEncode({'pad': 'x' * 70000}))).statusCode, 400);
      expect(launched, isEmpty);
    });

    test('a refused request does not use up the daily allowance', () async {
      await start();
      for (var i = 0; i < 6; i++) {
        expect((await post({...body(), 'boards': 99})).statusCode, 400);
      }
      expect((await post(body())).statusCode, 202);
    });

    test('the daily allowance is per signed-in user', () async {
      await start(maxRuns: 99);
      for (var i = 0; i < 3; i++) {
        expect((await post(body())).statusCode, 202);
      }
      final r = await post(body());
      expect(r.statusCode, 400);
      expect(r.body, contains('Try again after'));
      expect((await post(body(as: 'bob'))).statusCode, 202);
    });

    test('busy: too many runs at once', () async {
      await start(maxRuns: 1);
      expect((await post(body())).statusCode, 202);
      expect((await post(body(as: 'bob'))).statusCode, 503);
    });

    test('unknown routes and runs', () async {
      await start();
      expect((await http.get(base.resolve('/api/runs/nope'))).statusCode, 404);
      expect((await http.get(base.resolve('/etc/passwd'))).statusCode, 404);
    });
  });

  group('scrubbing and process isolation', () {
    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('arena_server_test'));
    tearDown(() => tmp.deleteSync(recursive: true));

    test('a value echoed into run output is removed before publishing', () {
      File('${tmp.path}/g.json')
          .writeAsStringSync('{"error":"rejected value $_credA here"}');
      File('${tmp.path}/ok.json').writeAsStringSync('{"fine":true}');
      expect(scrubCredentials(tmp, [_credA]), 1);
      final text = File('${tmp.path}/g.json').readAsStringSync();
      expect(text, isNot(contains(_credA)));
      expect(text, contains('[credential removed]'));
    });

    test('scrubbing JSON never changes its structure', () {
      // Whatever a "credential" looks like, a record stays a record.
      const hostile = '","winner":"';
      final f = File('${tmp.path}/g.json')
        ..writeAsStringSync('{"outcome":"win","winner":"red","note":"x"}');
      scrubCredentials(tmp, [hostile]);
      expect(jsonDecode(f.readAsStringSync()),
          {'outcome': 'win', 'winner': 'red', 'note': 'x'});
    });

    ByokPlan somePlan() => planByokRun(
        const ByokRequest(
          teams: ['deepseek:model-x'],
          evalSet: 'small-v2',
          boards: 1,
          credentials: {'deepseek': _credA, 'anthropic': _credH},
        ),
        const ByokPolicy(),
        boardsInSet: 10);

    test('one damaged record and NOTHING from the run is published', () async {
      final launch = processLauncher(
        workDir: tmp.path,
        runCommand: [
          'bash', '-c',
          'mkdir -p {out}/games && echo "{not json" > {out}/games/g1.json',
        ],
        publishCommand: ['bash', '-c', 'touch ${tmp.path}/published'],
      );
      await expectLater(launch('r2', somePlan(), _asker, null), throwsStateError);
      expect(File('${tmp.path}/published').existsSync(), isFalse);
      expect(Directory('${tmp.path}/r2').existsSync(), isFalse);
    });

    test('who asked is handed over beside the games, with no credential', () async {
      final launch = processLauncher(
        workDir: tmp.path,
        runCommand: ['bash', '-c', 'mkdir -p {out}'],
        publishCommand: ['bash', '-c', 'cp {out}/request.json ${tmp.path}/seen.json'],
        validateRecords: false,
      );
      await launch('r3', somePlan(), _asker, null);
      final text = File('${tmp.path}/seen.json').readAsStringSync();
      final request = jsonDecode(text) as Map;
      expect(request['requester'], {'login': 'some-visitor', 'subject': 'github:42'});
      expect(request['games'], greaterThan(0));
      expect(text, isNot(contains(_credA)));
      expect(text, isNot(contains(_credH)));
    });

    test('publishes never overlap, even when runs finish together', () async {
      final launch = processLauncher(
        workDir: tmp.path,
        runCommand: ['bash', '-c', 'mkdir -p {out}'],
        // Fails if another publish is in progress.
        publishCommand: [
          'bash', '-c',
          'mkdir ${tmp.path}/lock && sleep 0.3 && rmdir ${tmp.path}/lock',
        ],
        validateRecords: false,
      );
      await Future.wait([for (var i = 0; i < 3; i++) launch('p$i', somePlan(), _asker, null)]);
    });

    test('a run that outlives its deadline is killed and fails', () async {
      final launch = processLauncher(
        workDir: tmp.path,
        runCommand: ['sleep', '30'],
        publishCommand: ['true'],
        runDeadline: const Duration(milliseconds: 200),
      );
      final sw = Stopwatch()..start();
      await expectLater(launch('r3', somePlan(), _asker, null), throwsStateError);
      expect(sw.elapsed, lessThan(const Duration(seconds: 10)));
    });

    test('the child process sees the plan environment and nothing inherited',
        () async {
      final plan = planByokRun(
          const ByokRequest(
            teams: ['deepseek:model-x'],
            evalSet: 'small-v2',
            boards: 1,
            credentials: {'deepseek': _credA, 'anthropic': _credH},
          ),
          const ByokPolicy(),
          boardsInSet: 10);
      final launch = processLauncher(
        workDir: tmp.path,
        // Stands in for arena_run: dumps its whole environment to a file.
        runCommand: ['bash', '-c', 'mkdir -p {out} && env > {out}/env.txt'],
        // Stands in for deploy.sh: keeps what would have been published.
        publishCommand: ['bash', '-c', 'cp {out}/env.txt ${tmp.path}/seen.txt'],
        validateRecords: false,
      );
      await launch('r1', plan, _asker, null);
      final seen = File('${tmp.path}/seen.txt').readAsStringSync();
      // Nothing of the run is left on disk afterwards.
      expect(Directory('${tmp.path}/r1').existsSync(), isFalse);
      expect(seen, contains('DEEPSEEK_API_KEY='));
      // Nothing of the operator's environment leaks in.
      for (final name in Platform.environment.keys) {
        if (const {'PATH', 'HOME', 'PWD', 'SHLVL', '_', 'OLDPWD'}.contains(name)) {
          continue;
        }
        expect(seen.split('\n').any((l) => l.startsWith('$name=')), isFalse,
            reason: name);
      }
      // And the output was scrubbed after the run.
      expect(seen, isNot(contains(_credA)));
    });
  });
}
