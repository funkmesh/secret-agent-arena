// Turns a pile of game records into everything the public site shows.
//
// The site is STATIC: this produces one index.json (leaderboards, runs, game
// list, insights) plus, per game, a compact summary and a full-trace file the
// viewer loads only when someone opens the reasoning. There is no server on
// the read path — nothing to keep running, nothing to cold-start.
//
// Scope is enforced here. A leaderboard covers exactly one eval set and one
// harness fingerprint: a game counts toward every set that contains its board
// (the sets nest), and a game played under any other harness is listed but
// never rated alongside these.

import 'eval_sets.dart';
import 'harness.dart';
import 'insights.dart';
import 'labels.dart';
import 'notable_games.dart';
import 'prices.dart';
import 'ratings.dart';
import 'role_ratings.dart';
import 'run_catalog.dart';
import 'run_origin.dart';
import 'spend.dart';
import 'versions.dart';

/// Schema of one version's index (leaderboards, insights, games, runs).
const String kSiteSchema = 'saa.site.v1';

/// Schema of the whole site: every version, each shaped as [kSiteSchema].
const String kMultiSiteSchema = 'saa.site.v2';

/// A team is PROVISIONAL on a set until it has played this share of the set's
/// boards. Its rating is shown, flagged, and its interval is wide anyway.
const double kProvisionalCoverage = 0.5;

class SiteIndex {
  final Map<String, dynamic> json;
  const SiteIndex(this.json);
}

String _teamLabel(Map team, Map configs) {
  String label(String fp) {
    final c = configs[fp] as Map?;
    return (c == null ? null : siteLabel(c)) ?? fp;
  }
  final spy = team['spymaster'] as String, op = team['operative'] as String;
  return spy == op ? label(spy) : '${label(spy)} (clues) + ${label(op)} (guesses)';
}

/// The label of the team on [side] of [record], from the record alone.
String teamLabelOf(Map record, String side) =>
    _teamLabel(record[side] as Map, (record['configs'] as Map?) ?? const {});

/// The one version [record] belongs to (see [buildSite]). [versions] is newest
/// first.
ArenaVersion versionOfRecord(Map record, List<ArenaVersion> versions) {
  final h = record['harness'] as Map?;
  for (final v in versions) {
    if (v.harness.fingerprint() == h?['fingerprint']) return v;
  }
  for (final v in versions) {
    if (v.harness.id == h?['id']) return v;
  }
  return versions.last;
}

/// Builds the whole site: one index per arena version, newest first.
///
/// Every record lands in exactly one version: the one whose harness
/// fingerprint it carries; failing that, the one whose harness id it names
/// (listed there as "other harness", never rated); failing that, the oldest.
///
/// The top level keeps `generatedAt`, `notice` and a `runs` list across all
/// versions, because the publish workflow reads those from the live site.
SiteIndex buildSite({
  required List<Map<String, dynamic>> records,
  required List<ArenaVersion> versions,
  required List<EvalSet> Function(ArenaVersion) setsOf,
  required DateTime now,
  RatingOptions ratingOptions = const RatingOptions(),
  String? notice,
  bool includeUnranked = false,

  /// Position-bank runs (position_bank.dart), already validated. Each is shown
  /// on the tab of the version whose harness it was played under.
  List<Map<String, dynamic>> positionRuns = const [],
}) {
  final assigned = {for (final v in versions) v.id: <Map<String, dynamic>>[]};
  for (final r in records) {
    assigned[versionOfRecord(r, versions).id]!.add(r);
  }
  final built = [
    for (final v in versions)
      {
        'id': v.id,
        'title': v.title,
        'summary': v.summary,
        'positions': _positionRuns(positionRuns, v, includeUnranked),
        ...buildSiteIndex(
          records: assigned[v.id]!,
          sets: setsOf(v),
          harness: v.harness,
          now: now,
          ratingOptions: ratingOptions,
          includeUnranked: includeUnranked,
        ).json,
      }
  ];
  // The tab a visitor lands on: the newest version that has rated games.
  final withGames = built.where((b) => ((b['totals'] as Map)['inScope'] as int) > 0);
  final allRuns = [
    for (final b in built)
      for (final r in (b['runs'] as List)) {...(r as Map), 'version': b['id']}
  ]..sort((a, b) =>
      (b['startedAt'] as String).compareTo(a['startedAt'] as String));
  return SiteIndex({
    'schema': kMultiSiteSchema,
    'generatedAt': now.toUtc().toIso8601String(),
    if (notice != null && notice.trim().isNotEmpty) 'notice': notice.trim(),
    'defaultVersion': built.isEmpty
        ? null
        : (withGames.isEmpty ? built.first : withGames.first)['id'],
    'versions': built,
    // What the "Request a run" page offers, and at what price.
    'catalog': buildRunCatalog(),
    'runs': allRuns,
    'totals': {
      'games': records.length,
      // Every version's list-price spend added up.
      'spend': double.parse(built
          .fold<double>(0, (a, b) => a + (((b['spend'] as Map?)?['total'] as num?) ?? 0))
          .toStringAsFixed(4)),
      'estimatedLocal': double.parse(built
          .fold<double>(0, (a, b) => a + (((b['spend'] as Map?)?['estimatedLocal'] as num?) ?? 0))
          .toStringAsFixed(4)),
    },
  });
}

/// The position-bank runs played under [version]'s harness, newest first,
/// without their per-position results. Runs are comparable only when they
/// share a bank, a position count and a panel, so each carries that as `group`.
List<Map<String, dynamic>> _positionRuns(
    List<Map<String, dynamic>> runs, ArenaVersion version, bool includeUnranked) {
  final fingerprint = version.harness.fingerprint();
  final seen = <String>{};
  final out = <Map<String, dynamic>>[];
  for (final r in runs) {
    if ((r['harness'] as Map)['fingerprint'] != fingerprint) continue;
    if (!seen.add(r['runId'] as String)) continue;
    final config = r['config'] as Map, panel = (r['panel'] as List).cast<Map>();
    // Test bots and undeclared local endpoints are never shown as results.
    final ranked = [config, ...panel].every((c) => c['ranked'] != false);
    if (!ranked && !includeUnranked) continue;
    final bank = r['bank'] as Map;
    out.add({
      'runId': r['runId'],
      'startedAt': r['startedAt'],
      'bank': {'id': bank['id'], 'positions': bank['positions'], 'of': bank['of']},
      'config': {'id': config['id'], 'label': siteLabel(config)},
      'panel': [for (final p in panel) {'id': p['id'], 'label': siteLabel(p)}],
      'group': '${bank['sha256']}|${bank['positions']}|'
          '${panel.map((p) => p['id']).join('+')}',
      'summary': r['summary'],
    });
  }
  out.sort((a, b) => (b['startedAt'] as String).compareTo(a['startedAt'] as String));
  return out;
}

/// One version's index. [records] are game records as decoded JSON — summaries
/// suffice (no calls).
SiteIndex buildSiteIndex({
  required List<Map<String, dynamic>> records,
  required List<EvalSet> sets,
  required Harness harness,
  required DateTime now,
  RatingOptions ratingOptions = const RatingOptions(),

  /// Shown as a banner on every page, e.g. to say the data is a demo.
  String? notice,

  /// Rate games that involve UNRANKED configs too (scripted bots, `local:`
  /// endpoints with no declared build). For demos and development only —
  /// never for the public site.
  bool includeUnranked = false,
}) {
  final fingerprint = harness.fingerprint();
  final configs = withSiteLabels({
    for (final r in records)
      ...((r['configs'] as Map?) ?? const {}).cast<String, dynamic>(),
  });
  final teams = <String, Map<String, dynamic>>{};
  // Self-hosted: the operator served the model themselves and declared its
  // build. Rated, but always shown with a badge.
  bool selfHosted(Map c, Object? fp) => (c[fp] as Map?)?['selfHosted'] == true;
  for (final r in records) {
    final c = (r['configs'] as Map?) ?? const {};
    for (final side in ['red', 'blue']) {
      final t = r[side] as Map;
      teams.putIfAbsent(
          t['teamId'] as String,
          () => {
                'id': t['teamId'],
                'label': _teamLabel(t, configs),
                'spymaster': t['spymaster'],
                'operative': t['operative'],
                'mixed': t['spymaster'] != t['operative'],
                if (selfHosted(c, t['spymaster']) ||
                    selfHosted(c, t['operative']))
                  'selfHosted': true,
              });
    }
  }
  bool anySelfHosted(Map r) => ((r['configs'] as Map?) ?? const {})
      .values
      .any((c) => (c as Map)['selfHosted'] == true);

  bool sameHarness(Map r) =>
      (r['harness'] as Map?)?['fingerprint'] == fingerprint;

  // A config is unranked when its record says so (`ranked: false`): a test
  // bot, or an endpoint whose URL the caller chose and whose build nobody
  // declared — which could leak the hidden key from spymaster to operative.
  // (A self-hosted config, with a declared build, is recorded as ranked.)
  // Records written before the flag existed are all hosted Claude games,
  // hence the default.
  bool allRanked(Map r) => ((r['configs'] as Map?) ?? const {})
      .values
      .every((c) => (c as Map)['ranked'] != false);
  bool inScope(Map r) => sameHarness(r) && (includeUnranked || allRanked(r));
  final scoped = records.where(inScope).toList();

  final leaderboards = <String, dynamic>{};
  final insights = <String, dynamic>{};
  for (final set in sets) {
    final boardIds = {for (final b in set.boards) b.id};
    final games = [
      for (final r in scoped)
        if (boardIds.contains(r['boardId'])) r
    ];
    leaderboards[set.id] =
        _leaderboard(games, boardIds.length, teams, configs, ratingOptions);
    insights[set.id] =
        _insights(games, leaderboards[set.id] as Map<String, dynamic>, teams,
            harness.forfeitLossStreak);
  }

  // Overall insights span EVERY in-scope game. The widest set's leaderboard
  // is the one rated over all of them (the sets nest).
  final widest = sets.isEmpty
      ? null
      : sets.reduce((a, b) => a.boards.length >= b.boards.length ? a : b);
  final overall = buildOverallInsights(
    games: scoped,
    ratedTeams: widest == null
        ? const []
        : ((leaderboards[widest.id] as Map)['teams'] as List)
            .cast<Map<String, dynamic>>(),
    teams: teams,
    configs: configs,
  );

  // Clue-giving and guessing rated apart, over every rated in-scope game.
  // Ratings from the widest set, and only for teams that have played enough of
  // it: a provisional rating would make upsets out of noise.
  final elo = <String, num>{
    if (widest != null)
      for (final t in ((leaderboards[widest.id] as Map)['teams'] as List).cast<Map>())
        if (t['provisional'] != true) t['team'] as String: t['elo'] as num,
  };
  final notable = findNotableGames([
    for (final r in scoped)
      if (r['outcome'] != 'voided') r
  ], elo);

  final roles = computeRoleRatings([
    for (final r in scoped)
      if (r['outcome'] != 'voided')
        RoleGame(
          aSpymaster: (r['red'] as Map)['spymaster'] as String,
          aOperative: (r['red'] as Map)['operative'] as String,
          bSpymaster: (r['blue'] as Map)['spymaster'] as String,
          bOperative: (r['blue'] as Map)['operative'] as String,
          aStarts: r['startingTeam'] == 'red',
          score: r['outcome'] == 'draw' ? 0.5 : (r['winner'] == 'red' ? 1 : 0),
        )
  ]).toJson();
  for (final c in (roles['configs'] as List).cast<Map<String, dynamic>>()) {
    c['label'] = ((configs[c['config']] as Map?)?['label'] ?? c['config']).toString();
  }

  // Runs, newest first.
  final runs = <String, Map<String, dynamic>>{};
  for (final r in records) {
    final id = (r['runId'] as String?) ?? '';
    if (id.isEmpty) continue;
    final run = runs.putIfAbsent(
        id,
        () => {
              'runId': id,
              'evalSet': r['evalSet'],
              'startedAt': r['startedAt'],
              // Who asked for it. Absent = the maintainer.
              'origin': ?r['origin'],
              'games': 0,
              'rated': 0,
              'voided': 0,
              'teams': <String>{},
              'inScope': false,
            });
    run['games'] = (run['games'] as int) + 1;
    if (r['outcome'] == 'voided') {
      run['voided'] = (run['voided'] as int) + 1;
    } else if (inScope(r)) {
      run['rated'] = (run['rated'] as int) + 1;
    }
    // A run is "in scope" if ANY of its games is — not whichever record
    // happened to be read first.
    if (inScope(r)) run['inScope'] = true;
    if ((r['startedAt'] as String).compareTo(run['startedAt'] as String) < 0) {
      run['startedAt'] = r['startedAt'];
    }
    (run['teams'] as Set<String>)
      ..add((r['red'] as Map)['teamId'] as String)
      ..add((r['blue'] as Map)['teamId'] as String);
  }
  // List-price spend over EVERY game of this version, rated or not.
  final spend = buildSpend(records, configs);
  final runCost = spend.remove('runs') as Map<String, dynamic>;
  final partialRuns = (spend.remove('partialRuns') as List).toSet();
  final runList = runs.values
      .map((r) => {
            ...r,
            'teams': (r['teams'] as Set<String>).toList()..sort(),
            if (runCost[r['runId']] != null) 'cost': runCost[r['runId']],
            if (partialRuns.contains(r['runId'])) 'costPartial': true,
          })
      .toList()
    ..sort((a, b) =>
        (b['startedAt'] as String).compareTo(a['startedAt'] as String));

  final gameList = [
    for (final r in records)
      {
        'gameId': r['gameId'],
        'runId': r['runId'] ?? '',
        'boardId': r['boardId'],
        'replay': r['replay'] ?? 0,
        'red': (r['red'] as Map)['teamId'],
        'blue': (r['blue'] as Map)['teamId'],
        'startingTeam': r['startingTeam'],
        'outcome': r['outcome'],
        'winner': r['winner'],
        'endKind': r['endKind'],
        'turns': r['turns'],
        'startedAt': r['startedAt'],
        'inScope': inScope(r),
        'otherHarness': !sameHarness(r),
        'unranked': !allRanked(r),
        if (anySelfHosted(r)) 'selfHosted': true,
        if ((r['origin'] as Map?)?['kind'] == RunOrigin.ownKeys) 'community': true,
      }
  ]..sort((a, b) =>
      (b['startedAt'] as String).compareTo(a['startedAt'] as String));

  return SiteIndex({
    'schema': kSiteSchema,
    'generatedAt': now.toUtc().toIso8601String(),
    if (notice != null && notice.trim().isNotEmpty) 'notice': notice.trim(),
    'harness': harness.toJson(),
    // The day the list prices behind every "$ per game" were last reviewed.
    'pricesAsOf': kPricesAsOf,
    'evalSets': [
      for (final s in sets)
        {
          'id': s.id,
          'title': s.title,
          'description': s.description,
          'boards': s.boards.length,
        }
    ],
    'configs': configs,
    'teams': teams,
    'leaderboards': leaderboards,
    'insights': insights,
    'overall': overall.json,
    'notable': notable,
    'roles': roles,
    'spend': spend,
    'runs': runList,
    'games': gameList,
    'totals': {
      'games': records.length,
      'inScope': scoped.length,
      'otherHarness': records.where((r) => !sameHarness(r)).length,
      'unranked': records.where((r) => sameHarness(r) && !allRanked(r)).length,
      'selfHosted': scoped.where(anySelfHosted).length,
    },
  });
}

RatedGame? _rated(Map r) {
  if (r['outcome'] == 'voided') return null;
  return RatedGame(
    teamA: (r['red'] as Map)['teamId'] as String,
    teamB: (r['blue'] as Map)['teamId'] as String,
    aStarts: r['startingTeam'] == 'red',
    score: r['outcome'] == 'draw' ? 0.5 : (r['winner'] == 'red' ? 1 : 0),
  );
}

Map<String, dynamic> _leaderboard(List<Map<String, dynamic>> games,
    int boardCount, Map<String, Map<String, dynamic>> teams,
    Map<String, dynamic> configs, RatingOptions o) {
  final rated = [for (final g in games) _rated(g)].whereType<RatedGame>().toList();
  final result = computeRatings(rated, o);

  // Per-team colour beyond the rating.
  final boards = <String, Set<String>>{};
  final assassin = <String, int>{}, forfeit = <String, int>{};
  final voided = <String, int>{}, turnSum = <String, int>{};
  final outTokens = <String, int>{}, tokenGames = <String, int>{};
  // List-price cost, from the games whose every call reported its tokens and
  // whose every config has a known price.
  final cost = <String, double>{}, costGames = <String, int>{};
  final unverifiedPrice = <String>{};
  final prices = <String, ModelPrice?>{};
  ModelPrice? priceOf(Object? fp) => prices.putIfAbsent('$fp', () {
        final c = configs[fp] as Map?;
        return priceFor(c?['provider'] as String?, c?['model'] as String?);
      });
  final h2h = <String, Map<String, Map<String, num>>>{};
  for (final g in games) {
    final red = (g['red'] as Map)['teamId'] as String;
    final blue = (g['blue'] as Map)['teamId'] as String;
    // A team against itself carries no information. The rating fit already
    // ignores it; without this it still inflated turns, assassin losses and
    // board coverage, and produced a head-to-head cell against itself.
    if (red == blue) continue;
    if (g['outcome'] == 'voided') {
      for (final t in [red, blue]) {
        voided[t] = (voided[t] ?? 0) + 1;
      }
      continue;
    }
    for (final t in [red, blue]) {
      boards.putIfAbsent(t, () => {}).add(g['boardId'] as String);
      turnSum[t] = (turnSum[t] ?? 0) + (g['turns'] as int);
    }
    // Output tokens per team, from the games that reported any.
    for (final side in ['red', 'blue']) {
      final id = (g[side] as Map)['teamId'] as String;
      // A game counts only if EVERY one of the team's events reported; a
      // partly reported game would drag the average down.
      var sum = 0, events = 0, reportedEvents = 0;
      var dollars = 0.0, pricedEvents = 0, anyUnverified = false;
      for (final e in (g['events'] as List? ?? const [])) {
        if ((e as Map)['team'] != side) continue;
        events++;
        if (e['outputTokens'] is int) {
          sum += e['outputTokens'] as int;
          reportedEvents++;
          final price = priceOf(e['configId']);
          if (price != null && e['inputTokens'] is int) {
            dollars += price.cost(e['inputTokens'] as int, e['outputTokens'] as int);
            pricedEvents++;
            if (!price.verified) anyUnverified = true;
          }
        }
      }
      if (events > 0 && reportedEvents == events) {
        outTokens[id] = (outTokens[id] ?? 0) + sum;
        tokenGames[id] = (tokenGames[id] ?? 0) + 1;
      }
      if (events > 0 && pricedEvents == events) {
        cost[id] = (cost[id] ?? 0) + dollars;
        costGames[id] = (costGames[id] ?? 0) + 1;
        if (anyUnverified) unverifiedPrice.add(id);
      }
    }
    final winner = g['winner'] as String?;
    if (winner != null) {
      final loser = winner == 'red' ? blue : red;
      if (g['endKind'] == 'assassin') assassin[loser] = (assassin[loser] ?? 0) + 1;
      if (g['endKind'] == 'forfeit') forfeit[loser] = (forfeit[loser] ?? 0) + 1;
    }
    void tally(String a, String b, String key) {
      final cell = h2h.putIfAbsent(a, () => {}).putIfAbsent(
          b, () => {'w': 0, 'l': 0, 'd': 0});
      cell[key] = cell[key]! + 1;
    }

    if (winner == null) {
      tally(red, blue, 'd');
      tally(blue, red, 'd');
    } else {
      final w = winner == 'red' ? red : blue, l = winner == 'red' ? blue : red;
      tally(w, l, 'w');
      tally(l, w, 'l');
    }
  }

  double? costPerGame(String team) => (costGames[team] ?? 0) == 0
      ? null
      : cost[team]! / costGames[team]!;
  // The cost frontier: teams that no other team beats on BOTH counts — rated
  // at least as high for no more money (and better on one of the two).
  bool onFrontier(TeamRating t) {
    final mine = costPerGame(t.team);
    if (mine == null) return false;
    for (final other in result.teams) {
      final theirs = costPerGame(other.team);
      if (other.team == t.team || theirs == null) continue;
      if (theirs <= mine && other.elo >= t.elo && (theirs < mine || other.elo > t.elo)) {
        return false;
      }
    }
    return true;
  }

  return {
    ...result.toJson(),
    'boards': boardCount,
    'teams': [
      for (final t in result.teams)
        {
          ...t.toJson(),
          'label': teams[t.team]?['label'] ?? t.team,
          'boardsPlayed': boards[t.team]?.length ?? 0,
          'coverage': boardCount == 0
              ? 0.0
              : (boards[t.team]?.length ?? 0) / boardCount,
          'provisional': boardCount == 0 ||
              (boards[t.team]?.length ?? 0) / boardCount < kProvisionalCoverage,
          'assassinLosses': assassin[t.team] ?? 0,
          'forfeitLosses': forfeit[t.team] ?? 0,
          'voided': voided[t.team] ?? 0,
          // Null when no game reported usage — never a made-up zero.
          'outputTokensPerGame': (tokenGames[t.team] ?? 0) == 0
              ? null
              : (outTokens[t.team]! / tokenGames[t.team]!).round(),
          // USD at list prices. Null when a price or a token count is
          // missing — never a guess.
          'costPerGame': costPerGame(t.team) == null
              ? null
              : double.parse(costPerGame(t.team)!.toStringAsFixed(4)),
          if (costPerGame(t.team) != null) ...{
            'costGames': costGames[t.team],
            'costVerified': !unverifiedPrice.contains(t.team),
            'costFrontier': onFrontier(t),
          },
          'avgTurns': t.games == 0
              ? 0.0
              : double.parse(
                  ((turnSum[t.team] ?? 0) / t.games).toStringAsFixed(1)),
        }
    ],
    'headToHead': h2h,
  };
}

/// Plain-language observations, each backed by numbers in the leaderboard.
/// Deterministic on purpose: an insight a reader cannot trace to the data is
/// not worth publishing.
List<Map<String, String>> _insights(List<Map<String, dynamic>> games,
    Map<String, dynamic> board, Map<String, Map<String, dynamic>> teams,
    int forfeitStreak) {
  final out = <Map<String, String>>[];
  void add(String kind, String text) => out.add({'kind': kind, 'text': text});
  final ranked = (board['teams'] as List).cast<Map<String, dynamic>>();
  final ratedGames = games.where((g) => g['outcome'] != 'voided').toList();
  if (ranked.isEmpty || ratedGames.isEmpty) return out;

  String name(Map t) => t['label'] as String;
  String elo(num v) => v.toStringAsFixed(0);

  final top = ranked.first;
  if (ranked.length > 1) {
    final second = ranked[1];
    final clear = (top['ciLow'] as num) > (second['ciHigh'] as num);
    final gap = (top['elo'] as num) - (second['elo'] as num);
    if (gap < 0.5) {
      // "leads ... 0 ahead of" reads as nonsense.
      add('leader',
          '${name(top)} and ${name(second)} are level at ${elo(top['elo'] as num)} Elo.');
    } else {
      add(
          'leader',
          '${name(top)} leads at ${elo(top['elo'] as num)} Elo, '
              '${elo(gap)} ahead of '
              '${name(second)}. '
              '${clear ? 'Their 95% intervals do not overlap, so the lead is solid.' : 'Their 95% intervals overlap, so more games could still reorder them.'}');
    }
  }

  final byAssassin = ratedGames.where((g) => g['endKind'] == 'assassin').length;
  add(
      'assassin',
      '${(100 * byAssassin / ratedGames.length).toStringAsFixed(0)}% of rated '
          'games ($byAssassin of ${ratedGames.length}) ended with a team '
          'revealing the assassin.');
  final worst = ranked
      .where((t) => (t['games'] as int) >= 4)
      .fold<Map<String, dynamic>?>(null, (best, t) {
    double rate(Map x) => (x['assassinLosses'] as int) / (x['games'] as int);
    return best == null || rate(t) > rate(best) ? t : best;
  });
  if (worst != null && (worst['assassinLosses'] as int) > 0) {
    add(
        'assassin',
        '${name(worst)} is the most assassin-prone: it lost '
            '${worst['assassinLosses']} of its ${worst['games']} games that way.');
  }

  final fm = board['firstMoveWinProb'] as num;
  add(
      'first-move',
      'Between equally rated teams the side that moves first is estimated to '
          'win ${(fm * 100).toStringAsFixed(0)}% of the time'
          '${(fm - 0.5).abs() < 0.05 ? ' — moving first is worth little here.' : '.'}');

  final forfeits =
      ranked.fold<int>(0, (s, t) => s + (t['forfeitLosses'] as int));
  final voided = games.length - ratedGames.length;
  if (forfeits > 0 || voided > 0) {
    String were(int n) => n == 1 ? '1 game was' : '$n games were';
    add(
        'reliability',
        [
          if (forfeits > 0)
            '${were(forfeits)} lost by forfeit (a team could not produce a '
                'legal move $forfeitStreak turns running).',
          if (voided > 0)
            '${were(voided)} voided by provider failures and left unrated.',
        ].join(' '));
  }

  final provisional = ranked.where((t) => t['provisional'] == true).length;
  if (provisional > 0) {
    add(
        'coverage',
        '$provisional of ${ranked.length} teams are provisional: they have '
            'played under half of this set\'s boards.');
  }
  if ((board['components'] as int) > 1) {
    add(
        'coverage',
        'Some teams have never been compared, even through common opponents '
            '(${board['components']} separate groups). Rankings ACROSS groups '
            'rest on the prior alone.');
  }
  return out;
}
