// Plays rated Secret Agent Arena games and writes one full record per game.
//
//   dart run eval/bin/arena_run.dart --set small-v1 --teams bot:careful,bot:random
//   ANTHROPIC_API_KEY=... dart run eval/bin/arena_run.dart \
//       --set small-v1 --teams haiku-medium,haiku-high --max-boards 5
//
// Flags:
//   --set ID            Eval set (small-v1 | medium-v1 | large-v1 | …). Required.
//                       The set decides the harness: each arena version pairs
//                       one harness with its own sets (src/arena/versions.dart).
//   --harness ID        Play under another harness (arena-v1 | arena-v2) than
//                       the set's own. For smoke tests only: the public board
//                       rates a game only when its board belongs to a set of
//                       the SAME version as its harness, so these games are
//                       listed but never rated.
//   --teams a,b,c       Teams, round-robin. A team is CONFIG (one model plays
//                       both roles) or SPYMASTER+OPERATIVE. Configs are the eval
//                       config ids, local:<model>[@flags], bot:random, bot:careful, bot:pNN.
//   --role-grid a,b,c   Adds every SPYMASTER+OPERATIVE pairing of these configs
//                       as a team (a, a+b, a+c, b+a, b, …). With --versus REF it
//                       plays each pairing against a fixed reference team, which
//                       is what lets clue-giving and guessing be rated apart.
//   --local-build F,G   Build manifests (eval/bin/arena_local_build.dart) for
//                       local: teams. A local:<model> whose model id matches a
//                       manifest becomes a SELF-HOSTED team: its declared build
//                       joins the fingerprint and its games are rated. Without
//                       one, local: teams play but are never rated.
//   --versus x,y        Play only --teams vs --versus pairs (no in-group games).
//   --repeats N         Play the whole schedule N times (default 1). Models are
//                       not deterministic; every replay is another rated game.
//   --max-boards N      Only the first N boards of the set (after --skip-boards).
//   --skip-boards N     Skip the first N boards: `--skip-boards 5 --max-boards 5`
//                       plays boards 6-10 without replaying 1-5.
//   --concurrency N     Games in parallel (default 4).
//   --tier T            Processing tier: auto (default), standard, flex, 2h or
//                       8h. A discounted tier is slower and cheaper; it changes
//                       the bill, never the prompt or the rating. auto plays a
//                       run of fewer than 20 games (a smoke test) at standard
//                       and a larger one at flex; name a tier to override it.
//                       OpenAI: flex is 50% off, 2h / 8h are background
//                       completion windows at 30% / 40% off. Gemini: any
//                       discounted tier is its flex, 50% off. Claude has no
//                       such tier and plays at standard (its prompt cache is
//                       always on). A call the tier cannot serve is sent again
//                       at standard. See eval/src/arena/cost_tier.dart.
//   --time-limit MIN    Stop STARTING games this many minutes into the run.
//                       Games already under way finish, run.json lists what
//                       was not played, and the run exits cleanly. A CI job is
//                       killed at its own limit, which loses the games in
//                       flight; set this well below it. 0 starts no game and
//                       only writes the schedule to run.json.
//   --max-cost USD      Stop STARTING games when another one could take the run
//                       past this much at list price. The cost is added up
//                       after every game; games under way finish. Refused if a
//                       team's list price is unknown. See
//                       eval/src/arena/cost_cap.dart.
//   --skip-games N      Skip the first N games of the schedule: how a run that
//                       stopped early is picked up. run.json's `resumeSkipGames`
//                       is the N to pass, with the same teams and boards.
//   --only-games N,N    Play only these games of the schedule, by number (the
//                       4-digit end of a game id), with the same teams and
//                       boards: how games voided by a provider failure are
//                       played again. Cannot be combined with --skip-games.
//   --out DIR           Output directory (default eval/results/arena-<runId>).
//   --run-id ID         Override the generated run id.
//   --origin WHO        Who asked for the run, when it was not the maintainer:
//                       `request:<issue>:<GitHub login>` or `own-keys`. Goes
//                       into every game record, which is public.
//
// Output: games/<gameId>.json (full traces), run.json, leaderboard.json,
// leaderboard.md. Ratings here cover THIS run only; the public leaderboard is
// computed by the server over every game in scope.

import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:secret_agent_arena/ai/provider.dart';

import '../src/arena/arena_runner.dart';
import '../src/arena/bots.dart';
import '../src/arena/cost_cap.dart';
import '../src/arena/cost_tier.dart';
import '../src/arena/eval_sets.dart';
import '../src/arena/game_record.dart';
import '../src/arena/harness.dart';
import '../src/arena/provider_factory.dart';
import '../src/arena/providers.dart';
import '../src/arena/ratings.dart';
import '../src/arena/run_origin.dart';
import '../src/arena/run_usage.dart';
import '../src/arena/schedule.dart';
import '../src/arena/teams.dart';
import '../src/arena/versions.dart';
import '../src/eval_config.dart';
import '../src/self_hosted_build.dart';

/// Declared builds from --local-build, by the model id they are for.
final Map<String, SelfHostedBuild> _builds = {};
final Set<String> _buildsUsed = {};

EvalConfig? _resolve(String alias) {
  final accuracy = botAccuracy(alias);
  if (accuracy != null) {
    return EvalConfig(
      id: alias,
      label: switch (alias) {
        'bot:careful' => 'Careful bot',
        'bot:random' => 'Random bot',
        _ => 'Bot (${(accuracy * 100).round()}% accurate)',
      },
      model: alias,
      effortTier: 'bot',
      effortParam: null,
      thinking: ThinkingMode.none,
      budgetTokens: null,
      maxTokens: 1000,
      inputPricePerMTok: 0,
      outputPricePerMTok: 0,
      kind: ProviderKind.openaiCompatible,
    );
  }
  if (alias.startsWith('local:')) {
    final local = adHocLocalConfig(alias);
    final build = local == null ? null : _builds[local.model];
    if (build == null) return local;
    _buildsUsed.add(local!.model);
    return withSelfHostedBuild(local, build);
  }
  // `provider:model[@effort][@tokN]`, bound to the registry's fixed host.
  return registryConfig(alias) ?? configById(alias);
}

const _flags = {
  'set',
  'harness',
  'teams',
  'role-grid',
  'versus',
  'local-build',
  'repeats',
  'max-boards',
  'skip-boards',
  'concurrency',
  'tier',
  'time-limit',
  'max-cost',
  'skip-games',
  'only-games',
  'out',
  'run-id',
  'origin',
  'providers',
  'help',
};

/// Exits with a clear message instead of guessing. A mistyped flag must never
/// be silently ignored: `--max-board 1` (no "s") used to play EVERY board,
/// which with paid models is an accidental full-set run.
Never _usageError(String message) {
  stderr.writeln(
    'arena_run: $message\n'
    'Run with --help for usage.',
  );
  exit(2);
}

int _positiveInt(Map<String, String> opts, String flag, int fallback) {
  final raw = opts[flag];
  if (raw == null) return fallback;
  final n = int.tryParse(raw);
  if (n == null || n < 1) {
    _usageError('--$flag must be a whole number of at least 1 (got "$raw").');
  }
  return n;
}

Future<void> main(List<String> args) async {
  final opts = _parseArgs(args);
  for (final key in opts.keys) {
    if (!_flags.contains(key)) _usageError('unknown flag --$key.');
  }
  for (final flag in ['set', 'harness', 'teams', 'role-grid', 'versus', 'local-build', 'time-limit', 'max-cost', 'skip-games', 'only-games', 'out', 'run-id', 'origin']) {
    if (opts[flag] == 'true') _usageError('--$flag needs a value.');
  }
  if (opts.containsKey('providers')) {
    stdout.writeln('Registry providers — use as PROVIDER:MODEL[@effort][@tokN]\n');
    for (final p in kProviders) {
      stdout.writeln('  ${p.id.padRight(11)} ${p.name.padRight(30)} '
          '${p.keyEnv.padRight(20)} '
          '${p.verified ? 'verified' : 'UNTESTED'}'
          '${p.effortParam == null ? '' : '  effort: ${p.effortValues.join('|')}'}');
    }
    stdout.writeln('\nUNTESTED = compiled from vendor docs; no game has been '
        'played through it yet.\nIf its first call fails the game is voided, '
        'never rated.');
    exit(0);
  }
  if (opts.containsKey('help') ||
      opts['set'] == null ||
      (opts['teams'] == null && opts['role-grid'] == null)) {
    stdout.writeln(
      'Usage: dart run eval/bin/arena_run.dart --set small-v1 '
      '--teams a,b[,c] [--versus x,y] [--local-build FILE[,FILE]] [--repeats N] [--skip-boards N] [--max-boards N] '
      '[--concurrency N] [--time-limit MIN] [--max-cost USD] [--skip-games N | --only-games N,N] [--out DIR]\nSets: ${listEvalSetIds().join(', ')}',
    );
    exit(opts.containsKey('help') ? 0 : 2);
  }

  if (!listEvalSetIds().contains(opts['set'])) {
    _usageError(
      'unknown eval set "${opts['set']}". '
      'Available: ${listEvalSetIds().join(', ')}.',
    );
  }
  final set = loadEvalSet(opts['set']!);
  final version = versionForSet(set.id);
  final Harness harness;
  if (opts['harness'] != null) {
    final named = harnessById(opts['harness']!);
    if (named == null) {
      _usageError('unknown harness "${opts['harness']}". '
          'Available: ${kHarnesses.map((h) => h.id).join(', ')}.');
    }
    harness = named;
  } else if (version != null) {
    harness = version.harness;
  } else {
    _usageError('eval set "${set.id}" belongs to no arena version; '
        'name a harness with --harness.');
  }
  final offVersion = version == null || version.harness.id != harness.id;
  final maxBoards = _positiveInt(opts, 'max-boards', set.boards.length);
  final skipRaw = opts['skip-boards'] ?? '0';
  final skipBoards = int.tryParse(skipRaw);
  if (skipBoards == null || skipBoards < 0) {
    _usageError('--skip-boards must be a whole number of at least 0 '
        '(got "$skipRaw").');
  }
  if (skipBoards >= set.boards.length) {
    _usageError('--skip-boards $skipBoards leaves no boards: '
        '${set.id} has ${set.boards.length}.');
  }
  RunOrigin? origin;
  if (opts['origin'] != null) {
    try {
      origin = RunOrigin.parse(opts['origin']!);
    } on FormatException catch (e) {
      _usageError('--origin: ${e.message}.');
    }
  }
  final repeats = _positiveInt(opts, 'repeats', 1);
  final concurrency = _positiveInt(opts, 'concurrency', 4);
  final tierArg = opts['tier'] ?? kAutoTierLabel;
  final namedTier = CostTier.parse(tierArg);
  if (namedTier == null && tierArg != kAutoTierLabel) {
    _usageError('--tier must be one of $kAutoTierLabel, '
        '${CostTier.values.map((t) => t.label).join(', ')} '
        '(got "$tierArg").');
  }
  final boards = selectBoards(set.boards, skip: skipBoards, max: maxBoards);
  final timeLimitRaw = opts['time-limit'];
  final timeLimitMin = timeLimitRaw == null ? null : int.tryParse(timeLimitRaw);
  if (timeLimitRaw != null && (timeLimitMin == null || timeLimitMin < 0)) {
    _usageError('--time-limit must be a whole number of minutes, 0 or more '
        '(got "$timeLimitRaw").');
  }
  final timeLimit =
      timeLimitMin == null ? null : Duration(minutes: timeLimitMin);
  final maxCostRaw = opts['max-cost'];
  final maxCost = maxCostRaw == null ? null : double.tryParse(maxCostRaw);
  if (maxCostRaw != null && (maxCost == null || !maxCost.isFinite || maxCost <= 0)) {
    _usageError('--max-cost must be an amount in dollars above 0 '
        '(got "$maxCostRaw").');
  }
  final onlyGames = opts['only-games'];
  if (onlyGames != null && opts['skip-games'] != null) {
    _usageError('--only-games and --skip-games cannot be combined.');
  }
  final skipGamesRaw = opts['skip-games'] ?? '0';
  final skipGames = int.tryParse(skipGamesRaw);
  if (skipGames == null || skipGames < 0) {
    _usageError('--skip-games must be a whole number of at least 0 '
        '(got "$skipGamesRaw").');
  }

  for (final path in (opts['local-build'] ?? '').split(',')) {
    if (path.trim().isEmpty) continue;
    final SelfHostedBuild build;
    try {
      build = SelfHostedBuild.load(path.trim());
    } on FormatException catch (e) {
      _usageError('--local-build ${path.trim()}: ${e.message}.');
    }
    if (_builds.containsKey(build.model)) {
      _usageError('--local-build names two builds for "${build.model}". '
          'One server exposes one build per model id.');
    }
    _builds[build.model] = build;
  }

  List<ArenaTeam> teamsOf(String? csv) => [
    for (final s in (csv ?? '').split(','))
      if (s.trim().isNotEmpty) parseTeam(s, _resolve),
  ];
  final List<ArenaTeam> teams, versus;
  try {
    final grid = [
      for (final s in (opts['role-grid'] ?? '').split(','))
        if (s.trim().isNotEmpty) s.trim(),
    ];
    final seen = <String>{};
    teams = [
      ...teamsOf(opts['teams']),
      for (final spy in grid)
        for (final op in grid) parseTeam('$spy+$op', _resolve),
    ].where((t) => seen.add(t.id)).toList();
    versus = teamsOf(opts['versus']);
  } on FormatException catch (e) {
    stderr.writeln(e.message);
    exit(2);
  }

  // A manifest nobody plays is almost certainly a mistyped model id, and the
  // team it was meant for would silently play unrated.
  final unused = _builds.keys.where((m) => !_buildsUsed.contains(m)).toList();
  if (unused.isNotEmpty) {
    _usageError('--local-build has a manifest for ${unused.map((m) => '"$m"').join(', ')} '
        'but no local: team uses that model id.');
  }

  final started = DateTime.now().toUtc();
  // Second-resolution timestamps collide when CI jobs start together, and a
  // shared run id means shared game ids. A short random suffix fixes that.
  final runId =
      opts['run-id'] ??
      'r${started.toIso8601String().replaceAll(RegExp(r'[-:T]'), '').substring(0, 14)}'
          '-${Random.secure().nextInt(0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
  final outDir = opts['out'] ?? 'eval/results/arena-$runId';
  final schedule = buildSchedule(
    runId: runId,
    teams: teams,
    versus: versus,
    boards: boards,
    repeats: repeats,
  );
  if (schedule.isEmpty) {
    stderr.writeln('Nothing to play: need at least two different teams.');
    exit(2);
  }
  if (skipGames >= schedule.length) {
    _usageError('--skip-games $skipGames leaves no games: the schedule has '
        '${schedule.length}.');
  }
  // Game ids keep their place in the whole schedule, so a resumed run's ids
  // say which games it played.
  final List<ArenaMatch> matches;
  if (onlyGames != null) {
    try {
      matches = selectGames(schedule, onlyGames);
    } on FormatException catch (e) {
      _usageError('--only-games: ${e.message}.');
    }
  } else {
    matches = schedule.sublist(skipGames);
  }
  final tier = namedTier ?? autoTier(matches.length);

  // Every config that plays, by fingerprint.
  final configs = <String, EvalConfig>{
    for (final t in [...teams, ...versus])
      for (final c in [t.spymaster, t.operative]) configFingerprint(c): c,
  };
  final described = {
    for (final e in configs.entries) e.key: describeConfig(e.value),
  };

  CostCap? cap;
  var priceOf = cappedPrices(const {});
  if (maxCost != null) {
    if (unpricedConfigs(configs, described, priceOf).isNotEmpty) {
      priceOf = cappedPrices(await fetchOpenRouterPrices());
    }
    final unpriced = unpricedConfigs(configs, described, priceOf);
    if (unpriced.isNotEmpty) {
      _usageError('--max-cost cannot be kept: no list price is known for '
          '${unpriced.join(', ')}. Add it to eval/src/arena/prices.dart.');
    }
    cap = CostCap(maxCost, gamesPlanned: matches.length);
  }

  // One shared provider per hosted/local config (usage accumulates there).
  // honorRequestedMaxTokens: the harness hands every call the config's token
  // value, and the trace must show what really went on the wire.
  // Bots keep per-game state, so they are created per game instead.
  final shared = <String, LlmProvider>{};
  for (final e in configs.entries) {
    final c = e.value;
    if (botAccuracy(c.model) != null) continue;
    try {
      shared[e.key] = providerForConfig(c, Platform.environment,
          tier: tier, log: stderr.writeln);
    } on MissingKeyException catch (missing) {
      stderr.writeln('$missing');
      exit(3);
    }
  }
  final signInProblem = await anthropicSignInProblem(Platform.environment);
  if (signInProblem != null) {
    stderr.writeln(signInProblem);
    exit(3);
  }
  bool quotaExhausted() => shared.values.any(providerQuotaExhausted);

  final gamesDir = Directory('$outDir/games');
  if (gamesDir.existsSync() && gamesDir.listSync().isNotEmpty) {
    _usageError(
      '$outDir/games already holds game records. Stale files would '
      'be published alongside this run\'s — choose an empty --out.',
    );
  }
  gamesDir.createSync(recursive: true);
  final unrated = [
    for (final c in configs.values)
      if (c.model.startsWith('bot:') == false && !isRanked(c)) c.label,
  ];
  if (unrated.isNotEmpty) {
    stdout.writeln('Note: ${unrated.join(', ')} will play but not be rated on '
        'the public board (no --local-build manifest).');
  }
  if (offVersion) {
    stdout.writeln('Note: ${harness.id} is not the harness ${set.id} is rated '
        'under. These games are listed on the site but never rated.');
  }
  stdout.writeln(
    'Secret Agent Arena run $runId\n'
    '  set:      ${set.id} (${boards.length} of ${set.boards.length} boards)\n'
    '  harness:  ${harness.id} ${harness.fingerprint().substring(0, 12)}\n'
    '  teams:    ${[...teams, ...versus].map((t) => t.label).join(' | ')}\n'
    '  games:    ${matches.length}'
    '${onlyGames != null ? ' (only those named, of ${schedule.length})' : skipGames > 0 ? ' (skipping the first $skipGames of ${schedule.length})' : ''}\n'
    '${timeLimit == null ? '' : '  limit:    no new game after ${timeLimit.inMinutes} min\n'}'
    '  tier:     ${tier.label}'
    '${namedTier == null ? ' (auto: ${tier == CostTier.standard ? 'under' : 'at least'} $kAutoTierMinGames games)' : ''}\n'
    '  out:      $outDir\n',
  );

  var seed = 0;
  ArenaSide sideFor(ArenaTeam t) {
    // A team's two bot roles share ONE instance (the careful bot's spymaster
    // hands its target to its operative); hosted configs share per config.
    final bots = <String, LlmProvider>{};
    ArenaActor actor(EvalConfig c) {
      final fp = configFingerprint(c);
      final provider =
          shared[fp] ??
          bots.putIfAbsent(
            fp,
            () => BotProvider(accuracy: botAccuracy(c.model)!, seed: ++seed),
          );
      return ArenaActor(
        configId: fp,
        provider: provider,
        maxTokens: c.maxTokens,
      );
    }

    return ArenaSide(
      teamId: t.id,
      spymaster: actor(t.spymaster),
      operative: actor(t.operative),
    );
  }

  final queue = Queue<ArenaMatch>.of(matches);
  final summaries = <Map<String, dynamic>>[];
  final rated = <RatedGame>[];
  final failed = <Map<String, String>>[];
  var done = 0;
  var startedGames = 0;
  var timedOut = false;
  // By config: how many calls each served model id answered.
  final servedModels = <String, Map<String, int>>{};
  // Tokens and list-price cost, by team, by config and in total.
  final usage = RunUsage();
  final clock = Stopwatch()..start();

  // run.json is rewritten after every game, so a run that is killed (a CI job
  // at its time limit) still leaves a description of what it finished.
  const pretty = JsonEncoder.withIndent('  ');
  final labels = {
    for (final t in [...teams, ...versus]) t.id: t.label,
  };
  void writeRun({required bool finished}) {
    final unplayed = [
      for (final m in queue)
        {
          'gameId': m.gameId,
          'boardId': m.board.id,
          'red': m.red.id,
          'blue': m.blue.id,
          'replay': m.replay,
        },
    ];
    File('$outDir/run.json').writeAsStringSync(
      pretty.convert({
        'schema': 'saa.run.v1',
        'runId': runId,
        'origin': ?origin?.toJson(),
        'evalSet': set.id,
        'boards': [for (final b in boards) b.id],
        'harness': harness.toJson(),
        'startedAt': started.toIso8601String(),
        if (finished) 'finishedAt': DateTime.now().toUtc().toIso8601String(),
        // False while games are still being played: a file left this way
        // belongs to a run that was killed.
        'finished': finished,
        'args': args,
        'scheduled': schedule.length,
        'skippedAtStart': skipGames,
        'planned': matches.length,
        'played': done,
        'skipped': queue.length,
        'failed': failed,
        'rated': rated.length,
        'voided': summaries.where((s) => s['outcome'] == 'voided').length,
        'aborted': quotaExhausted(),
        'stoppedAtTimeLimit': timedOut,
        if (cap != null)
          'costCap': {...cap.toJson(), 'stopped': cap.stopped && queue.isNotEmpty},
        // Games never started. Started games are always a prefix of the
        // schedule, so `--skip-games resumeSkipGames` with the same teams and
        // boards plays exactly these.
        // With --only-games the unplayed games are scattered, so they are
        // named instead: `--only-games resumeOnlyGames`.
        if (unplayed.isNotEmpty) ...{
          if (onlyGames == null) 'resumeSkipGames': skipGames + startedGames,
          if (onlyGames != null)
            'resumeOnlyGames': queue.map((m) => gameNumber(m.gameId)).join(','),
          'unplayed': unplayed,
        },
        'tier': tier.label,
        // How the tier was chosen: named on the command line, or by auto.
        'tierChosenBy': namedTier == null ? kAutoTierLabel : 'flag',
        // By config: which tier served its calls (as the provider reported it),
        // and how many the discounted tier could not serve. A config whose
        // provider has no such tier is not listed.
        if (tier != CostTier.standard)
          'tierUse': {
            for (final e in shared.entries)
              if (e.value case final TierFallbackProvider p) e.key: p.toJson(),
          },
        // By config: the model ids the provider said answered, with call
        // counts. More than one id under a config means the provider changed
        // the model behind the name during the run.
        'servedModels': servedModels,
        'usage': usage.toJson(),
        'configs': described,
        'teams': labels,
        'games': summaries,
      }),
    );
  }

  Future<void> worker() async {
    while (queue.isNotEmpty) {
      // Either way the queue is left as it is: run.json lists it as unplayed.
      if (quotaExhausted()) break;
      if (timeLimit != null && clock.elapsed >= timeLimit) {
        timedOut = true;
        break;
      }
      if (cap != null && !await cap.admit()) break;
      // Waiting for the cap may have let another worker take the last game,
      // or the time limit pass.
      if (queue.isEmpty || (timeLimit != null && clock.elapsed >= timeLimit)) {
        cap?.release();
        continue;
      }
      final m = queue.removeFirst();
      startedGames++;
      double? cost;
      var floor = 0.0;
      try {
        final record = await playArenaGame(
          harness: harness,
          gameId: m.gameId,
          evalSetId: set.id,
          board: m.board,
          red: sideFor(m.red),
          blue: sideFor(m.blue),
          replay: m.replay,
          runId: runId,
          configs: {
            for (final t in [m.red, m.blue])
              for (final c in [t.spymaster, t.operative])
                configFingerprint(c): described[configFingerprint(c)]!,
          },
        );
        // The full record goes to disk immediately; only a summary stays in
        // memory, so a long run does not hold every prompt it ever sent.
        final full = {...record.toJson(), 'origin': ?origin?.toJson()};
        File('$outDir/games/${m.gameId}.json').writeAsStringSync(jsonEncode(full));
        usage.addGame(full);
        if (cap != null) (:cost, :floor) = gameListCost(full, priceOf);
        final summary = record.toJson(withCalls: false)..remove('events');
        summaries.add(summary);
        final r = record.toRatedGame();
        if (r != null) rated.add(r);
        done++;
        for (final e in record.events) {
          for (final c in e.calls) {
            final model = c.servedModel;
            if (model == null) continue;
            final counts = servedModels.putIfAbsent(e.configId, () => {});
            counts[model] = (counts[model] ?? 0) + 1;
          }
        }
        writeRun(finished: false);
        final result = switch (record.outcome) {
          ArenaOutcome.win => '${record.winner} wins (${record.endKind})',
          ArenaOutcome.draw => 'draw',
          ArenaOutcome.voided => 'VOID: ${record.endReason}',
        };
        stdout.writeln(
          '[$done/${matches.length}] ${m.board.id} '
          '${m.red.label} vs ${m.blue.label} -> $result, ${record.turns} turns',
        );
      } catch (e, st) {
        // One game failing (a full disk, an engine bug) must not take the whole
        // run — and every game already paid for — down with it. It is reported
        // in run.json and the run carries on.
        failed.add({'gameId': m.gameId, 'boardId': m.board.id, 'error': '$e'});
        stderr.writeln(
          '!! ${m.gameId} (${m.board.id}) failed and was skipped: '
          '$e\n$st',
        );
      } finally {
        cap?.finished(cost, atLeast: floor);
      }
    }
  }

  await Future.wait(
    List.generate(min(concurrency, matches.length), (_) => worker()),
  );

  final skipped = queue.length;
  final ratings = computeRatings(rated);
  final leaderboard = {
    'evalSet': set.id,
    'harness': harness.toJson(),
    'scope': 'this run only',
    ...ratings.toJson(),
    'labels': labels,
  };
  File(
    '$outDir/leaderboard.json',
  ).writeAsStringSync(pretty.convert(leaderboard));
  File(
    '$outDir/leaderboard.md',
  ).writeAsStringSync(_markdown(ratings, labels, set.id, harness.id, usage));
  writeRun(finished: true);

  stdout.writeln('\n${_markdown(ratings, labels, set.id, harness.id, usage)}');
  if (quotaExhausted()) {
    stdout.writeln(
      '!! Aborted: a provider account is out of quota or credits (Anthropic '
      'workspace usage limit, OpenAI insufficient_quota or no credits, Gemini '
      'prepayment depleted or project spend cap reached). $skipped game(s) were skipped, not voided.',
    );
  }
  if (timedOut) {
    stdout.writeln(
      '!! Stopped at the ${timeLimit!.inMinutes}-minute limit with '
      '${queue.length} game(s) not started. To play them, run again with the '
      'same teams and boards and '
      '${onlyGames == null ? '--skip-games ${skipGames + startedGames}' : '--only-games ${queue.map((m) => gameNumber(m.gameId)).join(',')}'}.',
    );
  }
  if (cap != null) {
    stdout.writeln('Cost cap: \$${cap.spent.toStringAsFixed(2)} of '
        '\$${cap.max.toStringAsFixed(2)} at list price.');
  }
  if (cap != null && cap.stopped && queue.isNotEmpty) {
    stdout.writeln(
      '!! Stopped at the cost cap with ${queue.length} game(s) not started. '
      'To play them, agree a new cap and run again with the same teams and '
      'boards and '
      '${onlyGames == null ? '--skip-games ${skipGames + startedGames}' : '--only-games ${queue.map((m) => gameNumber(m.gameId)).join(',')}'}.',
    );
  }
  for (final e in servedModels.entries) {
    if (e.value.length > 1) {
      stdout.writeln(
        '!! ${described[e.key]?['label'] ?? e.key} was answered by more than '
        'one model id: ${e.value.keys.join(', ')}.',
      );
    }
  }
  stdout.writeln(
    'Wrote $outDir/{games/*.json, run.json, leaderboard.json, '
    'leaderboard.md}',
  );
  if (failed.isNotEmpty) {
    stderr.writeln(
      '${failed.length} game(s) failed — see "failed" in run.json.',
    );
    exit(1);
  }
  exit(0);
}

String _markdown(
  RatingResult r,
  Map<String, String> labels,
  String setId,
  String harnessId,
  RunUsage usage,
) {
  final b = StringBuffer()
    ..writeln('## Leaderboard — $setId · $harnessId (this run only)')
    ..writeln()
    ..writeln('| # | Team | Elo | 95% CI | Games | W–L–D | Output tok/game | List \$/game |')
    ..writeln('|---|---|---:|---|---:|---|---:|---:|');
  for (var i = 0; i < r.teams.length; i++) {
    final t = r.teams[i];
    final wins = (t.wins - t.draws / 2).round();
    final losses = (t.losses - t.draws / 2).round();
    final per = usage.teamPerGame(t.team);
    final cost = per.listCostPerGame;
    b.writeln(
      '| ${i + 1} | ${labels[t.team] ?? t.team} | '
      '${t.elo.toStringAsFixed(0)} | '
      '${t.ciLow.toStringAsFixed(0)}–${t.ciHigh.toStringAsFixed(0)} | '
      '${t.games} | $wins–$losses–${t.draws} | '
      '${per.outputTokensPerGame ?? '—'} | '
      '${cost == null ? '—' : '\$${cost.toStringAsFixed(3)}'} |',
    );
  }
  b
    ..writeln()
    ..writeln(
      '${r.games} rated games · first mover won '
      '${(r.firstMoveWinProb * 100).toStringAsFixed(0)}% between equal teams'
      '${r.components > 1 ? ' · WARNING: ${r.components} groups of teams '
                'never played each other' : ''}'
      '${r.converged ? '' : ' · WARNING: fit did not converge'}',
    )
    ..writeln()
    ..writeln(usage.summaryLine());
  return b.toString();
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
