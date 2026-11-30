// Derives insight metrics from a results.json map.
//
// Works on the JSON shape (not live Dart objects) so the same logic serves
// both a live run (run_eval.dart) and offline regeneration from an old
// results.json (build_dashboard.dart). `enrichResults` is idempotent: every
// derived field is recomputed from the raw `games` log, so re-enriching an
// already-enriched file is safe.

/// Returns a copy of [results] with derived per-config quality metrics merged
/// into each `standings` row, plus top-level `summary` and `insights`.
Map<String, dynamic> enrichResults(Map<String, dynamic> results) {
  final out = Map<String, dynamic>.from(results);
  final games = (results['games'] as List? ?? const []).cast<Map>();
  final standings = (results['standings'] as List? ?? const [])
      .map((s) => Map<String, dynamic>.from(s as Map))
      .toList();
  final usage = (results['usage'] as Map? ?? const {});

  final byId = <String, _Derived>{};
  for (final s in standings) {
    byId[s['id'] as String] = _Derived();
  }

  var assassinGames = 0;
  var decisiveGames = 0;
  var totalDurationMs = 0;
  for (final g in games) {
    if (g['winnerConfigId'] != null) decisiveGames++;
    if (g['assassinTriggered'] == true) assassinGames++;
    totalDurationMs += (g['durationMs'] as num? ?? 0).toInt();
    for (final t in (g['log'] as List? ?? const []).cast<Map>()) {
      final d = byId[t['configId']];
      if (d == null) continue;
      if (t['clueFallback'] != true) {
        d.cluesGiven++;
        d.clueCountSum += (t['clueCount'] as num? ?? 0).toInt();
      }
      // Classify each fallback turn by cause (a turn fails on the clue OR the
      // guess, never both). Older results files predate the *ErrorKind fields;
      // their fallbacks land in neither bucket and the insight says so.
      final kind = t['clueFallback'] == true
          ? t['clueErrorKind']
          : (t['guessFallback'] == true ? t['guessErrorKind'] : null);
      if (kind == 'api') d.apiErrorTurns++;
      if (kind == 'output') d.badOutputTurns++;
      // Attempt-level invalid outputs: EVERY rejected model response, even
      // ones a repair retry recovered — the formatting-reliability signal.
      d.invalidOutputs += (t['clueInvalidOutputs'] as num? ?? 0).toInt() +
          (t['guessInvalidOutputs'] as num? ?? 0).toInt();
      final guesses = (t['guesses'] as List? ?? const []).cast<Map>();
      d.guesses += guesses.length;
      d.correctGuesses += guesses.where((x) => x['correct'] == true).length;
      if (guesses.isNotEmpty) {
        d.firstGuesses++;
        if (guesses.first['correct'] == true) d.firstGuessCorrect++;
      }
    }
  }

  for (final s in standings) {
    final id = s['id'] as String;
    final d = byId[id]!;
    final u = usage[id] is Map ? usage[id] as Map : const {};
    final games = (s['games'] as num? ?? 0).toInt();
    final wins = (s['wins'] as num? ?? 0).toInt();
    final cost = (u['costUsd'] as num? ?? 0).toDouble();
    s['cluesGiven'] = d.cluesGiven;
    s['avgClueCount'] = d.avgClueCount;
    s['guessesPerClue'] = d.cluesGiven == 0 ? 0.0 : d.guesses / d.cluesGiven;
    s['guessAccuracy'] = d.guessAccuracy;
    s['firstGuessAccuracy'] =
        d.firstGuesses == 0 ? 0.0 : d.firstGuessCorrect / d.firstGuesses;
    s['costUsd'] = cost;
    s['costPerGame'] = games == 0 ? 0.0 : cost / games;
    s['costPerWin'] = wins == 0 ? 0.0 : cost / wins;
    s['apiErrorTurns'] = d.apiErrorTurns;
    s['badOutputTurns'] = d.badOutputTurns;
    s['invalidOutputCount'] = d.invalidOutputs;
    // Rate over all responses this config produced (usage.calls counts every
    // successful API round-trip, i.e. every response that could be judged).
    final calls = (u['calls'] as num? ?? 0).toInt();
    s['invalidOutputRate'] =
        calls == 0 ? 0.0 : d.invalidOutputs / calls;
  }

  var totalCost = 0.0;
  var totalCalls = 0;
  for (final u in usage.values) {
    if (u is Map) {
      totalCost += (u['costUsd'] as num? ?? 0).toDouble();
      totalCalls += (u['calls'] as num? ?? 0).toInt();
    }
  }

  out['standings'] = standings;
  out['summary'] = {
    'games': games.length,
    'decisiveGames': decisiveGames,
    'assassinGames': assassinGames,
    'apiCalls': totalCalls,
    'totalCostUsd': totalCost,
    'totalDurationMs': totalDurationMs,
  };
  out['insights'] = buildInsights(out);
  return out;
}

/// Human-readable findings, computed with guards so a tiny or lopsided run
/// never produces a nonsense sentence. Order: strength, effort effect,
/// safety, reliability, economy, style.
List<String> buildInsights(Map<String, dynamic> enriched) {
  final insights = <String>[];
  final standings = (enriched['standings'] as List? ?? const [])
      .cast<Map>()
      .where((s) =>
          ((s['wins'] as num? ?? 0) + (s['losses'] as num? ?? 0)) > 0)
      .toList();
  if (standings.isEmpty) return insights;

  String pct(num v) => '${(v * 100).toStringAsFixed(0)}%';
  String label(Map s) => (s['label'] ?? s['id']).toString();

  // 1. Leader (standings arrive ranked by win rate).
  final top = standings.first;
  final topDecisive =
      ((top['wins'] as num? ?? 0) + (top['losses'] as num? ?? 0)).toInt();
  insights.add('${label(top)} leads the standings with a '
      '${pct(top['winRate'] as num? ?? 0)} win rate over $topDecisive '
      'decisive games.');

  // 2. Effort effect within each model family (max vs medium).
  final byModel = <String, Map<String, Map>>{};
  final configs = (enriched['configs'] as List? ?? const []).cast<Map>();
  for (final s in standings) {
    final cfg = configs.firstWhere((c) => c['id'] == s['id'],
        orElse: () => const {});
    final model = (cfg['model'] ?? '').toString();
    final tier = (cfg['effortTier'] ?? '').toString();
    if (model.isEmpty || tier.isEmpty) continue;
    (byModel[model] ??= {})[tier] = s;
  }
  for (final entry in byModel.entries) {
    final medium = entry.value['medium'];
    final max = entry.value['max'];
    if (medium == null || max == null) continue;
    final delta = ((max['winRate'] as num? ?? 0) -
            (medium['winRate'] as num? ?? 0)) *
        100;
    final family = _familyName(entry.key);
    if (delta.abs() < 5) {
      insights.add('Raising $family from medium to max effort barely moved '
          'its win rate (${delta >= 0 ? '+' : ''}${delta.toStringAsFixed(0)} '
          'points).');
    } else {
      insights.add('Max effort ${delta > 0 ? 'lifted' : 'LOWERED'} '
          '$family\'s win rate by ${delta.abs().toStringAsFixed(0)} '
          'percentage points vs medium.');
    }
  }

  // 3. Assassin safety.
  final assassinProne = standings
      .where((s) => (s['assassinLosses'] as num? ?? 0) > 0)
      .toList()
    ..sort((a, b) => (b['assassinLosses'] as num? ?? 0)
        .compareTo(a['assassinLosses'] as num? ?? 0));
  if (assassinProne.isNotEmpty) {
    final worst = assassinProne.first;
    insights.add('${label(worst)} hit the assassin '
        '${worst['assassinLosses']} time(s) — the riskiest guesser in the '
        'pool.');
  } else {
    insights.add('No team ever revealed the assassin — every loss came from '
        'normal play.');
  }

  // 4. Reliability. A fallback turn is only a formatting signal when the
  // model actually answered ('output'); API/provider failures (timeouts, rate
  // limits, quota exhaustion) say nothing about the model and were previously
  // mislabelled as "unparseable output" — see the Jul 10 run, where a tripped
  // spend cap was reported as an Opus formatting problem.
  final flaky = standings
      .where((s) => (s['fallbackTurns'] as num? ?? 0) > 0)
      .toList()
    ..sort((a, b) => (b['fallbackTurns'] as num? ?? 0)
        .compareTo(a['fallbackTurns'] as num? ?? 0));
  if (flaky.isNotEmpty) {
    final worst = flaky.first;
    final api = (worst['apiErrorTurns'] as num? ?? 0).toInt();
    final bad = (worst['badOutputTurns'] as num? ?? 0).toInt();
    final String causes;
    if (api + bad > 0) {
      final parts = <String>[
        if (bad > 0) '$bad from unparseable or illegal output',
        if (api > 0) '$api from API/provider errors',
      ];
      causes = parts.join(', ');
    } else {
      causes = 'causes not recorded in this results file';
    }
    insights.add('${label(worst)} lost ${worst['fallbackTurns']} turn(s) to '
        'fallbacks ($causes).');
    final anyBadOutput =
        standings.any((s) => (s['badOutputTurns'] as num? ?? 0) > 0);
    if (api > 0 && !anyBadOutput) {
      insights.add('No fallback in this run came from model output — every '
          'one was an API/provider failure, so formatting reliability cannot '
          'be judged from it.');
    }
  } else {
    insights.add('Zero fallback turns: every config produced parseable '
        'clues and guesses all run long.');
  }

  // 4b. Formatting reliability at the ATTEMPT level: every rejected response
  // counts, including ones a repair retry recovered. A fallback-free run can
  // still hide a model that needed constant repairs — this makes it loud.
  final sloppy = standings
      .where((s) => (s['invalidOutputCount'] as num? ?? 0) > 0)
      .toList()
    ..sort((a, b) => (b['invalidOutputRate'] as num? ?? 0)
        .compareTo(a['invalidOutputRate'] as num? ?? 0));
  if (sloppy.isNotEmpty) {
    final worst = sloppy.first;
    insights.add('${label(worst)} produced ${worst['invalidOutputCount']} '
        'invalid output(s) — '
        '${pct(worst['invalidOutputRate'] as num? ?? 0)} of its responses '
        'were rejected (unparseable or rule-breaking) before any repair '
        'retry.');
  }

  // 5. Economy: cheapest cost per win among configs with at least one win.
  final winners = standings
      .where((s) =>
          (s['wins'] as num? ?? 0) > 0 && (s['costPerWin'] as num? ?? 0) > 0)
      .toList()
    ..sort((a, b) =>
        (a['costPerWin'] as num).compareTo(b['costPerWin'] as num));
  if (winners.length >= 2) {
    final cheap = winners.first;
    final dear = winners.last;
    final ratio =
        (dear['costPerWin'] as num) / (cheap['costPerWin'] as num);
    insights.add('${label(cheap)} is the value pick at '
        '\$${(cheap['costPerWin'] as num).toStringAsFixed(2)} per win — '
        '${label(dear)} paid ${ratio.toStringAsFixed(1)}× more per win '
        '(\$${(dear['costPerWin'] as num).toStringAsFixed(2)}).');
  }

  // 6. Clue style: boldest clue-giver and whether the bets paid off.
  final cluers =
      standings.where((s) => (s['cluesGiven'] as num? ?? 0) >= 5).toList()
        ..sort((a, b) =>
            (b['avgClueCount'] as num).compareTo(a['avgClueCount'] as num));
  if (cluers.length >= 2) {
    final bold = cluers.first;
    insights.add('${label(bold)} gave the most ambitious clues '
        '(avg ${(bold['avgClueCount'] as num).toStringAsFixed(1)} targets) '
        'and its operatives guessed at ${pct(bold['guessAccuracy'] as num)} '
        'accuracy.');
  }

  return insights;
}

String _familyName(String modelId) {
  final m = modelId.toLowerCase();
  if (m.contains('haiku')) return 'Haiku';
  if (m.contains('sonnet')) return 'Sonnet';
  if (m.contains('opus')) return 'Opus';
  return modelId;
}

class _Derived {
  int cluesGiven = 0;
  int clueCountSum = 0;
  int guesses = 0;
  int correctGuesses = 0;
  int firstGuesses = 0;
  int firstGuessCorrect = 0;
  int apiErrorTurns = 0; // fallback turns caused by provider/API failures
  int badOutputTurns = 0; // fallback turns caused by unusable model output
  int invalidOutputs = 0; // rejected responses, incl. repaired ones

  double get avgClueCount => cluesGiven == 0 ? 0 : clueCountSum / cluesGiven;
  double get guessAccuracy => guesses == 0 ? 0 : correctGuesses / guesses;
}
