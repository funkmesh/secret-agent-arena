// Tokens and list-price cost of finished arena runs, from their game records.
//
//   dart run eval/bin/run_usage.dart DIR [DIR ...] [--json]
//
// DIR is a run's output directory (it holds games/*.json and run.json).
// Several directories are added up, so a run that was played in blocks reads
// as one. New runs write the same figures to run.json (`usage`) and
// leaderboard.md as they play; this is for runs played before that.

import 'dart:convert';
import 'dart:io';

import '../src/arena/run_usage.dart';

void main(List<String> args) {
  final asJson = args.contains('--json');
  final dirs = args.where((a) => !a.startsWith('--')).toList();
  if (dirs.isEmpty) {
    stderr.writeln('usage: dart run eval/bin/run_usage.dart DIR [DIR ...] [--json]');
    exit(64);
  }
  final usage = RunUsage();
  final labels = <String, String>{};
  for (final dir in dirs) {
    final run = File('$dir/run.json');
    if (run.existsSync()) {
      final teams = (jsonDecode(run.readAsStringSync()) as Map)['teams'];
      if (teams is Map) {
        for (final e in teams.entries) {
          labels['${e.key}'] = '${e.value}';
        }
      }
    }
    final games = Directory('$dir/games');
    if (!games.existsSync()) {
      stderr.writeln('$dir has no games/ directory.');
      exit(66);
    }
    final files = games
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.json'))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    for (final f in files) {
      usage.addGame(jsonDecode(f.readAsStringSync()) as Map);
    }
  }
  final json = usage.toJson();
  if (asJson) {
    stdout.writeln(const JsonEncoder.withIndent('  ').convert(json));
    return;
  }
  stdout
    ..writeln(usage.summaryLine())
    ..writeln()
    ..writeln('| Team | Games | Input tokens | Output tokens | Output tok/game | List \$ | List \$/game |')
    ..writeln('|---|---:|---:|---:|---:|---:|---:|');
  final byTeam = (json['byTeam'] as Map).cast<String, Map>();
  final ids = byTeam.keys.toList()
    ..sort((a, b) => ((byTeam[b]!['listCostPerGameUsd'] as num?) ?? -1)
        .compareTo((byTeam[a]!['listCostPerGameUsd'] as num?) ?? -1));
  for (final id in ids) {
    final t = byTeam[id]!;
    String money(Object? v) => v == null ? '—' : '\$${(v as num).toStringAsFixed(3)}';
    stdout.writeln(
      '| ${labels[id] ?? id} | ${t['games']} | ${t['inputTokens']} | '
      '${t['outputTokens']} | ${t['outputTokensPerGame'] ?? '—'} | '
      '${money(t['listCostUsd'])} | ${money(t['listCostPerGameUsd'])} |',
    );
  }
}
