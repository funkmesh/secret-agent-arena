// The position bank: clue quality on frozen mid-game positions.
// See src/arena/position_bank.dart for what it measures and what it does not.
//
// Freeze a bank from recorded games (no model is called):
//
//   dart run eval/bin/position_bank.dart extract --records DIR[,DIR] \
//       --id bank-v1 --count 200
//
// Run a config over a bank, with a fixed panel doing the guessing:
//
//   ANTHROPIC_API_KEY=... dart run eval/bin/position_bank.dart run \
//       --bank bank-v1 --config opus5-high --panel opus55-high,haiku-high \
//       --out eval/results/positions
//
// extract flags:
//   --records DIR,DIR   Directories searched for game records. Required.
//   --id ID             Id of the NEW bank (e.g. bank-v1). Required. A bank
//                       that is already pinned is never rewritten.
//   --count N           Positions to freeze. Required.
//   --seed N            Selection seed (default 20261129).
//   --out DIR           Where the bank and MANIFEST.json go (default
//                       eval/positions).
//
// run flags:
//   --bank ID           Bank to play. Required.
//   --bank-dir DIR      Where banks live (default eval/positions).
//   --config NAME       The clue-giver under test. Required. Same names as
//                       arena_run (config ids, provider:model@effort, bot:…).
//   --panel a,b         The operatives that guess every clue. Required. Runs
//                       are comparable only with the same panel.
//   --max-positions N   Only the first N positions (a cheaper, partial run —
//                       comparable only with runs over the same N).
//   --concurrency N     Positions in parallel (default 4).
//   --harness ID        Harness to play under (default arena-v2).
//   --out DIR           Output directory. Required. The run is written to
//                       DIR/positions/<runId>.json.
//   --run-id ID         Override the generated run id.
//
// Exit codes: 0 done · 2 usage · 3 a key is missing · 4 a provider failed
// (nothing written).

import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../src/arena/game_record.dart';
import '../src/arena/harness.dart';
import '../src/arena/position_bank.dart';
import '../src/arena/provider_factory.dart';
import '../src/arena/record_validation.dart';
import '../src/arena/teams.dart';
import '../src/arena/turn_probe.dart';
import '../src/eval_config.dart';

Never _usage(String message) {
  stderr.writeln('position_bank: $message\nSee the header of '
      'eval/bin/position_bank.dart for usage.');
  exit(2);
}

Map<String, String> _parse(List<String> args, Set<String> flags) {
  final opts = <String, String>{};
  for (var i = 0; i < args.length; i++) {
    final a = args[i];
    if (!a.startsWith('--')) _usage('unexpected argument "$a".');
    final key = a.substring(2);
    if (!flags.contains(key)) _usage('unknown flag --$key.');
    if (i + 1 >= args.length || args[i + 1].startsWith('--')) {
      _usage('--$key needs a value.');
    }
    opts[key] = args[++i];
  }
  return opts;
}

int _number(Map<String, String> opts, String flag, {int? fallback}) {
  final raw = opts[flag];
  if (raw == null) return fallback ?? _usage('--$flag is required.');
  final n = int.tryParse(raw);
  if (n == null || n < 1) _usage('--$flag must be a whole number of at least 1 (got "$raw").');
  return n;
}

Map<String, dynamic> _manifest(String dir) {
  final f = File('$dir/MANIFEST.json');
  return f.existsSync()
      ? jsonDecode(f.readAsStringSync()) as Map<String, dynamic>
      : <String, dynamic>{};
}

const _pretty = JsonEncoder.withIndent('  ');

Future<void> main(List<String> args) async {
  if (args.isEmpty || args.first == '--help') {
    stdout.writeln(File('eval/bin/position_bank.dart')
        .readAsLinesSync()
        .takeWhile((l) => l.startsWith('//'))
        .map((l) => l.length > 3 ? l.substring(3) : '')
        .join('\n'));
    exit(args.isEmpty ? 2 : 0);
  }
  switch (args.first) {
    case 'extract':
      _extract(_parse(args.sublist(1), {'records', 'id', 'count', 'seed', 'out'}));
    case 'run':
      await _run(_parse(args.sublist(1), {
        'bank', 'bank-dir', 'config', 'panel', 'max-positions', 'concurrency', 'harness', 'out', 'run-id',
      }));
    default:
      _usage('unknown command "${args.first}" (extract | run).');
  }
}

void _extract(Map<String, String> opts) {
  final id = opts['id'] ?? _usage('--id is required.');
  if (!kSafeId.hasMatch(id)) _usage('--id must match ${kSafeId.pattern}.');
  final count = _number(opts, 'count');
  final seed = int.tryParse(opts['seed'] ?? '20261129') ?? _usage('--seed must be a number.');
  final outDir = opts['out'] ?? kPositionsDir;
  final manifest = _manifest(outDir);
  if (manifest.containsKey(id) || File('$outDir/$id.json').existsSync()) {
    _usage('$id already exists in $outDir. A bank is frozen: choose a new id.');
  }

  final records = <Map<String, dynamic>>[];
  final seen = <String>{};
  for (final dir in (opts['records'] ?? _usage('--records is required.')).split(',')) {
    final d = Directory(dir.trim());
    if (!d.existsSync()) _usage('no such records directory: $dir');
    final files = d.listSync(recursive: true).whereType<File>().toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    for (final f in files) {
      if (!f.path.endsWith('.json')) continue;
      Object? decoded;
      try {
        decoded = jsonDecode(f.readAsStringSync());
      } catch (_) {
        continue;
      }
      if (decoded is! Map<String, dynamic> || decoded['schema'] != kGameRecordSchema) continue;
      if (validateGameRecord(decoded) != null) continue;
      if (seen.add(decoded['gameId'] as String)) {
        // Only what a position needs; a full trace is ~100 KB.
        records.add({
          for (final k in ['gameId', 'boardId', 'startingTeam', 'outcome', 'board']) k: decoded[k],
          'events': [
            for (final e in (decoded['events'] as List).cast<Map>())
              {for (final k in ['turn', 'team', 'role', 'ok', 'clue', 'guesses', 'stop']) k: e[k]}
          ],
        });
      }
    }
  }
  final positions = extractBank(records, count: count, seed: seed);
  if (positions.length < count) {
    stderr.writeln('Only ${positions.length} distinct positions could be drawn '
        'from ${records.length} games ($count asked). Nothing written.');
    exit(1);
  }
  final bank = PositionBank(
    id: id,
    description: '$count mid-game positions drawn from ${records.length} recorded '
        'arena games, spread over boards and over how many agents the side to '
        'move still has to find.',
    positions: positions,
  );
  Directory(outDir).createSync(recursive: true);
  File('$outDir/$id.json')
      .writeAsStringSync('${const JsonEncoder.withIndent(' ').convert(bank.toJson())}\n');
  manifest[id] = {
    'positions': positions.length,
    'sha256': bank.contentHash,
    'extractedFrom': {'games': records.length, 'seed': seed},
  };
  File('$outDir/MANIFEST.json').writeAsStringSync('${_pretty.convert(manifest)}\n');
  final boards = <String, int>{};
  for (final p in positions) {
    boards[p.boardId] = (boards[p.boardId] ?? 0) + 1;
  }
  stdout.writeln('Wrote $outDir/$id.json: ${positions.length} positions from '
      '${records.length} games, pinned ${bank.contentHash}\n'
      '  per board: ${(boards.keys.toList()..sort()).map((b) => '$b ${boards[b]}').join(', ')}');
}

Future<void> _run(Map<String, String> opts) async {
  final bankId = opts['bank'] ?? _usage('--bank is required.');
  final outDir = opts['out'] ?? _usage('--out is required.');
  final bankDir = opts['bank-dir'] ?? kPositionsDir;
  final bankFile = File('$bankDir/$bankId.json');
  if (!bankFile.existsSync()) _usage('no such bank: ${bankFile.path}');
  final bank = PositionBank.fromJson(
      jsonDecode(bankFile.readAsStringSync()) as Map<String, dynamic>);
  final pin = (_manifest(bankDir)[bankId] as Map?)?['sha256'];
  if (pin != bank.contentHash) {
    _usage('$bankId does not match its pin in $bankDir/MANIFEST.json.');
  }
  final harness = harnessById(opts['harness'] ?? kHarnessV2.id) ??
      _usage('unknown harness "${opts['harness']}".');
  final concurrency = _number(opts, 'concurrency', fallback: 4);
  final limit = opts['max-positions'] == null ? null : _number(opts, 'max-positions');
  final positions =
      limit == null ? bank.positions : bank.positions.take(limit).toList();

  EvalConfig config(String name) =>
      resolveToolConfig(name) ?? _usage('unknown config "$name".');
  final subject = config(opts['config'] ?? _usage('--config is required.'));
  final panelConfigs = [
    for (final s in (opts['panel'] ?? _usage('--panel is required.')).split(','))
      if (s.trim().isNotEmpty) config(s.trim())
  ];
  if (panelConfigs.isEmpty) _usage('--panel names no config.');

  // One provider per config, shared by every position (usage adds up there).
  final counters = <String, CountingProvider>{};
  var seed = 0;
  ProbeActor actor(EvalConfig c) {
    try {
      final counter = counters.putIfAbsent(configFingerprint(c),
          () => CountingProvider(providerOrBot(c, Platform.environment, botSeed: ++seed)));
      return ProbeActor(counter, maxTokens: c.maxTokens);
    } on MissingKeyException catch (e) {
      stderr.writeln('$e');
      exit(3);
    }
  }

  final spymaster = actor(subject);
  final panel = [for (final c in panelConfigs) actor(c)];
  final signInProblem = await anthropicSignInProblem(Platform.environment);
  if (signInProblem != null) {
    stderr.writeln(signInProblem);
    exit(3);
  }

  final started = DateTime.now().toUtc();
  final alias = subject.id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '-');
  final runId = opts['run-id'] ??
      'pb-$alias-${started.toIso8601String().replaceAll(RegExp(r'[-:T]'), '').substring(0, 14)}'
          '-${Random.secure().nextInt(0xFFFF).toRadixString(16).padLeft(4, '0')}';
  if (!kSafeId.hasMatch(runId)) _usage('--run-id must match ${kSafeId.pattern}.');
  final outFile = File('$outDir/positions/$runId.json');
  if (outFile.existsSync()) _usage('${outFile.path} already exists.');

  stdout.writeln('Position bank run $runId\n'
      '  bank:     ${bank.id} (${positions.length} of ${bank.positions.length} positions)\n'
      '  harness:  ${harness.id} ${harness.fingerprint().substring(0, 12)}\n'
      '  config:   ${subject.label}\n'
      '  panel:    ${panelConfigs.map((c) => c.label).join(' | ')}\n');

  final queue = Queue<BankPosition>.of(positions);
  final results = <String, PositionResult>{};
  String? aborted;
  Future<void> worker() async {
    while (queue.isNotEmpty && aborted == null) {
      final p = queue.removeFirst();
      try {
        final r = await playPosition(
            harness: harness, position: p, spymaster: spymaster, panel: panel);
        results[p.id] = r;
        stdout.writeln('[${results.length}/${positions.length}] ${p.id} ${p.boardId} '
            '${r.clueWord == null ? 'NO CLUE' : '${r.clueWord!.toUpperCase()} ${r.clueCount}'}'
            ' -> ${r.panel.map((x) => '${x['found']}${x['extra'] == null ? '' : '+x'}').join('/')} found');
      } on PositionRunAborted catch (e) {
        aborted = e.message;
      }
    }
  }

  await Future.wait(List.generate(min(concurrency, positions.length), (_) => worker()));
  if (aborted != null) {
    stderr.writeln('Run aborted, nothing written: $aborted');
    exit(4);
  }

  final ordered = [for (final p in positions) results[p.id]!];
  final summary = summarizePositions(ordered);
  Map<String, dynamic> usage(EvalConfig c) {
    final u = counters[configFingerprint(c)]!;
    return {
      'calls': u.calls,
      'inputTokens': u.inputTokens,
      'outputTokens': u.outputTokens,
      'unreportedCalls': u.unreported,
    };
  }

  outFile.parent.createSync(recursive: true);
  outFile.writeAsStringSync(jsonEncode({
    'schema': kPositionRunSchema,
    'runId': runId,
    'startedAt': started.toIso8601String(),
    'finishedAt': DateTime.now().toUtc().toIso8601String(),
    'bank': {
      'id': bank.id,
      'sha256': bank.contentHash,
      'positions': positions.length,
      'of': bank.positions.length,
    },
    'harness': {'id': harness.id, 'fingerprint': harness.fingerprint()},
    'config': describeConfig(subject),
    'panel': [for (final c in panelConfigs) describeConfig(c)],
    'summary': summary,
    'usage': {
      'config': usage(subject),
      'panel': [for (final c in panelConfigs) usage(c)],
    },
    'results': [for (final r in ordered) r.toJson()],
  }));

  String f(Object? v) => v == null ? '—' : (v as num).toStringAsFixed(2);
  stdout.writeln('\n${subject.label} on ${bank.id}: asks ${f(summary['askedPerClue'])}, '
      'found ${f(summary['foundPerClue'])} per clue, net ${f(summary['netPerClue'])}, '
      'bad turns ${f(summary['badTurnRate'])}, no clue on ${summary['noClue']} position(s).\n'
      'Wrote ${outFile.path}');
  exit(0);
}
