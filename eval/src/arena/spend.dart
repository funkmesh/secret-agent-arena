// What the games have cost: list-price spend per model setting, per run and
// in total.
//
// Every game that was played is counted, whether it was rated, voided or left
// unrated, because every one of them was paid for. That is the difference
// from a team's "$ per game" on the leaderboard, which averages rated games.
//
// This is LIST price: each event's input and output tokens at the model's
// price in prices.dart. It is not the bill. Games sent on a discounted tier
// cost less, cached input costs less, and a model the operator served on
// their own hardware cost nothing per call: those are kept apart as
// `estimated`, priced at what a hosted endpoint would charge.

import 'prices.dart';

double _round(double v) => double.parse(v.toStringAsFixed(4));

/// [records] are game records or summaries (events with token counts).
/// [configs] maps a config id to its record entry (provider, model, label).
Map<String, dynamic> buildSpend(
    List<Map<String, dynamic>> records, Map<String, dynamic> configs) {
  final byConfig = <String, Map<String, dynamic>>{};
  final byRun = <String, double>{};
  // Runs with an event that could not be priced: their cost is a floor.
  final partialRuns = <String>{};
  var unpricedEvents = 0;
  final prices = <String, ModelPrice?>{};
  // Config id -> what each role cost, and in how many games it was played.
  final clueCost = <String, double>{}, guessCost = <String, double>{};
  final clueGames = <String, int>{}, guessGames = <String, int>{};

  for (final r in records) {
    final own = (r['configs'] as Map?) ?? const {};
    final run = (r['runId'] as String?) ?? '';
    final seen = <String>{}, seenRoles = <String>{};
    for (final e in (r['events'] as List? ?? const [])) {
      final id = (e as Map)['configId'];
      if (id is! String) continue;
      final c = (own[id] ?? configs[id]) as Map?;
      // Scripted bots make no calls and cost nothing.
      if (c == null || c['provider'] == 'bot') continue;
      final price = prices.putIfAbsent(id,
          () => priceFor(c['provider'] as String?, c['model'] as String?));
      final row = byConfig.putIfAbsent(
          id,
          () => {
                'config': id,
                'label': (c['label'] ?? id).toString(),
                'model': c['model'],
                'games': 0,
                'inputTokens': 0,
                'outputTokens': 0,
                'cost': price == null ? null : 0.0,
                'unpricedEvents': 0,
                // Served by the operator: an estimate, not money owed.
                'estimated': c['provider'] == 'openaiCompatible',
                if (price != null && !price.verified) 'unverifiedPrice': true,
              });
      if (seen.add(id)) row['games'] = (row['games'] as int) + 1;
      final input = e['inputTokens'], output = e['outputTokens'];
      if (input is! int || output is! int) {
        // The provider reported no usage for this event.
        row['unpricedEvents'] = (row['unpricedEvents'] as int) + 1;
        unpricedEvents++;
        if (run.isNotEmpty) partialRuns.add(run);
        continue;
      }
      row['inputTokens'] = (row['inputTokens'] as int) + input;
      row['outputTokens'] = (row['outputTokens'] as int) + output;
      if (price == null) {
        row['unpricedEvents'] = (row['unpricedEvents'] as int) + 1;
        unpricedEvents++;
        if (run.isNotEmpty) partialRuns.add(run);
        continue;
      }
      final dollars = price.cost(input, output);
      row['cost'] = (row['cost'] as double) + dollars;
      final clues = e['role'] == 'spymaster';
      final costs = clues ? clueCost : guessCost, games = clues ? clueGames : guessGames;
      costs[id] = (costs[id] ?? 0) + dollars;
      if (seenRoles.add('${e['role']} $id')) games[id] = (games[id] ?? 0) + 1;
      // A run's cost is what was owed for it, so local models stay out.
      if (run.isNotEmpty && row['estimated'] != true) {
        byRun[run] = (byRun[run] ?? 0) + dollars;
      }
    }
  }

  var hosted = 0.0, estimated = 0.0;
  for (final row in byConfig.values) {
    final cost = row['cost'] as double?;
    if (cost == null) continue;
    if (row['estimated'] == true) {
      estimated += cost;
    } else {
      hosted += cost;
    }
    row['cost'] = _round(cost);
    // How much of one side of a game is clue-giving, for pricing a team whose
    // two roles are different models. Per game played in each role, so games
    // in a mixed team do not tilt it.
    final id = row['config'] as String;
    final clue = (clueCost[id] ?? 0) / (clueGames[id] ?? 1);
    final guess = (guessCost[id] ?? 0) / (guessGames[id] ?? 1);
    if (clue > 0 && guess > 0) row['clueShare'] = _round(clue / (clue + guess));
  }
  final rows = byConfig.values.toList()
    ..sort((a, b) => ((b['cost'] as num?) ?? -1).compareTo((a['cost'] as num?) ?? -1));
  return {
    'pricesAsOf': kPricesAsOf,
    'games': records.length,
    // Hosted APIs, at list price.
    'total': _round(hosted),
    // Models the operator served, priced as if hosted. Not part of `total`.
    'estimatedLocal': _round(estimated),
    'unpricedEvents': unpricedEvents,
    'configs': rows,
    'runs': {for (final e in byRun.entries) e.key: _round(e.value)},
    'partialRuns': partialRuns.toList()..sort(),
  };
}
