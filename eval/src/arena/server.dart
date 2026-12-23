// The community-runs server: sign in, submit teams and your own credentials,
// and the ARENA plays the games and hands them to the maintainer to publish.
//
// It is deliberately small. Reading the site needs no server at all (it is
// static); this exists only to start runs. Everything security-relevant about
// a request is decided by byok.dart — this file adds transport, sign-in, and
// the process boundary:
//
//  * The server plays every game itself. Records are never accepted from a
//    caller, because a record's teams and outcome cannot be verified.
//  * Credentials live in memory for the life of one run. They are passed to a
//    child process through an EXPLICIT environment that inherits nothing, are
//    never logged, and are scrubbed from the run's output before publishing —
//    providers have been known to echo a key back inside an error message.
//  * The hand-over step runs in a separate process that never sees them. It
//    does not publish: community-publish.yml checks the run and does that,
//    and this server has no write access to the arena's database of record.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:http/http.dart' as http;

import 'admin_runs.dart';
import 'byok.dart';
import 'key_check.dart';
import 'run_notices.dart';
import 'run_origin.dart';
import 'providers.dart';
import 'record_validation.dart';

/// Starts the games for an accepted plan. Must not return until they are
/// played and handed over (or have failed). Injected so tests need no processes.
/// [user] is who asked: it is stored privately beside the finished run.
typedef RunLauncher = Future<void> Function(
    String runId, ByokPlan plan, VerifiedUser user, RunIssue? issue);

class ArenaServer {
  final IdTokenVerifier verifier;
  final ByokPolicy policy;
  final RunLauncher launch;

  /// Opens the public issue that follows each run. Null: runs have none.
  final RunIssues? issues;

  /// Null: keys are not checked before a run.
  final KeyChecker? checkKeys;
  final RunRateLimiter limiter;

  /// The static site's origin — the only origin allowed to call this API.
  final String allowedOrigin;

  /// Public by nature (it is embedded in the sign-in button). Null disables
  /// community runs entirely.
  final String? googleClientId;
  final int boardsInSet;
  final int maxConcurrentRuns;

  final Duration bodyTimeout;

  final Map<String, Map<String, dynamic>> _runs = {};
  final _random = Random.secure();
  var _active = 0;
  var _seq = 0;

  ArenaServer({
    required this.verifier,
    required this.launch,
    this.issues,
    this.checkKeys,
    required this.allowedOrigin,
    required this.boardsInSet,
    this.policy = const ByokPolicy(),
    this.googleClientId,
    this.maxConcurrentRuns = 2,
    this.bodyTimeout = const Duration(seconds: 15),
    RunRateLimiter? limiter,
  }) : limiter = limiter ?? RunRateLimiter(policy.runsPerUserPerDay);

  bool get enabled => googleClientId != null && googleClientId!.isNotEmpty;

  Future<void> handle(HttpRequest req) async {
    final res = req.response;
    res.headers
      ..set('Access-Control-Allow-Origin', allowedOrigin)
      ..set('Vary', 'Origin')
      ..set('Access-Control-Allow-Headers', 'content-type')
      ..set('Access-Control-Allow-Methods', 'GET, POST, OPTIONS')
      ..set('Cache-Control', 'no-store')
      ..set('X-Content-Type-Options', 'nosniff');
    try {
      if (req.method == 'OPTIONS') return _send(res, 204, null);
      final path = req.uri.path;
      if (req.method == 'GET' && path == '/api/health') {
        return _send(res, 200, {'ok': true});
      }
      if (req.method == 'GET' && path == '/api/config') {
        return _send(res, 200, {
          'enabled': enabled,
          'activeRuns': _active,
          'runIssues': issues != null,
          'googleClientId': googleClientId,
          'evalSets': policy.allowedEvalSets.toList(),
          'boardsInSet': boardsInSet,
          'maxTeams': policy.maxTeams,
          'maxGames': policy.maxGames,
          'runsPerDay': policy.runsPerUserPerDay,
          'referenceTeam': policy.referenceTeam,
          'providers': [for (final p in kProviders) p.toJson()],
        });
      }
      // `await`, not a bare return: a rejection thrown inside must land in
      // the catch below, or the caller is left hanging with no response.
      if (req.method == 'POST' && path == '/api/runs') return await _start(req);
      if (req.method == 'GET' && path.startsWith('/api/runs/')) {
        final run = _runs[path.substring('/api/runs/'.length)];
        return run == null
            ? _send(res, 404, {'error': 'No such run.'})
            : _send(res, 200, run);
      }
      return _send(res, 404, {'error': 'Not found.'});
    } on ByokRejection catch (e) {
      return _send(res, 400, {'error': e.message});
    } catch (_) {
      // Never echo an internal error: it could carry part of a request.
      return _send(res, 500, {'error': 'Something went wrong.'});
    }
  }

  Future<void> _start(HttpRequest req) async {
    if (!enabled) {
      throw const ByokRejection('Community runs are not switched on yet.');
    }
    // A browser always sends Origin on a cross-site POST.
    if (req.headers.value('origin') != allowedOrigin) {
      return _send(req.response, 403, {'error': 'Wrong origin.'});
    }
    final body = await _readJson(req);
    final token = body['idToken'];
    // Google ID tokens are ~1–2 KB; the cap keeps junk out of the verify call.
    if (token is! String || token.isEmpty || token.length > 4096) {
      return _send(req.response, 401, {'error': 'Sign in first.'});
    }
    final VerifiedUser user;
    try {
      user = await verifier.verify(token);
    } on ByokRejection catch (e) {
      return _send(req.response, 401, {'error': e.message});
    }

    final teams = body['teams'], creds = body['credentials'];
    final opponents = body['opponents'] ?? const [];
    if (teams is! List || opponents is! List || creds is! Map) {
      throw const ByokRejection('Send "teams" (a list) and "credentials" (an object).');
    }
    final maxCost = body['maxCost'];
    if (maxCost is! num) {
      throw const ByokRejection('Send "maxCost": the most the run may cost.');
    }
    // Validate FIRST, so a refused request never uses up a user's allowance.
    final plan = planByokRun(
      ByokRequest(
        teams: [for (final t in teams) '$t'],
        opponents: [for (final t in opponents) '$t'],
        evalSet: '${body['evalSet'] ?? policy.allowedEvalSets.first}',
        boards: body['boards'] is int ? body['boards'] as int : 1,
        credentials: {for (final e in creds.entries) '${e.key}': '${e.value}'},
        maxCost: maxCost.toDouble(),
      ),
      policy,
      boardsInSet: boardsInSet,
    );
    if (_active >= maxConcurrentRuns) {
      return _send(req.response, 503,
          {'error': 'The arena is busy with other runs. Try again shortly.'});
    }
    limiter.admit(user.subject);
    // Before anything is awaited, so that two requests cannot share a place.
    _active++;
    final List<String> refused;
    try {
      refused = await checkKeys?.call(plan.credentials) ?? const [];
    } catch (_) {
      _active--;
      rethrow;
    }
    if (refused.isNotEmpty) {
      _active--;
      limiter.forgive(user.subject);
      final names = [for (final id in refused) providerById(id)?.name ?? id];
      throw ByokRejection('${names.join(' and ')} said the key is not valid. '
          'Nothing was played. Check it and start again.');
    }

    // The random part makes ids unguessable: run status needs no sign-in.
    final runId = 'c${DateTime.now().toUtc().millisecondsSinceEpoch.toRadixString(36)}'
        '${(++_seq).toRadixString(36)}'
        '${List.generate(8, (_) => _random.nextInt(36).toRadixString(36)).join()}';
    _evictOldRuns();
    _runs[runId] = {
      'runId': runId,
      'status': 'running',
      'startedAt': DateTime.now().toUtc().toIso8601String(),
      ...plan.describe(), // never contains a credential
    };
    final issue = await issues?.open(runId, plan);
    if (issue != null) _runs[runId]!['issueUrl'] = issue.url;
    // Not awaited: the caller polls /api/runs/<id>.
    unawaited(launch(runId, plan, user, issue).then((_) {
      _runs[runId]!['status'] = 'finished';
    }).catchError((Object _) {
      // The reason is deliberately not surfaced — it may quote a provider's
      // error, and providers have echoed credentials in those.
      _runs[runId]!['status'] = 'failed';
    }).whenComplete(() {
      _active--;
      _runs[runId]!['finishedAt'] = DateTime.now().toUtc().toIso8601String();
    }));
    return _send(req.response, 202, _runs[runId]);
  }

  /// Finished runs are forgotten after a day, so the map cannot grow forever.
  void _evictOldRuns() {
    final cutoff = DateTime.now().toUtc().subtract(const Duration(hours: 24));
    _runs.removeWhere((_, r) {
      final done = DateTime.tryParse('${r['finishedAt']}');
      return done != null && done.isBefore(cutoff);
    });
  }

  Future<Map<String, dynamic>> _readJson(HttpRequest req) async {
    const limit = 64 * 1024;
    final bytes = <int>[];
    // A trickled body must not hold a connection open indefinitely.
    await for (final chunk in req.timeout(bodyTimeout,
        onTimeout: (_) => throw const ByokRejection('Request timed out.'))) {
      bytes.addAll(chunk);
      if (bytes.length > limit) throw const ByokRejection('Request too large.');
    }
    try {
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {}
    throw const ByokRejection('The request body must be a JSON object.');
  }

  static Future<void> _send(HttpResponse res, int status, Object? body) async {
    res.statusCode = status;
    if (body != null) {
      res.headers.contentType = ContentType.json;
      res.write(jsonEncode(body));
    }
    await res.close();
  }
}

/// Verifies a Google Sign-In ID token with Google's tokeninfo endpoint and
/// checks it was issued for THIS site.
class GoogleIdTokenVerifier implements IdTokenVerifier {
  final String clientId;
  final http.Client _client;
  GoogleIdTokenVerifier(this.clientId, {http.Client? client})
      : _client = client ?? http.Client();

  @override
  Future<VerifiedUser> verify(String idToken) async {
    const refused = ByokRejection('That sign-in could not be verified.');
    final http.Response res;
    try {
      res = await _client
          .get(Uri.https('oauth2.googleapis.com', '/tokeninfo', {'id_token': idToken}))
          .timeout(const Duration(seconds: 10));
    } catch (_) {
      throw refused;
    }
    if (res.statusCode != 200) throw refused;
    final Object? claims;
    try {
      claims = jsonDecode(res.body);
    } catch (_) {
      throw refused;
    }
    if (claims is! Map) throw refused;
    final exp = int.tryParse('${claims['exp']}') ?? 0;
    final issuer = '${claims['iss']}';
    if (claims['aud'] != clientId || // a token minted for some OTHER site
        (issuer != 'accounts.google.com' && issuer != 'https://accounts.google.com') ||
        exp * 1000 < DateTime.now().millisecondsSinceEpoch ||
        '${claims['email_verified']}' != 'true' ||
        claims['sub'] is! String) {
      throw refused;
    }
    return VerifiedUser(subject: claims['sub'] as String, email: claims['email'] as String?);
  }
}

/// Replaces every occurrence of a credential in every file under [dir].
/// Returns how many files needed it. A provider can echo a key inside an error
/// message, and error messages are recorded in game traces — which are public.
///
/// JSON files are scrubbed STRUCTURALLY — decoded, string values replaced,
/// re-encoded — so a scrub can never change a file's structure, whatever the
/// credential looks like. (byok.dart also refuses credentials that could be
/// mistaken for record content; this is the second line of defence.)
int scrubCredentials(Directory dir, Iterable<String> credentials) {
  final secrets = credentials.where((c) => c.isNotEmpty).toList();
  var touched = 0;
  if (secrets.isEmpty || !dir.existsSync()) return 0;
  String clean(String text) {
    for (final s in secrets) {
      text = text.replaceAll(s, '[credential removed]');
    }
    return text;
  }

  Object? walk(Object? v) => switch (v) {
        String s => clean(s),
        List l => [for (final e in l) walk(e)],
        Map m => {for (final e in m.entries) e.key: walk(e.value)},
        _ => v,
      };
  for (final f in dir.listSync(recursive: true).whereType<File>()) {
    final original = f.readAsStringSync();
    var text = clean(original);
    if (text == original) continue;
    if (f.path.endsWith('.json')) {
      try {
        text = jsonEncode(walk(jsonDecode(original)));
      } catch (_) {
        // Not JSON after all: the plain replacement above stands.
      }
    }
    f.writeAsStringSync(text);
    touched++;
  }
  return touched;
}

/// Every game record under `<out>/games` must still be a valid record after
/// scrubbing, or NOTHING from the run is published. The site build skips a bad
/// record, so without this a run could be published minus chosen games.
/// It must also hold no self-hosted team: only the operator's own runs may
/// publish those.
void requireIntactRecords(Directory out) {
  final games = Directory('${out.path}/games');
  if (!games.existsSync()) throw StateError('run produced no games');
  for (final f in games.listSync().whereType<File>()) {
    if (!f.path.endsWith('.json')) continue;
    final Object? record;
    try {
      record = jsonDecode(f.readAsStringSync());
    } catch (_) {
      throw StateError('a game record is not valid JSON');
    }
    if (validateGameRecord(record) != null) {
      throw StateError('a game record failed validation');
    }
    // Self-hosted teams are the operator's alone, for now: a community run
    // can only name registry teams (byok.dart, rule 3) and is never given a
    // build manifest, so a self-hosted config in its output means something
    // upstream is broken. Publish nothing rather than rate it.
    final configs = (record as Map)['configs'];
    if (configs is Map &&
        configs.values.any((c) => c is Map && c['selfHosted'] == true)) {
      throw StateError('a community run produced a self-hosted team');
    }
  }
}

/// Plays a plan by running [runCommand] as a child process, then hands it over
/// with [publishCommand]. `{out}`, `{runId}`, `{teams}`, `{versus}`, `{set}`,
/// `{boards}`, `{maxCost}` and `{origin}` in the command templates are substituted.
///
/// Games of different runs play concurrently; PUBLISHES are serialized. The
/// publish step downloads what is published, rebuilds the index and uploads
/// it, so two at once would each drop the other's games from the index.
RunLauncher processLauncher({
  required List<String> runCommand,
  required List<String> publishCommand,
  required String workDir,
  Duration runDeadline = const Duration(hours: 3),
  bool validateRecords = true,
  Duration progressEvery = const Duration(minutes: 2),
}) {
  List<String> fill(List<String> cmd, Map<String, String> v) => [
        for (final part in cmd)
          v.entries.fold(part, (s, e) => s.replaceAll('{${e.key}}', e.value))
      ];
  Future<void> publishing = Future.value();
  return (runId, plan, user, issue) async {
    final requestedAt = DateTime.now().toUtc().toIso8601String();
    final out = Directory('$workDir/$runId');
    final vars = {
      'out': out.path,
      'runId': runId,
      'teams': plan.teamsArgument,
      'versus': plan.versusArgument,
      'set': plan.evalSet,
      'boards': '${plan.boards}',
      'maxCost': '${plan.maxCost ?? ''}',
      'origin': [RunOrigin.ownKeys, ?issue?.number].join(':'),
    };
    // Only numbers are taken from the unscrubbed file: see run_notices.dart.
    RunProgress? progress() => RunProgress.read('${out.path}/run.json');
    // One at a time, and none left over to overwrite the final count.
    var telling = Future<void>.value();
    final ticker = issue == null
        ? null
        : Timer.periodic(progressEvery, (_) {
            telling = telling.then((_) async {
              final p = progress();
              if (p != null) await issue.progress(p);
            });
          });
    try {
      final run = fill(runCommand, vars);
      // EXPLICIT environment, inheriting nothing: a stranger's run must never
      // be able to reach the operator's own credentials.
      final child = await Process.start(run.first, run.skip(1).toList(),
          environment: {
            'PATH': Platform.environment['PATH'] ?? '/usr/bin:/bin',
            'HOME': workDir,
            ...plan.jobEnvironment,
          },
          includeParentEnvironment: false);
      // Output is discarded, never logged: it can quote a credential.
      unawaited(child.stdout.drain<void>());
      unawaited(child.stderr.drain<void>());
      final exitCode = await child.exitCode.timeout(runDeadline, onTimeout: () {
        child.kill(ProcessSignal.sigkill);
        return -1;
      });
      // Scrub FIRST, before anything else can go wrong with the output.
      scrubCredentials(out, plan.jobEnvironment.values);
      // arena_run exits 1 when some games failed but others finished; publish
      // what there is. Anything else means nothing usable was produced.
      if (exitCode != 0 && exitCode != 1) {
        throw StateError('run exited $exitCode');
      }
      if (validateRecords) requireIntactRecords(out);

      // Who asked, for the maintainer's eyes only. It goes to the private
      // container with the games and never into a game record, which is public.
      File('${out.path}/request.json')
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(jsonEncode({
          'schema': kRequestSchema,
          'runId': runId,
          'requestedAt': requestedAt,
          'issue': ?issue?.number,
          'requester': {'email': ?user.email, 'subject': user.subject},
          ...plan.describe(),
        }));

      final turn = publishing.then((_) async {
        final publish = fill(publishCommand, vars);
        final published =
            await Process.run(publish.first, publish.skip(1).toList());
        if (published.exitCode != 0) throw StateError('publish failed');
      });
      publishing = turn.catchError((Object _) {}); // one failure must not block the queue
      await turn;
      ticker?.cancel();
      await telling;
      await issue?.finished(progress());
    } catch (_) {
      ticker?.cancel();
      await telling;
      await issue?.failed();
      rethrow;
    } finally {
      // The records of record are the published ones; nothing a provider may
      // have echoed should outlive the run on this disk.
      if (out.existsSync()) out.deleteSync(recursive: true);
    }
  };
}
