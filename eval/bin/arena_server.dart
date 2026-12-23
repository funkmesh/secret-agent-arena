// Entry point for the community-runs server (see ../src/arena/server.dart).
//
// Configuration, all from the environment:
//   PORT                   listen port (default 8080)
//   ARENA_SITE_ORIGIN      the static site's origin — the only allowed caller
//   GITHUB_CLIENT_ID       the OAuth app visitors sign in with, and its secret;
//   GITHUB_CLIENT_SECRET   either unset = runs switched off
//   ARENA_STORAGE_ACCOUNT  where submit.sh leaves finished runs for review
//   ARENA_GITHUB_TOKEN     opens and updates each run's public issue; needs write
//                          access to this repository's issues ONLY. Unset: runs
//                          have no issue
//   ARENA_GITHUB_REPO      default funkmesh/secret-agent-arena
//   ARENA_RUN_CMD          how to invoke arena_run   (default: dart run …)
//   ARENA_WORK_DIR         scratch space for run output (default: system temp)

import 'dart:io';

import '../src/arena/byok.dart';
import '../src/arena/eval_sets.dart';
import '../src/arena/github_sign_in.dart';
import '../src/arena/key_check.dart';
import '../src/arena/run_notices.dart';
import '../src/arena/server.dart';

Future<void> main() async {
  final env = Platform.environment;
  // An Origin header never ends in "/", so a trailing one here would make
  // every request look cross-origin.
  final origin = env['ARENA_SITE_ORIGIN']?.replaceFirst(RegExp(r'/+$'), '');
  if (origin == null || origin.isEmpty) {
    stderr.writeln('ARENA_SITE_ORIGIN must be set.');
    exit(2);
  }
  final clientId = env['GITHUB_CLIENT_ID'] ?? '';
  final clientSecret = env['GITHUB_CLIENT_SECRET'] ?? '';
  final githubToken = env['ARENA_GITHUB_TOKEN'] ?? '';
  final runCmd = (env['ARENA_RUN_CMD'] ?? 'dart run eval/bin/arena_run.dart')
      .split(' ')
      .where((s) => s.isNotEmpty)
      .toList();
  final workDir = env['ARENA_WORK_DIR'] ??
      Directory.systemTemp.createTempSync('arena-runs').path;

  final server = ArenaServer(
    signIn: clientId.isEmpty || clientSecret.isEmpty
        ? null
        : GitHubSignIn(
            clientId: clientId, clientSecret: clientSecret, redirectUri: '$origin/'),
    githubClientId: clientId,
    checkKeys: httpKeyChecker(),
    issues: githubToken.isEmpty
        ? null
        : RunIssues(
            repository: env['ARENA_GITHUB_REPO'] ?? 'funkmesh/secret-agent-arena',
            token: githubToken),
    allowedOrigin: origin,
    boardsInSet: loadEvalSet(const ByokPolicy().allowedEvalSets.single).boards.length,
    launch: processLauncher(
      workDir: workDir,
      runCommand: [
        ...runCmd,
        '--set', '{set}', '--max-boards', '{boards}', '--teams', '{teams}',
        '--versus', '{versus}', '--max-cost', '{maxCost}', '--origin', '{origin}',
        '--concurrency', '4', '--run-id', '{runId}', '--out', '{out}',
      ],
      publishCommand: ['bash', 'arena/submit.sh', '{out}', '{runId}'],
    ),
  );

  final http = await HttpServer.bind(
      InternetAddress.anyIPv4, int.parse(env['PORT'] ?? '8080'));
  stdout.writeln('Arena server on :${http.port} for $origin — community runs '
      '${server.enabled ? 'ON' : 'OFF (no GitHub OAuth app)'}');
  await for (final req in http) {
    server.handle(req); // each request handles its own errors
  }
}
