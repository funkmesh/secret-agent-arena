// Renders an enriched results map (see metrics.dart) as the Markdown report.
//
// Consumes the same JSON shape that results.json carries, so the report can be
// regenerated from any saved results file, not only from a live run.

String buildMarkdownReport(Map<String, dynamic> enriched) {
  final b = StringBuffer();
  final configs = (enriched['configs'] as List? ?? const []).cast<Map>();
  final standings = (enriched['standings'] as List? ?? const []).cast<Map>();
  final h2h = (enriched['headToHead'] as Map? ?? const {});
  final usage = (enriched['usage'] as Map? ?? const {});
  final summary = (enriched['summary'] as Map? ?? const {});
  final insights = (enriched['insights'] as List? ?? const []).cast<String>();

  String pct(num? v) => '${((v ?? 0) * 100).toStringAsFixed(1)}%';
  String fix(num? v, [int d = 1]) => (v ?? 0).toStringAsFixed(d);

  b.writeln('# Secret Agent Arena model eval');
  b.writeln();
  b.writeln('_Generated ${enriched['generatedAt'] ?? 'n/a'} · '
      '${summary['games'] ?? 0} games (${summary['decisiveGames'] ?? 0} '
      'decisive) · ${configs.length} configs · total est. cost '
      '\$${fix(summary['totalCostUsd'] as num?, 2)}_');
  b.writeln();

  if (insights.isNotEmpty) {
    b.writeln('## Insights');
    b.writeln();
    for (final line in insights) {
      b.writeln('- $line');
    }
    b.writeln();
  }

  b.writeln('## Standings');
  b.writeln();
  b.writeln('| Rank | Config | Win rate | W | L | Undecided | '
      'Assassin losses | Fallback turns | Invalid outputs | Avg turns |');
  b.writeln('|---|---|--:|--:|--:|--:|--:|--:|--:|--:|');
  var rank = 1;
  for (final s in standings) {
    final invalid = (s['invalidOutputCount'] as num? ?? 0).toInt();
    final invalidCell = invalid == 0
        ? '0'
        : '$invalid (${pct(s['invalidOutputRate'] as num?)})';
    b.writeln('| $rank | ${s['label']} | ${pct(s['winRate'] as num?)} | '
        '${s['wins']} | ${s['losses']} | ${s['undecided']} | '
        '${s['assassinLosses']} | ${s['fallbackTurns']} | '
        '$invalidCell | '
        '${fix(s['avgTurns'] as num?)} |');
    rank++;
  }
  b.writeln();
  b.writeln('> Invalid outputs = model responses rejected as unparseable or '
      'rule-breaking, INCLUDING ones a repair retry recovered; the rate is '
      'per API response. Fallback turns = turns lost outright.');
  b.writeln();

  b.writeln('## Clue & guess quality');
  b.writeln();
  b.writeln('| Config | Clues | Avg clue count | Guesses/clue | '
      'Guess accuracy | First-guess accuracy | Cost/game | Cost/win |');
  b.writeln('|---|--:|--:|--:|--:|--:|--:|--:|');
  for (final s in standings) {
    b.writeln('| ${s['label']} | ${s['cluesGiven'] ?? 0} | '
        '${fix(s['avgClueCount'] as num?)} | '
        '${fix(s['guessesPerClue'] as num?)} | '
        '${pct(s['guessAccuracy'] as num?)} | '
        '${pct(s['firstGuessAccuracy'] as num?)} | '
        '\$${fix(s['costPerGame'] as num?, 2)} | '
        '${(s['wins'] as num? ?? 0) > 0 ? '\$${fix(s['costPerWin'] as num?, 2)}' : '—'} |');
  }
  b.writeln();

  b.writeln('## Head-to-head (row beat column, # games)');
  b.writeln();
  final ids = configs.map((c) => c['id'] as String).toList();
  b.write('| vs |');
  for (final id in ids) {
    b.write(' $id |');
  }
  b.writeln();
  b.write('|---|');
  for (final _ in ids) {
    b.write('--:|');
  }
  b.writeln();
  for (final a in ids) {
    b.write('| **$a** |');
    for (final c in ids) {
      if (a == c) {
        b.write(' – |');
      } else {
        b.write(' ${(h2h[a] as Map?)?[c] ?? 0} |');
      }
    }
    b.writeln();
  }
  b.writeln();

  b.writeln('## Tokens, model time & estimated cost');
  b.writeln();
  b.writeln('| Config | API calls | Input tok | Output tok | Out tok/call | '
      'Model time | Sec/call | Out tok/sec | Est. cost (USD) |');
  b.writeln('|---|--:|--:|--:|--:|--:|--:|--:|--:|');
  var totalCost = 0.0;
  for (final c in configs) {
    final u = usage[c['id']] is Map ? usage[c['id']] as Map : const {};
    final cost = (u['costUsd'] as num? ?? 0).toDouble();
    totalCost += cost;
    final calls = (u['calls'] as num? ?? 0).toInt();
    final outTok = (u['outputTokens'] as num? ?? 0).toInt();
    final ms = (u['latencyMs'] as num? ?? 0).toInt();
    final secs = ms / 1000;
    final perCall = calls > 0 ? (secs / calls) : 0.0;
    final tps = secs > 0 ? (outTok / secs) : 0.0;
    b.writeln('| ${c['label']} | $calls | '
        '${u['inputTokens'] ?? 0} | $outTok | '
        '${calls > 0 ? (outTok / calls).toStringAsFixed(0) : '–'} | '
        '${_fmtDuration(secs)} | ${perCall.toStringAsFixed(1)}s | '
        '${tps.toStringAsFixed(1)} | '
        '\$${cost.toStringAsFixed(4)} |');
  }
  b.writeln('| **Total** | | | | | | | | '
      '**\$${totalCost.toStringAsFixed(4)}** |');
  b.writeln();
  b.writeln('> _Model time_ is cumulative wall-clock inside model calls for '
      'that config, summed across concurrently-running games — a measure of '
      'the model\'s own speed, not of the run\'s wall-clock.');
  b.writeln();

  b.writeln('## Config legend');
  b.writeln();
  b.writeln('| Config | Model | Effort | How effort is applied | '
      'Output constraint |');
  b.writeln('|---|---|---|---|---|');
  for (final c in configs) {
    b.writeln('| `${c['id']}` | ${c['model']} | ${c['effortTier']} | '
        '${c['effortMechanism']} | '
        '${c['outputConstraint'] ?? 'unknown (older results file)'} |');
  }
  b.writeln();
  b.writeln('> Note: Haiku 4.5 does not support the `effort` parameter or '
      'adaptive thinking, so its medium/max tiers differ by extended-thinking '
      'budget rather than `output_config.effort`. Sonnet 4.6 and Opus 4.8 use '
      '`output_config.effort` with adaptive thinking.');
  b.writeln();

  return b.toString();
}

/// "12.3s" / "4m 05s" / "1h 12m" — compact enough for a table cell.
String _fmtDuration(double seconds) {
  if (seconds < 60) return '${seconds.toStringAsFixed(1)}s';
  final total = seconds.round();
  if (total < 3600) {
    return '${total ~/ 60}m ${(total % 60).toString().padLeft(2, '0')}s';
  }
  return '${total ~/ 3600}h ${((total % 3600) ~/ 60).toString().padLeft(2, '0')}m';
}
