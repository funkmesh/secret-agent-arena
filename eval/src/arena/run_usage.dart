// What a run used: tokens, and what they cost at list price.
//
// The list ("nominal") cost prices every input and output token at the
// provider's standard list price (prices.dart). It ignores flex and batch
// discounts and prompt-cache savings, so it is an upper bound on the bill and
// the same yardstick for every team whichever tier served it. That is what
// lets a rating be read against what it cost.
//
// A team or config whose price is unknown, or whose provider did not report
// tokens for every call, gets no cost: null, never a guess.
//
// It reads game records as JSON (ArenaGameRecord.toJson(), or a saved
// games/*.json), so the same tally serves a live run and a finished one.

import 'prices.dart';

class _Tally {
  int games = 0;
  int calls = 0;
  int unreported = 0;
  int inputTokens = 0;
  int cachedInputTokens = 0;
  int outputTokens = 0;
  double listCost = 0;
  bool unpriced = false;
  bool unverifiedPrice = false;

  int failed = 0;

  void addCall(Map call, ModelPrice? price) {
    calls++;
    final input = call['inputTokens'], output = call['outputTokens'];
    if (input is! int || output is! int) {
      // A call the provider refused (a 429, a 5xx) reports no usage and is
      // not billed. Only a call that answered without saying what it used
      // leaves the cost unknown.
      if (call['error'] != null) {
        failed++;
      } else {
        unreported++;
      }
      return;
    }
    inputTokens += input;
    cachedInputTokens += (call['cachedInputTokens'] as int?) ?? 0;
    outputTokens += output;
    if (price == null) {
      unpriced = true;
    } else {
      listCost += price.cost(input, output);
      if (!price.verified) unverifiedPrice = true;
    }
  }

  /// Null when any call is unpriced or unreported.
  double? get cost => unpriced || unreported > 0 ? null : listCost;

  Map<String, Object?> toJson() => {
        if (games > 0) 'games': games,
        'calls': calls,
        if (failed > 0) 'failedCalls': failed,
        if (unreported > 0) 'callsWithoutUsage': unreported,
        'inputTokens': inputTokens,
        'cachedInputTokens': cachedInputTokens,
        'outputTokens': outputTokens,
        'listCostUsd': cost == null ? null : _round(cost!),
        if (cost != null && unverifiedPrice) 'priceVerified': false,
        if (games > 0) ...{
          'outputTokensPerGame':
              unreported > 0 ? null : (outputTokens / games).round(),
          'listCostPerGameUsd': cost == null ? null : _round(cost! / games),
        },
      };
}

double _round(double v) => double.parse(v.toStringAsFixed(4));

/// Tallies a run's usage by team, by config and in total, game by game.
class RunUsage {
  final _byTeam = <String, _Tally>{};
  final _byConfig = <String, _Tally>{};
  final _total = _Tally();
  int _voided = 0;

  /// How a call's model is priced; the arena's own table unless told otherwise.
  final ModelPrice? Function(String? provider, String? model) priceOf;
  RunUsage({this.priceOf = priceFor});

  /// List cost of everything added; null when any call is unpriced or
  /// unreported. [listCostFloor] is then the part that is known.
  double? get listCost => _total.cost;
  double get listCostFloor => _total.listCost;

  /// Adds one played game, given as its record's JSON. Its `configs` name
  /// each config's provider and model, which is how calls are priced.
  ///
  /// A voided game counts toward the run's total and its configs (its calls
  /// were made and billed), but not toward a team's per-game figures: it
  /// stopped part-way, and would make a team look cheaper than it plays.
  void addGame(Map game) {
    final configs = (game['configs'] as Map?) ?? const {};
    final voided = game['outcome'] == 'voided';
    final ids = {
      for (final side in ['red', 'blue'])
        side: (game[side] as Map)['teamId'] as String,
    };
    _total.games++;
    if (voided) _voided++;
    if (!voided) {
      for (final id in ids.values.toSet()) {
        _byTeam.putIfAbsent(id, _Tally.new).games++;
      }
    }
    for (final e in (game['events'] as List? ?? const [])) {
      e as Map;
      final fp = e['configId'] as String;
      final c = configs[fp] as Map?;
      final price =
          priceOf(c?['provider'] as String?, c?['model'] as String?);
      final team = voided ? null : _byTeam[ids[e['team']]]!;
      final config = _byConfig.putIfAbsent(fp, _Tally.new);
      for (final call in (e['calls'] as List? ?? const [])) {
        team?.addCall(call as Map, price);
        config.addCall(call as Map, price);
        _total.addCall(call, price);
      }
    }
  }

  /// A team's output tokens and list cost per game; null where unknown.
  ({int? outputTokensPerGame, double? listCostPerGame}) teamPerGame(String id) {
    final t = _byTeam[id];
    if (t == null || t.games == 0) {
      return (outputTokensPerGame: null, listCostPerGame: null);
    }
    return (
      outputTokensPerGame:
          t.unreported > 0 ? null : (t.outputTokens / t.games).round(),
      listCostPerGame: t.cost == null ? null : t.cost! / t.games,
    );
  }

  Map<String, Object?> toJson() => {
        'pricing': 'list price, before tier discounts and cache savings',
        'pricesAsOf': kPricesAsOf,
        'total': {..._total.toJson(), 'voidedGames': _voided},
        // Per team: games that were not voided only.
        'byTeam': {for (final e in _byTeam.entries) e.key: e.value.toJson()},
        'byConfig': {
          for (final e in _byConfig.entries) e.key: e.value.toJson(),
        },
      };

  /// One line for leaderboard.md and the console.
  String summaryLine() {
    String tok(int n) => n >= 1e6
        ? '${(n / 1e6).toStringAsFixed(2)}M'
        : '${(n / 1e3).toStringAsFixed(1)}k';
    final cost = _total.cost;
    final money = cost == null
        ? 'list cost unknown (a price or token count is missing)'
        : '\$${cost.toStringAsFixed(2)} at list price';
    final voided = _voided == 0 ? '' : ' ($_voided voided)';
    return '${_total.games} games played$voided · ${tok(_total.inputTokens)} input '
        '(${tok(_total.cachedInputTokens)} of it cached) and '
        '${tok(_total.outputTokens)} output tokens · $money '
        '(before tier discounts and cache savings; prices as of $kPricesAsOf)';
  }
}
