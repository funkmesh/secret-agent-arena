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
    n=$(find "$store/$prefix" -name '*.json' 2>/dev/null | wc -l | tr -d ' ')
    # Simulate a listing that names a blob the download then does not deliver.
    if [[ "${FAKE_AZ_OVERCOUNT:-}" == "$prefix" ]]; then n=$((n + 1)); fi
    echo "$n" ;;
  "storage blob download-batch")
    dest=$(get --destination)
    dir=$(dirname "$(get --pattern)")
    mkdir -p "$dest/$dir"
    cp "$store/$dir"/*.json "$dest/$dir/" ;;
  "storage blob upload-batch")
    mkdir -p "$store.uploaded"
    cp -R "$(get --source)/." "$store.uploaded/" ;;
  "storage account show")
    echo "https://fake.example/" ;;
  *)
    echo "fake az: unexpected call: $*" >&2
    exit 9 ;;
esac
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
    Process.runSync('chmod', ['+x', '${tmp.path}/bin/az']);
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

  ProcessResult deploy({String? overcount}) => Process.runSync(
        'bash',
        ['arena/deploy.sh', incoming, 'A notice'],
        environment: {
          'PATH': '${tmp.path}/bin:${Platform.environment['PATH']}',
          'ARENA_STORAGE_ACCOUNT': 'fakeaccount',
          'ARENA_BUILD_DIR': '${tmp.path}/build/arena',
          'ARENA_PUBLISHED_DIR': '${tmp.path}/build/published',
          'FAKE_AZ_STORE': store,
          'FAKE_AZ_OVERCOUNT': ?overcount,
          // Never a real Static Web App, whatever the caller's shell has set.
          'ARENA_SWA_NAME': '',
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
}
