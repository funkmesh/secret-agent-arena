// Secret Agent Arena ratings: a Bradley–Terry fit reported on the Elo scale.
//
// Why Bradley–Terry and not sequential Elo updates: games arrive in arbitrary
// batches (a CI run here, a bring-your-own-key run there) and classic online
// Elo makes a team's rating depend on the ORDER its games happened to be
// ingested. A maximum-likelihood fit over the whole game set is order-free, so
// re-running the computation always reproduces the same leaderboard — the same
// reason LMArena moved from online Elo to a BT fit. "Order-free" covers the
// confidence intervals too: games are put in a canonical order before the
// bootstrap resamples them.
//
// Model: for a game between teams A and B,
//
//     P(A wins) = sigmoid(thetaA - thetaB + h * x)
//
// where x = +1 when A moves first and -1 when B does, and `h` is the
// first-move advantage. Draws count as half a win each.
//
// Priors (both expressed as virtual games, so they are easy to reason about):
//
//  * Each team plays [RatingOptions.priorGames] virtual games, split evenly
//    win/loss, against a phantom opponent pinned at theta = 0. Without this an
//    undefeated team's MLE is +infinity.
//
//  * The first-move term gets [RatingOptions.firstMovePriorGames] virtual games
//    between equal teams, half won by the side that moved first. This one is
//    deliberately MUCH stronger than the team prior, and it matters: when a
//    schedule is lopsided (one side always moved first — e.g. a run that died
//    before its swapped-orientation games), the data cannot tell "this team is
//    better" from "moving first is a huge edge". With a feeble prior on h the
//    fit blames the first move and a 75% winner shows up as TIED. The
//    first-move edge is a property of the game, not of a pairing, and it is
//    measurably small: the starting side won 95 of 190 recorded decisive games
//    (50.0%, 95% CI 43–57%, so |h| <~ 0.3). Twenty virtual games is a prior SD
//    of ~0.45 logits — comfortably wider than that — so ambiguous wins go to
//    the team, while a balanced schedule of a few hundred games swamps the
//    prior and a real effect is still learned.
//
// Solver: full Newton on the (teams + 1)-dimensional problem with a Cholesky
// solve and a backtracking line search. The priors make the objective strictly
// concave, so this converges globally, in a handful of iterations. (A
// coordinate-wise ascent looks simpler but needs thousands of sweeps at
// realistic game counts and fails silently when capped.)
//
// A leaderboard is always scoped to ONE eval set and ONE harness version:
// callers pass only the games that belong to that scope. Mixing games played
// under different prompts or on different boards would make the fit
// meaningless, so the scoping lives in the caller, not here.

import 'dart:math';
import 'dart:typed_data';

/// One rated game. `score` is from [teamA]'s point of view: 1 win, 0 loss,
/// 0.5 draw. [aStarts] says which side had the first move.
class RatedGame {
  final String teamA;
  final String teamB;
  final bool aStarts;
  final double score;
  const RatedGame({
    required this.teamA,
    required this.teamB,
    required this.aStarts,
    required this.score,
  });
}

class RatingOptions {
  /// Elo assigned to the anchor. With no [anchorTeam] (or an anchor that has
  /// played no rated games) the MEAN of all teams is pinned here instead.
  final double anchorElo;

  /// Team whose rating is pinned to [anchorElo] so numbers stay comparable as
  /// the pool grows. A mean anchor shifts every rating whenever a very strong
  /// or very weak newcomer joins; a fixed reference team does not.
  final String? anchorTeam;

  /// Virtual games per team against the phantom average opponent. Must be > 0.
  final double priorGames;

  /// Virtual games informing the first-move term (see the file header).
  final double firstMovePriorGames;

  /// Bootstrap resamples for the confidence interval (0 disables it).
  final int bootstrapRounds;

  /// Seed for the bootstrap RNG — fixed so a leaderboard is reproducible.
  final int seed;

  const RatingOptions({
    this.anchorElo = 1500,
    this.anchorTeam,
    this.priorGames = 1,
    this.firstMovePriorGames = 20,
    this.bootstrapRounds = 500,
    this.seed = 20260920,
  })  : assert(priorGames > 0, 'priorGames must be > 0 or ratings can diverge'),
        assert(firstMovePriorGames > 0);
}

class TeamRating {
  final String team;
  final double elo;
  final double ciLow; // 2.5th bootstrap percentile (== elo when disabled)
  final double ciHigh; // 97.5th
  final int games;
  final double wins; // draws add 0.5
  final double losses;
  final int draws;

  /// Index of the connected component this team belongs to. Teams in
  /// DIFFERENT components have never been compared, even indirectly — only the
  /// prior relates their ratings, so ranking one above the other is not
  /// supported by any game. A leaderboard should say so.
  final int component;

  const TeamRating({
    required this.team,
    required this.elo,
    required this.ciLow,
    required this.ciHigh,
    required this.games,
    required this.wins,
    required this.losses,
    required this.draws,
    required this.component,
  });

  double get winRate => games == 0 ? 0.0 : wins / games;

  Map<String, dynamic> toJson() => {
        'team': team,
        'elo': _round1(elo),
        'ciLow': _round1(ciLow),
        'ciHigh': _round1(ciHigh),
        'games': games,
        'wins': wins,
        'losses': losses,
        'draws': draws,
        'winRate': double.parse(winRate.toStringAsFixed(4)),
        'component': component,
      };
}

class RatingResult {
  /// Sorted best-first.
  final List<TeamRating> teams;

  /// P(the side moving first wins) between two equally rated teams.
  final double firstMoveWinProb;

  /// Rated games (excludes self-play).
  final int games;

  /// Games where a team met itself. They carry no rating information and are
  /// left out of the fit, the team list and every tally.
  final int selfPlayGames;

  /// Number of connected components in the comparison graph. 1 means every
  /// team is linked to every other through some chain of games.
  final int components;

  /// False if the point estimate or any bootstrap refit failed to converge —
  /// the numbers should not be published.
  final bool converged;

  const RatingResult({
    required this.teams,
    required this.firstMoveWinProb,
    required this.games,
    required this.selfPlayGames,
    required this.components,
    required this.converged,
  });

  Map<String, dynamic> toJson() => {
        'games': games,
        'selfPlayGames': selfPlayGames,
        'components': components,
        'converged': converged,
        'firstMoveWinProb': double.parse(firstMoveWinProb.toStringAsFixed(4)),
        'teams': [for (final t in teams) t.toJson()],
      };
}

const double _eloPerLogit = 400 / ln10; // ≈ 173.72

/// xorshift32 rather than dart:math's Random: the SDK does not promise a
/// stable sequence across versions, and a published confidence interval (or a
/// test expectation) should not move because the toolchain was upgraded.
class ArenaPrng {
  int _s;
  ArenaPrng(int seed) : _s = seed & 0xFFFFFFFF {
    if (_s == 0) _s = 0x9E3779B9;
  }

  int _next() {
    _s ^= (_s << 13) & 0xFFFFFFFF;
    _s ^= _s >> 17;
    _s ^= (_s << 5) & 0xFFFFFFFF;
    _s &= 0xFFFFFFFF;
    return _s;
  }

  /// Uniform integer in [0, n).
  int nextInt(int n) => _next() % n;

  /// Uniform double in [0, 1).
  double nextDouble() => _next() / 4294967296.0;
}

double _round1(double v) => (v * 10).roundToDouble() / 10;

double _sigmoid(double z) => 1 / (1 + exp(-z));

/// log(sigmoid(z)), stable for large |z|.
double _logSigmoid(double z) =>
    z >= 0 ? -log(1 + exp(-z)) : z - log(1 + exp(z));

/// Aggregated results for one (i, j, x) cell: all games where team index `i`
/// met `j` (i < j) with first-move sign `x` from i's point of view.
class _Cell {
  final int i, j;
  final int x; // +1: i started, -1: j started
  double n = 0; // games
  double s = 0; // i's score
  _Cell(this.i, this.j, this.x);
}

class _Fit {
  final Float64List params; // theta[0..T-1], then h
  final bool converged;
  _Fit(this.params, this.converged);
  double get h => params[params.length - 1];
}

/// Computes ratings over [games]. Deterministic for a given SET of games and
/// options — input order does not matter.
RatingResult computeRatings(List<RatedGame> games,
    [RatingOptions options = const RatingOptions()]) {
  final selfPlay = games.where((g) => g.teamA == g.teamB).length;

  // Canonical form: lower team id first, then a total order over games. This
  // is what makes the bootstrap (which resamples by position) order-free.
  final rated = [
    for (final g in games)
      if (g.teamA != g.teamB)
        g.teamA.compareTo(g.teamB) < 0
            ? g
            : RatedGame(
                teamA: g.teamB,
                teamB: g.teamA,
                aStarts: !g.aStarts,
                score: 1 - g.score,
              )
  ]..sort((p, q) {
      var c = p.teamA.compareTo(q.teamA);
      if (c != 0) return c;
      c = p.teamB.compareTo(q.teamB);
      if (c != 0) return c;
      c = (p.aStarts ? 1 : 0).compareTo(q.aStarts ? 1 : 0);
      if (c != 0) return c;
      return p.score.compareTo(q.score);
    });

  final ids = <String>{
    for (final g in rated) ...[g.teamA, g.teamB],
  }.toList()
    ..sort();
  if (ids.isEmpty) {
    return RatingResult(
      teams: const [],
      firstMoveWinProb: 0.5,
      games: 0,
      selfPlayGames: selfPlay,
      components: 0,
      converged: true,
    );
  }
  final index = {for (var k = 0; k < ids.length; k++) ids[k]: k};
  final teamCount = ids.length;

  final point = _fit(_cells(rated, index), teamCount, options);
  var converged = point.converged;
  final elo = _toElo(point.params, ids, options);

  // Bootstrap: resample games with replacement, refit, take percentiles.
  final lows = List<double>.from(elo);
  final highs = List<double>.from(elo);
  if (options.bootstrapRounds > 0 && rated.length > 1) {
    final rng = ArenaPrng(options.seed);
    final samples = [for (var _ in ids) <double>[]];
    for (var b = 0; b < options.bootstrapRounds; b++) {
      final resample = [
        for (var k = 0; k < rated.length; k++) rated[rng.nextInt(rated.length)]
      ];
      final fit = _fit(_cells(resample, index), teamCount, options,
          warmStart: point.params);
      converged = converged && fit.converged;
      final e = _toElo(fit.params, ids, options);
      for (var t = 0; t < teamCount; t++) {
        samples[t].add(e[t]);
      }
    }
    for (var t = 0; t < teamCount; t++) {
      samples[t].sort();
      lows[t] = _percentile(samples[t], 0.025);
      highs[t] = _percentile(samples[t], 0.975);
    }
  }

  // Raw tallies (self-play already excluded).
  final n = List<int>.filled(teamCount, 0);
  final w = List<double>.filled(teamCount, 0);
  final l = List<double>.filled(teamCount, 0);
  final d = List<int>.filled(teamCount, 0);
  for (final g in rated) {
    final a = index[g.teamA]!, b = index[g.teamB]!;
    n[a]++;
    n[b]++;
    w[a] += g.score;
    l[a] += 1 - g.score;
    w[b] += 1 - g.score;
    l[b] += g.score;
    if (g.score == 0.5) {
      d[a]++;
      d[b]++;
    }
  }

  final component = _components(rated, index, teamCount);
  final componentCount =
      component.isEmpty ? 0 : component.reduce((a, b) => a > b ? a : b) + 1;

  final teams = [
    for (var t = 0; t < teamCount; t++)
      TeamRating(
        team: ids[t],
        elo: elo[t],
        ciLow: lows[t],
        ciHigh: highs[t],
        games: n[t],
        wins: w[t],
        losses: l[t],
        draws: d[t],
        component: component[t],
      )
  ]..sort((p, q) {
      final c = q.elo.compareTo(p.elo);
      return c != 0 ? c : p.team.compareTo(q.team);
    });

  return RatingResult(
    teams: teams,
    firstMoveWinProb: _sigmoid(point.h),
    games: rated.length,
    selfPlayGames: selfPlay,
    components: componentCount,
    converged: converged,
  );
}

/// Expected score of a team rated [eloA] against [eloB] (no first-move term).
double expectedScore(double eloA, double eloB) =>
    _sigmoid((eloA - eloB) / _eloPerLogit);

/// [games] must already be canonical (teamA < teamB).
List<_Cell> _cells(List<RatedGame> games, Map<String, int> index) {
  final cells = <int, _Cell>{};
  final teamCount = index.length;
  for (final g in games) {
    final i = index[g.teamA]!, j = index[g.teamB]!;
    final x = g.aStarts ? 1 : -1;
    final key = (i * teamCount + j) * 2 + (x > 0 ? 1 : 0);
    final cell = cells.putIfAbsent(key, () => _Cell(i, j, x));
    cell.n += 1;
    cell.s += g.score;
  }
  // Sorted so floating-point summation order never depends on game order.
  final keys = cells.keys.toList()..sort();
  return [for (final k in keys) cells[k]!];
}

/// Connected components of the "has played" graph (union–find), numbered in
/// order of first appearance among the sorted team ids.
List<int> _components(
    List<RatedGame> games, Map<String, int> index, int teamCount) {
  final parent = List<int>.generate(teamCount, (k) => k);
  int find(int a) {
    while (parent[a] != a) {
      parent[a] = parent[parent[a]];
      a = parent[a];
    }
    return a;
  }

  for (final g in games) {
    final a = find(index[g.teamA]!), b = find(index[g.teamB]!);
    if (a != b) parent[a > b ? a : b] = a > b ? b : a;
  }
  final label = <int, int>{};
  return [
    for (var t = 0; t < teamCount; t++)
      label.putIfAbsent(find(t), () => label.length)
  ];
}

/// Regularized log-likelihood at [p] (theta..., h).
double _objective(
    List<_Cell> cells, Float64List p, int teamCount, RatingOptions o) {
  final h = p[teamCount];
  var ll = 0.0;
  for (final c in cells) {
    final z = p[c.i] - p[c.j] + h * c.x;
    ll += c.s * _logSigmoid(z) + (c.n - c.s) * _logSigmoid(-z);
  }
  for (var t = 0; t < teamCount; t++) {
    ll += o.priorGames * 0.5 * (_logSigmoid(p[t]) + _logSigmoid(-p[t]));
  }
  ll += o.firstMovePriorGames * 0.5 * (_logSigmoid(h) + _logSigmoid(-h));
  return ll;
}

/// Newton's method with a backtracking line search. The objective is strictly
/// concave (every parameter has a proper prior), so the negated Hessian is
/// positive definite and the Cholesky solve always succeeds.
_Fit _fit(List<_Cell> cells, int teamCount, RatingOptions o,
    {Float64List? warmStart}) {
  final dim = teamCount + 1;
  final hIdx = teamCount;
  var p = warmStart != null ? Float64List.fromList(warmStart) : Float64List(dim);

  const maxIter = 100;
  const stepTol = 1e-10; // logits; ≈ 2e-8 Elo
  var converged = false;

  final grad = Float64List(dim);
  final a = Float64List(dim * dim); // negated Hessian, row-major

  for (var iter = 0; iter < maxIter; iter++) {
    grad.fillRange(0, dim, 0);
    a.fillRange(0, dim * dim, 0);
    final h = p[hIdx];

    for (final c in cells) {
      final prob = _sigmoid(p[c.i] - p[c.j] + h * c.x);
      final r = c.s - c.n * prob;
      final wgt = c.n * prob * (1 - prob);
      grad[c.i] += r;
      grad[c.j] -= r;
      grad[hIdx] += c.x * r;
      a[c.i * dim + c.i] += wgt;
      a[c.j * dim + c.j] += wgt;
      a[c.i * dim + c.j] -= wgt;
      a[c.j * dim + c.i] -= wgt;
      a[c.i * dim + hIdx] += c.x * wgt;
      a[hIdx * dim + c.i] += c.x * wgt;
      a[c.j * dim + hIdx] -= c.x * wgt;
      a[hIdx * dim + c.j] -= c.x * wgt;
      a[hIdx * dim + hIdx] += wgt; // x² == 1
    }
    for (var t = 0; t < teamCount; t++) {
      final s = _sigmoid(p[t]);
      grad[t] += o.priorGames * (0.5 - s);
      a[t * dim + t] += o.priorGames * s * (1 - s);
    }
    final sh = _sigmoid(h);
    grad[hIdx] += o.firstMovePriorGames * (0.5 - sh);
    a[hIdx * dim + hIdx] += o.firstMovePriorGames * sh * (1 - sh);

    final step = _solveSpd(a, grad, dim);
    if (step == null) break; // numerically not PD — report unconverged

    // Backtracking: never accept a step that lowers the objective.
    final base = _objective(cells, p, teamCount, o);
    var alpha = 1.0;
    Float64List? next;
    for (var k = 0; k < 40; k++) {
      final cand = Float64List(dim);
      for (var q = 0; q < dim; q++) {
        cand[q] = p[q] + alpha * step[q];
      }
      if (_objective(cells, cand, teamCount, o) >= base - 1e-12) {
        next = cand;
        break;
      }
      alpha /= 2;
    }
    if (next == null) break;

    var biggest = 0.0;
    for (var q = 0; q < dim; q++) {
      final delta = (next[q] - p[q]).abs();
      if (delta > biggest) biggest = delta;
    }
    p = next;
    if (biggest < stepTol) {
      converged = true;
      break;
    }
  }
  return _Fit(p, converged);
}

/// Solves A x = b for symmetric positive-definite A (row-major, [n]×[n]) by
/// Cholesky. Returns null if A is not numerically positive definite.
Float64List? _solveSpd(Float64List a, Float64List b, int n) {
  final l = Float64List(n * n);
  for (var i = 0; i < n; i++) {
    for (var j = 0; j <= i; j++) {
      var sum = a[i * n + j];
      for (var k = 0; k < j; k++) {
        sum -= l[i * n + k] * l[j * n + k];
      }
      if (i == j) {
        if (sum <= 0 || sum.isNaN) return null;
        l[i * n + i] = sqrt(sum);
      } else {
        l[i * n + j] = sum / l[j * n + j];
      }
    }
  }
  final y = Float64List(n);
  for (var i = 0; i < n; i++) {
    var sum = b[i];
    for (var k = 0; k < i; k++) {
      sum -= l[i * n + k] * y[k];
    }
    y[i] = sum / l[i * n + i];
  }
  final x = Float64List(n);
  for (var i = n - 1; i >= 0; i--) {
    var sum = y[i];
    for (var k = i + 1; k < n; k++) {
      sum -= l[k * n + i] * x[k];
    }
    x[i] = sum / l[i * n + i];
  }
  return x;
}

List<double> _toElo(Float64List params, List<String> ids, RatingOptions o) {
  final teamCount = ids.length;
  double shift;
  final anchorIdx = o.anchorTeam == null ? -1 : ids.indexOf(o.anchorTeam!);
  if (anchorIdx >= 0) {
    shift = params[anchorIdx];
  } else {
    var sum = 0.0;
    for (var t = 0; t < teamCount; t++) {
      sum += params[t];
    }
    shift = sum / teamCount;
  }
  return [
    for (var t = 0; t < teamCount; t++)
      o.anchorElo + (params[t] - shift) * _eloPerLogit
  ];
}

double _percentile(List<double> sorted, double q) {
  if (sorted.isEmpty) return double.nan;
  final pos = q * (sorted.length - 1);
  final lo = pos.floor(), hi = pos.ceil();
  if (lo == hi) return sorted[lo];
  return sorted[lo] + (sorted[hi] - sorted[lo]) * (pos - lo);
}
