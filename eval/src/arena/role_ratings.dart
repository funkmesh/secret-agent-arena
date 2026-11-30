// Rates clue-giving and guessing SEPARATELY.
//
// The leaderboard rates teams. Almost every team is one model in both chairs,
// so a team rating cannot say whether a model wins because it gives good clues
// or because it guesses well. This fit can, wherever the games allow it:
//
//     P(A beats B) = sigmoid( s[A's spymaster] + o[A's operative]
//                           − s[B's spymaster] − o[B's operative] + h·x )
//
// with one clue-giving strength `s` and one guessing strength `o` per config
// (x = +1 when A moves first, h the first-move term, as in ratings.dart).
//
// IDENTIFIABILITY — the part that keeps this honest. Games between same-model
// teams only pin down the SUM s + o of each config. MIXED teams (model A's
// clues, model B's guesses) add exactly this: how A and B DIFFER as
// clue-givers, and how they differ as guessers. They never say how a model's
// clue-giving compares with its OWN guessing — adding a constant to every `s`
// in a group and taking it off every `o` changes no prediction. So:
//
//   * configs are put in GROUPS linked by mixed teams they have played in;
//   * a config is `separated` only with at least [kMinMixedGames] games as
//     half of a mixed team, and only then are its numbers reported;
//   * each role is centred on the average of the group's separated configs.
//     Within a group and within a role, differences between configs are what
//     the games support. Across groups, or between a config's two roles, the
//     numbers mean nothing — and for a config that is not separated, none are
//     given: an even split there would be an assumption, not a finding.
//
// Numbers are Elo-scaled (400 points ≈ 10:1 odds). They are not comparable
// with team Elo.

import 'dart:math';
import 'dart:typed_data';

import 'ratings.dart' show ArenaPrng;

/// Mixed-team games a config needs before its roles are reported apart.
const int kMinMixedGames = 10;

const double _eloPerLogit = 400 / ln10;

/// One rated game with its four chairs. [score] is from A's point of view.
class RoleGame {
  final String aSpymaster, aOperative, bSpymaster, bOperative;
  final bool aStarts;
  final double score;
  const RoleGame({
    required this.aSpymaster,
    required this.aOperative,
    required this.bSpymaster,
    required this.bOperative,
    required this.aStarts,
    required this.score,
  });

  bool get aMixed => aSpymaster != aOperative;
  bool get bMixed => bSpymaster != bOperative;
}

class RoleRating {
  final String config;

  /// Elo-scaled, centred on the average separated config of [group]. Null
  /// when this config is not [separated].
  final double? clue, clueLow, clueHigh;
  final double? guess, guessLow, guessHigh;

  /// Configs linked by mixed teams share a group; numbers compare only within
  /// one. Null when not [separated].
  final int? group;
  final int gamesAsSpymaster, gamesAsOperative;

  /// Games this config played as half of a mixed team.
  final int mixedGames;

  /// Whether the split between [clue] and [guess] rests on data.
  final bool separated;
  const RoleRating({
    required this.config,
    required this.clue,
    required this.clueLow,
    required this.clueHigh,
    required this.guess,
    required this.guessLow,
    required this.guessHigh,
    required this.group,
    required this.gamesAsSpymaster,
    required this.gamesAsOperative,
    required this.mixedGames,
    required this.separated,
  });

  Map<String, dynamic> toJson() => {
        'config': config,
        'clue': _r(clue),
        'clueLow': _r(clueLow),
        'clueHigh': _r(clueHigh),
        'guess': _r(guess),
        'guessLow': _r(guessLow),
        'guessHigh': _r(guessHigh),
        'group': group,
        'gamesAsSpymaster': gamesAsSpymaster,
        'gamesAsOperative': gamesAsOperative,
        'mixedGames': mixedGames,
        'separated': separated,
      };
}

double? _r(double? v) => v == null ? null : (v * 10).roundToDouble() / 10;

class RoleRatingResult {
  final List<RoleRating> configs;
  final int games;
  final int mixedGames;
  final bool converged;
  const RoleRatingResult(
      {required this.configs,
      required this.games,
      required this.mixedGames,
      required this.converged});

  Map<String, dynamic> toJson() => {
        'games': games,
        'mixedGames': mixedGames,
        'minMixedGames': kMinMixedGames,
        'converged': converged,
        'configs': [for (final c in configs) c.toJson()],
      };
}

double _sigmoid(double z) => 1 / (1 + exp(-z));
double _logSigmoid(double z) => z >= 0 ? -log(1 + exp(-z)) : z - log(1 + exp(z));

/// A game as (parameter index, coefficient) pairs; chairs that cancel are gone.
class _Row {
  final List<int> idx;
  final List<double> coef;
  final double score;
  const _Row(this.idx, this.coef, this.score);
}

List<_Row> _rows(List<RoleGame> games, Map<String, int> index) {
  final c = index.length;
  final rows = <_Row>[];
  for (final g in games) {
    final v = <int, double>{};
    void add(int i, double d) => v[i] = (v[i] ?? 0) + d;
    add(index[g.aSpymaster]!, 1);
    add(c + index[g.aOperative]!, 1);
    add(index[g.bSpymaster]!, -1);
    add(c + index[g.bOperative]!, -1);
    add(2 * c, g.aStarts ? 1 : -1);
    final keys = v.keys.where((k) => v[k] != 0).toList()..sort();
    rows.add(_Row(keys, [for (final k in keys) v[k]!], g.score));
  }
  return rows;
}

/// Newton's method on the regularised log-likelihood. Every parameter has a
/// proper prior (as in ratings.dart), so the problem is strictly concave.
({Float64List p, bool converged}) _fit(List<_Row> rows, int configs,
    {required double priorGames, required double firstMovePriorGames, Float64List? start}) {
  final dim = 2 * configs + 1;
  var p = start != null ? Float64List.fromList(start) : Float64List(dim);
  double prior(int k) => k == dim - 1 ? firstMovePriorGames : priorGames;
  double objective(Float64List q) {
    var ll = 0.0;
    for (final r in rows) {
      var z = 0.0;
      for (var k = 0; k < r.idx.length; k++) {
        z += r.coef[k] * q[r.idx[k]];
      }
      ll += r.score * _logSigmoid(z) + (1 - r.score) * _logSigmoid(-z);
    }
    for (var k = 0; k < dim; k++) {
      ll += prior(k) * 0.5 * (_logSigmoid(q[k]) + _logSigmoid(-q[k]));
    }
    return ll;
  }

  final grad = Float64List(dim), a = Float64List(dim * dim);
  var converged = false;
  for (var iter = 0; iter < 100; iter++) {
    grad.fillRange(0, dim, 0);
    a.fillRange(0, dim * dim, 0);
    for (final r in rows) {
      var z = 0.0;
      for (var k = 0; k < r.idx.length; k++) {
        z += r.coef[k] * p[r.idx[k]];
      }
      final prob = _sigmoid(z), res = r.score - prob, w = prob * (1 - prob);
      for (var k = 0; k < r.idx.length; k++) {
        grad[r.idx[k]] += res * r.coef[k];
        for (var m = 0; m < r.idx.length; m++) {
          a[r.idx[k] * dim + r.idx[m]] += w * r.coef[k] * r.coef[m];
        }
      }
    }
    for (var k = 0; k < dim; k++) {
      final s = _sigmoid(p[k]);
      grad[k] += prior(k) * (0.5 - s);
      a[k * dim + k] += prior(k) * s * (1 - s);
    }
    // Cholesky solve of a·step = grad.
    final l = Float64List(dim * dim);
    for (var i = 0; i < dim; i++) {
      for (var j = 0; j <= i; j++) {
        var sum = a[i * dim + j];
        for (var k = 0; k < j; k++) {
          sum -= l[i * dim + k] * l[j * dim + k];
        }
        l[i * dim + j] = i == j ? sqrt(max(sum, 1e-12)) : sum / l[j * dim + j];
      }
    }
    final y = Float64List(dim), step = Float64List(dim);
    for (var i = 0; i < dim; i++) {
      var sum = grad[i];
      for (var k = 0; k < i; k++) {
        sum -= l[i * dim + k] * y[k];
      }
      y[i] = sum / l[i * dim + i];
    }
    for (var i = dim - 1; i >= 0; i--) {
      var sum = y[i];
      for (var k = i + 1; k < dim; k++) {
        sum -= l[k * dim + i] * step[k];
      }
      step[i] = sum / l[i * dim + i];
    }
    // Backtracking line search.
    final before = objective(p);
    var t = 1.0;
    Float64List next = p;
    for (var tries = 0; tries < 30; tries++) {
      next = Float64List(dim);
      for (var k = 0; k < dim; k++) {
        next[k] = p[k] + t * step[k];
      }
      if (objective(next) >= before - 1e-12) break;
      t /= 2;
    }
    var moved = 0.0;
    for (var k = 0; k < dim; k++) {
      moved = max(moved, (next[k] - p[k]).abs());
    }
    p = next;
    if (moved < 1e-9) {
      converged = true;
      break;
    }
  }
  return (p: p, converged: converged);
}

/// Fits role ratings over [games]. Deterministic for a given set of games.
RoleRatingResult computeRoleRatings(
  List<RoleGame> games, {
  double priorGames = 1,
  double firstMovePriorGames = 20,
  int bootstrapRounds = 200,
  int seed = 20261129,
}) {
  // A team against an identical team carries no information.
  final rated = [
    for (final g in games)
      if (!(g.aSpymaster == g.bSpymaster && g.aOperative == g.bOperative)) g
  ];
  final ids = <String>{
    for (final g in rated) ...[g.aSpymaster, g.aOperative, g.bSpymaster, g.bOperative]
  }.toList()
    ..sort();
  final index = {for (var k = 0; k < ids.length; k++) ids[k]: k};
  final c = ids.length;
  if (c == 0) {
    return const RoleRatingResult(configs: [], games: 0, mixedGames: 0, converged: true);
  }
  // Canonical order, so the result never depends on the order games arrived.
  String key(RoleGame g) =>
      '${g.aSpymaster}|${g.aOperative}|${g.bSpymaster}|${g.bOperative}|${g.aStarts}|${g.score}';
  final sorted = [...rated]..sort((x, y) => key(x).compareTo(key(y)));
  final rows = _rows(sorted, index);
  final point = _fit(rows, c,
      priorGames: priorGames, firstMovePriorGames: firstMovePriorGames);

  // Who has played in mixed teams, and which configs those teams link.
  final asSpy = List<int>.filled(c, 0), asOp = List<int>.filled(c, 0);
  final mixed = List<int>.filled(c, 0);
  final parent = List<int>.generate(c, (k) => k);
  int find(int a) {
    while (parent[a] != a) {
      parent[a] = parent[parent[a]];
      a = parent[a];
    }
    return a;
  }

  var mixedGames = 0;
  for (final g in rated) {
    asSpy[index[g.aSpymaster]!]++;
    asSpy[index[g.bSpymaster]!]++;
    asOp[index[g.aOperative]!]++;
    asOp[index[g.bOperative]!]++;
    if (g.aMixed || g.bMixed) mixedGames++;
    for (final (spy, op, isMixed) in [
      (g.aSpymaster, g.aOperative, g.aMixed),
      (g.bSpymaster, g.bOperative, g.bMixed),
    ]) {
      if (!isMixed) continue;
      final i = index[spy]!, j = index[op]!;
      mixed[i]++;
      mixed[j]++;
      final a = find(i), b = find(j);
      if (a != b) parent[a > b ? a : b] = a > b ? b : a;
    }
  }
  final separated = [for (var k = 0; k < c; k++) mixed[k] >= kMinMixedGames];
  // Groups numbered in order of first appearance among the sorted ids.
  final groupIds = <int, int>{};
  final group = <int?>[
    for (var k = 0; k < c; k++)
      separated[k] ? groupIds.putIfAbsent(find(k), () => groupIds.length) : null
  ];

  // Each role in Elo, centred on the average SEPARATED config of its group.
  List<double> centred(Float64List p, int offset) {
    final sum = <int, double>{}, n = <int, int>{};
    for (var k = 0; k < c; k++) {
      final g = group[k];
      if (g == null) continue;
      sum[g] = (sum[g] ?? 0) + p[offset + k];
      n[g] = (n[g] ?? 0) + 1;
    }
    return [
      for (var k = 0; k < c; k++)
        group[k] == null
            ? 0
            : (p[offset + k] - sum[group[k]]! / n[group[k]]!) * _eloPerLogit
    ];
  }

  final clue = centred(point.p, 0), guess = centred(point.p, c);
  final clueSamples = [for (var k = 0; k < c; k++) <double>[]];
  final guessSamples = [for (var k = 0; k < c; k++) <double>[]];
  final rng = ArenaPrng(seed);
  for (var b = 0; b < bootstrapRounds; b++) {
    final sample = [for (var i = 0; i < rows.length; i++) rows[rng.nextInt(rows.length)]];
    final f = _fit(sample, c,
        priorGames: priorGames, firstMovePriorGames: firstMovePriorGames, start: point.p);
    final cs = centred(f.p, 0), gs = centred(f.p, c);
    for (var k = 0; k < c; k++) {
      clueSamples[k].add(cs[k]);
      guessSamples[k].add(gs[k]);
    }
  }
  double pct(List<double> xs, double q, double fallback) {
    if (xs.isEmpty) return fallback;
    final s = [...xs]..sort();
    return s[min(s.length - 1, max(0, (q * (s.length - 1)).round()))];
  }

  return RoleRatingResult(
    games: rated.length,
    mixedGames: mixedGames,
    converged: point.converged,
    configs: [
      for (var k = 0; k < c; k++)
        RoleRating(
          config: ids[k],
          clue: separated[k] ? clue[k] : null,
          clueLow: separated[k] ? pct(clueSamples[k], 0.025, clue[k]) : null,
          clueHigh: separated[k] ? pct(clueSamples[k], 0.975, clue[k]) : null,
          guess: separated[k] ? guess[k] : null,
          guessLow: separated[k] ? pct(guessSamples[k], 0.025, guess[k]) : null,
          guessHigh: separated[k] ? pct(guessSamples[k], 0.975, guess[k]) : null,
          group: group[k],
          gamesAsSpymaster: asSpy[k],
          gamesAsOperative: asOp[k],
          mixedGames: mixed[k],
          separated: separated[k],
        )
    ],
  );
}
