// arena_run picks the harness from the eval set's arena version, and
// --harness overrides it for smoke runs. Run as a process: it is the wiring
// that is under test.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../eval/src/arena/harness.dart';
import '../eval/src/arena/record_validation.dart';

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('arena_run_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  ProcessResult run(List<String> args) => Process.runSync(
      'dart', ['run', 'eval/bin/arena_run.dart', ...args, '--out', '${tmp.path}/out']);

  List<Map<String, dynamic>> games() => [
        for (final f in Directory('${tmp.path}/out/games').listSync().whereType<File>())
          jsonDecode(f.readAsStringSync()) as Map<String, dynamic>
      ];

  test('a v1 set plays under harness v1', () {
    final r = run(['--set', 'small-v1', '--teams', 'bot:careful,bot:random', '--max-boards', '1']);
    expect(r.exitCode, 0, reason: '${r.stderr}');
    for (final g in games()) {
      expect((g['harness'] as Map)['fingerprint'], kHarnessV1.fingerprint());
      expect(validateGameRecord(g), isNull);
    }
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('--harness arena-v2 plays one card at a time and says it is unrated', () {
    final r = run([
      '--set', 'small-v1', '--harness', 'arena-v2',
      '--teams', 'bot:careful,bot:p50', '--max-boards', '1',
    ]);
    expect(r.exitCode, 0, reason: '${r.stderr}');
    expect(r.stdout, contains('never rated'));
    final all = games();
    expect(all.length, 2);
    for (final g in all) {
      expect((g['harness'] as Map)['fingerprint'], kHarnessV2.fingerprint());
      expect(validateGameRecord(g), isNull);
      final events = (g['events'] as List).cast<Map>();
      expect(events.where((e) => e['role'] == 'spymaster').every((e) => e['targets'] is List),
          isTrue);
      expect(events.where((e) => e['role'] == 'operative').every((e) => e['stop'] is String),
          isTrue);
    }
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('an unknown harness is refused before anything is played', () {
    final r = run(['--set', 'small-v1', '--harness', 'arena-v9', '--teams', 'bot:careful,bot:random']);
    expect(r.exitCode, 2);
    expect(r.stderr, contains('unknown harness "arena-v9"'));
    expect(Directory('${tmp.path}/out').existsSync(), isFalse);
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('--role-grid plays every spymaster × operative pairing against --versus', () {
    final r = run([
      '--set', 'small-v1', '--role-grid', 'bot:careful,bot:p50',
      '--versus', 'bot:random', '--max-boards', '1',
    ]);
    expect(r.exitCode, 0, reason: '${r.stderr}');
    final all = games();
    // 4 pairings (2 same-model, 2 mixed) × 1 board × both colours.
    expect(all.length, 8);
    final teams = {
      for (final g in all)
        for (final side in ['red', 'blue']) (g[side] as Map)['teamId'] as String
    };
    expect(teams.where((t) => t.contains('+')).length, 2);
    expect(teams.length, 5);
  }, timeout: const Timeout(Duration(minutes: 3)));
}
