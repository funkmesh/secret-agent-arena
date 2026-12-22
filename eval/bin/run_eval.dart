// Runs the model-vs-model eval and writes a JSON + Markdown report.
//
//   ANTHROPIC_API_KEY=... dart run eval/bin/run_eval.dart [flags]
//
// Flags:
//   --models a,b,c     Config ids to include (default: all). See eval_config.dart.
//   --boards PATH      Board set (default: eval/boards.json).
//   --max-boards N     Use only the first N boards.
//   --orientations 1|2 Play each pair once, or twice with teams swapped
//                      (default 2, neutralises first-move advantage).
//   --self-play        Also pit each config against itself.
//   --concurrency N    Parallel games (default 4).
//   --limit-games N     Hard cap on games (for cheap smoke runs).
//   --out DIR          Output dir (default: eval/results).
//   --log PATH         Append a one-line run summary to this ledger
//                      (default: eval/runs.log).
//   --verbose          Print every clue/guess.
//   --dry-run          No API calls; agents use fallbacks (pipeline smoke test).
//
// Matchups: every unordered pair of distinct configs (plus self-play if asked),
// across every board, in `orientations` team arrangements.
//
// Every run writes into --out: results.json, report.md, dashboard.html, run.log
// (transcript), run.json (summary); live runs also write traces.jsonl — the full
// prompt + chain-of-thought + answer for every API call, tagged by
// gameId/turn/role.

import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:secret_agent_arena/ai/provider.dart';

import '../src/aggregate.dart';
import '../src/boards.dart';
import '../src/anthropic_credentials.dart';
import '../src/dashboard.dart';
import '../src/eval_anthropic_provider.dart';
import '../src/eval_config.dart';
import '../src/eval_openai_provider.dart';
import '../src/game_runner.dart';
import '../src/report.dart';

class _Match {
  final String id; // unique per game, used for trace attribution
  final EvalBoard board;
  // Attribution/labelling configs. In roles-matrix mode these are lineups.
  final EvalConfig red;
  final EvalConfig blue;
  // Underlying provider keys per role (== config id in the normal mode).
  final String redSpy, redOp, blueSpy, blueOp;
  _Match(
    this.id,
    this.board,
    this.red,
    this.blue, {
    required this.redSpy,
    required this.redOp,
    required this.blueSpy,
    required this.blueOp,
  });
}

Future<void> main(List<String> args) async {
  final opts = _parseArgs(args);
  if (opts.containsKey('help') || opts.containsKey('h')) {
    _printUsage();
    return;
  }

  final boardsPath = opts['boards'] ?? 'eval/boards.json';
  final outDir = opts['out'] ?? 'eval/results';
  final orientations = int.parse(opts['orientations'] ?? '2');
  final maxBoards =
      opts['max-boards'] != null ? int.parse(opts['max-boards']!) : null;
  final concurrency = int.parse(opts['concurrency'] ?? '4');
  final limitGames =
      opts['limit-games'] != null ? int.parse(opts['limit-games']!) : null;
  final selfPlay = opts.containsKey('self-play');
  final verbose = opts.containsKey('verbose');
  final dryRun = opts.containsKey('dry-run');
  final rolesMatrix = opts.containsKey('roles-matrix');
  // Append-only ledger: every run records a one-line JSON summary here.
  final logPath = opts['log'] ?? 'eval/runs.log';
  final runStart = DateTime.now();

  final maxTurns = int.parse(opts['max-turns'] ?? '40');

  // Resolve the underlying model configs. Besides the named configs, a spec
  // of the form `local:<model-id>[@<effort>]` builds an ad-hoc config for any
  // model an OpenAI-compatible server exposes (base URL from
  // EVAL_LOCAL_BASE_URL, default LM Studio on :1234) — so a round-robin over
  // whatever LM Studio has loaded doesn't need a hardcoded config per model.
  List<EvalConfig> resolveConfigs(String arg) {
    if (arg == 'all') return kDefaultConfigs.toList();
    final out = <EvalConfig>[];
    for (final id in arg.split(',').map((s) => s.trim())) {
      final c = id.startsWith('local:') ? adHocLocalConfig(id) : configById(id);
      if (c == null) {
        stderr.writeln('Unknown config id: "$id". '
            'Known: ${allConfigs().map((c) => c.id).join(', ')} '
            'or local:<model-id>[@low|medium|high]');
        exit(2);
      }
      out.add(c);
    }
    return out;
  }

  final modelsArg = opts['models'];
  final baseConfigs =
      modelsArg == null ? kDefaultConfigs.toList() : resolveConfigs(modelsArg);

  // --versus restricts matchups to CROSS-GROUP pairs only: every --models
  // config plays every --versus config, but no pairs within either group.
  // Saves re-playing matchups an earlier run already measured (e.g. local
  // round-robin done, now cross-play those models against two Claude tiers).
  final versusConfigs =
      opts['versus'] != null ? resolveConfigs(opts['versus']!) : <EvalConfig>[];
  if (versusConfigs.isNotEmpty && rolesMatrix) {
    stderr.writeln('--versus cannot be combined with --roles-matrix.');
    exit(2);
  }
  if (versusConfigs.isNotEmpty && selfPlay) {
    stderr.writeln('--versus cannot be combined with --self-play.');
    exit(2);
  }

  if (versusConfigs.isEmpty && baseConfigs.length < 2 && !selfPlay) {
    stderr.writeln('Need at least 2 configs (or --self-play with 1).');
    exit(2);
  }

  // In roles-matrix mode each competitor is a (spymaster × operative) *lineup*.
  // For N models that's N² lineups (N homogeneous + N·(N−1) mixed); the round
  // robin among them reveals whether mixed-role teams beat single-model teams.
  // The normal mode keeps one competitor per model. `roleOf[id]` maps a
  // competitor to its underlying (spymaster, operative) provider keys.
  final List<EvalConfig> configs;
  final roleOf = <String, List<String>>{};
  if (rolesMatrix) {
    final seen = <String>{};
    final lineups = <EvalConfig>[];
    for (final s in baseConfigs) {
      for (final o in baseConfigs) {
        final l = lineupConfig(s, o);
        if (seen.add(l.id)) {
          lineups.add(l);
          roleOf[l.id] = [s.id, o.id];
        }
      }
    }
    configs = lineups;
    stdout.writeln('Roles-matrix mode: ${baseConfigs.length} models -> '
        '${lineups.length} lineups '
        '(${lineups.where((l) => l.id.contains('+')).length} mixed).');
  } else {
    // The competitor pool is both groups (dedup by id when a config is named
    // on both sides); --versus only affects which PAIRS get played.
    configs = [
      ...baseConfigs,
      ...versusConfigs.where(
          (v) => !baseConfigs.any((b) => b.id == v.id)),
    ];
    for (final c in configs) {
      roleOf[c.id] = [c.id, c.id];
    }
  }

  // Load boards.
  final boardsFile = File(boardsPath);
  if (!boardsFile.existsSync()) {
    stderr.writeln('Board set not found: $boardsPath\n'
        'Generate it with: dart run eval/bin/generate_boards.dart');
    exit(1);
  }
  var boards = decodeBoards(boardsFile.readAsStringSync());
  if (maxBoards != null && maxBoards < boards.length) {
    boards = boards.sublist(0, maxBoards);
  }

  // Every real model that plays: the --models group plus any --versus-only
  // configs (in roles-matrix mode versus is disallowed, so this is baseConfigs).
  final providerConfigs = [
    ...baseConfigs,
    ...versusConfigs.where((v) => !baseConfigs.any((b) => b.id == v.id)),
  ];

  // API key — only needed when an Anthropic model is in the pool. A purely
  // local run (e.g. gemma-local self-play against LM Studio) is keyless.
  final needsAnthropicKey =
      providerConfigs.any((c) => c.kind == ProviderKind.anthropic);
  // An API key, or in GitHub Actions a federated token (no stored key): see
  // eval/src/anthropic_credentials.dart.
  AnthropicCredentials? credentials;
  if (!dryRun && needsAnthropicKey) {
    try {
      credentials = anthropicCredentialsFromEnv(Platform.environment);
    } on CredentialsConfigException catch (e) {
      stderr.writeln(e.message);
      exit(3);
    }
    if (credentials == null) {
      stderr.writeln('ANTHROPIC_API_KEY is not set. '
          'Set it or pass --dry-run for a no-cost pipeline test.');
      exit(3);
    }
    // Sign in before the first game, so a refused sign-in stops the run
    // instead of failing every game in turn.
    try {
      await credentials.headers();
    } on LlmException catch (e) {
      stderr.writeln('Claude API sign-in failed: ${e.message}');
      exit(3);
    }
  }

  // One provider per *underlying* model, keyed by base-config id, so usage
  // accumulates per real model even when lineups share it.
  final providers = <String, LlmProvider>{};
  final usageTrackers = <String, UsageTotals>{};
  for (final c in providerConfigs) {
    if (dryRun) {
      providers[c.id] = _StubProvider(c);
    } else if (c.kind == ProviderKind.openaiCompatible) {
      final p = EvalOpenAiProvider(config: c);
      usageTrackers[c.id] = p.usage;
      providers[c.id] = p;
    } else {
      final p = EvalAnthropicProvider(config: c, credentials: credentials!);
      usageTrackers[c.id] = p.usage;
      providers[c.id] = p;
    }
  }

  // Build matchups over competitors (models, or lineups in roles-matrix mode).
  // With --versus: cross-group pairs only; otherwise a full round robin.
  final pairs = <List<EvalConfig>>[];
  if (versusConfigs.isNotEmpty) {
    for (final a in baseConfigs) {
      for (final b in versusConfigs) {
        if (a.id == b.id) continue;
        pairs.add([a, b]);
      }
    }
  } else {
    for (var i = 0; i < configs.length; i++) {
      for (var j = i; j < configs.length; j++) {
        if (i == j && !selfPlay) continue;
        pairs.add([configs[i], configs[j]]);
      }
    }
  }
  var matches = <_Match>[];
  var gameSeq = 0;
  for (final p in pairs) {
    for (final board in boards) {
      for (var o = 0; o < orientations; o++) {
        final id = 'g${(++gameSeq).toString().padLeft(4, '0')}';
        final red = o == 0 ? p[0] : p[1];
        final blue = o == 0 ? p[1] : p[0];
        matches.add(_Match(
          id,
          board,
          red,
          blue,
          redSpy: roleOf[red.id]![0],
          redOp: roleOf[red.id]![1],
          blueSpy: roleOf[blue.id]![0],
          blueOp: roleOf[blue.id]![1],
        ));
      }
    }
  }
  if (limitGames != null && limitGames < matches.length) {
    matches = matches.sublist(0, limitGames);
  }

  // Output dir + per-run logs: a full console transcript (run.log) and, for live
  // runs, a full per-call trace (traces.jsonl — prompt + chain-of-thought +
  // answer, tagged by gameId/turn/role). Created before the run so even an
  // interrupted run keeps what finished.
  Directory(outDir).createSync(recursive: true);
  final runLog = File('$outDir/run.log').openWrite();
  final traces =
      dryRun ? null : _TraceQueue(File('$outDir/traces.jsonl'));
  void log(String line) {
    stdout.writeln(line);
    runLog.writeln(line);
  }

  // Plan summary.
  log('Secret Agent Arena model eval');
  log('  started:       ${runStart.toUtc().toIso8601String()}');
  log('  configs:       ${configs.map((c) => c.id).join(', ')}');
  log('  boards:        ${boards.length}');
  log('  pairs:         ${pairs.length} '
      '(${selfPlay ? 'incl.' : 'excl.'} self-play)');
  log('  orientations:  $orientations');
  log('  total games:   ${matches.length}');
  log('  max turns:     $maxTurns');
  log('  concurrency:   $concurrency');
  log('  mode:          ${dryRun ? 'DRY RUN (no API)' : 'live'}');
  log('');

  // Run with a fixed-size worker pool.
  final results = <GameResult>[];
  final queue = Queue<_Match>.of(matches);
  final total = matches.length;
  var done = 0;
  final started = DateTime.now();

  // Once any Anthropic provider reports the workspace spend cap is exhausted,
  // every remaining API call is guaranteed to fail until the next billing
  // window — playing on just fills the report with errored games (the Jul 10
  // run burned its last ~60 games this way). Drain the queue instead.
  bool quotaExhausted() => providers.values.any(
      (p) => p is EvalAnthropicProvider && p.quotaExhausted);

  Future<void> worker() async {
    while (queue.isNotEmpty) {
      if (quotaExhausted()) {
        queue.clear();
        break;
      }
      final m = queue.removeFirst();
      final r = await playGame(
        gameId: m.id,
        board: m.board,
        redConfig: m.red,
        redProvider: providers[m.redSpy]!,
        redOperativeProvider: providers[m.redOp]!,
        blueConfig: m.blue,
        blueProvider: providers[m.blueSpy]!,
        blueOperativeProvider: providers[m.blueOp]!,
        traceSink: traces?.add,
        maxTurns: maxTurns,
        verbose: verbose,
      );
      results.add(r);
      done++;
      final w = r.winnerConfigId ?? 'undecided';
      log('[$done/$total] ${m.board.id} '
          '${m.red.id} vs ${m.blue.id} -> $w '
          '(${r.turns} turns, ${r.endReason})');
    }
  }

  await Future.wait(
      List.generate(min(concurrency, max(1, total)), (_) => worker()));

  final aborted = quotaExhausted();
  if (aborted) {
    log('');
    log('!! RUN ABORTED after $done/$total games: the Anthropic workspace '
        'API usage limit is exhausted. Remaining games were skipped — their '
        'absence is honest; playing them would only record errors.');
  }

  if (traces != null) {
    await traces.drain();
  }

  final elapsed = DateTime.now().difference(started);

  // Aggregate + write. In roles-matrix mode a competitor is a lineup, so
  // per-competitor usage isn't meaningful (two models share a game) — usage
  // stays keyed by the underlying model and is reported separately below.
  final usageByConfig = <String, UsageTotals>{
    for (final c in configs) c.id: usageTrackers[c.id] ?? UsageTotals(),
  };
  final agg = Aggregate(
    configs: configs,
    results: results,
    usageByConfig: usageByConfig,
  );

  final resultsJson = agg.toJson(); // enriched: standings + metrics + insights

  if (rolesMatrix) {
    _addRolesAnalysis(resultsJson, baseConfigs, usageTrackers);
  }
  File('$outDir/results.json')
      .writeAsStringSync(const JsonEncoder.withIndent('  ').convert(resultsJson));
  final markdown = buildMarkdownReport(resultsJson);
  File('$outDir/report.md').writeAsStringSync(markdown);
  File('$outDir/dashboard.html').writeAsStringSync(buildDashboardHtml(resultsJson));

  // One-line run summary, appended to the persistent ledger AND written into the
  // run's output dir (so it travels with the CI artifact).
  final totalCost = configs.fold<double>(
      0, (s, c) => s + (usageByConfig[c.id]?.costUsd(c) ?? 0));
  final summary = <String, dynamic>{
    'startedAt': runStart.toUtc().toIso8601String(),
    'finishedAt': DateTime.now().toUtc().toIso8601String(),
    'durationSec': DateTime.now().difference(runStart).inSeconds,
    'mode': dryRun ? 'dry-run' : 'live',
    'args': args,
    'configs': configs.map((c) => c.id).toList(),
    'boards': boards.length,
    'pairs': pairs.length,
    'selfPlay': selfPlay,
    'orientations': orientations,
    'totalGames': results.length,
    'plannedGames': total,
    'aborted': aborted,
    if (aborted) 'abortReason': 'workspace API usage limit exhausted',
    'undecided': results.where((r) => r.winnerConfigId == null).length,
    'totalCostUsd': totalCost,
    'standings': {
      for (final c in configs)
        c.id: {
          'games': results
              .where((r) => r.redConfigId == c.id || r.blueConfigId == c.id)
              .length,
          'wins': results.where((r) => r.winnerConfigId == c.id).length,
        }
    },
    'outDir': outDir,
  };
  File('$outDir/run.json')
      .writeAsStringSync(const JsonEncoder.withIndent('  ').convert(summary));
  final ledger = File(logPath);
  ledger.parent.createSync(recursive: true);
  ledger.writeAsStringSync('${jsonEncode(summary)}\n', mode: FileMode.append);

  log('\nDone in ${elapsed.inSeconds}s. Wrote $outDir/{results.json, report.md, '
      'dashboard.html, run.log, run.json'
      '${dryRun ? '' : ', traces.jsonl'}}; logged run to $logPath');
  await runLog.flush();
  await runLog.close();
  stdout.writeln('');
  stdout.writeln(markdown);

  // Surface the report in the GitHub Actions run summary, if present.
  final summaryPath = Platform.environment['GITHUB_STEP_SUMMARY'];
  if (summaryPath != null && summaryPath.isNotEmpty) {
    File(summaryPath).writeAsStringSync(markdown, mode: FileMode.append);
  }
}

/// Adds mixed-vs-homogeneous team insights (and underlying-model cost) to a
/// roles-matrix results map, in place. A competitor id containing `+` is a
/// mixed lineup (`spymaster+operative`); a bare id is a homogeneous team.
void _addRolesAnalysis(
  Map<String, dynamic> results,
  List<EvalConfig> baseConfigs,
  Map<String, UsageTotals> usage,
) {
  final standings = (results['standings'] as List).cast<Map>();
  final insights = (results['insights'] as List? ?? []).cast<String>();

  String spyOf(String id) => id.contains('+') ? id.split('+')[0] : id;
  String opOf(String id) => id.contains('+') ? id.split('+')[1] : id;
  int wins(Map s) => (s['wins'] as num? ?? 0).toInt();
  int losses(Map s) => (s['losses'] as num? ?? 0).toInt();

  double groupWinRate(Iterable<Map> group) {
    final w = group.fold<int>(0, (a, s) => a + wins(s));
    final d = group.fold<int>(0, (a, s) => a + wins(s) + losses(s));
    return d == 0 ? 0 : w / d;
  }

  String pct(double v) => '${(v * 100).toStringAsFixed(0)}%';

  final homogeneous =
      standings.where((s) => !(s['id'] as String).contains('+')).toList();
  final mixed =
      standings.where((s) => (s['id'] as String).contains('+')).toList();

  final rolesSummary = <String, dynamic>{};
  if (homogeneous.isNotEmpty && mixed.isNotEmpty) {
    final h = groupWinRate(homogeneous);
    final m = groupWinRate(mixed);
    final delta = (m - h) * 100;
    rolesSummary['homogeneousWinRate'] = h;
    rolesSummary['mixedWinRate'] = m;
    insights.insert(
      0,
      'Team composition: homogeneous (single-model) teams won ${pct(h)} of '
      'their decisive games vs ${pct(m)} for mixed-role teams — mixed teams '
      '${delta >= 0 ? 'OUTperformed' : 'UNDERperformed'} by '
      '${delta.abs().toStringAsFixed(0)} points.',
    );
  }

  // Which role carries a team: for each model, win rate when it drives the
  // spymaster vs when it drives the operative (across all lineups).
  for (final c in baseConfigs) {
    final asSpy =
        standings.where((s) => spyOf(s['id'] as String) == c.id);
    final asOp = standings.where((s) => opOf(s['id'] as String) == c.id);
    final spyWr = groupWinRate(asSpy);
    final opWr = groupWinRate(asOp);
    (rolesSummary['byModel'] ??= <String, dynamic>{})[c.id] = {
      'asSpymaster': spyWr,
      'asOperative': opWr,
    };
    insights.add('${c.label}: teams win ${pct(spyWr)} when it is the '
        'spymaster vs ${pct(opWr)} when it is the operative — it matters more '
        'as ${spyWr >= opWr ? 'the spymaster' : 'the operative'}.');
  }

  // Underlying per-model API cost (the standings table shows $0 for lineups).
  final costLines = <String>[];
  for (final c in baseConfigs) {
    final u = usage[c.id];
    if (u == null) continue;
    final cost = u.costUsd(c);
    costLines.add('${c.label} \$${cost.toStringAsFixed(4)} (${u.calls} calls)');
  }
  if (costLines.isNotEmpty) {
    insights.add('Underlying API cost — ${costLines.join(' · ')}.');
  }

  results['insights'] = insights;
  results['rolesSummary'] = rolesSummary;
}

/// Serialized, crash-safe trace writer shared by all workers.
///
/// A single IOSink shared across concurrent workers is a landmine: a write or
/// flush that lands while another flush is in progress throws
/// "Bad state: StreamSink is bound to a stream" — which surfaced either as a
/// phantom errored game (caught by the runner's defensive catch) or, at the
/// end of one 60-game run, as a crash that lost every aggregate. Here every
/// line is appended through one promise chain (open-append-close per write,
/// so data hits disk immediately and an interrupted run keeps every finished
/// line), and workers never touch sink state concurrently.
class _TraceQueue {
  final File file;
  Future<void> _chain = Future.value();
  _TraceQueue(this.file) {
    file.writeAsStringSync(''); // truncate up front, like openWrite() did
  }

  /// Enqueues one JSON line. Synchronous for callers; ordering preserved.
  void add(String jsonLine) {
    _chain = _chain.then((_) =>
        file.writeAsString('$jsonLine\n', mode: FileMode.append, flush: true));
  }

  /// Completes when everything enqueued so far is on disk.
  Future<void> drain() => _chain;
}

/// Returns empty output so each turn fails fast — exercises the engine + runner +
/// aggregation end-to-end (including the failure path) with zero API cost.
class _StubProvider implements LlmProvider {
  final EvalConfig config;
  _StubProvider(this.config);
  @override
  String get displayName => 'stub · ${config.id}';
  @override
  Future<LlmResponse> complete(List<ChatMessage> messages,
          {double? temperature,
          int? maxTokens,
          Map<String, dynamic>? jsonSchema,
          String schemaName = 'response'}) async =>
      const LlmResponse(content: '');
}

Map<String, String> _parseArgs(List<String> args) {
  final map = <String, String>{};
  for (var i = 0; i < args.length; i++) {
    final a = args[i];
    if (!a.startsWith('--')) continue;
    final key = a.substring(2);
    final eq = key.indexOf('=');
    if (eq >= 0) {
      map[key.substring(0, eq)] = key.substring(eq + 1);
    } else if (i + 1 < args.length && !args[i + 1].startsWith('--')) {
      map[key] = args[++i];
    } else {
      map[key] = 'true';
    }
  }
  return map;
}

void _printUsage() {
  stdout.writeln('''
Run the Secret Agent Arena model eval.

  ANTHROPIC_API_KEY=... dart run eval/bin/run_eval.dart [flags]

Flags:
  --models a,b,c      Config ids to include (default: all). A spec of the form
                      local:<model-id>[@flag...] builds an ad-hoc config for
                      any model on the local OpenAI-compatible server
                      (EVAL_LOCAL_BASE_URL, default LM Studio :1234). Flags:
                      @low|@medium|@high set reasoning_effort, @noschema drops
                      structured output, @tok<N> sets max_tokens (default
                      4000 — raise only for a model measured to need it).
  --max-turns N       Turn cap per game (default 40)
  --versus a,b        Play cross-group pairs ONLY: every --models config vs
                      every --versus config (no within-group pairs). Not
                      combinable with --self-play or --roles-matrix.
  --boards PATH       Board set (default: eval/boards.json)
  --max-boards N      Use only the first N boards
  --orientations 1|2  Arrangements per pair (default 2; swaps teams)
  --self-play         Also pit each config against itself
  --roles-matrix      Treat each (spymaster × operative) pairing as a team;
                      round-robins the N² lineups to compare mixed vs
                      homogeneous teams (use with exactly the 2 models to mix)
  --concurrency N     Parallel games (default 4)
  --limit-games N     Hard cap on games (cheap smoke runs)
  --out DIR           Output dir (default: eval/results)
  --log PATH          Append a run summary to this ledger (default: eval/runs.log)
  --verbose           Print every clue/guess
  --dry-run           No API calls (pipeline smoke test)

Live runs also write traces.jsonl (full prompt + chain-of-thought + answer per
call) plus run.log/run.json into --out.

Configs: ${allConfigs().map((c) => c.id).join(', ')}
  ('all' = the Anthropic pool. 'gemma-local' must be named explicitly and
   needs an OpenAI-compatible server, e.g. LM Studio on :1234 — see
   EVAL_LOCAL_MODEL / EVAL_LOCAL_BASE_URL.)
''');
}
