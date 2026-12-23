// Screens candidate boards with a small panel of models and freezes the ones
// that pass into a new eval set. See src/arena/board_screen.dart for the rule.
//
//   OPENAI_API_KEY=... ANTHROPIC_API_KEY=... dart run eval/bin/screen_boards.dart \
//       --set small-v2 --count 10 --panel opus55-high,openai:gpt-6.2-astra@medium
//
// Flags:
//   --set ID            Id of the NEW set (e.g. small-v2). Required. A set that
//                       is already pinned is never rewritten.
//   --count N           Boards the set must hold. Required.
//   --panel a,b         Configs that probe each board (each plays both roles
//                       of its own probes). Required. Same names as arena_run.
//   --samples N         Probes per panel member per colour (default 3).
//   --extends ID        Start from an existing set's boards (the new set
//                       contains it) and carry on where its screen stopped.
//   --seed-base N       Seed of candidate 1 (default 9000; with --extends, the
//                       extended set's).
//   --prefix P          Board id prefix (default sb): boards are P-001, P-002…
//   --max-candidates N  Give up after this many candidates (default 3 × count).
//   --harness ID        Harness the probes are played under (default arena-v2).
//   --title T           Set title (default: Small/Medium/Large from the id).
//   --out DIR           Where the set and MANIFEST.json are written (default
//                       eval/sets). Bot panels may not write to eval/sets.
//   --report FILE       Full probe results as JSON (default DIR/<set>.screen.json
//                       when --out is given, else eval/results/screen-<set>.json).
//
// Calibration — probe boards that already exist and report what the rule says
// about them. Writes a report and nothing else:
//
//   dart run eval/bin/screen_boards.dart --check-set small-v1 --boards sa-009,sa-004 \
//       --panel opus55-high,openai:gpt-6.2-astra@medium --report check.json
//
//   --check-set ID      An existing set to probe (instead of --set/--count).
//   --boards a,b        Only these board ids of it (default: all).
//
// Exit codes: 0 set written · 1 too few boards passed (nothing pinned) ·
// 2 usage · 3 a key is missing · 4 a provider failed (nothing pinned).

import 'dart:convert';
import 'dart:io';

import 'package:secret_agent_arena/ai/provider.dart';

import '../src/arena/board_screen.dart';
import '../src/arena/bots.dart';
import '../src/arena/eval_sets.dart';
import '../src/arena/harness.dart';
import '../src/arena/provider_factory.dart';
import '../src/arena/turn_probe.dart';
import '../src/boards.dart';
import '../src/eval_config.dart';

const _flags = {
  'set', 'count', 'panel', 'samples', 'extends', 'seed-base', 'prefix',
  'max-candidates', 'harness', 'title', 'out', 'report', 'help',
  'check-set', 'boards',
};

Never _usage(String message) {
  stderr.writeln('screen_boards: $message\nSee the header of '
      'eval/bin/screen_boards.dart for usage.');
  exit(2);
}

Future<void> main(List<String> args) async {
  final opts = <String, String>{};
  for (var i = 0; i < args.length; i++) {
    final a = args[i];
    if (!a.startsWith('--')) _usage('unexpected argument "$a".');
    final key = a.substring(2);
    if (!_flags.contains(key)) _usage('unknown flag --$key.');
    if (key == 'help') {
      opts[key] = 'true';
    } else if (i + 1 >= args.length || args[i + 1].startsWith('--')) {
      _usage('--$key needs a value.');
    } else {
      opts[key] = args[++i];
    }
  }
  if (opts.containsKey('help')) {
    stdout.writeln(File('eval/bin/screen_boards.dart')
        .readAsLinesSync()
        .takeWhile((l) => l.startsWith('//'))
        .map((l) => l.length > 3 ? l.substring(3) : '')
        .join('\n'));
    exit(0);
  }
  int number(String flag, {int? fallback, int min = 1}) {
    final raw = opts[flag];
    if (raw == null) return fallback ?? _usage('--$flag is required.');
    final n = int.tryParse(raw);
    if (n == null || n < min) _usage('--$flag must be a whole number of at least $min (got "$raw").');
    return n;
  }

  if (opts.containsKey('check-set')) {
    await _checkSet(opts);
    return;
  }
  final setId = opts['set'] ?? _usage('--set is required.');
  if (!RegExp(r'^[a-z]+-v[0-9]+$').hasMatch(setId)) {
    _usage('--set must look like small-v2 (got "$setId").');
  }
  final count = number('count');
  final samples = number('samples', fallback: 3);
  final maxCandidates = number('max-candidates', fallback: count * 3);
  final outDir = opts['out'] ?? kEvalSetsDir;
  final harness = harnessById(opts['harness'] ?? kHarnessV2.id) ??
      _usage('unknown harness "${opts['harness']}".');

  // The pins of the directory being written, and of the committed sets.
  Map<String, dynamic> manifestOf(String dir) {
    final f = File('$dir/MANIFEST.json');
    return f.existsSync()
        ? jsonDecode(f.readAsStringSync()) as Map<String, dynamic>
        : <String, dynamic>{};
  }

  final manifest = manifestOf(outDir);
  if (manifest.containsKey(setId) || File('$outDir/$setId.json').existsSync()) {
    _usage('$setId already exists in $outDir. Shipped eval sets are frozen: '
        'choose a new set id.');
  }

  // --extends: the new set starts with an existing set's boards.
  var prefix = opts['prefix'] ?? 'sb';
  var seedBase = number('seed-base', fallback: 9000, min: 0);
  var firstIndex = 1;
  var inherited = <EvalBoard>[];
  final base = opts['extends'];
  if (base != null) {
    final from = manifestOf(kEvalSetsDir)[base] as Map<String, dynamic>?;
    final screening = from?['screening'] as Map<String, dynamic>?;
    if (screening == null) {
      _usage('--extends $base: that set has no screening record to carry on from.');
    }
    inherited = loadEvalSet(base).boards;
    if (inherited.length >= count) {
      _usage('--extends $base already has ${inherited.length} boards; --count must be larger.');
    }
    prefix = screening['prefix'] as String;
    seedBase = screening['seedBase'] as int;
    firstIndex = (screening['candidates'] as List).length + 1;
    if (screening['harness'] != harness.id) {
      _usage('--extends $base was screened under ${screening['harness']}, not ${harness.id}.');
    }
  }

  // The panel.
  final panelNames = [
    for (final s in (opts['panel'] ?? _usage('--panel is required.')).split(','))
      if (s.trim().isNotEmpty) s.trim()
  ];
  if (panelNames.isEmpty) _usage('--panel names no config.');
  final configs = <EvalConfig>[];
  for (final name in panelNames) {
    final c = resolveToolConfig(name);
    if (c == null) _usage('unknown panel config "$name".');
    configs.add(c);
  }
  final bots = configs.any((c) => botAccuracy(c.model) != null);
  if (bots && outDir == kEvalSetsDir) {
    _usage('a panel with bots is a dry run and may not write to $kEvalSetsDir; pass --out.');
  }
  final counters = <CountingProvider>[];
  final panel = <ProbeActor>[];
  var botSeed = 0;
  for (final c in configs) {
    final LlmProvider inner;
    try {
      inner = providerOrBot(c, Platform.environment, botSeed: ++botSeed);
    } on MissingKeyException catch (e) {
      stderr.writeln('$e');
      exit(3);
    }
    final counter = CountingProvider(inner);
    counters.add(counter);
    panel.add(ProbeActor(counter, maxTokens: c.maxTokens));
  }
  final signInProblem = await anthropicSignInProblem(Platform.environment);
  if (signInProblem != null) {
    stderr.writeln(signInProblem);
    exit(3);
  }

  final words = File('assets/words/deck_words.txt')
      .readAsLinesSync()
      .map((w) => w.trim())
      .where((w) => w.isNotEmpty)
      .toList();
  const rule = ScreenRule();
  final need = count - inherited.length;
  stdout.writeln('Screening for $setId: $need board(s) needed'
      '${inherited.isEmpty ? '' : ' (plus ${inherited.length} from $base)'}, '
      'candidates from $prefix-${firstIndex.toString().padLeft(3, '0')} (seed ${seedBase + firstIndex - 1}).\n'
      '  harness: ${harness.id} ${harness.fingerprint().substring(0, 12)}\n'
      '  panel:   ${configs.map((c) => c.label).join(' | ')}, $samples probe(s) each per colour\n'
      '  rule:    ${jsonEncode(rule.toJson())}\n');

  final started = DateTime.now().toUtc();
  final List<ScreenedBoard> screened;
  try {
    screened = await screenBoards(
      count: need,
      maxCandidates: maxCandidates,
      candidate: (i) => candidateBoard(words,
          index: firstIndex + i - 1, seedBase: seedBase, prefix: prefix),
      probe: (board, i) => probeBoard(
          harness: harness,
          board: board,
          seed: seedBase + firstIndex + i - 2,
          panel: panel,
          samples: samples),
      rule: rule,
      onResult: (s) => stdout.writeln(
          '${s.probe.board.id}  starter ${s.probe.starter.mean.toStringAsFixed(2)} '
          '(${s.probe.starter.clues.join(', ')})  second ${s.probe.second.mean.toStringAsFixed(2)} '
          '(${s.probe.second.clues.join(', ')})  -> ${s.accepted ? 'ACCEPTED' : 'rejected: ${s.rejection}'}'),
    );
  } on ScreenAborted catch (e) {
    stderr.writeln('Screening aborted, nothing written: $e');
    exit(4);
  }

  final accepted = [for (final s in screened) if (s.accepted) s.probe.board];
  final usage = [
    for (var i = 0; i < configs.length; i++)
      {
        'config': configs[i].id,
        'label': configs[i].label,
        'calls': counters[i].calls,
        'inputTokens': counters[i].inputTokens,
        'outputTokens': counters[i].outputTokens,
        'unreportedCalls': counters[i].unreported,
      }
  ];
  final screening = {
    'harness': harness.id,
    'harnessFingerprint': harness.fingerprint(),
    'panel': [for (final c in configs) {'config': c.id, 'label': c.label, 'model': c.model}],
    'samples': samples,
    'rule': rule.toJson(),
    'prefix': prefix,
    'seedBase': seedBase,
    'screenedAt': started.toIso8601String(),
    'extends': ?base,
    // Every candidate tried so far for this sequence, in order — so a later
    // set that extends this one knows where to carry on.
    'candidates': [
      if (base != null)
        ...((manifestOf(kEvalSetsDir)[base] as Map)['screening'] as Map)['candidates'] as List,
      for (final s in screened) s.toJson(),
    ],
  };
  const pretty = JsonEncoder.withIndent('  ');
  final reportPath = opts['report'] ??
      (opts['out'] != null ? '$outDir/$setId.screen.json' : 'eval/results/screen-$setId.json');
  File(reportPath)
    ..parent.createSync(recursive: true)
    ..writeAsStringSync('${pretty.convert({
          'schema': 'saa.screen.v1',
          'set': setId,
          'needed': need,
          'accepted': accepted.length,
          'usage': usage,
          'screening': screening,
        })}\n');

  stdout.writeln('\n${accepted.length} of ${screened.length} candidate(s) accepted.');
  for (final u in usage) {
    stdout.writeln('  ${u['label']}: ${u['calls']} calls, '
        '${u['inputTokens']} tokens in, ${u['outputTokens']} out'
        '${u['unreportedCalls'] == 0 ? '' : ' (${u['unreportedCalls']} calls reported no usage)'}');
  }
  stdout.writeln('Report: $reportPath');
  if (accepted.length < need) {
    stderr.writeln('Too few boards passed ($need needed). Nothing was pinned; '
        'raise --max-candidates and run again.');
    exit(1);
  }

  final title = opts['title'] ??
      '${setId[0].toUpperCase()}${setId.substring(1, setId.indexOf('-'))}';
  final set = EvalSet(
    id: setId,
    title: title,
    description: '$count boards, screened to leave out those where one colour '
        'starts with a dominant opening clue. A board can still favour a '
        'colour, so every pairing plays each one twice, sides swapped.',
    boards: [...inherited, ...accepted],
  );
  Directory(outDir).createSync(recursive: true);
  File('$outDir/${set.id}.json').writeAsStringSync(
      '${const JsonEncoder.withIndent(' ').convert(set.toJson())}\n');
  manifest[set.id] = {
    'boards': set.boards.length,
    'sha256': set.contentHash,
    'screening': screening,
  };
  File('$outDir/MANIFEST.json').writeAsStringSync('${pretty.convert(manifest)}\n');
  stdout.writeln('Wrote $outDir/${set.id}.json (${set.boards.length} boards) '
      'and pinned it: ${set.contentHash}');
  exit(0);
}

/// --check-set: probes existing boards and reports the rule's verdict.
Future<void> _checkSet(Map<String, String> opts) async {
  for (final flag in ['set', 'count', 'extends', 'out', 'max-candidates']) {
    if (opts.containsKey(flag)) _usage('--$flag does not go with --check-set.');
  }
  final setId = opts['check-set']!;
  if (!listEvalSetIds().contains(setId)) _usage('unknown eval set "$setId".');
  final only = {
    for (final b in (opts['boards'] ?? '').split(','))
      if (b.trim().isNotEmpty) b.trim()
  };
  final boards = [
    for (final b in loadEvalSet(setId).boards)
      if (only.isEmpty || only.contains(b.id)) b
  ];
  final missing = only.difference({for (final b in boards) b.id});
  if (missing.isNotEmpty) _usage('$setId has no board ${missing.join(', ')}.');
  final raw = int.tryParse(opts['samples'] ?? '3');
  if (raw == null || raw < 1) _usage('--samples must be a whole number of at least 1.');
  final samples = raw;
  final harness = harnessById(opts['harness'] ?? kHarnessV2.id) ??
      _usage('unknown harness "${opts['harness']}".');

  final configs = <EvalConfig>[];
  for (final name in (opts['panel'] ?? _usage('--panel is required.')).split(',')) {
    if (name.trim().isEmpty) continue;
    configs.add(resolveToolConfig(name.trim()) ?? _usage('unknown panel config "${name.trim()}".'));
  }
  if (configs.isEmpty) _usage('--panel names no config.');
  final counters = <CountingProvider>[];
  var botSeed = 0;
  for (final c in configs) {
    try {
      counters.add(CountingProvider(providerOrBot(c, Platform.environment, botSeed: ++botSeed)));
    } on MissingKeyException catch (e) {
      stderr.writeln('$e');
      exit(3);
    }
  }
  final panel = [
    for (var i = 0; i < configs.length; i++)
      ProbeActor(counters[i], maxTokens: configs[i].maxTokens)
  ];
  final signInProblem = await anthropicSignInProblem(Platform.environment);
  if (signInProblem != null) {
    stderr.writeln(signInProblem);
    exit(3);
  }

  const rule = ScreenRule();
  stdout.writeln('Checking ${boards.length} board(s) of $setId against the screening rule.\n'
      '  harness: ${harness.id} ${harness.fingerprint().substring(0, 12)}\n'
      '  panel:   ${configs.map((c) => c.label).join(' | ')}, $samples probe(s) each per colour\n'
      '  rule:    ${jsonEncode(rule.toJson())}\n');
  final out = <Map<String, dynamic>>[];
  for (final board in boards) {
    final BoardProbe p;
    try {
      p = await probeBoard(
          harness: harness, board: board, seed: -1, panel: panel, samples: samples);
    } on ScreenAborted catch (e) {
      stderr.writeln('Check aborted: $e');
      exit(4);
    }
    final s = ScreenedBoard(p, rule.reject(p));
    out.add(s.toJson()..remove('seed'));
    stdout.writeln('${board.id}  starter ${p.starter.mean.toStringAsFixed(2)} '
        '(${p.starter.clues.join(', ')})  second ${p.second.mean.toStringAsFixed(2)} '
        '(${p.second.clues.join(', ')})  -> ${s.accepted ? 'would pass' : 'WOULD BE REJECTED: ${s.rejection}'}');
  }
  final reportPath = opts['report'] ?? 'eval/results/screen-check-$setId.json';
  File(reportPath)
    ..parent.createSync(recursive: true)
    ..writeAsStringSync('${const JsonEncoder.withIndent('  ').convert({
          'schema': 'saa.screencheck.v1',
          'set': setId,
          'harness': harness.id,
          'harnessFingerprint': harness.fingerprint(),
          'panel': [for (final c in configs) {'config': c.id, 'label': c.label, 'model': c.model}],
          'samples': samples,
          'rule': rule.toJson(),
          'usage': [
            for (var i = 0; i < configs.length; i++)
              {
                'config': configs[i].id,
                'calls': counters[i].calls,
                'inputTokens': counters[i].inputTokens,
                'outputTokens': counters[i].outputTokens,
              }
          ],
          'boards': out,
        })}\n');
  stdout.writeln('\nReport: $reportPath');
  exit(0);
}
