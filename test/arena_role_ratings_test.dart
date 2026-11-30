// Role ratings split a model's strength into clue-giving and guessing. The
// fit is checked against a simulation whose true strengths are known, and
// against the cases where the split CANNOT be known and must not be claimed.

import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import '../eval/src/arena/ratings.dart' show ArenaPrng;
import '../eval/src/arena/role_ratings.dart';

const _elo = 400 / ln10;

/// True strengths in logits: (clue-giving, guessing).
const _truth = <String, (double, double)>{
  'A': (1.2, -0.4), // a clue-giver
  'B': (-0.6, 1.0), // a guesser
  'C': (0.3, 0.3), // even
  'D': (-0.9, -0.9), // weak at both
};

/// Every spymaster × operative team against every other, [rounds] times each
/// way, with outcomes drawn from the model.
List<RoleGame> _grid(int rounds, {int seed = 7, bool mixed = true}) {
  final rng = ArenaPrng(seed);
  final teams = [
    for (final s in _truth.keys)
      for (final o in _truth.keys)
        if (mixed || s == o) (s, o)
  ];
  final games = <RoleGame>[];
  for (var i = 0; i < teams.length; i++) {
    for (var j = i + 1; j < teams.length; j++) {
      for (var r = 0; r < rounds; r++) {
        for (final aStarts in [true, false]) {
          final a = teams[i], b = teams[j];
          final z = _truth[a.$1]!.$1 + _truth[a.$2]!.$2 -
              _truth[b.$1]!.$1 - _truth[b.$2]!.$2 +
              (aStarts ? 0.2 : -0.2);
          final win = rng.nextDouble() < 1 / (1 + exp(-z));
          games.add(RoleGame(
              aSpymaster: a.$1, aOperative: a.$2,
              bSpymaster: b.$1, bOperative: b.$2,
              aStarts: aStarts, score: win ? 1 : 0));
        }
      }
    }
  }
  return games;
}

void main() {
  test('a full role grid recovers known clue-giving and guessing strengths', () {
    final r = computeRoleRatings(_grid(12), bootstrapRounds: 60);
    expect(r.converged, isTrue);
    expect(r.games, 16 * 15 ~/ 2 * 12 * 2);
    final by = {for (final c in r.configs) c.config: c};
    // Truth, centred on the average config like the fit's output.
    final meanS = _truth.values.map((v) => v.$1).reduce((a, b) => a + b) / 4;
    final meanO = _truth.values.map((v) => v.$2).reduce((a, b) => a + b) / 4;
    for (final id in _truth.keys) {
      final c = by[id]!;
      expect(c.separated, isTrue);
      expect(c.group, 0); // one grid, one group
      expect(c.clue, closeTo((_truth[id]!.$1 - meanS) * _elo, 45), reason: '$id clue');
      expect(c.guess, closeTo((_truth[id]!.$2 - meanO) * _elo, 45), reason: '$id guess');
      expect(c.clueLow, lessThan(c.clue!));
      expect(c.clueHigh, greaterThan(c.clue!));
    }
    // The headline it exists for: A gives the best clues, B guesses best.
    String best(double Function(RoleRating) f) =>
        r.configs.reduce((x, y) => f(x) >= f(y) ? x : y).config;
    expect(best((c) => c.clue!), 'A');
    expect(best((c) => c.guess!), 'B');
  });

  test('same-model teams alone cannot separate the roles, and it says so', () {
    final r = computeRoleRatings(_grid(40, mixed: false), bootstrapRounds: 0);
    expect(r.mixedGames, 0);
    for (final c in r.configs) {
      expect(c.separated, isFalse);
      expect(c.mixedGames, 0);
      // No number at all: an even split would be an assumption.
      expect(c.clue, isNull);
      expect(c.guess, isNull);
      expect(c.group, isNull);
      expect(c.toJson()['clue'], isNull);
    }
  });

  test('two models and their two mixed teams give the DIFFERENCES per role', () {
    // The v1 situation: A·A, B·B, A's clues + B's guesses, B's clues + A's
    // guesses. That identifies how A and B differ in each role, and nothing
    // about a model's clues against its own guesses.
    final rng = ArenaPrng(3);
    const teams = [('A', 'A'), ('B', 'B'), ('A', 'B'), ('B', 'A'), ('C', 'C')];
    final games = <RoleGame>[];
    for (var i = 0; i < teams.length; i++) {
      for (var j = i + 1; j < teams.length; j++) {
        for (var n = 0; n < 150; n++) {
          final a = teams[i], b = teams[j];
          final z = _truth[a.$1]!.$1 + _truth[a.$2]!.$2 - _truth[b.$1]!.$1 - _truth[b.$2]!.$2;
          games.add(RoleGame(
              aSpymaster: a.$1, aOperative: a.$2, bSpymaster: b.$1, bOperative: b.$2,
              aStarts: n.isEven, score: rng.nextDouble() < 1 / (1 + exp(-z)) ? 1 : 0));
        }
      }
    }
    final r = computeRoleRatings(games, bootstrapRounds: 0);
    final by = {for (final c in r.configs) c.config: c};
    expect(by['C']!.separated, isFalse);
    expect(by['A']!.group, by['B']!.group);
    // Truth: A − B is +1.8 logits at clues and −1.4 at guessing.
    expect(by['A']!.clue! - by['B']!.clue!, closeTo(1.8 * _elo, 60));
    expect(by['A']!.guess! - by['B']!.guess!, closeTo(-1.4 * _elo, 60));
    // Centred within the group, per role.
    expect(by['A']!.clue! + by['B']!.clue!, closeTo(0, 1e-6));
    expect(by['A']!.guess! + by['B']!.guess!, closeTo(0, 1e-6));
  });

  test('only configs with enough mixed-team games are called separated', () {
    final games = [
      ..._grid(6, mixed: false),
      // One mixed pair, A's clues with B's guesses, a handful of games.
      for (var i = 0; i < kMinMixedGames; i++)
        RoleGame(
            aSpymaster: 'A', aOperative: 'B', bSpymaster: 'C', bOperative: 'C',
            aStarts: i.isEven, score: i % 3 == 0 ? 0 : 1),
    ];
    final r = computeRoleRatings(games, bootstrapRounds: 0);
    final by = {for (final c in r.configs) c.config: c};
    expect(by['A']!.separated, isTrue);
    expect(by['B']!.separated, isTrue);
    expect(by['C']!.separated, isFalse); // never half of a mixed team
    expect(by['C']!.clue, isNull);
    expect(by['D']!.separated, isFalse);
    expect(by['A']!.group, 0);
    expect(by['B']!.group, 0);
    expect(by['A']!.mixedGames, kMinMixedGames);
    expect(r.mixedGames, kMinMixedGames);
  });

  test('is deterministic and does not depend on the order of the games', () {
    final games = _grid(3);
    final a = computeRoleRatings(games, bootstrapRounds: 20).toJson();
    final b = computeRoleRatings(games.reversed.toList(), bootstrapRounds: 20).toJson();
    expect(a, b);
  });

  test('identical teams and an empty input are handled', () {
    expect(computeRoleRatings(const []).configs, isEmpty);
    final mirror = computeRoleRatings(const [
      RoleGame(aSpymaster: 'A', aOperative: 'A', bSpymaster: 'A', bOperative: 'A',
          aStarts: true, score: 1)
    ]);
    expect(mirror.games, 0);
    expect(mirror.configs, isEmpty);
  });
}
