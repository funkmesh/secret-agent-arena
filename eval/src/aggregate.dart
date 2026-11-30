// Turns raw GameResults into per-config standings, a head-to-head matrix, a
// token/cost table, and a Markdown leaderboard.

import 'eval_anthropic_provider.dart';
import 'eval_config.dart';
import 'game_runner.dart';
import 'metrics.dart';
import 'report.dart';

class ConfigStats {
  final EvalConfig config;
  int games = 0;
  int wins = 0;
  int losses = 0;
  int undecided = 0; // errored / turn-limit, no winner
  int assassinLosses = 0; // this config's team revealed the assassin
  int fallbackTurns = 0;
  int turnSum = 0; // over decisive games this config played
  int decisiveGames = 0;

  ConfigStats(this.config);

  double get winRate => decisiveGames == 0 ? 0 : wins / decisiveGames;
  double get avgTurns => decisiveGames == 0 ? 0 : turnSum / decisiveGames;
}

class Aggregate {
  final List<EvalConfig> configs;
  final List<GameResult> results;
  final Map<String, UsageTotals> usageByConfig;

  late final Map<String, ConfigStats> stats;
  // h2h[a][b] = games where config a beat config b.
  late final Map<String, Map<String, int>> h2h;

  Aggregate({
    required this.configs,
    required this.results,
    required this.usageByConfig,
  }) {
    stats = {for (final c in configs) c.id: ConfigStats(c)};
    h2h = {
      for (final a in configs)
        a.id: {for (final b in configs) b.id: 0}
    };
    _compute();
  }

  void _compute() {
    for (final r in results) {
      final red = stats[r.redConfigId];
      final blue = stats[r.blueConfigId];
      red?.games++;
      blue?.games++;
      red?.fallbackTurns += r.redFallbacks;
      blue?.fallbackTurns += r.blueFallbacks;

      if (r.winnerConfigId == null) {
        red?.undecided++;
        blue?.undecided++;
        continue;
      }

      final winnerId = r.winnerConfigId!;
      final loserId = winnerId == r.redConfigId ? r.blueConfigId : r.redConfigId;
      stats[winnerId]?.wins++;
      stats[loserId]?.losses++;
      stats[winnerId]?.decisiveGames++;
      stats[loserId]?.decisiveGames++;
      stats[winnerId]?.turnSum += r.turns;
      stats[loserId]?.turnSum += r.turns;
      h2h[winnerId]?[loserId] = (h2h[winnerId]?[loserId] ?? 0) + 1;

      if (r.assassinTriggered && r.assassinTeam != null) {
        final loserByAssassin =
            r.assassinTeam == 'red' ? r.redConfigId : r.blueConfigId;
        stats[loserByAssassin]?.assassinLosses++;
      }
    }
  }

  /// The raw aggregate plus derived quality metrics and insights — this is
  /// exactly what results.json carries and what the report/dashboard render.
  Map<String, dynamic> toJson() => enrichResults(_baseJson());

  Map<String, dynamic> _baseJson() => {
        'generatedAt': DateTime.now().toUtc().toIso8601String(),
        'configs': [for (final c in configs) c.toJson()],
        'standings': [
          for (final c in _ranked())
            {
              'id': c.config.id,
              'label': c.config.label,
              'games': c.games,
              'wins': c.wins,
              'losses': c.losses,
              'undecided': c.undecided,
              'winRate': c.winRate,
              'assassinLosses': c.assassinLosses,
              'fallbackTurns': c.fallbackTurns,
              'avgTurns': c.avgTurns,
            }
        ],
        'headToHead': h2h,
        'usage': {
          for (final c in configs)
            c.id: {
              ...?usageByConfig[c.id]?.toJson(),
              'costUsd': usageByConfig[c.id]?.costUsd(c) ?? 0,
            }
        },
        'games': [for (final r in results) r.toJson()],
      };

  List<ConfigStats> _ranked() {
    final list = stats.values.toList();
    list.sort((a, b) {
      final w = b.winRate.compareTo(a.winRate);
      if (w != 0) return w;
      return b.wins.compareTo(a.wins);
    });
    return list;
  }

  String toMarkdown() => buildMarkdownReport(toJson());
}
