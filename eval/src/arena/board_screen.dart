// Screens candidate boards before they are frozen into an eval set.
//
// Why: on small-v1's board sa-009 the opening clue found 3.79 agents on
// average (one association, OCEAN, given by 8 of 11 models) against 1.97 for
// the second team's first clue, and the first mover won 86% of 63 games. A
// board like that mostly measures who moves first. Playing both colours keeps
// it out of the ratings, but it buys almost no signal per dollar.
//
// How: for each candidate, a small fixed panel of models gives the OPENING
// clue for each colour and guesses it, a few times each, under the harness the
// set will be rated with. A board is rejected when
//
//   * one colour's opening clue beats the other's by more than [ScreenRule.maxGap]
//     agents found on average, or
//   * for either colour, at least [ScreenRule.bigShare] of the probes found
//     [ScreenRule.bigFound] or more agents with the opening clue.
//
// The second team's "opening" clue is probed from the untouched board, as if
// it moved first. That is an approximation (in a game it moves after the
// starter's turn), chosen because it needs no full games.
//
// Probes are noisy. A good board is sometimes rejected, which costs one
// candidate; the rule is there to catch the sa-009 kind, which is far outside
// the noise. Every candidate's numbers go into the manifest so the choice can
// be audited.

import 'dart:math';

import 'package:secret_agent_arena/game/game_engine.dart';
import 'package:secret_agent_arena/game/models.dart';

import '../boards.dart';
import 'harness.dart';
import 'turn_probe.dart';

class ScreenRule {
  final double maxGap;
  final int bigFound;
  final double bigShare;
  const ScreenRule({this.maxGap = 1.0, this.bigFound = 4, this.bigShare = 0.5});

  Map<String, dynamic> toJson() =>
      {'maxGap': maxGap, 'bigFound': bigFound, 'bigShare': bigShare};

  /// Null when the board passes, otherwise why it does not.
  String? reject(BoardProbe p) {
    for (final side in [p.starter, p.second]) {
      if (side.probes > 0 && side.big(bigFound) / side.probes >= bigShare) {
        return '${side.colour}\'s opening clue found $bigFound+ agents in '
            '${side.big(bigFound)} of ${side.probes} probes';
      }
    }
    final gap = p.starter.mean - p.second.mean;
    if (gap.abs() > maxGap) {
      return 'opening clue finds ${p.starter.mean.toStringAsFixed(2)} for the '
          'starter and ${p.second.mean.toStringAsFixed(2)} for the second team '
          '(gap ${gap >= 0 ? '+' : ''}${gap.toStringAsFixed(2)}, limit ±$maxGap)';
    }
    return null;
  }
}

/// What the panel's opening clues delivered for one colour of one board.
class SideProbe {
  final String colour;

  /// Agents found per probe, one entry per completed probe.
  final List<int> found;

  /// Probes that produced no clue or no legal guess (the model's failure).
  final int failed;
  final List<String> clues;
  const SideProbe(
      {required this.colour,
      required this.found,
      required this.failed,
      required this.clues});

  int get probes => found.length;
  double get mean => found.isEmpty ? 0 : found.reduce((a, b) => a + b) / found.length;
  int big(int atLeast) => found.where((f) => f >= atLeast).length;

  Map<String, dynamic> toJson() => {
        'colour': colour,
        'probes': probes,
        'failed': failed,
        'meanFound': double.parse(mean.toStringAsFixed(3)),
        'found': found,
        'clues': clues,
      };
}

class BoardProbe {
  final EvalBoard board;
  final int seed;
  final SideProbe starter;
  final SideProbe second;
  const BoardProbe(
      {required this.board,
      required this.seed,
      required this.starter,
      required this.second});
}

class ScreenedBoard {
  final BoardProbe probe;
  final String? rejection;
  const ScreenedBoard(this.probe, this.rejection);
  bool get accepted => rejection == null;

  Map<String, dynamic> toJson() => {
        'id': probe.board.id,
        'seed': probe.seed,
        'accepted': accepted,
        if (rejection != null) 'why': rejection,
        'starter': probe.starter.toJson(),
        'second': probe.second.toJson(),
        'gap': double.parse(
            (probe.starter.mean - probe.second.mean).toStringAsFixed(3)),
      };
}

/// A provider failed during screening. Nothing is concluded about the board.
class ScreenAborted implements Exception {
  final String message;
  const ScreenAborted(this.message);
  @override
  String toString() => message;
}

/// Candidate [index] (from 1) of a seeded sequence: board `<prefix>-NNN`. A
/// board's id and content depend only on its own seed, never on which other
/// candidates were accepted.
EvalBoard candidateBoard(List<String> words,
        {required int index, required int seedBase, required String prefix}) =>
    EvalBoard.fromState(
      '$prefix-${index.toString().padLeft(3, '0')}',
      GameEngine.newGame(words, random: Random(seedBase + index - 1)),
    );

/// Probes one board: every panel member, [samples] times, for each colour.
/// [panel] members play both roles of a probe themselves.
Future<BoardProbe> probeBoard({
  required Harness harness,
  required EvalBoard board,
  required int seed,
  required List<ProbeActor> panel,
  required int samples,
}) async {
  final opening = board.toState();
  Future<SideProbe> side(Team team) async {
    // The same untouched board, with [team] to move.
    final state = GameState(
      cards: opening.cards,
      startingTeam: opening.startingTeam,
      currentTeam: team,
      phase: Phase.awaitingClue,
      log: opening.log,
    );
    final found = <int>[], clues = <String>[];
    var failed = 0;
    final probes = <Future<void>>[];
    for (final actor in panel) {
      for (var i = 0; i < samples; i++) {
        probes.add(() async {
          final c = await probeClue(
              harness: harness, state: state, team: team, spymaster: actor);
          if (c.providerFailure) throw ScreenAborted('provider failed: ${c.error}');
          if (c.clue == null) {
            failed++;
            return;
          }
          final g = await probeGuesses(
              harness: harness, state: c.state!, team: team, operative: actor);
          if (g.providerFailure) throw ScreenAborted('provider failed: ${g.error}');
          if (g.stop == 'failed' && g.reveals.isEmpty) {
            failed++;
            return;
          }
          found.add(g.found(team));
          clues.add('${c.clue!.word.toUpperCase()} ${c.clue!.count}');
        }());
      }
    }
    await Future.wait(probes);
    return SideProbe(
        colour: team == Team.red ? 'red' : 'blue',
        found: found,
        failed: failed,
        clues: clues);
  }

  final start = opening.startingTeam;
  // One colour after the other: both at once would double the request rate.
  final starter = await side(start);
  final second = await side(start.other);
  return BoardProbe(board: board, seed: seed, starter: starter, second: second);
}

/// Screens candidates in order until [count] are accepted (or [maxCandidates]
/// have been tried). [probe] is injected so tests need no model.
Future<List<ScreenedBoard>> screenBoards({
  required int count,
  required int maxCandidates,
  required EvalBoard Function(int index) candidate,
  required Future<BoardProbe> Function(EvalBoard board, int index) probe,
  ScreenRule rule = const ScreenRule(),
  void Function(ScreenedBoard)? onResult,
}) async {
  final out = <ScreenedBoard>[];
  var accepted = 0;
  for (var index = 1; index <= maxCandidates && accepted < count; index++) {
    final p = await probe(candidate(index), index);
    final s = ScreenedBoard(p, rule.reject(p));
    out.add(s);
    if (s.accepted) accepted++;
    onResult?.call(s);
  }
  return out;
}
