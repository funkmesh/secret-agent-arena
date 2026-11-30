// Turns "these teams, this eval set, this many repeats" into a list of games.
//
// Every pairing plays every board in BOTH orientations (each team takes the
// side that moves first once), which cancels the first-move edge and any
// board that simply favours one colour. The two orientations of a board are
// scheduled back to back, so a run that is interrupted part-way is still
// close to balanced.

import '../boards.dart';
import 'teams.dart';

class ArenaMatch {
  final String gameId;
  final EvalBoard board;
  final ArenaTeam red;
  final ArenaTeam blue;
  final int replay;
  const ArenaMatch({
    required this.gameId,
    required this.board,
    required this.red,
    required this.blue,
    required this.replay,
  });
}

/// The boards a run plays: skip the first [skip], then keep at most [max].
///
/// `--max-boards` alone can only ever take a prefix of the set, so a follow-up
/// run that wants FRESH boards (independent of the ones already played) would
/// have to replay the prefix too. Selecting nothing is an error, never an empty
/// run: a paid dispatch that plays zero games is always a mistyped flag.
List<EvalBoard> selectBoards(List<EvalBoard> all, {int skip = 0, int? max}) {
  if (skip < 0) throw ArgumentError.value(skip, 'skip', 'must be >= 0');
  if (max != null && max < 1) {
    throw ArgumentError.value(max, 'max', 'must be >= 1');
  }
  if (skip >= all.length) {
    throw ArgumentError.value(
        skip, 'skip', 'leaves no boards (the set has ${all.length})');
  }
  final rest = all.sublist(skip);
  return max == null || max >= rest.length ? rest : rest.sublist(0, max);
}

/// Round robin over [teams] (or only the cross pairs when [versus] is given:
/// every team plays every versus-team, and nobody plays within their group).
List<ArenaMatch> buildSchedule({
  required String runId,
  required List<ArenaTeam> teams,
  required List<EvalBoard> boards,
  List<ArenaTeam> versus = const [],
  int repeats = 1,
}) {
  // De-duplicate on the UNORDERED pair of team ids. Two aliases can resolve to
  // one fingerprint, and a team can be named on both sides of --versus; either
  // would otherwise schedule (and bill) every game twice and inflate the count.
  final pairs = <(ArenaTeam, ArenaTeam)>[];
  final seen = <String>{};
  void addPair(ArenaTeam a, ArenaTeam b) {
    if (a.id == b.id) return; // a team never plays itself
    final key = ([a.id, b.id]..sort()).join(' ');
    if (seen.add(key)) pairs.add((a, b));
  }

  if (versus.isNotEmpty) {
    for (final a in teams) {
      for (final b in versus) {
        addPair(a, b);
      }
    }
  } else {
    for (var i = 0; i < teams.length; i++) {
      for (var j = i + 1; j < teams.length; j++) {
        addPair(teams[i], teams[j]);
      }
    }
  }

  final matches = <ArenaMatch>[];
  var seq = 0;
  String nextId() => '$runId-${(++seq).toString().padLeft(4, '0')}';
  for (var replay = 0; replay < repeats; replay++) {
    for (final board in boards) {
      for (final (a, b) in pairs) {
        matches.add(ArenaMatch(
            gameId: nextId(), board: board, red: a, blue: b, replay: replay));
        matches.add(ArenaMatch(
            gameId: nextId(), board: board, red: b, blue: a, replay: replay));
      }
    }
  }
  return matches;
}
