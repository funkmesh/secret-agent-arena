// arena/deploy.sh is the only path to the public site, and it must stay
// ADDITIVE and FAIL-CLOSED: it rebuilds from everything already published plus
// the new records, and it stops rather than publish a site that has lost some.
//
// The real script runs here against a stand-in for the Azure CLI that serves a
// directory as the `$web` container. Nothing leaves the machine.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../eval/src/arena/arena_runner.dart';
import '../eval/src/arena/bots.dart';
import '../eval/src/arena/eval_sets.dart';
import '../eval/src/arena/harness.dart';
import '../eval/src/arena/position_bank.dart';

const _fakeAz = r'''#!/usr/bin/env bash
# A stand-in for `az`: FAKE_AZ_STORE is the $web container.
set -euo pipefail
store="${FAKE_AZ_STORE:?}"
args=("$@")
get() {
  for ((i = 0; i < ${#args[@]}; i++)); do
    if [[ "${args[$i]}" == "$1" ]]; then echo "${args[$((i + 1))]}"; return; fi
  done
  echo ""
}
case "$1 $2 ${3:-}" in
  "storage blob list")
    prefix=$(get --prefix)
    n=$({ find "$store/$prefix" -name '*.json' 2>/dev/null || true; } | wc -l | tr -d ' ')
    # Simulate a listing that names a blob the download then does not deliver.
    if [[ "${FAKE_AZ_OVERCOUNT:-}" == "$prefix" ]]; then n=$((n + 1)); fi
    echo "$n" ;;
  "storage container exists")
    [[ "${FAKE_AZ_NO_COMMUNITY:-}" == "fail" ]] && exit 1
    [[ -d "$store.community" ]] && echo true || echo false ;;
  "storage blob download-batch")
    dest=$(get --destination)
    if [[ "$(get --source)" == "community-pending" ]]; then
      name=$(basename "$(get --pattern)")
      (cd "$store.community" && find . -name "$name" | while read -r f; do
        mkdir -p "$dest/$(dirname "$f")" && cp "$f" "$dest/$f"
      done)
      exit 0
    fi
    dir=$(dirname "$(get --pattern)")
    mkdir -p "$dest/$dir"
    cp "$store/$dir"/*.json "$dest/$dir/" ;;
  "storage blob upload-batch")
    mkdir -p "$store.uploaded"
    cp -R "$(get --source)/." "$store.uploaded/" ;;
  "storage account show")
    echo "https://fake.example/" ;;
  "staticwebapp secrets list")
    echo "fake-swa-token" ;;
  "staticwebapp show "*)
    echo "fake-swa.example" ;;
  *)
    echo "fake az: unexpected call: $*" >&2
    exit 9 ;;
esac
''';

// A stand-in for `curl`, asking the deployed app as a stranger would. With
// FAKE_LEAK set, that path is served without a sign-in.
const _fakeCurl = r'''#!/usr/bin/env bash
url="${@: -1}"
echo "$url" >> "${FAKE_SWA_OUT:?}.asked"
if [[ -n "${FAKE_LEAK:-}" && "$url" == *"/$FAKE_LEAK" ]]; then cat "$FAKE_SWA_OUT/admin/runs.json"; fi
exit 0
''';

// A stand-in for `npx @azure/static-web-apps-cli deploy DIR`: copies DIR to
// FAKE_SWA_OUT and notes whether storage had already been written.
const _fakeNpx = r'''#!/usr/bin/env bash
set -euo pipefail
for a in "$@"; do
  if [[ -d "$a" ]]; then
    [[ -d "${FAKE_AZ_STORE:?}.uploaded" ]] && touch "${FAKE_SWA_OUT:?}.storage-first"
    # A deployment replaces the whole app.
    rm -rf "$FAKE_SWA_OUT" && mkdir -p "$FAKE_SWA_OUT" && cp -R "$a/." "$FAKE_SWA_OUT/"
    exit 0
  fi
done
echo "fake npx: no directory given: $*" >&2
exit 9
''';

Future<Map<String, dynamic>> _game(String id, int seed) async {
  ArenaSide side(String name, int s) {
    final bot = BotProvider(accuracy: botAccuracy(name)!, seed: s);
    return ArenaSide(
        teamId: name,
        spymaster: ArenaActor(configId: name, provider: bot, maxTokens: 1000),
        operative: ArenaActor(configId: name, provider: bot, maxTokens: 1000));
  }

  final r = await playArenaGame(
    harness: kHarnessV1,
    gameId: id,
    evalSetId: 'small-v1',
    board: loadEvalSet('small-v1').boards.first,
    red: side('bot:careful', seed),
    blue: side('bot:random', seed + 9),
    runId: 'run-$id',
  );
  return jsonDecode(jsonEncode(r.toJson())) as Map<String, dynamic>;
}

/// The commit CI says it is publishing.
final _commit = 'c0' * 20;

Map<String, dynamic> _positionRun(String id) => {
      'schema': kPositionRunSchema,
      'runId': id,
      'startedAt': '2026-11-29T10:00:00.000Z',
      'bank': {'id': 'bank-v1', 'sha256': 'abc', 'positions': 3, 'of': 200},
      'harness': {'id': 'arena-v2', 'fingerprint': kHarnessV2.fingerprint()},
      'config': {'id': 'C-$id', 'label': 'Config $id', 'ranked': true},
      'panel': [
        {'id': 'P', 'label': 'Panel', 'ranked': true}
      ],
      'summary': {
        'positions': 3, 'clues': 3, 'noClue': 0, 'probes': 3,
        'askedPerClue': 2.0, 'foundPerClue': 1.5, 'netPerClue': 1.4,
        'deliveredInFull': 0.6, 'targetsFound': 0.7, 'badTurnRate': 0.1, 'assassinRate': 0.0,
      },
      'results': const [],
    };

void main() {
  late Directory tmp;
  late String store, incoming;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('deploy_');
    store = '${tmp.path}/web';
    incoming = '${tmp.path}/incoming';
    File('${tmp.path}/bin/az')
      ..createSync(recursive: true)
      ..writeAsStringSync(_fakeAz);
    File('${tmp.path}/bin/npx').writeAsStringSync(_fakeNpx);
    File('${tmp.path}/bin/curl').writeAsStringSync(_fakeCurl);
    Process.runSync('chmod', ['+x', for (final f in ['az', 'npx', 'curl']) '${tmp.path}/bin/$f']);
    void put(String path, Object json) => File(path)
      ..createSync(recursive: true)
      ..writeAsStringSync(jsonEncode(json));
    // Already public: one game and one position run.
    put('$store/data/traces/old-game.json', await _game('old-game', 1));
    put('$store/data/positions/old-run.json', _positionRun('old-run'));
    // The new run's artifact: one game and one position run.
    put('$incoming/arena/games/new-game.json', await _game('new-game', 2));
    put('$incoming/positions/new-run.json', _positionRun('new-run'));
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  ProcessResult deploy(
          {String? overcount, String swa = '', String withdraw = '', String restore = '', String leak = '', String community = ''}) => Process.runSync(
        'bash',
        ['arena/deploy.sh', incoming, 'A notice'],
        environment: {
          'PATH': '${tmp.path}/bin:${Platform.environment['PATH']}',
          'ARENA_STORAGE_ACCOUNT': 'fakeaccount',
          'ARENA_BUILD_DIR': '${tmp.path}/build/arena',
          'ARENA_PUBLISHED_DIR': '${tmp.path}/build/published',
          'FAKE_AZ_STORE': store,
          'FAKE_AZ_OVERCOUNT': ?overcount,
          'FAKE_LEAK': leak,
          'FAKE_AZ_NO_COMMUNITY': community,
          'ARENA_WITHDRAW': withdraw,
          'ARENA_RESTORE': restore,
          'ARENA_WITHDRAW_REASON': 'Testing',
          // Never a real Static Web App, whatever the caller's shell has set:
          // `npx` and `az` are the stand-ins above.
          'ARENA_SWA_NAME': swa,
          'ARENA_TRACE_BASE': '',
          'FAKE_SWA_OUT': '${tmp.path}/swa',
          'GITHUB_SHA': _commit,
        },
      );

  test('a publish keeps everything already public and adds the new records', () {
    final r = deploy();
    expect(r.exitCode, 0, reason: '${r.stdout}\n${r.stderr}');
    final up = '$store.uploaded';
    final index = jsonDecode(File('$up/data/index.json').readAsStringSync()) as Map;
    expect(index['notice'], 'A notice');
    expect((index['totals'] as Map)['games'], 2);
    final versions = (index['versions'] as List).cast<Map>();
    final v1Games = (versions.firstWhere((v) => v['id'] == 'v1')['games'] as List)
        .map((g) => (g as Map)['gameId'])
        .toSet();
    expect(v1Games, {'old-game', 'new-game'});
    final runs = (versions.firstWhere((v) => v['id'] == 'v2')['positions'] as List)
        .map((p) => (p as Map)['runId'])
        .toSet();
    expect(runs, {'old-run', 'new-run'});

    // Traces already on the site are not uploaded again; summaries always are.
    expect(File('$up/data/traces/new-game.json').existsSync(), isTrue);
    expect(File('$up/data/traces/old-game.json').existsSync(), isFalse);
    expect(File('$up/data/games/old-game.json').existsSync(), isTrue);
    expect(File('$up/data/positions/old-run.json').existsSync(), isTrue);
    expect(File('$up/data/positions/new-run.json').existsSync(), isTrue);
    expect(File('$up/index.html').existsSync(), isTrue);
  }, timeout: const Timeout(Duration(minutes: 4)));

  test('games that cannot all be fetched stop the publish', () {
    final r = deploy(overcount: 'data/traces/');
    expect(r.exitCode, 1);
    expect(r.stderr, contains('2 record(s) are published but only 1 were fetched'));
    expect(Directory('$store.uploaded').existsSync(), isFalse);
  }, timeout: const Timeout(Duration(minutes: 4)));

  test('position runs that cannot all be fetched stop the publish', () {
    final r = deploy(overcount: 'data/positions/');
    expect(r.exitCode, 1);
    expect(r.stderr, contains('2 position run(s) are published but only 1 were fetched'));
    expect(Directory('$store.uploaded').existsSync(), isFalse);
  }, timeout: const Timeout(Duration(minutes: 4)));

  test('without a Static Web App, traces load from the same site', () {
    final r = deploy();
    expect(r.exitCode, 0, reason: '${r.stdout}\n${r.stderr}');
    final index = jsonDecode(File('$store.uploaded/data/index.json').readAsStringSync()) as Map;
    expect(index.containsKey('traceBase'), isFalse);
    expect(File('$store.uploaded/index.html').readAsStringSync(), isNot(contains('fake.example')));
  }, timeout: const Timeout(Duration(minutes: 4)));

  test('with a Static Web App, traces stay in storage and load from there', () {
    final r = deploy(swa: 'fake-swa');
    expect(r.exitCode, 0, reason: '${r.stdout}\n${r.stderr}');
    final swaOut = '${tmp.path}/swa';
    // Storage is written before the app, which then lists only games whose
    // traces are already there.
    expect(File('$swaOut.storage-first').existsSync(), isTrue);
    expect(File('$store.uploaded/data/traces/new-game.json').existsSync(), isTrue);
    // The app gets no traces at all, but keeps the index and the summaries.
    expect(Directory('$swaOut/data/traces').existsSync(), isFalse);
    expect(File('$swaOut/data/games/old-game.json').existsSync(), isTrue);
    expect(File('$swaOut/data/games/new-game.json').existsSync(), isTrue);
    // Both copies of the page fetch traces from the storage endpoint, and
    // their CSP allows exactly that origin.
    for (final dir in [swaOut, '$store.uploaded']) {
      final index = jsonDecode(File('$dir/data/index.json').readAsStringSync()) as Map;
      expect(index['traceBase'], 'https://fake.example/data/traces/');
      expect(index['builtFrom'], _commit);
      expect(File('$dir/index.html').readAsStringSync(),
          contains("connect-src 'self' https://fake.example https://openrouter.ai;"));
    }
  }, timeout: const Timeout(Duration(minutes: 4)));

  Map<String, dynamic> readJson(String path) =>
      jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;
  Set<Object?> v1Games(Map index) =>
      ((index['versions'] as List).cast<Map>().firstWhere((v) => v['id'] == 'v1')['games']
              as List)
          .map((g) => (g as Map)['gameId'])
          .toSet();

  test('a withdrawn run leaves the results, stays in storage, and can be restored', () {
    final up = '$store.uploaded';
    var r = deploy(withdraw: 'run-old-game,old-run');
    expect(r.exitCode, 0, reason: '${r.stdout}\n${r.stderr}');
    var index = readJson('$up/data/index.json');
    expect(v1Games(index), {'new-game'});
    final v2 = (index['versions'] as List).cast<Map>().firstWhere((v) => v['id'] == 'v2');
    expect((v2['positions'] as List).map((p) => (p as Map)['runId']), ['new-run']);
    final gone = (index['withdrawn'] as List).cast<Map>();
    expect(gone.map((w) => w['runId']), ['old-run', 'run-old-game']);
    expect(gone.last['gameIds'], ['old-game']);
    expect(gone.last['reason'], 'Testing');
    // The record itself is untouched.
    expect(File('$store/data/traces/old-game.json').existsSync(), isTrue);

    // The next publish, told nothing, still leaves it out.
    File('$up/data/withdrawn.json').copySync('$store/data/withdrawn.json');
    r = deploy();
    expect(r.exitCode, 0, reason: '${r.stdout}\n${r.stderr}');
    expect(v1Games(readJson('$up/data/index.json')), {'new-game'});

    r = deploy(restore: 'run-old-game,old-run');
    expect(r.exitCode, 0, reason: '${r.stdout}\n${r.stderr}');
    index = readJson('$up/data/index.json');
    expect(v1Games(index), {'old-game', 'new-game'});
    expect(index.containsKey('withdrawn'), isFalse);
  }, timeout: const Timeout(Duration(minutes: 6)));

  test('a mistyped run id, or a list that cannot be fetched, stops the publish', () {
    var r = deploy(withdraw: 'run-old-gme');
    expect(r.exitCode, isNot(0));
    expect(r.stderr, contains('No published run is called run-old-gme'));
    r = deploy(restore: 'run-old-game');
    expect(r.exitCode, isNot(0));
    r = deploy(overcount: 'data/withdrawn.json');
    expect(r.exitCode, 1);
    expect(r.stderr, contains('withdrawn-runs list failed'));
    expect(Directory('$store.uploaded').existsSync(), isFalse);
  }, timeout: const Timeout(Duration(minutes: 6)));

  group('the admin page', () {
    const login = 'some-visitor';
    void put(String path, Object json) => File('$store.community/$path')
      ..createSync(recursive: true)
      ..writeAsStringSync(jsonEncode(json));
    setUp(() {
      put('cabc/request.json', {
        'schema': 'saa.request.v1', 'runId': 'cabc', 'requestedAt': '2026-12-22T10:00:00.000Z',
        'requester': {'login': login, 'subject': 'github:1'}, 'games': 20, 'maxCost': 15, 'teams': ['X', 'Y'],
      });
      put('cabc/state.json', {'state': 'held', 'at': '2026-12-22T12:00:00.000Z', 'why': 'a refused clue'});
    });
    bool mentions(String dir) => Directory(dir)
        .listSync(recursive: true)
        .whereType<File>()
        .any((f) => latin1.decode(f.readAsBytesSync()).contains(login));

    test('goes only to the protected app: not to storage, not to the log', () {
      final r = deploy(swa: 'fake-swa');
      expect(r.exitCode, 0, reason: '${r.stdout}\n${r.stderr}');
      final admin = readJson('${tmp.path}/swa/admin/runs.json');
      final rows = {for (final x in (admin['runs'] as List).cast<Map>()) x['runId']: x};
      expect(rows.keys, containsAll(['cabc', 'run-old-game', 'run-new-game', 'old-run', 'new-run']));
      expect((rows['cabc']!['requester'] as Map)['login'], login);
      expect(rows['cabc']!['state'], 'held');
      expect(rows['run-old-game']!['state'], 'published');

      expect(mentions('$store.uploaded'), isFalse);
      expect(Directory('$store.uploaded/admin').existsSync(), isFalse);
      expect('${r.stdout}${r.stderr}', isNot(contains(login)));
      // And it was tried from outside.
      expect(File('${tmp.path}/swa.asked').readAsLinesSync(),
          containsAll(['https://fake-swa.example/admin/runs.json', 'https://fake-swa.example/Admin/runs.json']));
    }, timeout: const Timeout(Duration(minutes: 4)));

    test('somebody without the role is told so, on a page that exists', () {
      final config = jsonDecode(File('arena/web/staticwebapp.config.json').readAsStringSync()) as Map;
      final page = ((config['responseOverrides'] as Map)['403'] as Map)['rewrite'] as String;
      expect(File('arena/web$page').readAsStringSync(), contains('no access'));
    });

    test('no other site can show a page in a frame', () {
      final config = jsonDecode(File('arena/web/staticwebapp.config.json').readAsStringSync()) as Map;
      final headers = config['globalHeaders'] as Map;
      expect(headers['X-Frame-Options'], 'DENY');
      // A meta tag cannot set frame-ancestors, so it has to be a header.
      expect(headers['Content-Security-Policy'], "frame-ancestors 'none'");
    });

    test('is taken down when a stranger can read it', () {
      final r = deploy(swa: 'fake-swa', leak: 'Admin/runs.json');
      expect(r.exitCode, 1);
      expect(r.stderr, contains('Taking it down'));
      expect(Directory('${tmp.path}/swa/admin').existsSync(), isFalse);
      expect(File('${tmp.path}/swa/data/index.json').existsSync(), isTrue, reason: 'the site stays up');
    }, timeout: const Timeout(Duration(minutes: 4)));

    test('requesters that cannot be fetched stop the publish', () {
      final r = deploy(swa: 'fake-swa', community: 'fail');
      expect(r.exitCode, 1);
      expect(Directory('$store.uploaded').existsSync(), isFalse);
    }, timeout: const Timeout(Duration(minutes: 4)));
  });
}
