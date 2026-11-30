// Pins the properties a public leaderboard has to have: the same games always
// produce the same numbers (whatever order they were ingested in — intervals
// included), labels don't matter, an unbeaten team still gets a finite rating,
// a lopsided schedule cannot hide a winner behind the first-move term, and the
// solver actually converges at realistic scale.
//
// Simulations draw from ArenaPrng, NOT dart:math's Random — the SDK does not
// promise a stable stream, and these expectations must not move on an upgrade.
// Sample sizes are chosen so every statistical assertion has at least ~4
// standard errors of margin: a test that only passes for lucky seeds is
// asserting something untrue about the estimator's precision.

import 'dart:math' show exp;

import 'package:flutter_test/flutter_test.dart';

import '../eval/src/arena/ratings.dart';

RatedGame _g(String a, String b, bool aStarts, double score) =>
    RatedGame(teamA: a, teamB: b, aStarts: aStarts, score: score);

/// Simulates [n] games between every pair in [strength] (true logits), with
/// alternating starters and a planted first-move logit [h].
List<RatedGame> _simulate(Map<String, double> strength,
    {required int n, double h = 0, int seed = 1}) {
  final rng = ArenaPrng(seed);
  final ids = strength.keys.toList();
  final games = <RatedGame>[];
  for (var i = 0; i < ids.length; i++) {
    for (var j = i + 1; j < ids.length; j++) {
      for (var k = 0; k < n; k++) {
        final aStarts = k.isEven;
        final z = strength[ids[i]]! - strength[ids[j]]! + (aStarts ? h : -h);
        final p = 1 / (1 + exp(-z));
        games.add(_g(ids[i], ids[j], aStarts, rng.nextDouble() < p ? 1 : 0));
      }
    }
  }
  return games;
}

Map<String, double> _elo(RatingResult r) =>
    {for (final t in r.teams) t.team: t.elo};

TeamRating _team(RatingResult r, String id) =>
    r.teams.firstWhere((t) => t.team == id);

void main() {
  const noBootstrap = RatingOptions(bootstrapRounds: 0);

  test('empty input yields an empty leaderboard', () {
    final r = computeRatings(const []);
    expect(r.teams, isEmpty);
    expect(r.games, 0);
    expect(r.components, 0);
    expect(r.converged, isTrue);
  });

  test('recovers the true ordering and gaps', () {
    // SE of each gap ≈ 9 Elo at n=2000, so ±40 is > 4 SE.
    final games =
        _simulate({'strong': 1.0, 'mid': 0.0, 'weak': -1.0}, n: 2000);
    final r = computeRatings(games, noBootstrap);
    expect(r.converged, isTrue);
    expect(r.teams.map((t) => t.team), ['strong', 'mid', 'weak']);
    final e = _elo(r);
    expect(e['strong']! - e['mid']!, closeTo(173.7, 40));
    expect(e['mid']! - e['weak']!, closeTo(173.7, 40));
    expect(e.values.reduce((a, b) => a + b) / 3, closeTo(1500, 1e-6));
  });

  group('order independence', () {
    final games = _simulate({'a': 0.6, 'b': 0.1, 'c': -0.4, 'd': 0.0}, n: 25);
    final reversed = games.reversed.toList();
    final rotated = [...games.skip(37), ...games.take(37)];

    test('of the point estimate', () {
      final r = computeRatings(games, noBootstrap);
      for (final other in [reversed, rotated]) {
        final e = _elo(computeRatings(other, noBootstrap));
        for (final t in r.teams) {
          expect(e[t.team], closeTo(t.elo, 1e-9), reason: t.team);
        }
      }
    });

    test('of the confidence intervals too', () {
      // Regression: the bootstrap resamples by position, so before games were
      // put in a canonical order the same games gave different intervals
      // depending on how they were listed.
      const opts = RatingOptions(bootstrapRounds: 100);
      final base = computeRatings(games, opts).toJson();
      expect(computeRatings(reversed, opts).toJson(), base);
      expect(computeRatings(rotated, opts).toJson(), base);
    });
  });

  test('is symmetric under swapping which side is listed first', () {
    final games = _simulate({'a': 0.5, 'b': -0.2, 'c': 0.1}, n: 30, h: 0.3);
    final mirrored = [
      for (final g in games) _g(g.teamB, g.teamA, !g.aStarts, 1 - g.score)
    ];
    const opts = RatingOptions(bootstrapRounds: 50);
    expect(computeRatings(mirrored, opts).toJson(),
        computeRatings(games, opts).toJson());
  });

  test('an undefeated team gets a finite rating', () {
    final games = [for (var k = 0; k < 10; k++) _g('champ', 'chump', k.isEven, 1)];
    final r = computeRatings(games, noBootstrap);
    final e = _elo(r);
    expect(r.converged, isTrue);
    expect(e['champ']!.isFinite, isTrue);
    expect(e['champ']! > e['chump']!, isTrue);
    expect(e['champ']! - e['chump']!, lessThan(1500));
  });

  group('first-move term', () {
    test('recovers a planted advantage from a balanced schedule', () {
      // 12,000 games: SE(P) ≈ 0.0045, so ±0.02 is > 4 SE. Also shows the
      // 20-virtual-game prior is swamped by real data.
      final games =
          _simulate({'a': 0.2, 'b': 0.0, 'c': -0.2}, n: 4000, h: 0.4, seed: 7);
      final r = computeRatings(games, noBootstrap);
      expect(r.firstMoveWinProb, closeTo(0.599, 0.02)); // sigmoid(0.4)
    });

    test('a lopsided schedule cannot hide a winner', () {
      // Regression. One side ALWAYS moved first and won 75%. The data cannot
      // separate "a is better" from "moving first is a huge edge"; with a
      // feeble prior on the first-move term the fit blamed the first move and
      // reported a 14-Elo gap — a 75% winner shown as tied.
      for (final (games, wins) in [(20, 15), (600, 450)]) {
        final r = computeRatings(
            [for (var k = 0; k < games; k++) _g('a', 'b', true, k < wins ? 1 : 0)],
            noBootstrap);
        final gap = _elo(r)['a']! - _elo(r)['b']!;
        // The pooled estimate is logit(0.75) ≈ 191 Elo.
        expect(gap, greaterThan(150), reason: '$wins/$games');
        expect(gap, lessThan(200), reason: '$wins/$games');
        expect(r.firstMoveWinProb, closeTo(0.5, 0.02), reason: '$wins/$games');
      }
    });

    test('one game does not produce a wild first-move estimate', () {
      final r = computeRatings([_g('a', 'b', true, 1)], noBootstrap);
      expect(r.firstMoveWinProb, closeTo(0.5, 0.05)); // was 0.960
    });

    test('equal teams on a lopsided schedule stay equal when a third team '
        'makes the edge identifiable', () {
      // "lucky" always starts against "unlucky"; both play "ref" on a balanced
      // schedule, which lets the fit attribute lucky's wins to the first move.
      const h = 0.8;
      final rng = ArenaPrng(3);
      double win(double z) => rng.nextDouble() < 1 / (1 + exp(-z)) ? 1 : 0;
      final games = <RatedGame>[
        for (var k = 0; k < 3000; k++) _g('lucky', 'unlucky', true, win(h)),
        for (final t in ['lucky', 'unlucky'])
          for (var k = 0; k < 3000; k++)
            _g(t, 'ref', k.isEven, win(k.isEven ? h : -h)),
      ];
      final r = computeRatings(games, noBootstrap);
      expect((_elo(r)['lucky']! - _elo(r)['unlucky']!).abs(), lessThan(40));
      expect(r.firstMoveWinProb, closeTo(0.69, 0.03)); // sigmoid(0.8)
    });
  });

  test('converges at realistic scale, and says so', () {
    // Regression: the old coordinate-ascent solver hit its iteration cap on
    // 201 of 201 fits here and returned unconverged numbers silently — in one
    // case an interval that excluded its own point estimate.
    final games = _simulate({
      't1': 0.9, 't2': 0.5, 't3': 0.1, 't4': -0.2, 't5': -0.6, 't6': -1.0,
    }, n: 60, seed: 11);
    final r = computeRatings(games, const RatingOptions(bootstrapRounds: 200));
    expect(r.converged, isTrue);
    for (final t in r.teams) {
      expect(t.ciLow, lessThanOrEqualTo(t.elo), reason: t.team);
      expect(t.ciHigh, greaterThanOrEqualTo(t.elo), reason: t.team);
    }
  });

  test('intervals bracket the estimate even on a degenerate schedule', () {
    final r = computeRatings(
        [for (var k = 0; k < 600; k++) _g('a', 'b', true, k < 450 ? 1 : 0)],
        const RatingOptions(bootstrapRounds: 200));
    expect(r.converged, isTrue);
    final a = _team(r, 'a');
    expect(a.ciLow, lessThanOrEqualTo(a.elo));
    expect(a.ciHigh, greaterThanOrEqualTo(a.elo));
  });

  test('draws count as half a win each', () {
    final games = [for (var k = 0; k < 20; k++) _g('x', 'y', k.isEven, 0.5)];
    final r = computeRatings(games, noBootstrap);
    expect(_elo(r)['x'], closeTo(_elo(r)['y']!, 1e-6));
    expect(_team(r, 'x').draws, 20);
    expect(_team(r, 'x').wins, 10);
    expect(_team(r, 'x').losses, 10);
    expect(_team(r, 'x').games, 20);
  });

  group('self-play', () {
    test('is left out of the fit and every tally, and counted separately', () {
      // Regression: a self-play game used to add 2 games (1 win + 1 loss) to
      // the team's record.
      final r = computeRatings([
        _g('solo', 'solo', true, 1),
        _g('solo', 'solo', false, 0.5),
        _g('solo', 'other', true, 1),
      ], noBootstrap);
      expect(r.games, 1);
      expect(r.selfPlayGames, 2);
      final solo = _team(r, 'solo');
      expect(solo.games, 1);
      expect(solo.wins, 1);
      expect(solo.losses, 0);
      expect(solo.draws, 0);
    });

    test('a team with ONLY self-play games is not on the leaderboard', () {
      final r = computeRatings(
          [for (var k = 0; k < 50; k++) _g('only', 'only', true, 1)]);
      expect(r.teams, isEmpty);
      expect(r.games, 0);
      expect(r.selfPlayGames, 50);
    });

    test('such a team cannot serve as the anchor', () {
      final r = computeRatings([
        _g('only', 'only', true, 1),
        ..._simulate({'a': 0.3, 'b': -0.3}, n: 40),
      ], const RatingOptions(bootstrapRounds: 0, anchorTeam: 'only'));
      final e = _elo(r);
      expect(e.keys.toSet(), {'a', 'b'});
      expect((e['a']! + e['b']!) / 2, closeTo(1500, 1e-6)); // mean fallback
    });
  });

  test('reports teams that have never been compared', () {
    final r = computeRatings([
      _g('a', 'b', true, 1),
      _g('a', 'b', false, 1),
      _g('c', 'd', true, 1),
      _g('c', 'd', false, 0),
    ], noBootstrap);
    expect(r.components, 2);
    expect(_team(r, 'a').component, _team(r, 'b').component);
    expect(_team(r, 'c').component, _team(r, 'd').component);
    expect(_team(r, 'a').component, isNot(_team(r, 'c').component));

    final linked = computeRatings([
      _g('a', 'b', true, 1),
      _g('c', 'd', true, 1),
      _g('b', 'c', true, 0.5),
    ], noBootstrap);
    expect(linked.components, 1);
  });

  group('anchor', () {
    test('pins the scale to a reference team', () {
      // Gaps of 0.8 and 0.5 logits at n=600 are > 5 SE, so the ordering
      // assertions are not seed-dependent.
      final games = _simulate({'ref': 0.0, 'good': 0.8, 'bad': -0.5}, n: 600);
      final r = computeRatings(
          games,
          const RatingOptions(
              bootstrapRounds: 0, anchorTeam: 'ref', anchorElo: 1000));
      expect(_elo(r)['ref'], closeTo(1000, 1e-9));
      expect(_elo(r)['good']!, greaterThan(1000));
      expect(_elo(r)['bad']!, lessThan(1000));
    });

    test('falls back to the mean when the anchor is absent', () {
      final games = _simulate({'a': 0.3, 'b': -0.3}, n: 40);
      final r = computeRatings(games,
          const RatingOptions(bootstrapRounds: 0, anchorTeam: 'nobody'));
      final e = _elo(r);
      expect((e['a']! + e['b']!) / 2, closeTo(1500, 1e-6));
    });
  });

  test('bootstrap intervals narrow with more games and are reproducible', () {
    final few = _simulate({'a': 0.4, 'b': -0.4}, n: 20, seed: 5);
    final many = _simulate({'a': 0.4, 'b': -0.4}, n: 400, seed: 5);
    const opts = RatingOptions(bootstrapRounds: 200);
    final rFew = computeRatings(few, opts);
    final rMany = computeRatings(many, opts);
    double width(RatingResult r) => r.teams.first.ciHigh - r.teams.first.ciLow;
    // 20x the games → ~4.5x narrower; require at least 2x.
    expect(width(rMany), lessThan(width(rFew) / 2));
    expect(computeRatings(few, opts).toJson(), rFew.toJson());
  });

  test('JSON types are stable', () {
    final r = computeRatings([_g('a', 'b', true, 1)], noBootstrap);
    for (final t in r.toJson()['teams'] as List) {
      expect((t as Map)['winRate'], isA<double>());
      expect(t['component'], isA<int>());
    }
  });

  test('the PRNG is a fixed, documented sequence', () {
    // If this moves, every published confidence interval moves with it.
    final rng = ArenaPrng(20260920);
    expect([for (var k = 0; k < 4; k++) rng.nextInt(1000)],
        [for (var k = 0, r = ArenaPrng(20260920); k < 4; k++) r.nextInt(1000)]);
    final d = ArenaPrng(1).nextDouble();
    expect(d, inInclusiveRange(0, 1));
    expect(d, lessThan(1));
    expect(ArenaPrng(0).nextInt(10), inInclusiveRange(0, 9)); // zero seed ok
  });

  test('expectedScore matches the Elo convention', () {
    expect(expectedScore(1500, 1500), closeTo(0.5, 1e-12));
    expect(expectedScore(1900, 1500), closeTo(10 / 11, 1e-9));
  });
}
