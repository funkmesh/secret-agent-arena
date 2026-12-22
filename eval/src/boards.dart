// The fixed eval board set.
//
// Boards are generated once (eval/bin/generate_boards.dart) and committed to
// eval/boards.json so every matchup — locally and in CI — plays the EXACT same
// boards. That keeps the board layout a constant and isolates the model as the
// only variable.

import 'dart:convert';
import 'dart:math';

import 'package:secret_agent_arena/game/game_engine.dart';
import 'package:secret_agent_arena/game/models.dart';

/// A frozen 5x5 board: 25 words, a hidden key, and which team moves first.
class EvalBoard {
  final String id;
  final List<String> words; // 25
  final List<String> kinds; // 25, CardKind.name values
  final String startingTeam; // 'red' | 'blue'

  const EvalBoard({
    required this.id,
    required this.words,
    required this.kinds,
    required this.startingTeam,
  });

  factory EvalBoard.fromJson(Map<String, dynamic> json) => EvalBoard(
        id: json['id'] as String,
        words: (json['words'] as List).cast<String>(),
        kinds: (json['kinds'] as List).cast<String>(),
        startingTeam: json['startingTeam'] as String,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'words': words,
        'kinds': kinds,
        'startingTeam': startingTeam,
      };

  /// Builds the engine [GameState] for this board, ready for the first clue.
  GameState toState() {
    final cards = <BoardCard>[
      for (var i = 0; i < words.length; i++)
        BoardCard(word: words[i], kind: _parseKind(kinds[i])),
    ];
    final start = startingTeam == 'red' ? Team.red : Team.blue;
    return GameState(
      cards: cards,
      startingTeam: start,
      currentTeam: start,
      phase: Phase.awaitingClue,
      log: [
        LogEntry(start, '${start.label} team starts.', isSystem: true),
      ],
    );
  }

  static CardKind _parseKind(String name) =>
      CardKind.values.firstWhere((k) => k.name == name);

  /// Derives an [EvalBoard] from an engine-built [GameState] (used by the
  /// generator, which leans on GameEngine.newGame for a valid 9/8/7/1 key).
  static EvalBoard fromState(String id, GameState state) => EvalBoard(
        id: id,
        words: [for (final c in state.cards) c.word],
        kinds: [for (final c in state.cards) c.kind.name],
        startingTeam: state.startingTeam == Team.red ? 'red' : 'blue',
      );
}

/// Generates [count] valid, varied boards from [words] using one seed each,
/// reusing [GameEngine.newGame] so the key distribution is always legal.
List<EvalBoard> generateBoards(List<String> words,
    {required int count, int seedBase = 7000}) {
  return [
    for (var i = 0; i < count; i++)
      EvalBoard.fromState(
        'board-${(i + 1).toString().padLeft(2, '0')}',
        GameEngine.newGame(words, random: Random(seedBase + i)),
      ),
  ];
}

List<EvalBoard> decodeBoards(String jsonStr) {
  final data = jsonDecode(jsonStr) as Map<String, dynamic>;
  return [
    for (final b in (data['boards'] as List))
      EvalBoard.fromJson(b as Map<String, dynamic>)
  ];
}

String encodeBoards(List<EvalBoard> boards) => const JsonEncoder.withIndent('  ')
    .convert({'boards': [for (final b in boards) b.toJson()]});
