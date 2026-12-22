// Builds the static Secret Agent Arena site from game records.
//
//   dart run eval/bin/arena_site.dart --records DIR[,DIR...] --out build/arena
//
// --records  One or more directories searched recursively for game records
//            (`saa.game.v1` JSON, as written by arena_run under games/).
// --out      Output directory. Receives the web UI (copied from arena/web)
//            plus data/index.json, data/games/<id>.json (compact summaries) and
//            data/traces/<id>.json (full records, loaded on demand).
//            Position-bank runs (`saa.positionrun.v1`) found in the same
//            directories are copied to data/positions/<runId>.json.
// --web      Where the UI lives (default arena/web).
// --notice   Optional banner text shown on every page (e.g. "Demo data").
// --trace-base  Absolute https URL that full traces are loaded from, ending in
//            `/` (e.g. the storage account's `.../data/traces/`). The page
//            then fetches `<base><id>.json` instead of `data/traces/<id>.json`,
//            and the page's Content-Security-Policy allows that origin. Used by
//            deploy.sh so the Static Web App need not hold the traces. Default:
//            traces load from the same site, as before.
// --run-server  https origin of the community-runs server (arena_server.dart),
//            e.g. `https://runs.example.com`. The page then offers runs on a
//            visitor's own API keys, and its CSP allows that origin. Default:
//            not offered.
// --include-unranked  Also RATE games involving unranked configs (test bots,
//            `local:` endpoints with no declared build). Demos and
//            development only.
//
// The output is plain files: serve it from any static host.

import 'dart:convert';
import 'dart:io';

import '../src/arena/eval_sets.dart';
import '../src/arena/game_record.dart';
import '../src/arena/insights_trace.dart';
import '../src/arena/position_bank.dart';
import '../src/arena/record_validation.dart';
import '../src/arena/site_builder.dart';
import '../src/arena/versions.dart';

void main(List<String> args) {
  final opts = <String, String>{};
  for (var i = 0; i < args.length; i++) {
    if (args[i] == '--include-unranked') {
      opts['include-unranked'] = 'true';
    } else if (args[i].startsWith('--') && i + 1 < args.length) {
      opts[args[i].substring(2)] = args[++i];
    }
  }
  final recordDirs = (opts['records'] ?? '').split(',').where((s) => s.isNotEmpty);
  final outDir = opts['out'];
  if (recordDirs.isEmpty || outDir == null) {
    stderr.writeln('Usage: dart run eval/bin/arena_site.dart '
        '--records DIR[,DIR...] --out DIR [--web arena/web]');
    exit(2);
  }
  final webDir = Directory(opts['web'] ?? 'arena/web');
  final traceBase = opts['trace-base'];
  Uri? traceOrigin;
  if (traceBase != null) {
    final u = Uri.tryParse(traceBase);
    if (u == null || u.scheme != 'https' || u.host.isEmpty || !traceBase.endsWith('/') ||
        u.hasQuery || u.hasFragment) {
      stderr.writeln('--trace-base must be an https URL ending in "/": $traceBase');
      exit(2);
    }
    traceOrigin = Uri(scheme: u.scheme, host: u.host, port: u.hasPort ? u.port : null);
  }

  final runServer = opts['run-server'];
  if (runServer != null) {
    final u = Uri.tryParse(runServer);
    // Visitors' API keys are sent here, so nothing but a bare https origin.
    if (u == null || u.scheme != 'https' || u.host.isEmpty || u.origin != runServer) {
      stderr.writeln('--run-server must be an https origin with no path: $runServer');
      exit(2);
    }
  }
  final extraOrigins = [?traceOrigin?.toString(), ?runServer];

  final out = Directory(outDir);
  if (webDir.existsSync()) {
    for (final f in webDir.listSync(recursive: true).whereType<File>()) {
      final rel = f.path.substring(webDir.path.length + 1);
      final target = File('${out.path}/$rel');
      target.parent.createSync(recursive: true);
      f.copySync(target.path);
    }
    // The page's CSP names every origin it may fetch from. Traces served from
    // elsewhere and the community-runs server are added for fetch()
    // (connect-src), nothing more.
    if (extraOrigins.isNotEmpty) {
      final page = File('${out.path}/index.html');
      const anchor = "connect-src 'self'";
      final html = page.existsSync() ? page.readAsStringSync() : '';
      if (!html.contains(anchor)) {
        stderr.writeln('index.html has no "$anchor" CSP to extend');
        exit(2);
      }
      page.writeAsStringSync(html.replaceFirst(
          anchor, '$anchor ${extraOrigins.join(' ')}'));
    }
  } else {
    stderr.writeln('warning: no web UI found at ${webDir.path}; writing data only');
  }
  Directory('${out.path}/data/games').createSync(recursive: true);
  Directory('${out.path}/data/traces').createSync(recursive: true);
  Directory('${out.path}/data/positions').createSync(recursive: true);

  Map<String, dynamic> summarize(Map<String, dynamic> record) => {
        ...record,
        'events': [
          for (final e in (record['events'] as List).cast<Map<String, dynamic>>())
            // Each reveal keeps its own token count before the calls go.
            withGuessTokens(e)..remove('calls')
        ],
      };

  // ONE RECORD AT A TIME. A trace is ~100 KB; holding them all would cost a
  // gigabyte per couple of thousand games. Each is validated, written out, and
  // dropped — only its compact summary stays in memory for the index.
  //
  // Directories are read in the order given and the FIRST record with a given
  // id wins: deploy.sh lists the already-published records first, so a run that
  // reuses a game id can never replace a game that is already public.
  final summaries = <Map<String, dynamic>>[];
  final positionRuns = <Map<String, dynamic>>[];
  final seenRuns = <String>{};
  final seen = <String>{};
  final rejected = <String>[];
  var duplicates = 0;
  for (final dir in recordDirs) {
    final d = Directory(dir);
    if (!d.existsSync()) {
      stderr.writeln('No such records directory: $dir');
      exit(2);
    }
    final files = d.listSync(recursive: true).whereType<File>().toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    for (final f in files) {
      if (!f.path.endsWith('.json')) continue;
      Object? decoded;
      try {
        decoded = jsonDecode(f.readAsStringSync());
      } catch (_) {
        rejected.add('${f.path}: not valid JSON');
        continue;
      }
      // A position-bank run: kept whole on the site, summarised in the index.
      if (decoded is Map<String, dynamic> && decoded['schema'] == kPositionRunSchema) {
        final problem = validatePositionRun(decoded);
        if (problem != null) {
          rejected.add('${f.path}: $problem');
        } else if (seenRuns.add(decoded['runId'] as String)) {
          positionRuns.add({...decoded}..remove('results'));
          File('${out.path}/data/positions/${decoded['runId']}.json')
              .writeAsStringSync(jsonEncode(decoded));
        } else {
          duplicates++;
        }
        continue;
      }
      // Other JSON lives beside the records (run.json, leaderboard.json).
      if (decoded is! Map<String, dynamic> ||
          decoded['schema'] != kGameRecordSchema) {
        continue;
      }
      final problem = validateGameRecord(decoded);
      if (problem != null) {
        rejected.add('${f.path}: $problem');
        continue;
      }
      final id = decoded['gameId'] as String;
      if (!seen.add(id)) {
        duplicates++;
        continue;
      }
      final summary = summarize(decoded);
      summaries.add(summary);
      // Safe as file names: validateGameRecord pinned the id to [A-Za-z0-9_-].
      File('${out.path}/data/games/$id.json').writeAsStringSync(jsonEncode(summary));
      File('${out.path}/data/traces/$id.json').writeAsStringSync(jsonEncode(decoded));
    }
  }

  final sets = {
    for (final v in kArenaVersions) v.id: [for (final id in v.setIds) loadEvalSet(id)]
  };
  final index = buildSite(
    records: summaries,
    versions: kArenaVersions,
    setsOf: (v) => sets[v.id]!,
    now: DateTime.now(),
    notice: opts['notice'],
    includeUnranked: opts.containsKey('include-unranked'),
    positionRuns: positionRuns,
  );
  File('${out.path}/data/index.json').writeAsStringSync(
      jsonEncode({...index.json, 'traceBase': ?traceBase, 'runServer': ?runServer}));

  if (duplicates > 0) {
    stderr.writeln('warning: $duplicates record(s) reused a game id that was '
        'already present and were IGNORED (the first one wins).');
  }
  if (rejected.isNotEmpty) {
    stderr.writeln('warning: ${rejected.length} record(s) were REJECTED and '
        'left out:');
    for (final r in rejected.take(20)) {
      stderr.writeln('  $r');
    }
  }

  stdout.writeln('Built ${out.path}: ${summaries.length} games'
      '${positionRuns.isEmpty ? '' : ', ${positionRuns.length} position-bank run(s)'}.');
  for (final v in (index.json['versions'] as List).cast<Map>()) {
    final totals = v['totals'] as Map;
    stdout.writeln('${v['id']} (${(v['harness'] as Map)['id']}): '
        '${totals['games']} games, ${totals['inScope']} rated, '
        '${totals['otherHarness']} under another harness, '
        '${totals['unranked']} unranked.');
    for (final set in (v['evalSets'] as List).cast<Map>()) {
      final lb = (v['leaderboards'] as Map)[set['id']] as Map;
      stdout.writeln('  ${set['id']}: ${lb['games']} rated games, '
          '${(lb['teams'] as List).length} teams');
    }
  }
}
